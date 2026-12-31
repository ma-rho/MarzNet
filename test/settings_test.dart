import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/activity_page.dart';
import 'package:myapp/services/account_details.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/services/help_notices.dart';
import 'package:myapp/settings/account_pages.dart';
import 'package:myapp/settings/delete_account_page.dart';
import 'package:myapp/settings/help_page.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/settings/profile_menu.dart';
import 'package:myapp/settings/settings_page.dart';
import 'package:myapp/shop/orders_page.dart';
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
  Future<bool> proveItIsMe(String? password) async {
    if (password != null && password != 'old-one') {
      throw FirebaseAuthException(code: 'invalid-credential');
    }
    proofs.add(password);
    return true;
  }

  final proofs = <String?>[];

  @override
  Future<void> changeEmail(String password, String email) async => emails.add(email);
}

class _Closer extends AccountCloser {
  _Closer(this.closing, {this.closes = true});

  AccountClosing closing;
  final bool closes;
  final did = <String>[];

  @override
  Future<AccountClosing> look() async => closing;

  @override
  Future<bool> close() async {
    did.add('close');
    closing = (asked: true, open: closing.open);
    return closes;
  }

  @override
  Future<void> keep() async => did.add('keep');

  @override
  Future<void> signOut() async => did.add('sign out');
}

const _nothing = (buying: 0, selling: 0, pence: 0, refused: false);

/// Puts [page] on top of another one, as in the app.
Future<void> _over(WidgetTester tester, Widget page) async {
  await _pump(
    tester,
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
          child: const Text('Start'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Start'));
  await tester.pumpAndSettle();
}

class _Notices extends HelpNotices {
  const _Notices([this.onSave]);

  final void Function(HelpInfo info)? onSave;

  @override
  Future<HelpInfo> load() async => (
        support: 'help@x.test',
        notices: [(title: 'Royal Mail tracking is slow', body: 'Your parcel is still moving.')],
      );

  @override
  Future<void> save(HelpInfo info) async => onSave!(info);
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
      // What it said last time would cover the next button.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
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
    for (final entry in ['Your Activity', 'Orders', 'Earnings', 'Delivery options', 'Sounds', 'Help']) {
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

  test('every policy is complete, with the fees filled in', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final document in LegalDocument.values) {
      final words = await document.load(email: 'help@x.test');
      expect(words, isNot(contains('{{')), reason: document.title);
      expect(words, contains('help@x.test'), reason: document.title);
      expect(plainWords(words).length, greaterThan(20));
    }
    final terms = await LegalDocument.terms.load(email: '');
    expect(terms, contains('5% of the items, plus £0.49'));
    expect(terms, contains('No commission'));
    expect(terms, contains('dispute fee'));
    expect(await LegalDocument.refunds.load(email: ''), isNot(contains('No commission')));
  });

  testWidgets('a policy reads as a page, and says that it is a draft', (tester) async {
    await _pump(tester, const LegalPage(document: LegalDocument.refunds, notices: _Notices()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.textContaining('This is a draft'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Help shows what is open, answers, and where to write', (tester) async {
    final order = Order.read(const {
      'number': 'AB12CD-1',
      'items': [{'id': 'jacket', 'name': 'Green work jacket', 'pence': 2000, 'photo': null}],
      'status': 'delivered',
      'problem': {'open': true, 'by': 'buyer', 'words': 'It is torn.'},
    });
    final written = <Uri>[];
    await _pump(
      tester,
      HelpPage(
        notices: const _Notices(),
        problems: () async => [(order: order, selling: false)],
        open: (address) async {
          written.add(address);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Royal Mail tracking is slow'), findsOneWidget);
    expect(find.text('Green work jacket'), findsOneWidget);
    expect(find.text('MarzNet is looking into it'), findsOneWidget);

    final list = find.byType(Scrollable).first;
    await tester.enterText(find.byType(TextField), 'tagged like');
    await tester.pumpAndSettle();
    expect(find.text('Green work jacket'), findsNothing);
    await tester.tap(find.text('Someone tagged me and I do not like it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Remove me from this post'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'xylophone');
    await tester.pumpAndSettle();
    expect(find.text('No answers match'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Write to us'), 80, scrollable: list);
    await tester.ensureVisible(find.text('Write to us'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Write to us'));
    await tester.pumpAndSettle();
    expect(written.single.path, 'help@x.test');
    expect(tester.takeException(), isNull);
  });

  testWidgets('staff keep the notices', (tester) async {
    final saved = <HelpInfo>[];
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => HelpNoticesPage(notices: _Notices(saved.add))),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved.single.support, 'help@x.test');
    expect(saved.single.notices, isEmpty);
    expect(HelpNotices.read(const {'notices': ['x', {'body': 'no title'}]}).notices, isEmpty);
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

  testWidgets('deleting an account needs the password and a second yes', (tester) async {
    final account = _Account(), closer = _Closer((asked: false, open: _nothing));
    await _over(tester, DeleteAccountPage(hasPassword: true, account: account, closer: closer));
    expect(find.text('What we keep'), findsOneWidget);
    expect(find.text('What finishes first'), findsNothing);
    final delete = find.text('Delete my account');
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('Enter your password.'), findsOneWidget);

    Future<void> say(String password) async {
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), password);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    }

    await say('wrong');
    expect(find.text('That is not your password.'), findsOneWidget);
    expect(closer.did, isEmpty);
    await say('old-one');
    expect(closer.did, ['close', 'sign out']);
    // Back at the start, which is the sign-in page in the app.
    expect(find.text('Start'), findsOneWidget);
    expect(find.textContaining('is being deleted'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an account waits for its orders, and can be kept', (tester) async {
    const open = (buying: 1, selling: 2, pence: 2300, refused: false);
    final account = _Account(hasPassword: false);
    final closer = _Closer((asked: false, open: open), closes: false);
    await _over(tester, DeleteAccountPage(hasPassword: false, account: account, closer: closer));
    expect(find.byType(TextField), findsNothing);
    for (final line in ['An order you are waiting for', '2 orders you sold', '£23.00 on its way to your bank']) {
      expect(find.text(line), findsOneWidget);
    }
    await tester.tap(find.text('Delete my account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(account.proofs, [null]);
    expect(closer.did, ['close']);
    expect(find.text('Your account will be deleted'), findsOneWidget);
    await tester.tap(find.text('Keep my account'));
    await tester.pumpAndSettle();
    expect(closer.did, ['close', 'keep']);
    expect(find.text('Your account stays.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('money that a bank refuses says what to do', () {
    final lines = waitingFor((buying: 0, selling: 0, pence: 500, refused: true));
    expect(lines.single, allOf(contains('£5.00'), contains('30 days')));
    expect(waitingFor(_nothing), isEmpty);
  });
}
