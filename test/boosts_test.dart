import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/promote/boost_page.dart';
import 'package:myapp/promote/promoted.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/server.dart';

FeedPost _post(String id, {String? boost}) => FeedPost(
      id: id,
      data: {'type': 'main_post', 'authorId': 'ann', if (boost != null) '_boost': boost},
    );

List<String> _ids(List<FeedPost> posts) =>
    [for (final post in posts) post.data.boostId == null ? post.id : '${post.id}*'];

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

BoostChoices _choices({bool open = true, int monthly = 0, int bought = 0}) => (
      open: open,
      daysPerCredit: 3,
      mostCredits: 3,
      monthly: monthly,
      bought: bought,
      renewsAt: DateTime(2027, 1, 12),
      recentDevices: 1240,
    );

void main() {
  test('everything is off until the settings say otherwise', () {
    final none = PromotionSettings.of(null);
    expect((none.boostsOn, none.adsOn, none.plusOn, none.every), (false, false, false, 8));
    final odd = PromotionSettings.of(const {'boostsOn': 'yes', 'every': 1, 'adEvery': 5000});
    expect((odd.boostsOn, odd.every, odd.adEvery), (false, 8, 12));
    expect(PromotionSettings.of(const {'boostsOn': true, 'every': 5}).every, 5);
  });

  test('promoted posts are spread out, and never doubled', () {
    final page = [for (var i = 0; i < 12; i++) _post('$i')];
    final promoted = [_post('a', boost: 'A'), _post('b', boost: 'B'), _post('c', boost: 'C')];
    expect(
      _ids(mixIn(page, promoted, every: 8)),
      ['0', '1', '2', 'a*', '3', '4', '5', '6', '7', '8', '9', '10', 'b*', '11'],
    );
    expect(_ids(mixIn(page.sublist(0, 2), promoted, every: 8)), ['0', '1']);
    // Already in the feed, so it stays there as itself.
    expect(_ids(mixIn(page, [_post('4', boost: 'A')], every: 8)), hasLength(12));
    expect(_ids(mixIn(page, const [], every: 8)), hasLength(12));
  });

  test('a second page carries on where the first stopped', () async {
    final mix = PromotedMix(load: () async => [_post('a', boost: 'A'), _post('b', boost: 'B')]);
    await mix.start();
    final first = mix.into([for (var i = 0; i < 8; i++) _post('$i')]);
    final second = mix.into([for (var i = 8; i < 16; i++) _post('$i')]);
    expect(_ids(first).where((id) => id.endsWith('*')), ['a*']);
    expect(_ids(second), ['8', '9', '10', 'b*', '11', '12', '13', '14', '15']);
  });

  testWidgets('a boost counts after a second in view, once', (tester) async {
    final seen = <String>[];
    Widget page(double above) => Scaffold(
          body: ListView(
            children: [
              SizedBox(height: above),
              SeenBoost(
                boostId: 'A',
                onSeen: seen.add,
                child: const SizedBox(height: 200, child: PromotedLabel()),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        );
    await _pump(tester, page(0));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(seen, isEmpty, reason: 'it went by too quickly');
    await tester.drag(find.byType(ListView), const Offset(0, 900));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(seen, ['A']);
    expect(find.text('Promoted'), findsOneWidget);
  });

  testWidgets('boosting shows what it takes, and keeps its number', (tester) async {
    final asked = <(String, String?, int)>[];
    var broken = true;
    DateTime? until;
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => until = await Navigator.push<DateTime>(
            context,
            MaterialPageRoute(
              builder: (_) => BoostPage(
                post: _post('p'),
                load: () async => _choices(monthly: 1, bought: 1),
                newId: () => 'b1',
                start: (id, {postId, required credits}) async {
                  asked.add((id, postId, credits));
                  if (broken) throw const ServerException('This is already boosted.');
                  return DateTime(2027, 1, 5);
                },
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('2 boosts'), findsOneWidget);
    Future<void> press(String words) async {
      await tester.scrollUntilVisible(
        find.text(words),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(words));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('9 days'));
    await tester.pumpAndSettle();
    await press('Not enough boosts');
    expect(asked, isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6 days'));
    await tester.pumpAndSettle();
    await press('Boost for 6 days');
    expect(find.text('This is already boosted.'), findsOneWidget);
    broken = false;
    await press('Boost for 6 days');
    expect(asked, [('b1', 'p', 2), ('b1', 'p', 2)]);
    expect(until, DateTime(2027, 1, 5));
  });

  testWidgets('it says when boosts are not open', (tester) async {
    await _pump(tester, BoostPage(load: () async => _choices(open: false), newId: () => 'b'));
    expect(find.text('Boosts are not open yet'), findsOneWidget);
  });

  testWidgets('each boost shows its own numbers', (tester) async {
    final stopped = <String>[];
    final now = DateTime.now();
    await _pump(
      tester,
      YourBoostsPage(
        stop: (id) async => stopped.add(id),
        load: () async => [
          (
            id: 'b1',
            postId: 'p',
            status: stopped.isEmpty ? 'running' : 'stopped',
            startedAt: now,
            endsAt: now.add(const Duration(days: 2)),
            credits: 1,
            views: 41,
            taps: 6,
          ),
        ],
      ),
    );
    expect(find.textContaining('Seen by 41, opened by 6, used 1'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop').last);
    await tester.pumpAndSettle();
    expect(stopped, ['b1']);
    expect(find.textContaining('Stopped'), findsOneWidget);
  });

  testWidgets('a promoted profile is marked, and gone when private', (tester) async {
    Widget card({required bool isPrivate}) => Scaffold(
          body: PromotedProfileCard(
            key: ValueKey(isPrivate),
            uid: 'ann',
            boostId: 'A',
            load: (_) async =>
                Profile(username: 'ann.makes', bio: 'Workwear', isPrivate: isPrivate),
          ),
        );
    await _pump(tester, card(isPrivate: false));
    expect(find.text('Promoted'), findsOneWidget);
    expect(find.text('ann.makes'), findsOneWidget);
    await _pump(tester, card(isPrivate: true));
    expect(find.text('Promoted'), findsNothing);
  });
}
