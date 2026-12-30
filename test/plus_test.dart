import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/plus/billing.dart';
import 'package:myapp/plus/links_page.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/plus/plus_page.dart';
import 'package:myapp/services/server.dart';

class _Billing implements Billing {
  _Billing({this.sells = true});

  final bool sells;
  final bought = <(String, String, bool)>[];
  int restored = 0;
  final _news = StreamController<BillingNews>.broadcast();

  void say(BillingStep step, [String? problem]) => _news.add((step: step, problem: problem));

  @override
  Stream<BillingNews> get news => _news.stream;
  @override
  Future<bool> get ready async => sells;
  @override
  Future<Map<String, StoreProduct>> products(Set<String> ids) async => {
        if (sells)
          for (final id in ids) id: (id: id, price: id == 'plus' ? '£5.49' : id == 'one' ? '£1.99' : '£7.99'),
      };
  @override
  Future<void> buy(String id, {required String token, required bool once}) async =>
      bought.add((id, token, once));
  @override
  Future<void> restore() async => restored++;
}

PlusState _state({bool open = true, bool active = false, bool autoRenew = true, bool failed = false}) =>
    PlusState(
      open: open,
      active: active,
      until: DateTime(2027, 1, 30),
      autoRenew: autoRenew,
      paymentFailed: failed,
      monthly: active ? 4 : 0,
      bought: 1,
      token: 'my-name',
      plusProduct: 'plus',
      boostProducts: const {'one': 1, 'five': 5},
    );

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String words) async {
  await tester.scrollUntilVisible(
    find.text(words),
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(words));
  await tester.pump();
}

void main() {
  test('when Plus ends', () {
    expect(Plus.endOf(null), isNull);
    expect(Plus.endOf(const {'until': 100}), DateTime.fromMillisecondsSinceEpoch(100));
    expect(
      Plus.endOf(const {'until': 100, 'graceUntil': 200}),
      DateTime.fromMillisecondsSinceEpoch(200),
    );
    expect(Plus.endOf(const {'until': 100, 'revoked': true}), isNull);
  });

  test('links show only while Plus lasts, and only web addresses', () {
    final now = DateTime(2026, 12, 30);
    Map<String, dynamic> user(DateTime until) => {
          'linksUntil': Timestamp.fromDate(until),
          'links': [
            {'label': 'Shop', 'url': 'https://example.com/a'},
            {'label': 'Bad', 'url': 'javascript:alert(1)'},
            {'label': 3, 'url': 'https://example.org'},
            'odd',
          ],
        };
    final links = bioLinks(user(DateTime(2027)), now: now);
    expect([for (final link in links) (link.label, link.url.host)], [
      ('Shop', 'example.com'),
      ('', 'example.org'),
    ]);
    expect(bioLinks(user(DateTime(2026, 12, 29)), now: now), isEmpty);
    expect(bioLinks(const {}), isEmpty);
  });

  testWidgets('it costs what the store says, and buying waits for the server', (tester) async {
    final billing = _Billing();
    var active = false;
    await _pump(tester, PlusPage(load: () async => _state(active: active), billing: billing));
    expect(find.text('£5.49 a month'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tap(tester, 'Get MarzNet Plus');
    expect(billing.bought, [('plus', 'my-name', false)]);
    billing.say(BillingStep.waiting);
    await tester.pump();
    await tester.pump();
    expect(find.text('Waiting for the App Store.'), findsOneWidget);
    expect(find.text('You have MarzNet Plus'), findsNothing);
    active = true;
    billing.say(BillingStep.done);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('You have MarzNet Plus'), findsOneWidget);
    expect(find.text('It renews on 30 January 2027.'), findsOneWidget);
  });

  testWidgets('boosts are bought one at a time, and restoring says if there is nothing',
      (tester) async {
    final billing = _Billing();
    await _pump(tester, PlusPage(load: () async => _state(), billing: billing));
    await _tap(tester, '£1.99');
    expect(billing.bought.single.$3, isTrue);
    billing.say(BillingStep.failed, 'You were not charged.');
    await tester.pumpAndSettle();
    await _tap(tester, 'Restore purchases');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(billing.restored, 1);
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(
      find.text('The App Store has nothing to restore for this Apple Account.'),
      findsOneWidget,
    );
  });

  testWidgets('without a store it shows the plan and sells nothing', (tester) async {
    await _pump(
      tester,
      PlusPage(load: () async => _state(), billing: _Billing(sells: false)),
    );
    expect(find.text('£4.99 a month'), findsOneWidget);
    expect(find.text('Get MarzNet Plus'), findsNothing);
    await _pump(
      tester,
      PlusPage(
        key: const ValueKey('closed'),
        load: () async => _state(open: false),
        billing: _Billing(),
      ),
    );
    expect(find.text('MarzNet Plus is not open yet'), findsOneWidget);
  });

  testWidgets('a cancelled or unpaid Plus says so', (tester) async {
    await _pump(
      tester,
      PlusPage(
        load: () async => _state(active: true, autoRenew: false),
        billing: _Billing(),
      ),
    );
    expect(find.text('You cancelled it. It ends on 30 January 2027.'), findsOneWidget);
    await _pump(
      tester,
      PlusPage(
        key: const ValueKey('unpaid'),
        load: () async => _state(active: true, failed: true),
        billing: _Billing(),
      ),
    );
    expect(find.textContaining('could not take your payment'), findsOneWidget);
  });

  testWidgets('links are saved, or say what is wrong with them', (tester) async {
    final saved = <List<SavedLink>>[];
    var broken = true;
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LinksPage(
                  load: () async => [(label: 'Shop', url: 'https://example.com/')],
                  save: (links) async {
                    if (broken) throw const ServerException('Check the link.');
                    saved.add(links);
                  },
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'example.org');
    await _tap(tester, 'Save');
    await tester.pumpAndSettle();
    expect(find.text('Check the link.'), findsOneWidget);
    broken = false;
    await _tap(tester, 'Save');
    await tester.pumpAndSettle();
    expect(saved.single, [(label: 'Shop', url: 'example.org')]);
    expect(find.text('Your links are saved.'), findsOneWidget);
  });

  testWidgets('a link says where it leads', (tester) async {
    final opened = <Uri>[];
    await _pump(
      tester,
      Scaffold(
        body: BioLinks(
          links: [(label: 'My shop', url: Uri.parse('https://example.com/a'))],
          open: (url) async => opened.add(url),
        ),
      ),
    );
    expect(find.bySemanticsLabel('My shop, example.com'), findsOneWidget);
    await tester.tap(find.byType(InkWell));
    expect(opened.single.path, '/a');
  });
}
