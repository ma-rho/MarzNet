import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/pins.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/post_tile.dart';
import 'package:myapp/widgets/storefront.dart';

FeedPost _post(String id, String type, [Map<String, dynamic> more = const {}]) => FeedPost(
      id: id,
      data: {
        'type': type,
        'authorId': 'ann',
        'timestamp': Timestamp.fromDate(DateTime(2026, 12, 24)),
        'caption': id,
        ...more,
      },
    );

final _posts = {
  StorefrontTab.posts: [for (var i = 0; i < 200; i++) _post('p$i', 'main_post')],
  StorefrontTab.music: [
    _post('m', 'music', {'title': 'Night drive', 'artist': 'Lo Waves'}),
  ],
  StorefrontTab.shop: [
    for (var i = 0; i < 3; i++)
      _post('s$i', 'product', {'productName': 'Work jacket $i', 'price': 45 + i, 'currency': 'GBP'}),
  ],
};

const _profile = Profile(
  username: 'ann.makes',
  name: 'Ann Adeyemi',
  bio: 'Workwear, repaired and resold.',
);

/// Shows a profile, noting which tabs were loaded and how many pages.
Future<List<StorefrontTab>> _pump(
  WidgetTester tester, {
  bool isOwn = false,
  double textScale = 1,
  Size size = const Size(390, 844),
  ProfileStats? stats = (posts: 1234, followers: 12500, following: 8),
  VoidCallback? onFollowers,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final asked = <StorefrontTab>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: page!,
      ),
      home: Scaffold(
        body: StorefrontView(
          isOwn: isOwn,
          onRefresh: () async {},
          openFeed: (tab) => FeedController(
            () async => MergedPager(
              [
                (after, limit) async {
                  asked.add(tab);
                  final all = _posts[tab] ?? const <FeedPost>[];
                  final from =
                      after == null ? 0 : all.indexWhere((post) => post.id == after.id) + 1;
                  return all.skip(from).take(limit).toList();
                },
              ],
              pageSize: 24,
            ),
          ),
          header: ProfileHeader(
            profile: _profile,
            stats: stats,
            actions: [
              FilledButton(onPressed: () {}, child: const Text('Follow')),
              OutlinedButton(onPressed: () {}, child: const Text('Message')),
            ],
            onFollowers: onFollowers ?? () {},
            onFollowing: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return asked;
}

void main() {
  test('profiles cope with missing and odd details', () {
    final bare = Profile.of({'username': ' ', 'bio': 5});
    expect((bare.username, bare.bio, bare.imageUrl), ('MarzNet user', '', null));
    expect(Profile.of({'username': 'ann', 'bio': ' hello '}).bio, 'hello');
  });

  test('bios are limited the way the database counts them', () {
    expect(AccountService.validateBio('x' * 150), isNull);
    expect(AccountService.validateBio('x' * 151), isNotNull);
    expect(AccountService.validateBio('🙂' * 150), isNull);
    expect(AccountService.validateBio(null), isNull);
  });

  testWidgets('a profile shows who it is and opens followers', (tester) async {
    var opened = 0;
    await _pump(tester, onFollowers: () => opened++);
    for (final text in ['ann.makes', 'Ann Adeyemi', 'Workwear, repaired and resold.', '12.5k']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await tester.tap(find.text('Followers'));
    expect(opened, 1);
    await _pump(tester, stats: null);
    expect(find.text('–'), findsNWidgets(3));
  });

  testWidgets('only your own profile has Saved', (tester) async {
    await _pump(tester);
    expect(find.bySemanticsLabel('Saved'), findsNothing);
    await _pump(tester, isOwn: true);
    expect(find.bySemanticsLabel('Saved'), findsOneWidget);
  });

  testWidgets('posts load a page at a time, as they are reached', (tester) async {
    final asked = await _pump(tester);
    final atFirst = asked.length;
    expect(atFirst, lessThanOrEqualTo(2));
    await tester.fling(find.byType(CustomScrollView), const Offset(0, -3000), 4000);
    await tester.pumpAndSettle();
    expect(asked.length, greaterThan(atFirst));
    expect(asked.length, lessThan(9));
    expect(asked.toSet(), {StorefrontTab.posts});
    // The tabs stay in reach.
    expect(find.bySemanticsLabel('Shop'), findsOneWidget);
  });

  testWidgets('each tab shows its own kind, loaded when it is opened', (tester) async {
    final asked = await _pump(tester);
    expect(find.byType(PostTile), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Shop'));
    await tester.pumpAndSettle();
    expect(find.text('Work jacket 0'), findsOneWidget);
    expect(find.text('£48.23'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Music'));
    await tester.pumpAndSettle();
    expect(find.byType(TrackRow), findsOneWidget);
    expect(find.text('Lo Waves'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Videos'));
    await tester.pumpAndSettle();
    expect(find.text('No videos yet'), findsOneWidget);
    final before = asked.length;
    await tester.tap(find.bySemanticsLabel('Shop'));
    await tester.pumpAndSettle();
    expect(asked, hasLength(before));
  });

  testWidgets('it fits a small phone with large text', (tester) async {
    await _pump(tester, isOwn: true, textScale: 1.6, size: const Size(320, 640));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.bySemanticsLabel('Shop'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Shop'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a swipe goes to the next filter, and back', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    const middle = Offset(200, 600);
    await tester.flingFrom(middle, const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('No videos yet'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Videos')),
      isSemantics(label: 'Videos', isButton: true, isSelected: true),
    );
    await tester.flingFrom(middle, const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.byType(TrackRow), findsOneWidget);
    await tester.flingFrom(middle, const Offset(200, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('No videos yet'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('from the first filter, a swipe to the right turns the main page', (tester) async {
    final pages = PageController(initialPage: 1);
    addTearDown(pages.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageView(
            controller: pages,
            children: [
              const Text('Activity page'),
              StorefrontView(
                isOwn: true,
                onRefresh: () async {},
                openFeed: (_) => FeedController(() async => MergedPager([(_, __) async => []])),
                header: const SizedBox(height: 200),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    const middle = Offset(400, 400);
    await tester.flingFrom(middle, const Offset(-250, 0), 1000);
    await tester.pumpAndSettle();
    expect(pages.page, 1);
    expect(find.text('No videos yet'), findsOneWidget);
    await tester.flingFrom(middle, const Offset(250, 0), 1000);
    await tester.pumpAndSettle();
    expect(pages.page, 1);
    expect(find.text('No posts yet'), findsOneWidget);
    await tester.flingFrom(middle, const Offset(250, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Activity page'), findsOneWidget);
  });

  testWidgets('each filter keeps its place', (tester) async {
    await _pump(tester);
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    await tester.fling(find.byType(CustomScrollView), const Offset(0, -500), 3000);
    await tester.pumpAndSettle();
    final place = scroll.offset;
    expect(place, greaterThan(500));
    await tester.tap(find.bySemanticsLabel('Shop'));
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(place));
    await tester.tap(find.bySemanticsLabel('Posts'));
    await tester.pumpAndSettle();
    expect(scroll.offset, place);
  });

  test('pinned posts come first, once, and only at the top', () async {
    final mine = [for (var i = 0; i < 6; i++) _post('p$i', 'main_post')];
    final first = PinnedFirst(() async => [mine[4], mine[1]]);
    List<String> ids(List<FeedPost> posts) => [for (final post in posts) post.id];
    await first.start();
    expect(ids(first.into(mine.sublist(0, 3))), ['p4', 'p1', 'p0', 'p2']);
    expect(ids(first.into(mine.sublist(3))), ['p3', 'p5']);
    await first.start();
    expect(ids(first.into(mine.sublist(0, 1))), ['p4', 'p1', 'p0']);
    expect(pinnedIds({'pinned': ['a', 3, 'b', 'c', 'd']}), ['a', 'b', 'c']);
    expect(pinnedIds({'pinned': 'a'}), isEmpty);
    expect(pinnedIds(null), isEmpty);
  });

  testWidgets('a pinned post is marked', (tester) async {
    final post = _post('p', 'main_post', {'_pinned': true});
    await tester.pumpWidget(
      MaterialApp(home: SizedBox.square(dimension: 200, child: PostTile(post: post, onTap: () {}))),
    );
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(find.bySemanticsLabel('Pinned. p'), findsOneWidget);
  });
}
