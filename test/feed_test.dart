import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/app_shell.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/discover_page.dart';
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/reads_service.dart';
import 'package:myapp/services/share_service.dart';
import 'package:myapp/widgets/caption.dart';

final _now = DateTime(2026, 12, 23, 20);

FeedPost _post(
  String id, {
  String author = 'ann',
  int minutesAgo = 0,
  int likes = 0,
  String type = 'main_post',
  Map<String, dynamic> more = const {},
}) =>
    FeedPost(
      id: id,
      data: {
        'type': type,
        'authorId': author,
        'timestamp': Timestamp.fromDate(_now.subtract(Duration(minutes: minutesAgo))),
        'likes': [for (var i = 0; i < likes; i++) 'liker$i'],
        'mediaUrl': 'https://example.test/$id.png',
        ...more,
      },
    );

/// A source over a fixed list that counts how often it is asked.
class _Fake {
  _Fake(this.posts);

  final List<FeedPost> posts;
  int asked = 0;

  Future<List<FeedPost>> call(FeedPost? after, int limit) async {
    asked++;
    final start = after == null ? 0 : posts.indexWhere((post) => post.id == after.id) + 1;
    return posts.skip(start).take(limit).toList();
  }
}

List<String> _ids(Iterable<FeedPost> posts) => [for (final post in posts) post.id];

void main() {
  test('pages from several sources come out newest first, without gaps or repeats', () async {
    final a = _Fake([for (var i = 0; i < 7; i++) _post('a$i', minutesAgo: i * 2)]);
    final b = _Fake([for (var i = 0; i < 4; i++) _post('b$i', minutesAgo: i * 2 + 1)]);
    final pager = MergedPager([a.call, b.call], pageSize: 5);
    final all = <String>[];
    while (!pager.done) {
      all.addAll(_ids(await pager.next()));
    }
    expect(all, ['a0', 'b0', 'a1', 'b1', 'a2', 'b2', 'a3', 'b3', 'a4', 'a5', 'a6']);
  });

  test('a page skips what it should not keep and only loads what it needs', () async {
    final source = _Fake([
      for (var i = 0; i < 40; i++) _post('p$i', minutesAgo: i, type: i.isEven ? 'story' : 'main_post'),
    ]);
    final pager = MergedPager([source.call], pageSize: 5, keep: (post) => !post.isStory);
    expect(_ids(await pager.next()), ['p1', 'p3', 'p5', 'p7', 'p9']);
    expect(source.asked, 2);
  });

  test('For you puts followed and popular posts first and mixes people', () {
    final ranked = rankForYou(
      [
        _post('new', author: 'zed'),
        _post('popular', author: 'ben', minutesAgo: 60, likes: 40),
        _post('friend1', author: 'ann', minutesAgo: 30),
        _post('friend2', author: 'ann', minutesAgo: 40),
      ],
      following: {'ann'},
      now: _now,
    );
    expect(_ids(ranked), ['popular', 'friend1', 'new', 'friend2']);
  });

  test('suggestions leave out yourself and people already followed', () {
    final people = suggestCreators(
      [
        _post('1', author: 'me', likes: 9),
        _post('2', author: 'ann', likes: 9),
        _post('3', author: 'ben', likes: 1),
        _post('4', author: 'zed', likes: 5),
      ],
      following: {'ann'},
      me: 'me',
    );
    expect(people, ['zed', 'ben']);
  });

  test('a feed refreshes, keeps no repeats and drops deleted posts', () async {
    var posts = [for (var i = 0; i < 3; i++) _post('p$i', minutesAgo: i + 1)];
    final feed = FeedController(() async => MergedPager([_Fake(posts).call]));
    addTearDown(feed.dispose);
    expect(feed.isFresh, isTrue);
    await feed.loadMore();
    expect(_ids(feed.posts), ['p0', 'p1', 'p2']);
    posts = [_post('new'), ...posts];
    await feed.refresh();
    expect(_ids(feed.posts), ['new', 'p0', 'p1', 'p2']);
    postRemoved.value = 'p1';
    expect(_ids(feed.posts), ['new', 'p0', 'p2']);
  });

  test('a feed that fails keeps its posts and can try again', () async {
    var fail = false;
    final feed = FeedController(() async {
      if (fail) throw Exception('offline');
      return MergedPager([_Fake([_post('a')]).call]);
    });
    addTearDown(feed.dispose);
    await feed.refresh();
    fail = true;
    await feed.refresh();
    expect(feed.failed, isTrue);
    expect(_ids(feed.posts), ['a']);
    fail = false;
    await feed.refresh();
    expect(feed.failed, isFalse);
  });

  test('Discover filters by kind, words and price', () {
    Map<String, dynamic> item(String name, num price) =>
        {'productName': name, 'price': price, 'currency': 'GBP', 'productImageUrl': 'x'};
    final posts = [
      _post('photo', more: {'caption': 'Sunset in Leeds'}),
      _post('song', type: 'music', more: {'title': 'Night drive'}),
      _post('watch', type: 'product', more: item('Gold watch', 200)),
      _post('bag', type: 'product', more: item('Tote bag', 12.5)),
    ];
    List<String> show(DiscoverCategory category, {String query = '', ProductSort? sort, double? max}) =>
        _ids(discoverResults(
          posts,
          category: category,
          query: query,
          sort: sort ?? ProductSort.newest,
          maxPrice: max,
        ));
    expect(show(DiscoverCategory.photos), ['photo']);
    expect(show(DiscoverCategory.videos), isEmpty);
    expect(show(DiscoverCategory.music), ['song']);
    expect(show(DiscoverCategory.products), ['watch', 'bag']);
    expect(show(DiscoverCategory.products, sort: ProductSort.cheapest), ['bag', 'watch']);
    expect(show(DiscoverCategory.products, max: 50), ['bag']);
    expect(show(DiscoverCategory.all, query: 'LEEDS'), ['photo']);
  });

  test('people are found whichever capitals are typed', () {
    expect(usernameSpellings(' mARs '), {'mARs', 'mars', 'MARS', 'Mars'});
    expect(usernameSpellings('  '), isEmpty);
  });

  test('a chat is unread only after a newer message', () {
    Timestamp at(int minute) => Timestamp.fromDate(_now.add(Duration(minutes: minute)));
    bool unread(Map<String, dynamic> chat, Map<String, dynamic> reads) =>
        chatIsUnread('c', chat: chat, reads: reads);
    final chat = {'lastMessageText': 'hi', 'lastMessageTimestamp': at(5)};
    expect(unread(chat, {}), isTrue);
    expect(unread(chat, {'chats': {'c': at(1)}}), isTrue);
    expect(unread(chat, {'chats': {'c': at(6)}}), isFalse);
    expect(unread(chat, {'chats': {'c': null}}), isFalse);
    expect(unread({'lastMessageTimestamp': at(5)}, {}), isFalse);
  });

  test('shared words name the item, its price and its author', () {
    expect(
      shareText({'productName': 'Gold watch', 'price': 200, 'currency': 'GBP'}, 'mars_rh'),
      'Gold watch, £200.00\nFrom mars_rh on MarzNet',
    );
    expect(shareText({}, 'mars_rh'), 'From mars_rh on MarzNet');
  });

  test('ages are short', () {
    String age(Duration ago) => shortAge(_now.subtract(ago), now: _now);
    expect(age(const Duration(seconds: 20)), 'now');
    expect(age(const Duration(minutes: 5)), '5m');
    expect(age(const Duration(hours: 3)), '3h');
    expect(age(const Duration(days: 2)), '2d');
    expect(age(const Duration(days: 39)), '14 Nov');
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: buildAppTheme(), home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child))),
    );
  }

  testWidgets('a long caption opens and closes; a short one has no "more"', (tester) async {
    await pump(tester, Caption(author: 'ann', text: 'word ' * 80));
    final closed = tester.getSize(find.byType(Caption)).height;
    await tester.tap(find.text('more'));
    await tester.pump();
    expect(tester.getSize(find.byType(Caption)).height, greaterThan(closed * 2));
    expect(find.text('more'), findsNothing);
    await pump(tester, const Caption(author: 'ann', text: 'short'));
    expect(find.text('more'), findsNothing);
  });

  testWidgets('feed tabs, categories and the inbox count work', (tester) async {
    final tapped = <Object>[];
    await pump(
      tester,
      Column(
        children: [
          FeedTabs(labels: const ['For you', 'Following'], selected: 0, onSelected: tapped.add),
          CategoryBar(
            selected: DiscoverCategory.products,
            onSelected: tapped.add,
            onFilter: () => tapped.add('filter'),
          ),
          InboxIcon(unread: 2, onPressed: () => tapped.add('inbox')),
        ],
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Following'));
    await tester.ensureVisible(find.text('Photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photos'));
    await tester.tap(find.byTooltip('Filter products'));
    await tester.tap(find.byTooltip('Inbox, 2 unread'));
    expect(tapped, [1, DiscoverCategory.photos, 'filter', 'inbox']);
  });

  testWidgets('product filters return the choice, and digital is coming soon', (tester) async {
    (ProductSort, double?)? chosen;
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            builder: (_) => const ProductFilters(sort: ProductSort.newest, maxPrice: null),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Digital items: coming soon'), findsOneWidget);
    await tester.tap(find.text('Price, low to high'));
    await tester.enterText(find.byType(TextField), '50');
    await tester.ensureVisible(find.text('Show products'));
    await tester.tap(find.text('Show products'));
    await tester.pumpAndSettle();
    expect(chosen, (ProductSort.cheapest, 50.0));
  });

  testWidgets('the Activity tab shows a dot for something new', (tester) async {
    final isNew = ValueNotifier(false);
    addTearDown(isNew.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: AppShell(
          signedIn: true,
          onSignIn: () {},
          newActivity: isNew,
          pages: const [SizedBox(), SizedBox(), SizedBox(), SizedBox(), SizedBox()],
        ),
      ),
    );
    bool dot() => tester
        .widgetList<Badge>(find.byType(Badge))
        .any((badge) => badge.isLabelVisible);
    expect(dot(), isFalse);
    isNew.value = true;
    await tester.pump();
    expect(dot(), isTrue);
  });

  testWidgets('a feed below a tall grid waits until it is reached', (tester) async {
    final source = _Fake([for (var i = 0; i < 300; i++) _post('p$i', minutesAgo: i)]);
    final feed = FeedController(() async => MergedPager([source.call], pageSize: 30));
    addTearDown(feed.dispose);
    await feed.loadMore();
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: feed,
          builder: (context, _) => CustomScrollView(
            slivers: [
              SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3),
                itemCount: feed.posts.length,
                itemBuilder: (_, __) => const SizedBox(),
              ),
              SliverFeedEnd(feed: feed),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.asked, 1);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(source.asked, greaterThan(1));
    expect(source.asked, lessThan(5));
  });
}
