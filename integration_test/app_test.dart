import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:myapp/main.dart' as app;

/// Waits for [finder], because the app is talking to the real test project.
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 500));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Did not appear within 30 seconds: $finder');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('opens at sign-in, and a guest can look around', (tester) async {
    app.main();
    await _waitFor(tester, find.text('Continue with Google'));

    await tester.ensureVisible(find.text('Look around as a guest'));
    await tester.tap(find.text('Look around as a guest'));
    await _waitFor(tester, find.text('Activity'));
    expect(find.text('Something went wrong'), findsNothing);

    await tester.tap(find.text('Activity'));
    await _waitFor(tester, find.text('Sign in or create an account'));
  });
}
