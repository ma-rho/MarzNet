import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/comment_service.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/interactions.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/settings/your_activity_page.dart';
import 'package:myapp/widgets/mention_text.dart';
import 'package:myapp/widgets/tag_pages.dart';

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

/// The words that lead somewhere.
List<String> _links(WidgetTester tester) {
  final links = <String>[];
  tester.widget<Text>(find.byType(Text)).textSpan!.visitChildren((span) {
    if (span is TextSpan && span.recognizer != null) links.add(span.text!);
    return true;
  });
  return links;
}

void main() {
  test('mentions and choices survive odd data', () {
    expect(
      mentionsOf({'mentions': {'ann': 'uid', 'ben': 4}}),
      {'ann': 'uid'},
    );
    expect(mentionsOf(const {'mentions': 'ann'}), isEmpty);
    expect(WhoCan.of('followers'), WhoCan.followers);
    expect(WhoCan.of(null), WhoCan.everyone);
    expect(WhoCan.of('friends'), WhoCan.everyone);
  });

  testWidgets('only people who allow it become links', (tester) async {
    await _pump(
      tester,
      const Scaffold(
        body: MentionText(
          text: 'With @Ann. and @ben, at mail@ann and @cat.b',
          mentions: {'ann': 'a', 'cat.b': 'c'},
        ),
      ),
    );
    expect(_links(tester), ['@Ann', '@cat.b']);
    expect(find.text('With @Ann. and @ben, at mail@ann and @cat.b', findRichText: true), findsOneWidget);
  });

  testWidgets('a list loads more, and takes out what was undone', (tester) async {
    var pages = 0;
    final undone = <int>[];
    await _pump(
      tester,
      Scaffold(
        body: ActivityList<int>(
          open: () => () async {
            final from = pages++ * 20;
            return (found: [for (var i = from; i < from + 20; i++) i], done: pages == 3);
          },
          emptyTitle: 'None',
          emptyMessage: 'None yet',
          row: (context, thing, takeOut) => ListTile(
            title: Text('Row $thing'),
            onTap: () => takeOut(
              () async {
                if (thing == 1) throw StateError('no');
                undone.add(thing);
              },
              'Undone',
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Row 0'));
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsNothing);
    expect(find.text('Undone'), findsOneWidget);
    await tester.tap(find.text('Row 1'));
    await tester.pumpAndSettle();
    expect(find.text('Row 1'), findsOneWidget);
    expect(undone, [0]);
    await tester.scrollUntilVisible(find.text('Row 59'), 400);
    expect(pages, 3);
  });

  testWidgets('a post that is gone can still be cleared', (tester) async {
    var cleared = 0;
    await _pump(
      tester,
      Scaffold(
        body: ListView(
          children: [
            PostRow(
              postId: 'gone',
              load: (_) async => null,
              action: 'Remove this mention',
              icon: Icons.link_off,
              onAction: () => cleared++,
            ),
            PostRow(
              post: const FeedPost(id: 'p', data: {'type': 'video', 'authorId': 'ann'}),
              loadPerson: (_) async => (name: 'Ann', imageUrl: null),
              action: 'Take away your like',
              icon: Icons.favorite,
              onAction: () {},
            ),
          ],
        ),
      ),
    );
    expect(find.text('This post is not available'), findsOneWidget);
    expect(find.text('A video'), findsOneWidget);
    expect(find.text('By Ann'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove this mention'));
    expect(cleared, 1);
  });

  testWidgets('who can tag and mention is saved, and put back if that fails', (tester) async {
    final saved = <InteractionChoices>[];
    var broken = false;
    await _pump(
      tester,
      InteractionsPage(
        load: () async => (tag: WhoCan.everyone, mention: WhoCan.followers),
        save: (choices) async {
          if (broken) throw StateError('no');
          saved.add(choices);
        },
      ),
    );
    await tester.tap(find.text('No one').first);
    await tester.pumpAndSettle();
    expect(saved, [(tag: WhoCan.nobody, mention: WhoCan.followers)]);
    broken = true;
    await tester.tap(find.text('Everyone').first);
    await tester.pumpAndSettle();
    expect(find.text('That could not be saved. Please try again.'), findsOneWidget);
    expect(
      tester.widget<RadioGroup<WhoCan>>(find.byType(RadioGroup<WhoCan>).first).groupValue,
      WhoCan.nobody,
    );
  });

  testWidgets('account history reads newest first', (tester) async {
    await _pump(
      tester,
      AccountHistoryPage(
        load: () async => [
          (title: 'You changed your username', note: 'From ann to anna', at: DateTime(2026, 12, 30, 9)),
          (title: 'You joined MarzNet', note: '', at: DateTime(2026, 12, 1, 8, 5)),
        ],
      ),
    );
    expect(find.text('From ann to anna\n30 December 2026, 09:00'), findsOneWidget);
    expect(find.text('1 December 2026, 08:05'), findsOneWidget);
  });

  testWidgets('people who do not allow it cannot be tagged', (tester) async {
    Map<String, Person>? chosen;
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await Navigator.push<Map<String, Person>>(
            context,
            MaterialPageRoute(
              builder: (_) => TagPeoplePage(
                chosen: const {'ann': (name: 'Ann', imageUrl: null)},
                find: (_) async => {'ben': (name: 'Ben', imageUrl: null)},
                canTag: (people) async => {},
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ben');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ben').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag 2'));
    await tester.pumpAndSettle();
    expect(find.text('You cannot tag Ben.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag 1'));
    await tester.pumpAndSettle();
    expect(chosen!.keys, ['ann']);
  });
}
