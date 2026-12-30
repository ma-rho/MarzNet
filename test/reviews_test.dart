import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/reviews.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/reviews_page.dart';
import 'package:myapp/widgets/storefront.dart';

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

const _rating = {'count': 3, 'total': 13, 'stars5': 1, 'stars4': 2};

void main() {
  test('an average and odd data', () {
    final rating = Rating.of(_rating);
    expect((rating.count, rating.label, rating.each[4], rating.each[1]), (3, '4.3', 2, 0));
    expect(Rating.of('no').isEmpty, isTrue);
    final review = Review.of('r', const {'stars': 9, 'topics': ['delivery', 'x'], 'words': 3});
    expect((review.stars, review.words, review.by), (5, '', ''));
    expect(review.topics, [ReviewTopic.delivery]);
    expect(ReviewTopic.about(ReviewRole.buyer), hasLength(3));
  });

  test('only a finished order can be reviewed, once from each side', () {
    final now = DateTime(2026, 12, 30);
    Order order(Map<String, dynamic> change) =>
        Order.read({'status': 'delivered', 'number': '1', ...change});
    expect(order({}).canReview(selling: false, now: now), isFalse, reason: 'no date yet');
    final done = Order(
      number: '1',
      buyerId: 'b',
      sellerId: 's',
      items: const [],
      itemsPence: 0,
      feePence: 0,
      deliveryPence: 0,
      sellerPence: 0,
      step: OrderStep.delivered,
      deliveredAt: DateTime(2026, 12, 20),
      reviewed: const {'buyer'},
    );
    expect(done.canReview(selling: false, now: now), isFalse);
    expect(done.canReview(selling: true, now: now), isTrue);
    expect(done.canReview(selling: true, now: DateTime(2027, 4)), isFalse);
    expect(order({'reviewed': {'seller': true, 'buyer': false}}).reviewed, {'seller'});
  });

  testWidgets('a profile shows the average, and opens the reviews', (tester) async {
    var opened = 0;
    await _pump(
      tester,
      Scaffold(
        body: ProfileHeader(
          profile: Profile.of(const {
            'username': 'ann',
            'rating': {'seller': _rating},
          }),
          stats: null,
          actions: const [],
          onFollowers: () {},
          onFollowing: () {},
          onReviews: () => opened++,
        ),
      ),
    );
    expect(find.text('4.3'), findsOneWidget);
    expect(find.text('3 reviews'), findsOneWidget);
    await tester.tap(find.text('4.3'));
    expect(opened, 1);
  });

  testWidgets('reviews are sorted by stars and by what they are about', (tester) async {
    final asked = <(ReviewRole, int?, ReviewTopic?)>[];
    await _pump(
      tester,
      ReviewsPage(
        ratings: {
          ReviewRole.seller: Rating.of(_rating),
          ReviewRole.buyer: Rating.of(const {'count': 1, 'total': 5, 'stars5': 1}),
        },
        loadPerson: (_) async => (name: 'Ben', imageUrl: null),
        open: (role, stars, topic) {
          asked.add((role, stars, topic));
          return () async => (
                found: [
                  if (stars != 1)
                    Review(
                      id: 'r',
                      by: 'ben',
                      stars: 5,
                      at: DateTime(2026, 12, 1),
                      words: 'Lovely jacket',
                      topics: const [ReviewTopic.packing],
                    ),
                ],
                done: true,
              );
        },
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Lovely jacket'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('4 stars, 2'));
    await tester.pumpAndSettle();
    expect(asked.last, (ReviewRole.seller, 4, null));
    final delivery = find.widgetWithText(FilterChip, 'Delivery');
    await tester.ensureVisible(delivery);
    await tester.pumpAndSettle();
    await tester.tap(delivery);
    await tester.pumpAndSettle();
    expect(asked.last, (ReviewRole.seller, null, ReviewTopic.delivery));
    await tester.ensureVisible(find.text('As a buyer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('As a buyer'));
    await tester.pumpAndSettle();
    expect(asked.last, (ReviewRole.buyer, null, null));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a review needs stars, and keeps the words if it fails', (tester) async {
    final sent = <(String, int, List<String>, String)>[];
    var broken = true;
    await _pump(
      tester,
      LeaveReviewPage(
        orderId: 'o1',
        about: ReviewRole.seller,
        send: (id, {required stars, required topics, required words}) async {
          if (broken) throw const ServerException('Reviews close 90 days after delivery.');
          sent.add((id, stars, topics, words));
        },
      ),
    );
    Future<void> send() async {
      await tester.scrollUntilVisible(
        find.text('Send review'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Send review'));
      await tester.pumpAndSettle();
    }

    await send();
    expect(find.text('Choose from 1 to 5 stars.'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('4 stars'));
    await tester.tap(find.widgetWithText(FilterChip, 'As described'));
    await tester.pumpAndSettle();
    expect(find.text('Good'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Lovely');
    await send();
    expect(find.text('Reviews close 90 days after delivery.'), findsOneWidget);
    broken = false;
    await send();
    expect(sent, hasLength(1));
    expect(sent.single.$2, 4);
    expect(sent.single.$3, ['described']);
    expect(sent.single.$4, 'Lovely');
  });
}
