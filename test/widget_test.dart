import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/app_shell.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/login_page.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/widgets/testers_only.dart';

const _pages = [
  Text('home page'),
  Text('discover page'),
  Text('videos page'),
  Text('activity page'),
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

Future<void> _pumpLogin(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const LoginPage(),
    ),
  );
  await tester.pumpAndSettle();
}

double _contrast(Color a, Color b) {
  final lighter = a.computeLuminance() > b.computeLuminance() ? a : b;
  final darker = lighter == a ? b : a;
  return (lighter.computeLuminance() + 0.05) / (darker.computeLuminance() + 0.05);
}

void main() {
  testWidgets('someone who is not a tester is told how to become one', (tester) async {
    Future<void> show(Uri? page) => tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(body: TestersOnly(email: 'sam@x.test', signUp: page)),
        ));
    await show(Uri.parse('https://x.test/testers'));
    expect(find.textContaining('sam@x.test'), findsOneWidget);
    expect(find.text('Open the testers page'), findsOneWidget);
    await show(null);
    expect(find.text('Open the testers page'), findsNothing);
  });

  testWidgets('signed-in people can open every tab', (tester) async {
    await _pumpShell(tester, signedIn: true);
    expect(find.text('home page'), findsOneWidget);

    for (final (label, page) in [
      ('Discover', 'discover page'),
      ('Orbit', 'videos page'),
      ('Activity', 'activity page'),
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

    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    expect(find.text('discover page'), findsOneWidget);

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.text('activity page'), findsNothing);
    await tester.tap(find.text('Sign in or create an account'));
    expect(asked, isTrue);
  });

  testWidgets('swiping goes through the pages, and each keeps its place', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppShell(
          signedIn: true,
          onSignIn: () {},
          pages: [
            ListView.builder(itemCount: 60, itemBuilder: (_, i) => SizedBox(height: 50, child: Text('row $i'))),
            Column(
              children: [
                const Text('discover page'),
                SizedBox(
                  height: 100,
                  child: ListView.builder(
                    key: const ValueKey('photos'),
                    scrollDirection: Axis.horizontal,
                    itemCount: 20,
                    itemBuilder: (_, i) => SizedBox(width: 120, child: Text('photo $i')),
                  ),
                ),
              ],
            ),
            for (final name in ['orbit', 'activity', 'profile']) Text('$name page'),
          ],
        ),
      ),
    );
    int open() => tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    await tester.drag(find.text('row 3'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(open(), 1);
    // Photos move sideways by themselves, even at their end.
    await tester.fling(find.byKey(const ValueKey('photos')), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(open(), 1);
    expect(find.text('photo 0'), findsNothing);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect((open(), find.text('orbit page').evaluate().length), (4, 0));
    // There is nothing past the last page.
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(open(), 4);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing, reason: 'it was scrolled down');
  });

  testWidgets('only the open page plays things', (tester) async {
    final playing = <int>{};
    Widget page(int i) => Builder(
          builder: (context) {
            TickerMode.valuesOf(context).enabled ? playing.add(i) : playing.remove(i);
            return Text('page $i');
          },
        );
    await tester.pumpWidget(
      MaterialApp(home: AppShell(signedIn: true, onSignIn: () {}, pages: [for (var i = 0; i < 5; i++) page(i)])),
    );
    expect(playing, {0});
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    expect(playing, {1});
  });

  testWidgets('back returns to Home first', (tester) async {
    await _pumpShell(tester, signedIn: true);
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('home page'), findsOneWidget);
  });

  test('words on buttons are readable', () {
    expect(_contrast(AppColors.crater, AppColors.coral), greaterThan(4.5));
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
    await _pumpLogin(tester);
    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Age'), findsNothing);
  });

  testWidgets('sign-in explains what is missing, under each field', (tester) async {
    await _pumpLogin(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
  });

  testWidgets('the password can be shown and hidden', (tester) async {
    await _pumpLogin(tester);
    TextField password() => tester.widgetList<TextField>(find.byType(TextField)).last;
    expect(password().obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(password().obscureText, isFalse);
  });

  testWidgets('sign-in and sign-up fit small phones, large text and dark mode', (tester) async {
    for (final brightness in Brightness.values) {
      await _pumpLogin(tester, size: const Size(320, 568), textScale: 1.6, brightness: brightness);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Create an account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create an account'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('text and buttons are readable in light and dark mode', () {
    for (final scheme in [AppColors.light, AppColors.dark]) {
      for (final (text, ground) in [
        (scheme.onSurface, scheme.surface),
        (scheme.onSurfaceVariant, scheme.surface),
        (scheme.onSurfaceVariant, scheme.surfaceContainer),
        (scheme.onPrimary, scheme.primary),
        (scheme.primary, scheme.surface),
        (scheme.error, scheme.surface),
      ]) {
        expect(_contrast(text, ground), greaterThan(4.5), reason: '$text on $ground');
      }
    }
  });
}
