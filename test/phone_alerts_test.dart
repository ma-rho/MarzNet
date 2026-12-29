import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/pages/activity_page.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/services/email_choices.dart';
import 'package:myapp/services/phone_alerts.dart';
import 'package:myapp/settings/settings_page.dart';

class _Phone extends AlertPhone {
  _Phone({this.may = AuthorizationStatus.notDetermined, this.token = 'token'});

  AuthorizationStatus may;
  final String? token;
  final asked = <bool>[];
  bool on = false;

  @override
  bool get canTry => true;
  @override
  bool get isIPhone => false;
  @override
  bool get isOn => on;

  @override
  Future<AuthorizationStatus> permission({required bool ask}) async {
    asked.add(ask);
    if (ask && may == AuthorizationStatus.notDetermined) may = AuthorizationStatus.authorized;
    return may;
  }

  @override
  Future<String?> address() async {
    on = true;
    return token;
  }

  @override
  Future<void> turnOff() async => on = false;
  @override
  Stream<String> get newAddresses => const Stream.empty();
}

class _Emails extends EmailChoices {
  _Emails({this.fails = false});

  final bool fails;
  final said = <String>[];

  @override
  Future<Set<EmailChoice>> load() async => {EmailChoice.sales};

  @override
  Future<void> save(EmailChoice choice, {required bool on}) async {
    if (fails) throw StateError('No connection');
    said.add('${choice.name} $on');
  }
}

void main() {
  testWidgets('each kind of email has a switch, and one that fails goes back', (tester) async {
    tester.view.physicalSize = const Size(320, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Finder one(String title) => find.widgetWithText(SwitchListTile, title);
    bool isOn(String title) => tester.widget<SwitchListTile>(one(title)).value;
    Future<_Emails> open(_Emails emails) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NotificationsPage(
            key: UniqueKey(),
            alerts: PhoneAlerts(phone: _Phone()),
            emails: emails,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return emails;
    }

    final emails = await open(_Emails());
    expect((isOn('Delivery updates'), isOn('New sales')), (true, false));
    await tester.tap(one('Delivery updates'));
    await tester.tap(one('New sales'));
    await tester.pumpAndSettle();
    expect(emails.said, ['deliveries false', 'sales true']);
    expect((isOn('Delivery updates'), isOn('New sales')), (false, true));

    await open(_Emails(fails: true));
    await tester.tap(one('Payments and invoices'));
    await tester.pumpAndSettle();
    expect(isOn('Payments and invoices'), isTrue);
    expect(find.text('That could not be saved. Please try again.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<(PhoneAlerts, List<String>)> open(WidgetTester tester, _Phone phone) async {
    final said = <String>[];
    final alerts = PhoneAlerts(
      phone: phone,
      save: (token, platform) async => said.add('save $token $platform'),
      forget: (token) async => said.add('forget $token'),
    );
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(alerts: alerts, emails: _Emails())));
    await tester.pumpAndSettle();
    return (alerts, said);
  }

  testWidgets('alerts are off until someone turns them on, and go when they sign out',
      (tester) async {
    final phone = _Phone();
    final (alerts, said) = await open(tester, phone);
    expect(phone.asked, [false], reason: 'opening a page asks for nothing');
    expect(said, isEmpty);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(phone.asked.last, true);
    expect(said, ['save token android']);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(said.last, 'forget token');
    expect(phone.on, isFalse);

    await alerts.turnOn();
    await alerts.signingOut();
    expect(said.last, 'forget token');
    expect(phone.on, isFalse);
  });

  testWidgets('a phone that cannot have alerts says so', (tester) async {
    await open(tester, _Phone(may: AuthorizationStatus.denied));
    expect(find.textContaining('Your phone blocks alerts'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).onChanged, isNull);

    // An iPhone app without Apple's paid membership gets no address.
    final (alerts, said) = await open(tester, _Phone(token: null));
    await alerts.turnOn();
    await tester.pumpAndSettle();
    expect(alerts.state, AlertState.unavailable);
    expect(said, isEmpty);
  });

  testWidgets('a message about an order opens it', (tester) async {
    Widget row(Map<String, dynamic> more) => MaterialApp(
          home: Scaffold(
            body: MessageRow(
              message: AccountMessage.read({
                'title': 'Almost there', 'body': 'Lamp is close by.', 'createdAt': Timestamp.now(), ...more,
              }),
            ),
          ),
        );
    await tester.pumpWidget(row(const {}));
    expect(find.byType(InkWell), findsNothing);
    await tester.pumpWidget(row(const {'orderId': 'o1'}));
    expect(find.byType(InkWell), findsOneWidget);
  });
}
