import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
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
}
