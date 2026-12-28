import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/services/location_share.dart';
import 'package:myapp/shop/live_delivery.dart';
import 'package:myapp/shop/orders_page.dart';

final _start = DateTime(2026, 12, 28, 14, 30);

LivePosition _at(DateTime at, {int metres = 3219}) => LivePosition.read({
      'latitude': 51.5,
      'longitude': -0.1,
      'to': {'latitude': 51.47, 'longitude': -0.09},
      'metres': metres,
      'arrivesAt': Timestamp.fromDate(_start.add(const Duration(minutes: 9))),
      'at': Timestamp.fromDate(at),
    })!;

Spot _spot(double latitude, DateTime at) =>
    (latitude: latitude, longitude: -0.1, accuracy: 8, at: at);

void main() {
  testWidgets('a buyer sees when it arrives, and never an old position as a live one',
      (tester) async {
    var now = _start;
    final positions = StreamController<LivePosition?>();
    final maps = <(bool, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveDelivery(
            orderId: 'o1',
            who: 'Dan',
            watch: (_) => positions.stream,
            clock: () => now,
            map: (position, {required live, required open}) {
              maps.add((live, open));
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('Dan is not sharing'), findsOneWidget);
    expect(maps, isEmpty, reason: 'no map until there is something to show');

    positions.add(_at(_start));
    await tester.pump();
    expect(find.text('Arriving around 14:39'), findsOneWidget);
    expect(find.text('Dan is 2.0 miles away'), findsOneWidget);
    expect(find.text('Updated just now'), findsOneWidget);
    expect(maps.last, (true, false));

    now = _start.add(const Duration(minutes: 3));
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Live location has paused'), findsOneWidget);
    expect(find.textContaining('Last seen at 14:30'), findsOneWidget);
    expect(find.textContaining('Arriving'), findsNothing);
    expect(maps.last, (false, false));

    await tester.tap(find.text('Open the map'));
    await tester.pumpAndSettle();
    expect(find.text('Live map'), findsOneWidget);
    positions.add(_at(now, metres: 200));
    await tester.pump();
    await tester.pump();
    expect(find.text('Dan is very close'), findsOneWidget);
    // They arrived, so the map closes by itself.
    positions.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Live map'), findsNothing);
    expect(find.textContaining('Dan is not sharing'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a copy without a map key still says how far and when', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveDelivery(
            orderId: 'o1',
            who: 'The seller',
            watch: (_) => Stream.value(_at(_start)),
            clock: () => _start,
            map: null,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Arriving around 14:39'), findsOneWidget);
    expect(find.text('Open the map'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a seller shares only by pressing the button, and can stop', (tester) async {
    var now = _start;
    String? refusal = 'Not allowed.';
    var goOn = true;
    final said = <String>[];
    final spots = StreamController<Spot>.broadcast();
    final share = LocationShare(
      allow: () async => refusal,
      follow: () => spots.stream,
      find: () async => _spot(51.5, now),
      send: (id, spot) async {
        said.add('send ${spot.latitude}');
        return goOn;
      },
      hide: (id) async => said.add('hide'),
      clock: () => now,
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ShareMyLocation(orderId: 'o1', share: share))),
    );
    spots.add(_spot(51.5, now));
    await tester.pump();
    expect(said, isEmpty);

    await tester.tap(find.text('Share my location'));
    await tester.pump();
    expect(find.text('Not allowed.'), findsOneWidget);
    expect(share.orderId, isNull);

    refusal = null;
    await tester.tap(find.text('Share my location'));
    await tester.pump();
    spots.add(_spot(51.5, now));
    await tester.pump();
    await tester.pump();
    expect(said, ['send 51.5']);
    expect(find.text('Last sent at 14:30.'), findsOneWidget);

    // Too soon, then far enough and late enough.
    now = _start.add(const Duration(seconds: 5));
    spots.add(_spot(51.51, now));
    await tester.pump();
    expect(said.length, 1);
    now = _start.add(const Duration(seconds: 11));
    spots.add(_spot(51.52, now));
    await tester.pump();
    expect(said.last, 'send 51.52');

    // Standing still: once a minute.
    now = _start.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 10));
    expect(said.length, 2);
    now = _start.add(const Duration(seconds: 80));
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(said.length, 3);

    await tester.tap(find.text('Stop sharing'));
    await tester.pump();
    expect(said.last, 'hide');
    expect(find.text('Share my location'), findsOneWidget);

    // The server ends it when the delivery is over.
    await tester.tap(find.text('Share my location'));
    await tester.pump();
    goOn = false;
    now = _start.add(const Duration(minutes: 5));
    spots.add(_spot(51.5, now));
    await tester.pump();
    await tester.pump();
    expect(share.orderId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Live tracking lists only what is on its way', (tester) async {
    Order order(String id, String status) => Order.read(
          {
            'number': id, 'status': status, 'buyerId': 'bea', 'sellerId': 'sam',
            'items': [{'name': 'Item $id', 'pence': 2000}],
            'delivery': {'method': 'local', 'pence': 300},
          },
          id: id,
        );
    await tester.pumpWidget(
      MaterialApp(
        home: OrdersPage.onTheWay(
          watch: ({required selling}) => Stream.value(
            selling ? const [] : [order('A', 'paid'), order('B', 'on_the_way'), order('C', 'delivered')],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Item B'), findsOneWidget);
    expect(find.text('Item A'), findsNothing);
    expect(find.text('Item C'), findsNothing);
    await tester.tap(find.text('Going out'));
    await tester.pumpAndSettle();
    expect(find.text('What you send will be here until it arrives.'), findsOneWidget);
  });
}
