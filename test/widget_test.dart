import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/app_shell.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/login_page.dart';
import 'package:myapp/services/account_service.dart';

const _pages = [
  Text('home page'),
  Text('search page'),
  Text('create page'),
  Text('inbox page'),
  Text('profile page'),
];

Future<void> _pumpShell(
  WidgetTester tester, {
  required bool signedIn,
  VoidCallback? onSignIn,
}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: AppShell(
          signedIn: signedIn,
          onSignIn: onSignIn ?? () {},
          pages: _pages,
        ),
      ),
    );

double _contrast(Color a, Color b) {
  final lighter = a.computeLuminance() > b.computeLuminance() ? a : b;
  final darker = lighter == a ? b : a;
  return (lighter.computeLuminance() + 0.05) / (darker.computeLuminance() + 0.05);
}

void main() {
  testWidgets('signed-in people can open every tab', (tester) async {
    await _pumpShell(tester, signedIn: true);
    expect(find.text('home page'), findsOneWidget);

    for (final (label, page) in [
      ('Search', 'search page'),
      ('Create', 'create page'),
      ('Inbox', 'inbox page'),
      ('Profile', 'profile page'),
      ('Home', 'home page'),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text(page), findsOneWidget);
    }
  });

  testWidgets('guests are asked to sign in for personal tabs', (tester) async {
    var asked = false;
    await _pumpShell(tester, signedIn: false, onSignIn: () => asked = true);

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('search page'), findsOneWidget);

    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    expect(find.text('inbox page'), findsNothing);
    await tester.tap(find.text('Sign in or create an account'));
    expect(asked, isTrue);
  });

  testWidgets('back returns to Home first', (tester) async {
    await _pumpShell(tester, signedIn: true);
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('home page'), findsOneWidget);
  });

  test('white button text is readable', () {
    expect(_contrast(Colors.white, AppColors.brandDark), greaterThan(4.5));
  });

  test('usernames follow the same limits as the security rules', () {
    for (final name in ['a', 'Marz.Net_1', 'a' * 20]) {
      expect(AccountService.validateUsername(name), isNull, reason: name);
    }
    for (final name in ['', '_marz', '.', 'has space', 'a' * 21]) {
      expect(AccountService.validateUsername(name), isNotNull, reason: name);
    }
  });

  testWidgets('creating an account does not ask for an age', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Tab).last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Name'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Age'), findsNothing);
  });
}
