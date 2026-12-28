import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/pages/activity_page.dart';
import 'package:myapp/services/activity_service.dart';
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

void main() {
  Future<(PhoneAlerts, List<String>)> open(WidgetTester tester, _Phone phone) async {
    final said = <String>[];
    final alerts = PhoneAlerts(
      phone: phone,
      save: (token, platform) async => said.add('save $token $platform'),
      forget: (token) async => said.add('forget $token'),
    );
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(alerts: alerts)));
    await tester.pumpAndSettle();
    return (alerts, said);
  }

  testWidgets('alerts are off until someone turns them on, and go when they sign out',
      (tester) async {
    final phone = _Phone();
    final (alerts, said) = await open(tester, phone);
    expect(phone.asked, [false], reason: 'opening a page asks for nothing');
    expect(said, isEmpty);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(phone.asked.last, true);
    expect(said, ['save token android']);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.tap(find.byType(Switch));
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
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);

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
