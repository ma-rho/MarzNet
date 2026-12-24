import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/activity_page.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/settings/settings_page.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
        child: page!,
      ),
      home: home,
    ),
  );
}

void main() {
  testWidgets('every part of Settings opens, on a small phone with large text', (tester) async {
    await _pump(tester, const SettingsPage());
    for (final (entry, words) in [
      ('Orders', 'Nothing here yet'),
      ('Live tracking', 'Nothing here yet'),
      ('Notifications', 'always on'),
      ('Help', 'Nothing here yet'),
    ]) {
      await tester.scrollUntilVisible(find.text(entry), 80);
      await tester.ensureVisible(find.text(entry));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
      expect(find.textContaining(words), findsOneWidget, reason: entry);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a message from MarzNet shows, whatever is stored', (tester) async {
    final message = AccountMessage.read({
      'title': 'New sign-in',
      'body': 'Your account was opened on a new Android phone.',
      'createdAt': Timestamp.now(),
    });
    await _pump(tester, Scaffold(body: MessageRow(message: message, isNew: true)));
    expect(find.textContaining('New sign-in', findRichText: true), findsOneWidget);
    expect(find.textContaining('Android phone', findRichText: true), findsOneWidget);
    expect(AccountMessage.read(const {}).title, 'MarzNet');
  });
}
