import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/shop_bar.dart';

Future<void> _pump(WidgetTester tester, Widget child, {double textScale = 1}) async {
  tester.view.physicalSize = const Size(320, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: page!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  test('only posts with a real price are for sale', () {
    // With the buyer fee of 5% and 49p, as in the marketplace plan.
    expect(Price.of({'price': 20, 'currency': 'GBP'})?.label, '£21.98');
    expect(Price.of({'price': 1, 'pricePence': 1000})?.label, '£11.48');
    expect(Price.of({'price': 1200, 'currency': 'JPY'})?.label, contains('1,200'));
    expect(Price.of({'price': 5})?.label, '£6.23');
    for (final price in [null, 0, -3, '12', double.nan, double.infinity]) {
      expect(Price.of({'price': price, 'currency': 'GBP'}), isNull, reason: '$price');
    }
  });

  testWidgets('a priced post offers the cart and buying', (tester) async {
    var carts = 0, buys = 0;
    Widget bar({bool inCart = false, bool isOwn = false}) => ShopBar(
          title: 'Green work jacket',
          price: const Price(45, 'GBP'),
          inCart: inCart,
          isOwn: isOwn,
          onCart: () => carts++,
          onBuy: () => buys++,
        );
    await _pump(tester, bar(), textScale: 1.6);
    expect(tester.takeException(), isNull);
    expect(find.text('£45.00'), findsOneWidget);
    await tester.tap(find.text('Add to cart'));
    await tester.tap(find.text('Buy now'));
    expect((carts, buys), (1, 1));

    await _pump(tester, bar(inCart: true));
    expect(find.text('In cart'), findsOneWidget);

    await _pump(tester, bar(isOwn: true));
    expect(find.text('£45.00'), findsOneWidget);
    expect(find.text('Buy now'), findsNothing);

    // Its seller has not finished signing up.
    await _pump(tester, BuyButtons(inCart: false, canBuy: false, onCart: () {}, onBuy: () {}), textScale: 1.6);
    expect(find.text('Not available to buy yet'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the cart icon shows how many items there are', (tester) async {
    await _pump(tester, CartIcon(count: 0, onPressed: () {}));
    expect(find.text('0'), findsNothing);
    await _pump(tester, CartIcon(count: 3, onPressed: () {}));
    expect(find.text('3'), findsOneWidget);
    expect(find.byTooltip('Cart, 3 items'), findsOneWidget);
  });

  testWidgets('the cart lists items and adds up', (tester) async {
    String? removed;
    final opened = <String>[];
    var checkouts = 0;
    await _pump(
      tester,
      CartView(
        lines: [
          CartLine.fromPost('a', {
            'type': 'product', 'productName': 'Green work jacket', 'price': 45, 'currency': 'GBP',
            'authorId': 'ann',
          }),
          CartLine.fromPost('b', {
            'type': 'product', 'productName': 'Tote bag', 'price': 12.5, 'currency': 'GBP',
            'authorId': 'ann',
          }),
          CartLine.fromPost('c', null),
        ],
        onRemove: (id) => removed = id,
        onOpen: opened.add,
        onCheckout: () => checkouts++,
      ),
    );
    // £57.50, with 5% and 98p charged once, as both are from one seller.
    expect(find.text('£61.36'), findsOneWidget);
    expect(find.textContaining('saves you £0.98'), findsOneWidget);
    await tester.tap(find.text('Tote bag'));
    await tester.tap(find.text('No longer for sale'));
    expect(opened, ['b']);
    expect(find.text('No longer for sale'), findsOneWidget);
    await tester.tap(find.text('Checkout'));
    expect(checkouts, 1);
    await tester.tap(find.byTooltip('Remove Tote bag'));
    expect(removed, 'b');
  });

  testWidgets('an empty cart says how to fill it', (tester) async {
    await _pump(tester, CartView(lines: const [], onRemove: (_) {}));
    expect(find.text('Your cart is empty'), findsOneWidget);
  });

  const listing = FeedPost(
    id: 'jacket',
    data: {'type': 'product', 'productName': 'Green work jacket', 'price': 45, 'currency': 'GBP'},
  );

  testWidgets('a linked item shows its price, and nothing once it is gone', (tester) async {
    for (final overVideo in [false, true]) {
      await _pump(
        tester,
        LinkedItem(
          key: ValueKey(overVideo),
          itemId: 'jacket',
          overVideo: overVideo,
          load: (_) async => listing,
        ),
        textScale: 1.6,
      );
      await tester.pump();
      expect(find.text('£48.23'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await _pump(tester, LinkedItem(itemId: 'gone', load: (_) async => null));
    await tester.pump();
    expect(find.byType(ItemCard), findsNothing);
  });

  testWidgets('choosing an item explains when there are none', (tester) async {
    await _pump(tester, ItemPicker(items: Future.value(const [])));
    await tester.pump();
    expect(find.textContaining('nothing for sale yet'), findsOneWidget);
    await _pump(tester, ItemPicker(key: UniqueKey(), items: Future.value(const [listing])));
    await tester.pump();
    expect(find.text('Green work jacket'), findsOneWidget);
  });
}
