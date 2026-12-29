import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/address_page.dart';
import 'package:myapp/shop/checkout_page.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/item_page.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/pickup.dart';

Future<void> _pump(WidgetTester tester, Widget home, {double textScale = 1, double height = 900}) async {
  tester.view.physicalSize = Size(320, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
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
const _work = Address(name: 'Bea at work', line1: '2 Mill Lane', town: 'Manchester', postcode: 'M1 1AE');

class _Book extends AddressBook {
  _Book(this.addresses);

  final List<SavedAddress> addresses;
  final saved = <Address>[];

  @override
  Stream<List<SavedAddress>> watch() => Stream.value(addresses);

  @override
  Future<String> save(Address address, {String? id}) async {
    saved.add(address);
    return id ?? 'new';
  }
}

/// As the server answers.
Map<String, dynamic> _answer({bool near = true}) => {
      'sellers': [
        {
          'sellerId': 'sam',
          'items': [
            {'id': 'jacket', 'name': 'Green work jacket', 'pence': 2000},
          ],
          'itemsPence': 2000,
          'feePence': 149,
          'options': [
            {
              'method': 'collection', 'name': '', 'pence': 0, 'earliest': '2026-12-28',
              'latest': '2026-12-28', 'from': '10:00', 'to': '18:00', 'district': 'SE15',
            },
            if (near)
              {
                'method': 'local', 'name': '', 'pence': 300, 'earliest': '2026-12-29',
                'latest': '2026-12-29', 'from': '10:00', 'to': '18:00', 'district': null,
              },
            {
              'method': 'royal_mail', 'name': '', 'pence': 329, 'earliest': '2026-12-30',
              'latest': '2027-01-02', 'from': null, 'to': null, 'district': null,
            },
            {'method': 'drone', 'pence': 1, 'earliest': '2026-12-30', 'latest': '2026-12-30'},
          ],
          'refusals': [
            if (!near) {'method': 'local', 'reason': 'The seller does not deliver to M1.'},
          ],
        },
      ],
      'unavailable': [
        {'id': 'gone', 'reason': 'This is no longer for sale.'},
      ],
    };

void main() {
  test('fees come from the server, and nonsense falls back to the launch fees', () {
    final cheaper = Fees.read({'percent': 4, 'fixedPence': 30});
    expect(cheaper.shown(1000), 1000 + 40 + 30 + 49);
    expect(Fees.launch.shown(2000), 2198);
    // Under £5, a small order fee joins it.
    expect([Fees.launch.shown(499), Fees.launch.shown(500)], [652, 623]);
    for (final wrong in [null, <String, dynamic>{}, {'percent': 4}, {'percent': -1, 'fixedPence': 49}]) {
      expect(Fees.read(wrong), Fees.launch);
    }
    // Searching by a shown price finds the seller's price behind it.
    for (final pence in [100, 499, 500, 2000, 15000]) {
      final shown = Fees.launch.shown(pence);
      expect(Fees.launch.behind(shown, small: pence < 500), closeTo(pence, 1));
    }
    expect(pounds(2149), '£21.49');
  });

  test('postcodes and arrival times are written the usual way', () {
    expect(tidyPostcode(' se154qn '), 'SE15 4QN');
    expect(tidyPostcode('SE15'), isNull);
    final tuesday = DateTime(2026, 12, 29);
    expect(arrival(tuesday, tuesday, from: '10:00', to: '16:00'), 'Tue 29 Dec, 10:00 to 16:00');
    expect(arrival(tuesday, DateTime(2026, 12, 31)), 'Tue 29 \u2013 Thu 31 Dec');
    expect(arrival(tuesday, DateTime(2027, 1, 2)), 'Tue 29 Dec \u2013 Sat 2 Jan');
  });

  test('an item lists only what fits its parcel, cheapest first', () {
    const summary = DeliverySummary({
      'royal_mail': {'live': true},
      'courier': {'name': 'Speedy', 'prices': {'large': 900}},
      'local': {'feePence': 300, 'freeOverPence': 5000, 'miles': 1},
      'collection': {'district': 'SE15'},
      // No longer offered.
      'evri': {'live': true},
      'pigeon': {'prices': {'small': 1}},
    });
    expect(summary.lines(ParcelSize.small).map((line) => '${line.label}: ${line.price}'), [
      'Collect from SE15: Free',
      'Delivered by the seller within 1 mile: £3.00, free over £50.00',
      'Royal Mail: Priced at checkout',
    ]);
    final large = summary.lines(ParcelSize.large).map((line) => line.label);
    expect(large, contains('Speedy'));
    expect(large, isNot(contains('Royal Mail')));
    expect(const DeliverySummary({}).lines(ParcelSize.small), isEmpty);
  });

  testWidgets('checkout adds up as in the plan', (tester) async {
    final asked = <String>[];
    await _pump(
      tester,
      height: 1200,
      CheckoutPage(
        postIds: const ['jacket', 'gone'],
        book: _Book([(id: 'home', address: _home), (id: 'work', address: _work)]),
        sellerName: (_) async => 'sam.makes',
        price: (postIds, addressId) async {
          asked.add('${postIds.join(' ')} to $addressId');
          return Quote.read(_answer(near: addressId == 'home'));
        },
      ),
    );
    expect(asked, ['jacket gone to home']);
    expect(find.text('From sam.makes'), findsOneWidget);
    // Local delivery is chosen, not free collection: £20, £1.49 and £3.
    expect(find.text('£24.49'), findsOneWidget);
    expect(find.textContaining('no longer for sale'), findsOneWidget);
    await tester.tap(find.text('Royal Mail'));
    await tester.pump();
    // The plan's worked example: £20, £1.49 and £3.29.
    expect(find.text('£24.78'), findsOneWidget);
    expect(find.text('Pay £24.78'), findsOneWidget);

    await tester.tap(find.text('Bea Example'));
    await _settle(tester);
    await tester.tap(find.text('Bea at work'));
    await _settle(tester);
    expect(asked, ['jacket gone to home', 'jacket gone to work']);
    expect(find.text('Delivered by the seller'), findsNothing);
    expect(find.text('The seller does not deliver to M1.'), findsOneWidget);
  });

  testWidgets('checkout works without an address, and says when it fails', (tester) async {
    var working = false;
    await _pump(
      tester,
      textScale: 1.6,
      CheckoutPage(
        postIds: const ['jacket'],
        book: _Book(const []),
        sellerName: (_) async => 'sam.makes',
        price: (_, __) async =>
            working ? Quote.read(_answer()) : throw const ServerException('Try later, please.'),
      ),
    );
    expect(find.text('Add your address'), findsOneWidget);
    expect(find.text('Try later, please.'), findsOneWidget);
    working = true;
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Total'), findsOneWidget);
  });

  testWidgets('an address needs a street, town and real postcode', (tester) async {
    final book = _Book(const []);
    await _pump(tester, AddressForm(book: book), height: 1200);
    await tester.tap(find.text('Save address'));
    await tester.pump();
    expect(find.textContaining('full UK postcode'), findsOneWidget);
    expect(book.saved, isEmpty);
    for (final (index, words) in ['Bea', '1 High Street', '', 'London', 'se5 8ab', ''].indexed) {
      await tester.enterText(find.byType(TextField).at(index), words);
    }
    await tester.tap(find.text('Save address'));
    await _settle(tester);
    expect(book.saved.single.toMap(), {
      'name': 'Bea', 'line1': '1 High Street', 'line2': '', 'town': 'London',
      'postcode': 'SE5 8AB', 'note': '',
    });
  });

  testWidgets('a seller sets their own courier\u2019s prices by parcel size', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _pump(
      tester,
      height: 1300,
      DeliveryMethodPage(method: DeliveryMethod.courier, save: (change) async => sent.add(change)),
    );
    await tester.enterText(find.byType(TextField).at(0), 'Speedy');
    await tester.enterText(find.byType(TextField).at(2), '3.2.9');
    await tester.tap(find.text('Turn on'));
    await _settle(tester);
    expect(find.textContaining('Check the small parcel price'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(2), '3.29');
    await tester.tap(find.text('Turn on'));
    await _settle(tester);
    expect(sent.single, {
      'method': 'courier', 'name': 'Speedy', 'prices': {'small': 329}, 'minDays': 2, 'maxDays': 4,
    });
  });

  testWidgets('Royal Mail asks for a pickup address, and never for prices', (tester) async {
    final sent = <Map<String, dynamic>>[];
    Widget page(Pickup? pickup) => DeliveryMethodPage(
          key: ValueKey(pickup),
          method: DeliveryMethod.royalMail,
          pickup: () => Stream.value(pickup),
          save: (change) async => sent.add(change),
        );
    await _pump(tester, page(null), textScale: 1.3);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Turn on'));
    await _settle(tester);
    expect(find.byType(PickupPage), findsOneWidget);
    await tester.pageBack();
    await _settle(tester);
    expect(sent, isEmpty);

    await _pump(tester, page((address: _home, phone: '07700900123')));
    expect(find.text(_home.place), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await _settle(tester);
    expect(sent.single, {'method': 'royal_mail'});
  });

  testWidgets('a pickup address needs a phone number, and shows what the server says',
      (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _pump(
      tester,
      height: 1200,
      PickupPage(
        save: (pickup) async {
          sent.add(pickup);
          throw const ServerException('Give a first and last name.');
        },
      ),
    );
    for (final (index, words) in ['Bea', '1 High Street', '', 'London', 'se5 8ab'].indexed) {
      await tester.enterText(find.byType(TextField).at(index), words);
    }
    await tester.tap(find.text('Save pickup address'));
    await _settle(tester);
    expect(find.text('Add a phone number.'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.enterText(find.byType(TextField).at(5), '07700 900123');
    await tester.tap(find.text('Save pickup address'));
    await _settle(tester);
    expect(sent.single, {
      'name': 'Bea', 'line1': '1 High Street', 'line2': '', 'town': 'London',
      'postcode': 'SE5 8AB', 'phone': '07700 900123',
    });
    expect(find.text('Give a first and last name.'), findsOneWidget);
  });

  testWidgets('local delivery opens with what was saved', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final page = DeliveryMethodPage(
          method: DeliveryMethod.local,
          saved: const {
            'feePence': 350, 'miles': 3, 'districts': ['SE1'], 'minOrderPence': 0,
            'freeOverPence': 5000, 'days': [2, 6], 'from': '10:00', 'to': '16:00',
            'origin': {'postcode': 'SE15 4QN'},
          },
          save: (change) async => sent.add(change),
        );
    await _pump(tester, page, height: 1500, textScale: 1.3);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Tue'));
    await tester.tap(find.text('Sun'));
    await tester.enterText(find.byType(TextField).at(4), 'se1, nw1 ');
    await tester.tap(find.text('Save changes'));
    await _settle(tester);
    expect(sent.last, {
      'method': 'local', 'postcode': 'SE15 4QN', 'days': [6, 7], 'from': '10:00', 'to': '16:00',
      'miles': 3, 'districts': ['SE1', 'NW1'], 'feePence': 350, 'minOrderPence': 0,
      'freeOverPence': 5000,
    });
  });

  testWidgets('a way of delivering can be turned off', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _pump(
      tester,
      DeliveryMethodPage(
        method: DeliveryMethod.collection,
        saved: const {'days': [1], 'origin': {'postcode': 'SE15 4QN'}},
        save: (change) async => sent.add(change),
      ),
    );
    await tester.tap(find.text('Turn off'));
    await _settle(tester);
    expect(sent, [{'method': 'collection', 'on': false}]);
  });

  testWidgets('an item without delivery tells its seller what to do', (tester) async {
    var opened = 0;
    await _pump(tester, Scaffold(body: DeliveryLines(lines: const [], onSetUp: () => opened++)));
    await tester.tap(find.text('Set up delivery'));
    expect(opened, 1);
    await _pump(tester, const Scaffold(body: DeliveryLines(lines: [])));
    expect(find.textContaining('has not set up delivery'), findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('saving goes back to the list, which then shows the change', (tester) async {
    final stored = StreamController<SavedMethods>();
    addTearDown(stored.close);
    stored.add(const {});
    await _pump(tester, height: 1300, DeliverySettingsPage(
      watch: () => stored.stream,
      pickup: () => Stream.value((address: _home, phone: '07700900123')),
    ));
    expect(find.text('Off'), findsNWidgets(5));
    // As the database answers for every method, with the parts left empty.
    const times = {'days': [1, 2], 'from': '10:00', 'to': '18:00'};
    const origin = {'postcode': 'SE15 4QN', 'district': 'SE15', 'latitude': 51.4, 'longitude': -0.06};
    stored.add(const {
      DeliveryMethod.royalMail: <String, dynamic>{},
      DeliveryMethod.inpost: <String, dynamic>{},
      DeliveryMethod.courier: {'name': 'Speedy', 'prices': {'large': 0}, 'minDays': 1, 'maxDays': 1},
      DeliveryMethod.local: {
        'feePence': 0, 'miles': null, 'districts': ['SE1'], 'minOrderPence': 0,
        'freeOverPence': null, 'origin': origin, ...times,
      },
      DeliveryMethod.collection: {'origin': origin, ...times},
    });
    await _settle(tester);
    expect(find.text('Off'), findsNothing);
    for (final method in DeliveryMethod.values) {
      await tester.tap(find.text(method.label));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: method.label);
      expect(
        find.text(method.isLive ? 'Done' : 'Save changes'),
        findsOneWidget,
        reason: method.label,
      );
      await tester.pageBack();
      await _settle(tester);
    }
  });
}
