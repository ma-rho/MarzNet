import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/activity_page.dart';
import 'package:myapp/services/account_details.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/settings/account_pages.dart';
import 'package:myapp/settings/profile_menu.dart';
import 'package:myapp/settings/settings_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/people_finder.dart';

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

class _Account extends AccountDetails {
  _Account({this.hasPassword = true});

  final bool hasPassword;
  String _phone = '';
  String get saved => _phone;
  final passwords = <String>[], emails = <String>[];

  @override
  Future<SignInDetails> load() async =>
      (email: 'mars@x.test', hasPassword: hasPassword, phone: _phone);

  @override
  Future<void> savePhone(String phone) async => _phone = phone;

  @override
  Future<void> changePassword(String now, String next) async {
    if (now != 'old-one') throw FirebaseAuthException(code: 'invalid-credential');
    passwords.add(next);
  }

  @override
  Future<void> changeEmail(String password, String email) async => emails.add(email);
}

void main() {
  testWidgets('Settings changes the account, on a small phone with large text', (tester) async {
    final account = _Account();
    await _pump(tester, SettingsPage(account: account, loadUsername: () async => 'mars'));
    await tester.pumpAndSettle();
    expect(find.text('mars'), findsOneWidget);
    expect(find.text('mars@x.test'), findsOneWidget);
    expect(find.text('Not added'), findsOneWidget);
    // The rest moved to the menu on the profile.
    for (final gone in ['Orders', 'Selling', 'Earnings', 'Help']) {
      expect(find.text(gone), findsNothing);
    }

    Future<void> open(String entry) async {
      await tester.scrollUntilVisible(find.text(entry), 60, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text(entry));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
    }

    await open('Mobile number');
    await tester.enterText(find.byType(TextField), '020 7946 0000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a UK mobile'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '+44 7700 900123');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(account.saved, '07700900123');
    expect(find.text('07700900123'), findsOneWidget);

    // What it said about the number would cover the next button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await open('Password');
    Future<void> type(String now, String next, String again) async {
      for (final (index, text) in [now, next, again].indexed) {
        await tester.enterText(find.byType(TextField, skipOffstage: false).at(index), text);
      }
      await tester.tap(find.widgetWithText(PrimaryButton, 'Change password'));
      await tester.pumpAndSettle();
    }

    await type('old-one', 'short', 'short');
    expect(find.text('Use at least 8 characters.', skipOffstage: false), findsOneWidget);
    await type('old-one', 'long-enough', 'different');
    expect(find.text('These do not match.', skipOffstage: false), findsOneWidget);
    await type('wrong', 'long-enough', 'long-enough');
    expect(find.text('That is not your current password.'), findsOneWidget);
    await type('old-one', 'long-enough', 'long-enough');
    expect(account.passwords, ['long-enough']);
    expect(find.byType(PasswordPage), findsNothing);

    await open('Notifications');
    expect(find.text('Alerts on this phone'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('people who sign in with Google are sent there for their password', (tester) async {
    await _pump(
      tester,
      SettingsPage(account: _Account(hasPassword: false), loadUsername: () async => 'mars'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    expect(find.text('You sign in with Google'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('a new email needs the password and a link', (tester) async {
    final account = _Account();
    await _pump(tester, EmailPage(email: 'mars@x.test', account: account));
    for (final (email, words) in [
      ('nonsense', 'Enter an email address.'),
      ('MARS@x.test', 'That is already your email.'),
    ]) {
      await tester.enterText(find.byType(TextField).first, email);
      await tester.tap(find.text('Send the link'));
      await tester.pumpAndSettle();
      expect(find.text(words), findsOneWidget);
    }
    expect(account.emails, isEmpty);
  });

  testWidgets('the profile menu has the rest, and asks before signing out', (tester) async {
    var signedOut = 0;
    final scaffold = GlobalKey<ScaffoldState>();
    Future<void> open({bool staff = false}) async {
      await _pump(
        tester,
        Scaffold(
          key: scaffold,
          endDrawer: ProfileMenu(
            key: ValueKey(staff),
            owner: Future.value((name: 'Marz Net', username: 'mars', imageUrl: null)),
            onSignOut: () async => signedOut++,
            staff: () async => staff,
          ),
          body: const SizedBox.expand(),
        ),
      );
      scaffold.currentState!.openEndDrawer();
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('Marz Net'), findsOneWidget);
    expect(find.text('@mars'), findsOneWidget);
    for (final entry in ['Orders', 'Saved', 'Earnings', 'Delivery options', 'Sounds', 'Help']) {
      await tester.scrollUntilVisible(find.text(entry), 80, scrollable: find.byType(Scrollable).first);
    }
    expect(find.text('Problems to settle'), findsNothing);
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    expect(find.byType(HelpPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await open(staff: true);
    await tester.scrollUntilVisible(
      find.text('Problems to settle'),
      80,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(signedOut, 0);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out').last);
    await tester.pumpAndSettle();
    expect(signedOut, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('people are found by what was typed, without you or anyone blocked', (tester) async {
    blockedPeople.value = {'eve'};
    addTearDown(() => blockedPeople.value = const {});
    final asked = <String>[], chosen = <String>[];
    var broken = false;
    await _pump(
      tester,
      Scaffold(
        body: PeopleFinder(
          hint: 'Search people to message',
          me: 'me',
          find: (query) async {
            asked.add(query);
            if (broken) throw Exception('offline');
            return {
              for (final uid in ['me', 'eve', 'ben']) uid: (name: 'name-$uid', imageUrl: null),
            };
          },
          onChosen: (uid, _) => chosen.add(uid),
          child: const Text('conversations'),
        ),
      ),
    );
    expect(find.text('conversations'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'na');
    await tester.enterText(find.byType(TextField), 'name ');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(asked, ['name'], reason: 'it waits until they stop typing');
    expect(find.text('conversations'), findsNothing);
    expect(find.byType(ListTile), findsOneWidget);
    await tester.tap(find.text('name-ben'));
    expect(chosen, ['ben']);
    broken = true;
    await tester.enterText(find.byType(TextField), 'other');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('That search did not work'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('conversations'), findsOneWidget);
  });

  testWidgets('an activity heading says how many there are, and what is new', (tester) async {
    var taps = 0;
    Widget heading({required bool open}) => Scaffold(
          body: ActivityHeading(
            title: 'Comments',
            count: 12,
            fresh: 3,
            open: open,
            onTap: () => taps++,
          ),
        );
    await _pump(tester, heading(open: true));
    expect(find.text('Comments   12', findRichText: true), findsOneWidget);
    expect(find.text('3 new'), findsNothing);
    await tester.tap(find.byType(ActivityHeading));
    await _pump(tester, heading(open: false));
    await tester.pumpAndSettle();
    expect(find.text('3 new'), findsOneWidget);
    expect(taps, 1);
    expect(tester.takeException(), isNull);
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
