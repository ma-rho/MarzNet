import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/comment_service.dart';
import 'package:myapp/widgets/comment_section.dart';

const _screen = Size(390, 844);
const _keyboard = 336.0;

Future<void> _open(
  WidgetTester tester, {
  int count = 1,
  Future<void> Function(String text)? onSend,
}) async {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showComments(
              context,
              CommentsPanel(
                count: count,
                itemBuilder: (_, index) => CommentTile(username: 'user$index', text: 'words $index'),
                onSend: onSend ?? (_) async {},
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _showKeyboard(WidgetTester tester) async {
  await tester.tap(find.byType(TextField));
  tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
  tester.view.padding = const FakeViewPadding(top: 47);
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester) => tester.getTopLeft(find.byType(CustomScrollView)).dy;

void main() {
  testWidgets('the comment box stays above the keyboard', (tester) async {
    await _open(tester);
    await _showKeyboard(tester);
    expect(tester.takeException(), isNull);
    final keyboardTop = _screen.height - _keyboard;
    expect(tester.getRect(find.byType(TextField)).bottom, lessThanOrEqualTo(keyboardTop));
    // The comments themselves can still be read, below the status bar.
    expect(tester.getRect(find.text('words 0')).bottom, lessThan(keyboardTop));
    expect(_top(tester), greaterThanOrEqualTo(47));
  });

  for (final (what, target) in [('the heading', 'Comments'), ('a comment', 'words 0')]) {
    testWidgets('swiping up on $what opens the full height', (tester) async {
      await _open(tester);
      final resting = _top(tester);
      await tester.drag(find.text(target), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(_top(tester), lessThan(resting - 200));
      expect(_top(tester), closeTo(47, 1));
    });
  }

  testWidgets('swiping down closes it', (tester) async {
    await _open(tester);
    await tester.drag(find.text('Comments'), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(find.text('Comments'), findsNothing);
  });

  testWidgets('a long list scrolls to its end', (tester) async {
    await _open(tester, count: 40);
    await tester.dragUntilVisible(
      find.text('words 39'),
      find.byType(CustomScrollView),
      const Offset(0, -300),
      maxIteration: 80,
    );
    expect(find.text('words 39'), findsOneWidget);
  });

  testWidgets('a comment that fails to send is not lost', (tester) async {
    var fail = true;
    final sent = <String>[];
    await _open(
      tester,
      onSend: (text) async {
        if (fail) throw Exception('offline');
        sent.add(text);
      },
    );
    await _showKeyboard(tester);
    await tester.enterText(find.byType(TextField), ' nice watch ');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(find.text(' nice watch '), findsOneWidget);
    expect(find.text('Could not send that. Please try again.'), findsOneWidget);

    fail = false;
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pumpAndSettle();
    expect(sent, ['nice watch']);
    expect(find.text(' nice watch '), findsNothing);
  });

  Comment comment(String id, int minute, {String? parent, String author = 'ann'}) => Comment(
        id: id,
        authorId: author,
        text: 'words $id',
        postedAt: DateTime(2026, 12, 24, 10, minute),
        parentId: parent,
      );

  test('replies sit under their comment, even once it is deleted', () {
    final threads = threadComments([
      comment('r2', 5, parent: 'a'),
      comment('a', 1),
      comment('b', 3),
      comment('r1', 2, parent: 'a'),
      comment('lost', 4, parent: 'deleted'),
    ]);
    expect([for (final t in threads) t.id], ['b', 'a', 'deleted']);
    expect([for (final r in threads[1].replies) r.id], ['r1', 'r2']);
    expect(threads.last.comment, isNull);
  });

  testWidgets('replying names the person, sends, then clears', (tester) async {
    final target = ValueNotifier<ReplyTarget?>(null);
    addTearDown(target.dispose);
    final sent = <(String, String?)>[];
    final deleted = <String>[];
    final thread = threadComments([
      comment('a', 1),
      for (var i = 0; i < 5; i++) comment('r$i', 2 + i, parent: 'a', author: i == 4 ? 'me' : 'ben'),
    ]).single;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: CommentsPanel(
            count: 1,
            replyTo: target,
            itemBuilder: (_, __) => CommentThreadView(
              thread: thread,
              currentUserId: 'me',
              loadPerson: (uid) async => (name: uid, imageUrl: null),
              onReply: (to) => target.value = to,
              onDelete: (comment) => deleted.add(comment.id),
            ),
            onSend: (text) async => sent.add((text, target.value?.threadId)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('words r4'), findsOneWidget);
    expect(find.text('words r0'), findsNothing);
    await tester.tap(find.text('View 3 earlier replies'));
    await tester.pumpAndSettle();
    expect(find.text('words r0'), findsOneWidget);

    await tester.tap(find.text('Reply').first);
    await tester.pumpAndSettle();
    expect(find.text('Replying to ann'), findsOneWidget);
    await tester.tap(find.byTooltip('Stop replying'));
    await tester.pumpAndSettle();
    expect(find.text('Replying to ann'), findsNothing);

    await tester.tap(find.text('Reply').at(1));
    await tester.pumpAndSettle();
    expect(find.text('Replying to ben'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '@ben yes');
    await tester.pump();
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pumpAndSettle();
    expect(sent, [('@ben yes', 'a')]);
    expect(target.value, isNull);

    // Only your own can be deleted.
    expect(find.text('Delete', skipOffstage: false), findsOneWidget);
    await tester.ensureVisible(find.text('Delete', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    expect(deleted, ['r4']);
  });
}
