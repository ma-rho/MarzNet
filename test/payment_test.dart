import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/checkout_page.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/label.dart';
import 'package:myapp/shop/local_delivery.dart';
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
  publicKey: 'pk_test_x',
);

/// Stands in for the server and Stripe, and notes what happened.
class _Shop {
  _Shop({
    this.finishes = true,
    this.breaks = false,
    this.refuses,
    this.status = 'paid',
    this.applePay = false,
  });

  final bool applePay;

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
    hasApplePay: (publicKey) async => applePay && publicKey == 'pk_test_x',
    showApplePay: (payment, {required summary}) async {
      said.add('apple ${summary.lines}');
      if (breaks) throw Exception('declined');
      return finishes;
    },
    show: (payment, {required dark, required summary}) async {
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

  Future<List<String>> pay(
    WidgetTester tester, {
    Future<void> Function()? first,
    String press = 'Pay £',
  }) async {
    final bought = <String>[];
    await _pump(
      tester,
      CheckoutPage(
        postIds: const ['jacket', 'gone'],
        book: const _Book(),
        sellerName: (_) async => 'sam.makes',
        price: (_, __) async => _quote,
        till: till,
        appleButton: (onPressed) => TextButton(onPressed: onPressed, child: const Text('Apple')),
        onBought: (ids) async => bought.addAll(ids),
        lockers: (addressId) async => const [
          Locker(id: '11', name: 'Tesco Express', place: '2 Rye Lane, London, SE15 5BS', metres: 500),
          Locker(id: '12', name: 'Shell Garage', place: '9 Old Road, London, SE5 1AA', metres: 1900),
        ],
      ),
    );
    if (first != null) await first();
    await tester.tap(find.textContaining(press));
    await _settle(tester);
    return bought;
  }
}

Widget _order(
  Order order, {
  required bool selling,
  Stream<Order>? changes,
  List<String>? said,
}) =>
    OrderPage(
      order: order,
      selling: selling,
      watch: (_) => changes ?? const Stream.empty(),
      send: (id, {trackingUrl}) async => said?.add('send $id $trackingUrl'),
      cancel: (id, reason) async => said?.add('cancel $id $reason'),
      track: (id) async => said?.add('track $id'),
      watchLive: (_) => const Stream.empty(),
    );

Order _sold(String method, {String status = 'paid', Map<String, dynamic> more = const {}}) =>
    Order.read(
      {
        'number': 'AB12CD-1', 'status': status, 'buyerId': 'bea', 'sellerId': 'sam',
        'items': [{'name': 'Green work jacket', 'pence': 2000}],
        'itemsPence': 2000, 'feePence': 149, 'deliveryPence': 300, 'sellerPence': 2000,
        'delivery': {'method': method, 'pence': 300, 'earliest': '2026-12-30', 'latest': '2027-01-02'},
        ...more,
      },
      id: 'o1',
    );

void main() {
  testWidgets('paying sends only what can be bought, and waits for the server\u2019s word',
      (tester) async {
    final shop = _Shop();
    expect(await shop.pay(tester), ['jacket']);
    expect(shop.said, ['start [jacket] home {sam: royal_mail} 2478', 'show', 'check c1']);
    expect(find.text('Order confirmed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Apple Pay takes the same steps, and lists the charges', (tester) async {
    final shop = _Shop(applePay: true);
    expect(await shop.pay(tester, press: 'Apple'), ['jacket']);
    expect(shop.said, [
      'start [jacket] home {sam: royal_mail} 2478',
      'apple [(Items, 2000), (Buyer fee, 149), (Delivery, 329), (MarzNet, 2478)]',
      'check c1',
    ]);
    expect(find.text('Order confirmed'), findsOneWidget);
  });

  testWidgets('closing Apple Pay puts the items back, and cards still work', (tester) async {
    final shop = _Shop(applePay: true, finishes: false);
    expect(await shop.pay(tester, press: 'Apple'), isEmpty);
    expect(shop.said.last, 'cancel c1');
    expect(find.textContaining('did not go through'), findsNothing);
    shop.said.clear();
    await tester.tap(find.textContaining('another way'));
    await _settle(tester);
    expect(shop.said, contains('show'));
  });

  testWidgets('a phone without Apple Pay does not mention it', (tester) async {
    final shop = _Shop();
    await shop.pay(tester);
    expect(find.text('Apple'), findsNothing);
    expect(shop.said.any((words) => words.startsWith('apple')), isFalse);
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
      height: 5000,
      SellingPage(
        check: () async => state,
        agree: () async {
          asked.add('agreed');
          state = const SellerState(started: true, submitted: true, checksPassed: true, agreed: true);
        },
        start: ({born, agreed = false}) async {
          expect(agreed, isTrue);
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
    expect(asked, isEmpty, reason: 'they have not agreed yet');
    await tester.tap(find.text('I agree to the rules for sellers'));
    await _settle(tester);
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
    // Someone who sold before the rules cannot go on until they agree.
    expect(find.text('Agree to the rules to sell'), findsOneWidget);
    expect(find.text('You can sell'), findsNothing);
    await tester.tap(find.text('I agree to these rules'));
    await _settle(tester);
    expect(asked.last, 'agreed');
    expect(find.text('You can sell'), findsOneWidget);
    expect(find.text('I agree to these rules'), findsNothing);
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
    await _pump(tester, _order(order, selling: true), height: 2000);
    expect(find.text('1 High Street, London, SE5 8AB'), findsOneWidget);
    // Only the courier's tracking link can be typed in.
    expect(find.byType(TextField), findsOneWidget);
    expect(find.widgetWithText(TextField, '1 High Street'), findsNothing);
    expect(find.text('£23.00'), findsOneWidget);
    expect(find.text('Buyer fee'), findsNothing);
    await _pump(tester, _order(order, selling: false), height: 2000);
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
    await _pump(tester, _order(toLocker, selling: true), height: 2000);
    expect(find.text('Shell Garage'), findsOneWidget);
    expect(find.text('Get the label'), findsOneWidget);
    // What an older app cannot read still opens.
    await _pump(tester, _order(Order.read(const {}), selling: false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a seller marks an order as on the way, and can cancel it', (tester) async {
    final said = <String>[];
    await _pump(tester, _order(_sold('courier'), selling: true, said: said), height: 2000);
    await tester.enterText(find.byType(TextField), 'https://speedy.test/t/1');
    await tester.tap(find.text('Mark as on the way'));
    await _settle(tester);
    expect(said, ['send o1 https://speedy.test/t/1']);

    await tester.tap(find.text('Cancel this order'));
    await _settle(tester);
    expect(find.textContaining('gets £24.49 back'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await _settle(tester);
    expect(said, hasLength(1));
    await tester.tap(find.text('Cancel this order'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'It broke');
    await tester.tap(find.text('Cancel order'));
    await _settle(tester);
    expect(said.last, 'cancel o1 It broke');

    // Without a label there is nothing to hand over yet.
    await _pump(tester, _order(_sold('inpost'), selling: true), height: 2000);
    expect(find.text('Mark as on the way'), findsNothing);
    await _pump(tester, _order(_sold('inpost', more: {'handover': 'dropoff'}), selling: true), height: 2000);
    expect(find.text('Mark as on the way'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a buyer sees each step, and can only cancel before it is sent', (tester) async {
    final changes = StreamController<Order>();
    addTearDown(changes.close);
    const tracking = {'number': 'T1', 'url': 'https://track.test/x', 'news': 'Parcel en route'};
    final said = <String>[];
    await _pump(
      tester,
      _order(
        _sold('inpost', more: const {'handover': 'dropoff', 'tracking': tracking}),
        selling: false,
        changes: changes.stream,
        said: said,
      ),
      height: 2000,
    );
    expect(said, ['track o1']);
    expect(find.text('Cancel this order'), findsOneWidget);
    expect(find.textContaining('track.test'), findsNothing);
    changes.add(_sold('inpost', status: 'on_the_way', more: const {'tracking': tracking}));
    await _settle(tester);
    expect(find.text('Cancel this order'), findsNothing);
    expect(find.text('Track it on track.test'), findsOneWidget);
    expect(find.textContaining('Parcel en route'), findsOneWidget);
    changes.add(_sold('inpost', status: 'at_locker', more: const {'tracking': tracking}));
    await _settle(tester);
    expect(find.text('Ready in your locker'), findsOneWidget);
    changes.add(
      _sold('inpost', status: 'cancelled', more: const {
        'cancelled': {'by': 'seller', 'reason': 'It broke'}, 'refund': {'status': 'done'},
      }),
    );
    await _settle(tester);
    expect(find.textContaining('The seller cancelled this. \u201cIt broke\u201d £24.49 has gone back'), findsOneWidget);
    expect(find.textContaining('track.test'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a seller finishes a delivery only with the buyer\u2019s PIN or QR code', (tester) async {
    final said = <String>[];
    String? refuse;
    Widget page(String status) => Scaffold(
          body: ListView(
            children: [
              DeliverOrder(
                key: UniqueKey(),
                order: _sold('local', status: status),
                step: (endpoint, id, [more = const {}]) async {
                  said.add('$endpoint $id $more');
                  if (refuse case final words?) throw ServerException(words);
                },
                scan: (_) async => 'marznet:abc',
              ),
            ],
          ),
        );
    await _pump(tester, page('paid'), height: 1400);
    expect(find.text('Confirm delivery'), findsNothing);
    await tester.tap(find.text('Mark as ready'));
    await _settle(tester);
    await tester.tap(find.text('Start delivery'));
    await _settle(tester);
    expect(said, ['markReady o1 {}', 'startDelivery o1 {}']);

    await _pump(tester, page('arrived'), height: 1400);
    expect(find.textContaining('delivered'), findsNothing);
    refuse = 'That is not right. You have 4 tries left.';
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Confirm delivery'));
    await _settle(tester);
    expect(said.last, 'confirmDelivery o1 {pin: 123456}');
    expect(find.text(refuse), findsOneWidget);
    refuse = null;
    await tester.tap(find.text('Scan the QR code'));
    await _settle(tester);
    expect(said.last, 'confirmDelivery o1 {code: marznet:abc}');
    await tester.tap(find.text('I could not deliver it'));
    await _settle(tester);
    await tester.tap(find.text('They refused it'));
    await tester.tap(find.text('Save'));
    await _settle(tester);
    expect(said.last, 'reportAttempt o1 {reason: refused, words: }');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a buyer sees their PIN while it is on the way, and the seller never does', (tester) async {
    final said = <String>[];
    Widget page({required bool selling, required bool lapsed}) => OrderPage(
          key: UniqueKey(),
          order: _sold('local', status: 'on_the_way'),
          selling: selling,
          watch: (_) => const Stream.empty(),
          track: (_) async {},
          step: (endpoint, id, [more = const {}]) async => said.add('$endpoint $id'),
          watchLive: (_) => const Stream.empty(),
          watchSecret: (_) => Stream.value(
            DeliverySecret(
              pin: '004217',
              code: 'abcdefghijklmnopqrstuv',
              expiresAt: DateTime.now().add(Duration(hours: lapsed ? -1 : 1)),
            ),
          ),
        );
    await _pump(tester, page(selling: false, lapsed: false), height: 2200);
    expect(find.text('004 217'), findsOneWidget);
    expect(find.text('Cancel this order'), findsNothing);
    await tester.tap(find.text('Make a new PIN'));
    await _settle(tester);
    expect(said, ['newDeliveryPin o1']);
    await _pump(tester, page(selling: false, lapsed: true), height: 2200);
    expect(find.text('004 217'), findsNothing);
    expect(find.textContaining('has run out'), findsOneWidget);
    await _pump(tester, page(selling: true, lapsed: false), height: 2200);
    expect(find.text('004 217'), findsNothing);
    expect(find.text('Confirm delivery'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a seller can send a driver, and follow whether they accepted', (tester) async {
    final said = <String>[];
    Widget page(Map<String, dynamic> more, {String status = 'paid'}) => Scaffold(
          body: ListView(
            children: [
              DeliverOrder(
                key: UniqueKey(),
                order: _sold('local', status: status, more: more),
                step: (endpoint, id, [more = const {}]) async => said.add('$endpoint ${more.keys}'),
                makeLink: (id) async => 'https://marznet.test/driver#secret',
                share: (_, words) async => said.add(words),
                takePhoto: () async => Uint8List(4),
              ),
            ],
          ),
        );
    await _pump(tester, page(const {}), height: 1400);
    await tester.tap(find.text('Send a driver instead'));
    await _settle(tester);
    expect(said.single, contains('https://marznet.test/driver#secret'));
    await _pump(tester, page(const {'driver': {'state': 'invited'}}), height: 1400);
    expect(find.textContaining('Waiting for your driver'), findsOneWidget);
    expect(find.text('Start delivery'), findsNothing);
    await tester.tap(find.text('Cancel the link'));
    await _settle(tester);
    expect(said.last, 'revokeDriverLink ()');
    const sam = {'driver': {'state': 'connected', 'name': 'Sam'}};
    await _pump(tester, page(sam, status: 'on_the_way'), height: 1400);
    expect(find.textContaining('Sam is on the way'), findsOneWidget);
    expect(find.text('Confirm delivery'), findsNothing);
    await _pump(tester, page(const {}, status: 'arrived'), height: 1400);
    await tester.tap(find.text('Add a photo'));
    await _settle(tester);
    expect(said.last, 'addDeliveryPhoto (photo)');
    // The buyer sees who is coming.
    await _pump(tester, _order(_sold('local', status: 'ready', more: sam), selling: false), height: 2000);
    expect(find.text('Sam is delivering this'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an order stays readable on a computer, and fills a phone', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (window, column) in const [(1440.0, 560.0), (390.0, 358.0)]) {
      tester.view.physicalSize = Size(window, 2400);
      await tester.pumpWidget(MaterialApp(home: _order(_sold('local', status: 'ready'), selling: false)));
      await _settle(tester);
      final list = tester.widget<ListView>(find.byType(ListView).first);
      expect(window - list.padding!.horizontal, column);
      expect(tester.takeException(), isNull);
    }
  });
}
