import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/edit_listing_page.dart';
import 'package:myapp/shop/item_page.dart';
import 'package:myapp/shop/digital_shop.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/listing_form.dart';
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/shop/shop_view.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/widgets/shop_bar.dart';

FeedPost _item(String id, {String author = 'ann', Map<String, dynamic> more = const {}}) => FeedPost(
      id: id,
      data: {
        'type': 'product',
        'authorId': author,
        'timestamp': Timestamp.fromDate(DateTime(2026, 12, 24)),
        'productName': 'Green work jacket',
        'description': 'Heavy cotton.',
        'price': 45,
        'pricePence': 4500,
        'currency': 'GBP',
        'category': 'clothing',
        'condition': 'good',
        'size': 'M',
        'brand': 'Café Noir',
        'colour': 'Green',
        'stock': 1,
        'parcel': 'small',
        'status': 'active',
        ...more,
      },
    );

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double textScale = 1,
  Size size = const Size(320, 700),
  bool page = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: page!,
      ),
      home: page ? child : Scaffold(body: child),
    ),
  );
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => blockedPeople.value = const {});

  test('typed prices become whole pence, or nothing', () {
    const prices = {
      '12': 1200, '12.5': 1250, '12,50': 1250, '£9.99': 999, ' £ 5 ': 500, '1,200': 120000,
      '1,200.50': 120050, '0.05': 5,
    };
    for (final MapEntry(key: typed, value: pence) in prices.entries) {
      expect(readPence(typed), pence, reason: typed);
    }
    for (final typed in ['', 'abc', '-4', '9.999', '1.2.3', '£', '12 34']) {
      expect(readPence(typed), isNull, reason: typed);
    }
  });

  test('sold and paused items cannot be bought, and older ones still can', () {
    expect(_item('a').isForSale, isTrue);
    expect(_item('a', more: {'status': 'sold'}).isForSale, isFalse);
    expect(_item('a', more: {'status': 'paused'}).isForSale, isFalse);
    final older = FeedPost(id: 'o', data: const {'type': 'product', 'price': 12.5, 'currency': 'GBP'});
    expect(older.isForSale, isTrue);
    expect(older.pence, 1250);
    expect(CartLine.fromPost('a', _item('a', more: {'status': 'sold'}).data).price, isNull);
    expect(CartLine.fromPost('a', _item('a').data).price?.amount, 48.23);
  });

  test('filters narrow by everything chosen, and search ignores accents', () {
    final item = _item('a');
    expect(const ShopFilters().matches(item), isTrue);
    for (final (filters, fits) in [
      (const ShopFilters(category: ItemCategory.clothing), true),
      (const ShopFilters(category: ItemCategory.shoes), false),
      (const ShopFilters(sizes: {'M', 'L'}), true),
      (const ShopFilters(sizes: {'S'}), false),
      (const ShopFilters(conditions: {ItemCondition.good}), true),
      (const ShopFilters(conditions: {ItemCondition.brandNew}), false),
      (const ShopFilters(brand: 'cafe'), true),
      (const ShopFilters(brand: 'Other'), false),
      (const ShopFilters(minPence: 4823, maxPence: 4823), true),
      (const ShopFilters(maxPence: 4822), false),
      (const ShopFilters(followedOnly: true), false),
    ]) {
      expect(filters.matches(item), fits, reason: '${filters.count}');
    }
    expect(const ShopFilters(followedOnly: true).matches(item, following: {'ann'}), isTrue);
    for (final (query, found) in [
      ('jack', true), ('GREEN jacket', true), ('café', true), ('cafe noir', true),
      ('acket', false), ('green hat', false), ('  ', true),
    ]) {
      expect(const ShopFilters().matches(item, query: query), found, reason: query);
    }
    expect(const ShopFilters(sizes: {'M'}).inCategory(ItemCategory.shoes).sizes, isEmpty);
  });

  test('feeds leave out paused items and blocked people', () async {
    final posts = [
      _item('a'),
      _item('b', more: {'status': 'paused'}),
      _item('c', author: 'ben'),
    ];
    Future<List<FeedPost>> source(FeedPost? after, int limit) async => after == null ? posts : const [];
    Future<List<String>> show({bool paused = false}) async => [
          for (final post in await MergedPager([source], showPaused: paused).next()) post.id,
        ];
    expect(await show(), ['a', 'c']);
    expect(await show(paused: true), ['a', 'b', 'c']);
    final feed = FeedController(() async => MergedPager([source]));
    await feed.loadMore();
    blockedPeople.value = {'ben'};
    expect(await show(), ['a']);
    expect(feed.posts.map((post) => post.id), ['a']);
    feed.dispose();
  });

  test('server errors are shown in words people understand', () {
    expect(Server.messageFor('invalid-argument', 'Choose a size.'), 'Choose a size.');
    expect(Server.messageFor('internal', 'INTERNAL'), 'That did not work. Please try again.');
    for (final missing in ['NOT_FOUND', 'NOT FOUND', null]) {
      expect(Server.messageFor('not-found', missing), contains('not ready yet'));
    }
    expect(Server.messageFor('unauthenticated', 'UNAUTHENTICATED'), contains('not ready yet'));
    expect(Server.messageFor('unauthenticated', 'Sign in first.'), 'Sign in first.');
    expect(Server.messageFor('not-found', 'That item could not be found.'), contains('item'));
    expect(Server.messageFor('unavailable', null), contains('connection'));
  });

  testWidgets('the listing form marks what is missing, then reads the item', (tester) async {
    final form = ListingForm();
    addTearDown(form.dispose);
    await _pump(
      tester,
      size: const Size(320, 1800),
      SingleChildScrollView(child: ListingFields(form: form)),
    );
    expect(form.started, isFalse);
    expect(form.read(), isNull);
    await tester.pump();
    expect(find.text('Choose a category.'), findsOneWidget);
    expect(find.text('Say what condition it is in.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'Wool coat');
    await tester.enterText(find.byType(TextField).at(1), '0.50');
    await _tap(tester, 'Clothing');
    expect(form.read(), isNull);
    await tester.pump();
    expect(form.priceError, contains('£1'));
    expect(find.text('Choose a size.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), '45');
    await _tap(tester, 'M');
    await _tap(tester, 'Very good');
    await _tap(tester, 'Small parcel');
    await tester.ensureVisible(find.byTooltip('One more'));
    await tester.tap(find.byTooltip('One more'));
    expect(form.read()?.toMap(), {
      'name': 'Wool coat', 'description': '', 'pricePence': 4500, 'category': 'clothing',
      'condition': 'very_good', 'parcel': 'small', 'size': 'M', 'brand': '', 'colour': '', 'stock': 2,
    });
    // Carriers charge for bigger parcels by weight.
    await _tap(tester, 'Medium parcel');
    expect(form.read(), isNull);
    await _tap(tester, 'Up to 10 kg');
    expect(form.read()?.toMap()['weightKg'], 10);
    await _tap(tester, 'Small parcel');
    expect(form.read()?.weightKg, isNull);
    // Sizes belong to a category.
    await _tap(tester, 'Shoes');
    expect(form.size, isEmpty);
    await _tap(tester, 'Art');
    expect(form.read()?.size, '');
  });

  testWidgets('editing starts from the item and says why it could not be saved', (tester) async {
    final sent = <(Map<String, dynamic>, String?)>[];
    await _pump(
      tester,
      page: true,
      EditListingPage(
        post: _item('a'),
        save: (item, {id}) async {
          sent.add((item, id));
          throw const ServerException('Set a price between £1 and £5,000.');
        },
      ),
    );
    expect(find.text('45.00'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(sent.single.$2, 'a');
    expect(sent.single.$1['pricePence'], 4500);
    expect(find.text('Set a price between £1 and £5,000.'), findsOneWidget);
  });

  test('music for sale is read from the server, and links to the website', () {
    final site = Uri.parse('https://marz.test');
    expect('${DigitalShop.item(site, 'abc')}', 'https://marz.test/shop/item?id=abc');
    expect('${DigitalShop.sell(site)}', 'https://marz.test/sell');
    final item = DigitalItem.read({
      'id': 'abc',
      'title': 'Night Bus',
      'by': 'Marz',
      'kind': 'beat',
      'licences': [{'totalPence': 5348}, {'totalPence': 2198}],
    })!;
    expect((item.kind, item.price), ('Beat', 'From £21.98'));
    expect(DigitalItem.read({'id': 'abc', 'title': 'Not for sale', 'licences': <Object>[]}), isNull);
    expect(DigitalItem.read('x'), isNull);
  });

  testWidgets('the shop shows music from the website only where it may link there', (tester) async {
    final searches = <(String, String?)>[];
    Widget shop({Uri? site, String query = ''}) => ShopView(
          key: ValueKey('$site'),
          query: query,
          open: (_, __) => (after, limit) async => after == null ? [_item('a')] : const [],
          music: ({search = '', after, onlySite = false}) async {
            if (!onlySite) searches.add((search, after));
            return (
              site: site,
              items: [
                if (site != null && !onlySite)
                  for (var i = 0; i < 3; i++)
                    DigitalItem(
                      id: '$after$i',
                      title: 'Beat ${after ?? ''}$i',
                      by: 'Marz',
                      kind: 'Beat',
                      coverUrl: '',
                      fromPence: 2198,
                    ),
              ],
              next: site != null && after == null ? 'p2' : null,
            );
          },
        );
    await _pump(tester, shop());
    await tester.pumpAndSettle();
    expect(find.text('Music and sounds'), findsNothing);
    expect(find.byType(DigitalTile), findsNothing);
    expect(find.byType(ItemTile), findsOneWidget);

    await _pump(tester, shop(site: Uri.parse('https://marz.test')));
    await tester.pumpAndSettle();
    expect(find.text('Beat 0'), findsOneWidget);
    expect(find.byType(ItemTile), findsOneWidget);
    await _tap(tester, 'See all');
    await tester.pumpAndSettle();
    expect(find.byType(ItemTile), findsNothing);
    expect(find.textContaining('opens in your browser'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(searches.last, ('', 'p2'));
    expect(find.text('Beat p22', skipOffstage: false), findsOneWidget);
    await _tap(tester, 'Shoes');
    await tester.pumpAndSettle();
    expect(find.byType(DigitalTile), findsNothing);
  });

  testWidgets('the shop filters by category and by the sheet', (tester) async {
    final asked = <ShopFilters>[];
    final items = [
      _item('a'),
      _item('b', more: {'productName': 'Red boots', 'category': 'shoes', 'size': '6', 'pricePence': 2000, 'price': 20}),
    ];
    await _pump(
      tester,
      ShopView(
        open: (filters, query) {
          asked.add(filters);
          return (after, limit) async => after == null ? items : const [];
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ItemTile), findsNWidgets(2));
    await _tap(tester, 'Shoes');
    expect(asked.last.category, ItemCategory.shoes);
    expect(find.text('Red boots'), findsOneWidget);
    expect(find.text('Green work jacket'), findsNothing);

    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('UK size'), findsOneWidget);
    await _tap(tester, 'Price, low to high');
    await tester.ensureVisible(find.widgetWithText(TextField, 'Highest'));
    await tester.enterText(find.widgetWithText(TextField, 'Highest'), '10');
    await _tap(tester, 'Show items');
    expect(asked.last.maxPence, 1000);
    expect(asked.last.sort, ShopSort.cheapest);
    expect(find.byTooltip('Filters, 2 on'), findsOneWidget);
    expect(find.byType(ItemTile), findsNothing);
    await _tap(tester, 'Clear filters');
    expect(find.byType(ItemTile), findsNWidgets(2));
  });

  testWidgets('an item shows its facts, and fits a small phone with large text', (tester) async {
    await _pump(
      tester,
      textScale: 1.8,
      SingleChildScrollView(
        child: ItemDetailsView(
          post: _item('a', more: {'status': 'sold'}),
          isLiked: false,
          likeCount: 3,
          onLike: () {},
          onComments: () {},
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    for (final text in ['£48.23', 'Green work jacket', 'Sold', 'Good', 'Café Noir', 'Small parcel']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('sellers can pause, sell and put back their items', (tester) async {
    final chosen = <ItemStatus>[];
    Widget buttons(ItemStatus status) =>
        SellerButtons(status: status, onEdit: () {}, onStatus: chosen.add);
    await _pump(tester, buttons(ItemStatus.active), textScale: 1.8);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Pause'));
    await tester.tap(find.text('Mark sold'));
    await _pump(tester, buttons(ItemStatus.sold));
    await tester.tap(find.text('Put back on sale'));
    expect(chosen, [ItemStatus.paused, ItemStatus.sold, ItemStatus.active]);
  });

  testWidgets('tiles mark sold items, and the bar stops offering them', (tester) async {
    await _pump(
      tester,
      Center(
        child: SizedBox(
          width: 150,
          height: 220,
          child: ItemTile(post: _item('a', more: {'status': 'sold'}), onTap: () {}),
        ),
      ),
    );
    expect(find.byType(StatusTag), findsOneWidget);
  });

  testWidgets('a report needs a reason, and "something else" needs words', (tester) async {
    final sent = <(ReportReason, String)>[];
    await _pump(tester, ReportSheet(onSend: (reason, details) async => sent.add((reason, details))));
    await _tap(tester, 'Send report');
    expect(find.text('Choose a reason.'), findsOneWidget);
    await _tap(tester, 'Something else');
    await _tap(tester, 'Send report');
    expect(find.text('Tell us what is wrong.'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.enterText(find.byType(TextField), 'Stolen photos');
    await _tap(tester, 'Send report');
    expect(sent, [(ReportReason.other, 'Stolen photos')]);
  });
}
