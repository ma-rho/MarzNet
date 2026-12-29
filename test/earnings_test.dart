import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/settings/cases_page.dart';
import 'package:myapp/shop/earnings_page.dart';
import 'package:myapp/shop/live_delivery.dart';
import 'package:myapp/shop/orders_page.dart';

Order _order(String method, String status, [Map<String, dynamic> more = const {}]) => Order.read(
      {
        'number': 'AB12CD-1', 'status': status, 'buyerId': 'bea', 'sellerId': 'sam',
        'items': [{'name': 'Tin mug', 'pence': 300}],
        'itemsPence': 300, 'feePence': 143, 'smallPence': 30, 'deliveryPence': 300, 'sellerPence': 600,
        'delivery': {'method': method, 'pence': 300, 'earliest': '2026-12-30', 'latest': '2027-01-02'},
        ...more,
      },
      id: 'o1',
    );

final _payment = Payment.read({
  'number': 'MN-20261228-12345',
  'lines': [
    {'orderId': 'o1', 'number': 'AB12CD-1', 'name': 'Tin mug', 'pence': 600},
    {'orderId': 'o2', 'number': 'EF34GH-1', 'name': 'Lamp', 'pence': 2300},
  ],
  'ordersPence': 2900, 'feePence': 125, 'totalPence': 2775, 'month': 'December 2026',
  'state': 'sent', 'bankEnding': '6789', 'createdAt': Timestamp.fromDate(DateTime(2026, 12, 28)),
});

Future<void> _show(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(320, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: page));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  test('sellers are paid on Fridays from 9', () {
    expect(nextPayday(DateTime(2026, 12, 28, 20)), DateTime(2027));
    expect(nextPayday(DateTime(2027, 1, 1, 8)), DateTime(2027));
    expect(nextPayday(DateTime(2027, 1, 1, 9)), DateTime(2027, 1, 8));
  });

  testWidgets('a seller sees where their money is, and what each payment was made of',
      (tester) async {
    await _show(
      tester,
      EarningsPage(
        clock: () => DateTime(2026, 12, 28),
        sales: () => Stream.value([
          _order('courier', 'delivered', {'money': {'state': 'released'}}),
          _order('courier', 'delivered'),
          _order('courier', 'on_the_way'),
          _order('courier', 'delivered', {'problem': {'open': true}}),
          _order('courier', 'cancelled'),
          _order('courier', 'delivered', {'money': {'state': 'paid'}}),
        ]),
        payments: () => Stream.value([_payment]),
        owed: () => Stream.value([
          (orderId: 'o9', number: 'ZZ', name: 'Jug', isDispute: false, pence: 57),
        ]),
      ),
    );
    await tester.pump();
    expect(find.text('£6.00'), findsNWidgets(2), reason: 'ready, and on hold');
    expect(find.text('£12.00'), findsOneWidget, reason: 'waiting');
    expect(find.text('Goes to your bank on Friday 1 January.'), findsOneWidget);
    expect(find.textContaining('one £1.25 charge in any month'), findsOneWidget);

    expect(find.textContaining('Refund cost: Jug'), findsOneWidget);
    expect(find.text('£0.57'), findsOneWidget);
    await tester.tap(find.text('£27.75'));
    await tester.pumpAndSettle();
    expect(find.text('MN-20261228-12345'), findsOneWidget);
    expect(find.text('-£1.25'), findsOneWidget);
    expect(find.text('Once in December 2026, from your first payment'), findsOneWidget);
    expect(find.text('Account ending 6789'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an invoice can be shared, with every amount on it', (tester) async {
    String? shared;
    await _show(tester, InvoicePage(payment: _payment, share: (_, words) async => shared = words));
    await tester.tap(find.text('Share this invoice'));
    await tester.pump();
    for (final part in ['Lamp: £23.00', 'sales: £29.00', 'December 2026: -£1.25', 'bank: £27.75']) {
      expect(shared, contains(part));
    }
  });

  testWidgets('a buyer says they have it, and both sides of a problem show', (tester) async {
    final said = <String>[];
    Widget page(Order order, {bool selling = false}) => OrderPage(
          order: order,
          selling: selling,
          watch: (_) => const Stream.empty(),
          track: (_) async {},
          watchLive: (_) => const Stream<LivePosition?>.empty(),
          step: (endpoint, id, [more = const {}]) async => said.add('$endpoint ${more.values.join()}'),
        );
    await _show(tester, page(_order('courier', 'on_the_way')));
    expect(find.text('£1.13'), findsOneWidget);
    expect(find.text('Small order fee'), findsOneWidget);
    await tester.tap(find.text('I have it'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, I have it'));
    await tester.pumpAndSettle();
    expect(said, ['haveIt ']);
    // Carriers and PINs say it for the rest.
    await _show(tester, page(_order('royal_mail', 'on_the_way')));
    expect(find.text('I have it'), findsNothing);

    await _show(tester, page(_order('collection', 'paid'), selling: true));
    await tester.tap(find.text('The buyer has collected it'));
    await tester.pumpAndSettle();
    expect(said.last, 'markCollected ');

    const problem = {'problem': {'open': true, 'by': 'buyer', 'words': 'It is chipped.'}};
    await _show(tester, page(_order('courier', 'delivered', problem), selling: true));
    expect(find.textContaining('The buyer said: \u201cIt is chipped.\u201d'), findsOneWidget);
    await tester.tap(find.text('Give your side'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'It was whole.');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(said.last, 'answerProblem It was whole.');
    await _show(tester, page(_order('courier', 'delivered', problem)));
    expect(find.text('Give your side'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('staff read both sides, give a reason, and make sure', (tester) async {
    final said = <String>[];
    await _show(
      tester,
      CasesPage(
        load: () async => [
          if (said.isEmpty)
            Case.read(const {
              'orderId': 'o1', 'number': 'AB12CD-1', 'name': 'Tin mug', 'status': 'delivered',
              'buyer': 'bea', 'seller': 'sam', 'by': 'buyer', 'words': 'It is chipped.',
              'answer': 'It was whole.', 'totalPence': 743, 'sellerPence': 600, 'photos': <String>[],
              'events': [{'what': 'on_the_way', 'by': 'seller', 'at': '2026-12-28T10:00:00Z'}],
            }),
        ],
        decide: (id, outcome, words, {sellerPays = true}) async =>
            said.add('$id $outcome $words $sellerPays'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tin mug'));
    await tester.pumpAndSettle();
    expect(find.text('It was whole.'), findsOneWidget);
    await tester.tap(find.text('Refund the buyer £7.43'));
    await tester.pumpAndSettle();
    expect(find.text('Give a reason first, in a few words.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'The photo shows a chip.');
    await tester.tap(find.text('The seller caused this'));
    await tester.pump();
    await tester.tap(find.text('Refund the buyer £7.43'));
    await tester.pumpAndSettle();
    expect(said, isEmpty, reason: 'it asks first');
    await tester.tap(find.text('Yes, do it'));
    await tester.pumpAndSettle();
    expect(said, ['o1 refund The photo shows a chip. false']);
    expect(find.text('Nothing to settle'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a bank dispute shows to the seller, and staff answer it in Stripe', (tester) async {
    await _show(
      tester,
      OrderPage(
        order: _order('courier', 'paid', {'dispute': {'state': 'open'}}),
        selling: true,
        watch: (_) => const Stream.empty(),
        track: (_) async {},
        watchLive: (_) => const Stream<LivePosition?>.empty(),
      ),
    );
    expect(find.text('On hold. Do not send it'), findsOneWidget);
    expect(find.text('Cancel this order'), findsNothing);
    expect(find.text('Mark as on the way'), findsNothing);
    // No way to start, however it is delivered. One on its way can be finished.
    for (final (method, status, start) in [
      ('local', 'paid', 'Start delivery'),
      ('local', 'ready', 'Send a driver instead'),
      ('local', 'on_the_way', 'I have arrived'),
      ('collection', 'paid', 'The buyer has collected it'),
    ]) {
      for (final held in [true, false]) {
        await _show(
          tester,
          OrderPage(
            order: _order(method, status, {if (held) 'dispute': {'state': 'open'}}),
            selling: true,
            watch: (_) => const Stream.empty(),
            track: (_) async {},
            watchLive: (_) => const Stream<LivePosition?>.empty(),
          ),
        );
        final open = !held || status == 'on_the_way';
        expect(find.text(start), open ? findsOneWidget : findsNothing, reason: '$method $status $held');
      }
    }
    await _show(
      tester,
      CasePage(
        decide: (_, __, ___, {sellerPays = true}) async {},
        one: Case.read(const {
          'orderId': 'o1', 'number': 'AB12CD-1', 'name': 'Tin mug', 'status': 'delivered',
          'buyer': 'bea', 'seller': 'sam', 'by': null, 'words': null, 'canDecide': false,
          'bank': {'reason': 'product_not_received', 'answerBy': '2027-01-10T12:00:00Z'},
        }),
      ),
    );
    expect(find.textContaining('product not received. Answer it in Stripe'), findsOneWidget);
    expect(find.textContaining('by 10 January'), findsOneWidget);
    expect(find.textContaining('Refund the buyer'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an invoice lists what a failed order cost', (tester) async {
    final payment = Payment.read({
      'number': 'MN-1', 'lines': <Object>[], 'ordersPence': 2300, 'feePence': 0, 'totalPence': 243,
      'charges': [{'orderId': 'o9', 'number': 'ZZ-1', 'name': 'Jug', 'kind': 'dispute', 'pence': 2057}],
      'month': 'December 2026', 'state': 'arrived', 'createdAt': Timestamp.now(),
    });
    await _show(tester, InvoicePage(payment: payment));
    expect(find.text('Lost bank dispute'), findsOneWidget);
    expect(find.text('-£20.57'), findsOneWidget);
    expect(payment.asText, contains('Lost bank dispute, order ZZ-1: -£20.57'));
    expect(tester.takeException(), isNull);
  });
}
