import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/checkout_page.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/label.dart';
import 'package:myapp/shop/locker.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/payment.dart';
import 'package:myapp/shop/selling.dart';
import 'package:myapp/shop/selling_page.dart';

Future<void> _pump(WidgetTester tester, Widget home, {double height = 1000, double textScale = 1.4}) async {
  tester.view.physicalSize = Size(320, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: page!,
      ),
      home: home,
    ),
  );
  await _settle(tester);
}

/// The loader never stops moving, so pumpAndSettle would wait for ever.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

const _home = Address(name: 'Bea Example', line1: '1 High Street', town: 'London', postcode: 'SE5 8AB');

class _Book extends AddressBook {
  const _Book();

  @override
  Stream<List<SavedAddress>> watch() => Stream.value([(id: 'home', address: _home)]);
}

final _quote = Quote(
  sellers: [
    SellerQuote(
      sellerId: 'sam',
      items: const [(id: 'jacket', name: 'Green work jacket', pence: 2000)],
      itemsPence: 2000,
      feePence: 149,
      options: [
        DeliveryOption(
          method: DeliveryMethod.inpost,
          pence: 299,
          earliest: DateTime(2026, 12, 30),
          latest: DateTime(2027, 1, 2),
        ),
        DeliveryOption(
          method: DeliveryMethod.royalMail,
          pence: 329,
          earliest: DateTime(2026, 12, 30),
          latest: DateTime(2027, 1, 2),
        ),
      ],
    ),
  ],
  unavailable: const {'gone': 'This is no longer for sale.'},
);

/// Stands in for the server and Stripe, and notes what happened.
class _Shop {
  _Shop({this.finishes = true, this.breaks = false, this.refuses, this.status = 'paid'});

  final bool finishes;
  final bool breaks;
  final String? refuses;
  final String status;
  final said = <String>[];

  late final till = Till(
    start: ({required postIds, required addressId, required delivery, required totalPence, locker}) async {
      said.add('start $postIds $addressId $delivery $totalPence');
      if (locker != null) said.add('locker ${locker.locker.id} ${locker.mobile}');
      if (refuses case final words?) throw ServerException(words);
      return (checkoutId: 'c1', clientSecret: 'secret', publicKey: 'pk_test_x');
    },
    show: (payment, {required dark}) async {
      said.add('show');
      if (breaks) throw Exception('declined');
      return finishes;
    },
    check: (id) async {
      said.add('check $id');
      return status;
    },
    cancel: (id) async {
      said.add('cancel $id');
      return 'closed';
    },
    pause: Duration.zero,
  );

  Future<List<String>> pay(WidgetTester tester, {Future<void> Function()? first}) async {
    final bought = <String>[];
    await _pump(
      tester,
      CheckoutPage(
        postIds: const ['jacket', 'gone'],
        book: const _Book(),
        sellerName: (_) async => 'sam.makes',
        price: (_, __) async => _quote,
        till: till,
        onBought: (ids) async => bought.addAll(ids),
        lockers: (addressId) async => const [
          Locker(id: '11', name: 'Tesco Express', place: '2 Rye Lane, London, SE15 5BS', metres: 500),
          Locker(id: '12', name: 'Shell Garage', place: '9 Old Road, London, SE5 1AA', metres: 1900),
        ],
      ),
    );
    if (first != null) await first();
    await tester.tap(find.textContaining('Pay £'));
    await _settle(tester);
    return bought;
  }
}

void main() {
  testWidgets('paying sends only what can be bought, and waits for the server\u2019s word',
      (tester) async {
    final shop = _Shop();
    expect(await shop.pay(tester), ['jacket']);
    expect(shop.said, ['start [jacket] home {sam: royal_mail} 2478', 'show', 'check c1']);
    expect(find.text('Order confirmed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('InPost needs a locker and a mobile number before paying', (tester) async {
    final shop = _Shop();
    await shop.pay(
      tester,
      first: () async {
        await tester.tap(find.text('InPost locker'));
        await _settle(tester);
        expect(find.textContaining('Pay £'), findsNothing);
        await tester.tap(find.text('Choose a locker'));
        await _settle(tester);
        expect(find.textContaining('0.3 miles away'), findsOneWidget);
        await tester.tap(find.text('Use this locker'));
        await _settle(tester);
        expect(find.text('Choose a locker.'), findsOneWidget);
        await tester.tap(find.text('Shell Garage'));
        await tester.enterText(find.byType(TextField), '020 7946 0000');
        await tester.tap(find.text('Use this locker'));
        await _settle(tester);
        expect(find.textContaining('UK mobile'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '+44 7700 900123');
        await tester.tap(find.text('Use this locker'));
        await _settle(tester);
        expect(find.text('Shell Garage'), findsOneWidget);
      },
    );
    expect(
      shop.said,
      ['start [jacket] home {sam: inpost} 2448', 'locker 12 07700900123', 'show', 'check c1'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a seller drops it off or has it picked up, and gets the label', (tester) async {
    final asked = <Handover>[];
    final shown = <ParcelLabel>[];
    Widget page(DeliveryMethod method, {Handover? before}) => Scaffold(
          body: ListView(
            children: [
              SendParcel(
                key: UniqueKey(),
                orderId: 'o1',
                method: method,
                handover: before,
                make: (id, handover) async {
                  asked.add(handover);
                  return ParcelLabel(pdf: Uint8List(3), trackingNumber: 'RM123', isTest: true);
                },
                show: (_, label) async => shown.add(label),
              ),
            ],
          ),
        );
    await _pump(tester, page(DeliveryMethod.royalMail));
    expect(find.text('Book the collection'), findsNothing);
    await tester.tap(find.text('Have it picked up'));
    await tester.tap(find.text('Get the label'));
    await _settle(tester);
    expect(asked, [Handover.pickup]);
    expect(shown, hasLength(1));
    expect(find.textContaining('RM123'), findsOneWidget);
    expect(find.textContaining('test label'), findsOneWidget);
    expect(find.text('Book the collection'), findsOneWidget);
    // InPost only takes what is brought to it.
    await _pump(tester, page(DeliveryMethod.inpost, before: Handover.dropoff));
    expect(find.text('Have it picked up'), findsNothing);
    await tester.tap(find.text('Open the label'));
    await _settle(tester);
    expect(asked.last, Handover.dropoff);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing your mind puts the items back, without an error', (tester) async {
    final shop = _Shop(finishes: false);
    expect(await shop.pay(tester), isEmpty);
    expect(shop.said.last, 'cancel c1');
    expect(find.text('Pay £24.78'), findsOneWidget);
    expect(find.textContaining('did not go through'), findsNothing);
  });

  testWidgets('a payment that fails, or is refused, says so', (tester) async {
    final broken = _Shop(breaks: true);
    await broken.pay(tester);
    expect(broken.said.last, 'cancel c1');
    expect(find.textContaining('Nothing was taken'), findsOneWidget);

    final refused = _Shop(refuses: 'Someone is buying this right now.');
    await refused.pay(tester);
    expect(refused.said, hasLength(1));
    expect(find.text('Someone is buying this right now.'), findsOneWidget);
  });

  testWidgets('without the server\u2019s word, nobody is told that they paid', (tester) async {
    final shop = _Shop(status: 'paying');
    expect(await shop.pay(tester), isEmpty);
    expect(shop.said.where((line) => line == 'check c1'), hasLength(5));
    expect(find.textContaining('before you pay again'), findsOneWidget);
    expect(find.text('Order confirmed'), findsNothing);
  });

  test('birthdays are read day first', () {
    expect(readBirthday('17/5/1990'), '1990-05-17');
    expect(readBirthday(' 01.02.2000 '), '2000-02-01');
    for (final wrong in ['', '30/02/2000', '5/17/1990', '17/05/90', '1990-05-17']) {
      expect(readBirthday(wrong), isNull, reason: wrong);
    }
  });

  testWidgets('signing up to sell asks for a birthday once, then opens Stripe', (tester) async {
    final asked = <String?>[];
    final opened = <Uri>[];
    var state = const SellerState();
    await _pump(
      tester,
      height: 1400,
      SellingPage(
        check: () async => state,
        start: ({born}) async {
          asked.add(born);
          return Uri.parse('https://connect.stripe.com/setup/x');
        },
        open: (page) async {
          opened.add(page);
          return true;
        },
      ),
    );
    await tester.tap(find.text('Continue to Stripe'));
    await _settle(tester);
    expect(asked, isEmpty);
    expect(find.textContaining('Enter it as'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '17/05/1990');
    await tester.tap(find.text('Continue to Stripe'));
    await _settle(tester);
    expect(asked, ['1990-05-17']);
    expect(opened.single.host, 'connect.stripe.com');
    expect(find.text('Finish signing up'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    // Back from Stripe.
    state = const SellerState(started: true, submitted: true, checksPassed: true);
    for (final change in [
      AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
      AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(change);
    }
    await _settle(tester);
    expect(find.text('You can sell'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an order shows its address to both, with nothing to edit', (tester) async {
    final order = Order.read(const {
      'number': 'AB12CD-1', 'buyerId': 'bea', 'sellerId': 'sam',
      'items': [{'id': 'jacket', 'name': 'Green work jacket', 'pence': 2000, 'photo': null}],
      'itemsPence': 2000, 'feePence': 149, 'deliveryPence': 300, 'totalPence': 2449, 'sellerPence': 2300,
      'delivery': {
        'method': 'courier', 'name': 'Speedy', 'pence': 300,
        'earliest': '2026-12-30', 'latest': '2027-01-02',
      },
      'deliverTo': {'name': 'Bea Example', 'line1': '1 High Street', 'town': 'London', 'postcode': 'SE5 8AB'},
    });
    await _pump(tester, OrderPage(order: order, selling: true), height: 1600);
    expect(find.text('1 High Street, London, SE5 8AB'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('£23.00'), findsOneWidget);
    expect(find.text('Buyer fee'), findsNothing);
    await _pump(tester, OrderPage(order: order, selling: false), height: 1600);
    expect(find.text('£24.49'), findsOneWidget);
    expect(find.text('Message the seller'), findsOneWidget);

    await _pump(
      tester,
      OrdersPage(watch: ({required selling}) => Stream.value(selling ? const [] : [order])),
    );
    expect(find.text('Green work jacket'), findsOneWidget);
    await tester.tap(find.text('Sold'));
    await _settle(tester);
    expect(find.text('Nothing here yet'), findsOneWidget);
    final toLocker = Order.read(const {
      'number': 'AB12CD-2', 'deliverTo': null,
      'delivery': {'method': 'inpost', 'pence': 299, 'earliest': '2026-12-30', 'latest': '2027-01-02'},
      'locker': {'id': '12', 'name': 'Shell Garage', 'place': '9 Old Road, London, SE5 1AA'},
    });
    await _pump(tester, OrderPage(order: toLocker, selling: true), height: 1600);
    expect(find.text('Shell Garage'), findsOneWidget);
    expect(find.text('Get the label'), findsOneWidget);
    // What an older app cannot read still opens.
    await _pump(tester, OrderPage(order: Order.read(const {}), selling: false));
    expect(tester.takeException(), isNull);
  });
}
