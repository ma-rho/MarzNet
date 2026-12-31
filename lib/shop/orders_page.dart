import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/reviews.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/label.dart';
import 'package:myapp/shop/live_delivery.dart';
import 'package:myapp/shop/local_delivery.dart';
import 'package:myapp/shop/locker.dart';
import 'package:myapp/shop/reviews_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

/// How far an order is. The server has the same in functions/src/orders.ts.
enum OrderStep {
  paid('paid', 0),
  ready('ready', 1),

  /// It could not be handed over, so it is back with the seller.
  attempted('attempted', 1),
  onTheWay('on_the_way', 2),
  atLocker('at_locker', 3),
  arrived('arrived', 3),
  delivered('delivered', 4),
  cancelled('cancelled', -1);

  const OrderStep(this.id, this.rank);

  final String id;

  /// How far along it is.
  final int rank;

  static OrderStep of(Object? id) =>
      values.where((step) => step.id == id).firstOrNull ?? OrderStep.paid;
}

typedef OrderItem = ({String name, int pence, String? photo});

/// What one person bought from one seller. Only the server writes these.
class Order {
  const Order({
    this.id = '',
    required this.number,
    required this.buyerId,
    required this.sellerId,
    required this.items,
    required this.itemsPence,
    required this.feePence,
    required this.deliveryPence,
    required this.sellerPence,
    this.delivery,
    this.deliverTo,
    this.locker,
    this.handover,
    this.trackingNumber,
    this.trackingUrl,
    this.news,
    this.step = OrderStep.paid,
    this.cancelledBySeller = false,
    this.cancelReason = '',
    this.refunded = false,
    this.nextTry,
    this.hasProblem = false,
    this.driver,
    this.photos = const [],
    this.smallPence = 0,
    this.money,
    this.problemBySeller = false,
    this.problemWords = '',
    this.problemAnswer,
    this.cancelledByMarzNet = false,
    this.cancelledByBank = false,
    this.bankIsChecking = false,
    this.at,
    this.deliveredAt,
    this.reviewed = const {},
    this.isDigital = false,
    this.reportUntil,
  });

  factory Order.read(Map<String, dynamic> data, {String id = ''}) {
    int pence(Object? value) => value is num ? value.toInt() : 0;
    final items = data['items'];
    final to = data['deliverTo'];
    final at = data['createdAt'];
    final locker = data['locker'];
    final tracking = data['tracking'];
    final cancelled = data['cancelled'];
    final photos = data['photos'];
    final refund = data['refund'];
    final money = data['money'];
    final problem = data['problem'];
    final answer = problem is Map ? problem['answer'] : null;
    final link = tracking is Map ? Uri.tryParse('${tracking['url']}') : null;
    return Order(
      id: id,
      number: '${data['number']}',
      buyerId: '${data['buyerId']}',
      sellerId: '${data['sellerId']}',
      items: [
        if (items is List)
          for (final item in items.whereType<Map<Object?, Object?>>())
            (
              name: '${item['name']}',
              pence: pence(item['pence']),
              photo: item['photo'] is String ? item['photo'] as String : null,
            ),
      ],
      itemsPence: pence(data['itemsPence']),
      feePence: pence(data['feePence']),
      deliveryPence: pence(data['deliveryPence']),
      sellerPence: pence(data['sellerPence']),
      delivery: DeliveryOption.read(data['delivery']),
      deliverTo: to is Map ? Address.read(Map<String, dynamic>.from(to)) : null,
      locker: locker is Map ? Locker.read(locker) : null,
      handover: Handover.values.asNameMap()['${data['handover']}'],
      trackingNumber:
          tracking is Map && tracking['number'] is String ? tracking['number'] as String : null,
      news: tracking is Map && tracking['news'] is String ? tracking['news'] as String : null,
      step: OrderStep.of(data['status']),
      cancelledBySeller: cancelled is Map && cancelled['by'] == 'seller',
      cancelReason: cancelled is Map && cancelled['reason'] is String
          ? cancelled['reason'] as String
          : '',
      nextTry: DateTime.tryParse('${data['nextTry']}'),
      driver: Driver.read(data['driver']),
      photos: [
        if (photos is List)
          for (final one in photos.whereType<Map<Object?, Object?>>()) '${one['id']}',
      ],
      hasProblem: problem is Map && problem['open'] == true,
      problemBySeller: problem is Map && problem['by'] == 'seller',
      problemWords: problem is Map ? '${problem['words'] ?? ''}' : '',
      problemAnswer: answer is Map ? '${answer['words']}' : null,
      smallPence: pence(data['smallPence']),
      money: money is Map ? '${money['state']}' : null,
      cancelledByMarzNet: cancelled is Map && cancelled['by'] == 'marznet',
      cancelledByBank: cancelled is Map && cancelled['by'] == 'bank',
      bankIsChecking: data['dispute'] is Map && (data['dispute'] as Map)['state'] == 'open',
      refunded: refund is Map && refund['status'] == 'done',
      trackingUrl: link != null && link.isScheme('https') ? link : null,
      at: at is Timestamp ? at.toDate() : null,
      deliveredAt: switch (data['deliveredAt']) {
        final Timestamp time => time.toDate(),
        _ => null,
      },
      isDigital: data['digital'] is Map,
      reportUntil: switch (data['reportUntil']) {
        final Timestamp time => time.toDate(),
        _ => null,
      },
      reviewed: {
        if (data['reviewed'] case final Map<Object?, Object?> sides)
          for (final side in sides.entries)
            if (side.value == true) '${side.key}',
      },
    );
  }

  final String id;
  final String number;
  final String buyerId;
  final String sellerId;
  final List<OrderItem> items;
  final int itemsPence;
  final int feePence;
  final int deliveryPence;

  /// What the seller is paid. It includes delivery when they pay for that.
  final int sellerPence;
  final DeliveryOption? delivery;

  /// Null when the buyer collects it, from the seller or a locker.
  final Address? deliverTo;
  final Locker? locker;

  /// How the seller gives it to the carrier. Null until there is a label.
  final Handover? handover;
  final String? trackingNumber;
  final Uri? trackingUrl;

  /// The carrier's latest words, such as "Delivery delayed".
  final String? news;
  final OrderStep step;
  final bool cancelledBySeller;
  final String cancelReason;

  /// Whether the money for a cancelled order is on its way back.
  final bool refunded;

  /// When the seller tries again, after an attempt.
  final DateTime? nextTry;

  /// Whether someone reported a problem that is not settled yet.
  final bool hasProblem;

  /// Someone the seller sent, for a local delivery.
  final Driver? driver;

  /// Photos taken at the door.
  final List<String> photos;

  /// The part of [feePence] that is for a small order.
  final int smallPence;

  /// Where the seller's money is, as in functions/src/money.ts. Null before it moves.
  final String? money;

  /// Who reported the problem, what they said, and the other person's side.
  final bool problemBySeller;
  final String problemWords;
  final String? problemAnswer;
  final bool cancelledByMarzNet;

  /// The buyer asked their bank for the money back, and got it.
  final bool cancelledByBank;

  /// Their bank has not decided yet.
  final bool bankIsChecking;

  /// Whether the seller's money has to wait.
  bool get onHold => hasProblem || bankIsChecking;
  final DateTime? at;
  final DateTime? deliveredAt;

  /// Bought on the website, such as a beat. There is nothing to send.
  final bool isDigital;

  /// Until when a problem can be reported.
  final DateTime? reportUntil;

  /// Who left a review already: "buyer", "seller" or both.
  final Set<String> reviewed;

  /// Whether this side can still leave one. The server decides in the end.
  bool canReview({required bool selling, required DateTime now}) =>
      step == OrderStep.delivered &&
      !onHold &&
      !refunded &&
      deliveredAt != null &&
      now.difference(deliveredAt!).inDays < 90 &&
      !reviewed.contains(selling ? 'seller' : 'buyer');

  int get totalPence => itemsPence + feePence + deliveryPence;

  String get title => switch (items) {
        [] => 'Order $number',
        [final only] => only.name,
        [final first, ...final rest] => '${first.name} and ${rest.length} more',
      };

  bool get isCollected => delivery?.method == DeliveryMethod.collection;

  /// Whether the seller brings it.
  bool get isLocal => delivery?.method == DeliveryMethod.local;

  /// Whether only the buyer can say that they have it.
  bool get buyerConfirms =>
      delivery?.method == DeliveryMethod.courier || delivery?.method == DeliveryMethod.collection;
  bool get isToLocker => delivery?.method == DeliveryMethod.inpost;

  /// Nothing may be sent while the buyer's bank could take the money back. The
  /// server refuses it too. What is already on its way carries on.
  bool get waitsForBank =>
      bankIsChecking && step != OrderStep.cancelled && step.rank < OrderStep.onTheWay.rank;

  String status({required bool selling}) => switch (step) {
        _ when waitsForBank => selling ? 'On hold. Do not send it' : 'On hold while your bank checks',
        OrderStep.paid when isCollected =>
          selling ? 'Agree a time with the buyer' : 'Agree a time with the seller',
        OrderStep.paid => selling ? 'Ready for you to send' : 'Waiting for the seller to send it',
        OrderStep.ready => selling ? 'Ready for you to deliver' : 'Ready to be delivered',
        OrderStep.attempted => 'Delivery attempted',
        OrderStep.arrived when isCollected =>
          selling ? 'Waiting for the buyer to agree' : 'Do you have it?',
        OrderStep.arrived => selling ? 'You have arrived' : 'Your delivery is here',
        OrderStep.onTheWay => 'On the way',
        OrderStep.atLocker => selling ? 'In the buyer\u2019s locker' : 'Ready in your locker',
        OrderStep.delivered when isDigital => selling ? 'Sold' : 'Yours',
        OrderStep.delivered => isToLocker ? 'Collected' : 'Delivered',
        OrderStep.cancelled => 'Cancelled',
      };
}

/// A column in the middle of a computer screen, and the full width of a phone.
EdgeInsets pagePadding(BuildContext context) {
  final side = math.max(16.0, (MediaQuery.sizeOf(context).width - 560) / 2);
  return EdgeInsets.fromLTRB(side, 12, side, 32);
}

/// What someone bought and sold.
class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key, this.watch = _mine}) : onTheWay = false;

  /// Only what is on its way now.
  const OrdersPage.onTheWay({super.key, this.watch = _mine}) : onTheWay = true;

  final bool onTheWay;

  final Stream<List<Order>> Function({required bool selling}) watch;

  static Stream<List<Order>> _mine({required bool selling}) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return Stream.value(const []);
    return FirebaseFirestore.instance
        .collection('orders')
        .where(selling ? 'sellerId' : 'buyerId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .map((list) => [for (final doc in list.docs) Order.read(doc.data(), id: doc.id)]);
  }

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.onTheWay ? 'Live tracking' : 'Orders'),
            bottom: TabBar(
              tabs: [
                Tab(text: widget.onTheWay ? 'Coming to you' : 'Bought'),
                Tab(text: widget.onTheWay ? 'Going out' : 'Sold'),
              ],
            ),
          ),
          body: TabBarView(
            children: [
              _OrderList(watch: widget.watch, selling: false, onTheWay: widget.onTheWay),
              _OrderList(watch: widget.watch, selling: true, onTheWay: widget.onTheWay),
            ],
          ),
        ),
      );
}

class _OrderList extends StatefulWidget {
  const _OrderList({required this.watch, required this.selling, required this.onTheWay});

  final Stream<List<Order>> Function({required bool selling}) watch;
  final bool selling;
  final bool onTheWay;

  @override
  State<_OrderList> createState() => _OrderListState();
}

class _OrderListState extends State<_OrderList> {
  late final _orders = widget.watch(selling: widget.selling);

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: _orders,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('Could not load orders: ${snapshot.error}');
            return const EmptyState(
              title: 'Your orders could not be loaded',
              message: 'Check your connection, then open this again.',
            );
          }
          final all = snapshot.data;
          if (all == null) return const Center(child: OrbitLoader(size: 48));
          final orders = !widget.onTheWay
              ? all
              : [
                  for (final order in all)
                    if (const {OrderStep.onTheWay, OrderStep.atLocker, OrderStep.arrived}
                        .contains(order.step))
                      order,
                ];
          if (orders.isEmpty) {
            return EmptyState(
              title: 'Nothing here yet',
              message: switch ((widget.onTheWay, widget.selling)) {
                (true, true) => 'What you send will be here until it arrives.',
                (true, false) => 'Deliveries on their way to you will be here.',
                (false, true) => 'What people buy from you will be here.',
                (false, false) => 'What you buy will be here.',
              },
            );
          }
          return ListView.separated(
            itemCount: orders.length,
            separatorBuilder: (_, __) => const Divider(indent: 88),
            itemBuilder: (context, index) {
              final order = orders[index];
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: _ItemPhoto(order.items.firstOrNull?.photo),
                title: Text(order.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(order.status(selling: widget.selling)),
                trailing: Text(
                  pounds(widget.selling ? order.sellerPence : order.totalPence),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => OrderPage(order: order, selling: widget.selling),
                  ),
                ),
              );
            },
          );
        },
      );
}

class _ItemPhoto extends StatelessWidget {
  const _ItemPhoto(this.url);

  final String? url;

  @override
  Widget build(BuildContext context) {
    final blank = ColoredBox(color: Theme.of(context).colorScheme.surfaceContainer);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: SizedBox.square(
        dimension: 56,
        child: url == null
            ? blank
            : Image(
                image: networkPhoto(url!, width: 168),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => blank,
              ),
      ),
    );
  }
}

/// One order, which follows what happens to it. The address is only shown:
/// nobody can change it.
class OrderPage extends StatefulWidget {
  const OrderPage({
    super.key,
    required this.order,
    required this.selling,
    this.watch = _live,
    this.send = Server.markSent,
    this.cancel = Server.cancelOrder,
    this.track = Server.trackOrder,
    this.step = Server.localStep,
    this.watchSecret = DeliverySecret.watch,
    this.watchLive = LivePosition.watch,
  });

  final Order order;
  final bool selling;
  final Stream<Order> Function(String id) watch;
  final Future<void> Function(String id, {String? trackingUrl}) send;
  final Future<void> Function(String id, String reason) cancel;
  final Future<void> Function(String id) track;
  final LocalStep step;
  final Stream<DeliverySecret?> Function(String orderId) watchSecret;
  final Stream<LivePosition?> Function(String orderId) watchLive;

  static Stream<Order> _live(String id) => FirebaseFirestore.instance
      .collection('orders')
      .doc(id)
      .snapshots()
      .where((doc) => doc.exists)
      .map((doc) => Order.read(doc.data()!, id: doc.id));

  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  final _link = TextEditingController();
  late final StreamSubscription<Order> _changes;
  late final AppLifecycleListener _app;

  late Order order = widget.order;
  bool _busy = false;
  String? _error;

  bool get selling => widget.selling;

  bool get _canCancel => switch (order.step) {
        _ when order.bankIsChecking => false,
        OrderStep.paid || OrderStep.ready => true,
        OrderStep.onTheWay ||
        OrderStep.atLocker ||
        OrderStep.arrived ||
        OrderStep.attempted =>
          selling,
        OrderStep.delivered || OrderStep.cancelled => false,
      };

  String get _explained {
    final step = order.step;
    if (step == OrderStep.cancelled && order.cancelledByBank) {
      return selling
          ? 'The buyer\u2019s bank gave them their money back. Do not send this.'
          : 'Your bank gave you your money back.';
    }
    if (step == OrderStep.cancelled) {
      final who = order.cancelledByMarzNet
          ? 'MarzNet settled this with a refund.'
          : order.cancelledBySeller == selling
          ? 'You cancelled this.'
          : selling
              ? 'The buyer cancelled this. Do not send it.'
              : 'The seller cancelled this.';
      final money = pounds(order.totalPence);
      return [
        who,
        if (order.cancelReason.isNotEmpty) '\u201c${order.cancelReason}\u201d',
        if (!selling)
          order.refunded
              ? '$money has gone back to the way you paid. It can take up to 10 days to show.'
              : '$money is going back to the way you paid.',
      ].join(' ');
    }
    if (order.hasProblem) {
      return 'A problem was reported. The money for this order is on hold until it is settled.';
    }
    if (order.bankIsChecking) {
      return selling
          ? 'The buyer asked their bank about this payment. Your money is on hold while MarzNet '
              'answers the bank, which can take up to three months.'
              '${order.waitsForBank ? ' You can send this only if the bank agrees with you.' : ''}'
          : 'Your bank is checking this payment. It will tell you what it decides.';
    }
    if (step == OrderStep.attempted) {
      final again = order.nextTry;
      final when = again == null ? null : DateFormat('EEEE d MMMM').format(again);
      return selling
          ? (when == null ? 'Agree another day with the buyer.' : 'You said you would try on $when.')
          : (when == null
              ? 'It could not be handed over. Message the seller to agree another day.'
              : 'It could not be handed over. The seller will try again on $when.');
    }
    if (!selling && step == OrderStep.atLocker) {
      return 'InPost has sent you the code by text and email. You have 3 days to collect it.';
    }
    if (selling) {
      return switch (order.money) {
        'released' => 'Your money joins your next Friday payment. See it in Settings, under Earnings.',
        'paying' || 'paid' => 'Your money is in a payment. See it in Settings, under Earnings.',
        _ when order.isDigital && step == OrderStep.delivered =>
          'Your money is held for 14 days, unless the buyer reports a problem. Then it joins your '
              'next Friday payment.',
        _ when step == OrderStep.delivered =>
          'Your money is released 48 hours after delivery, unless the buyer reports a problem.',
        _ => 'Your money is released after the buyer has the order.',
      };
    }
    if (order.isDigital) {
      return kIsWeb
          ? 'Its files and licence are under \u201cMusic you bought\u201d, in the menu on your profile.'
          : 'Its files and licence are in the MarzNet web app, under \u201cMusic you bought\u201d.';
    }
    return step == OrderStep.delivered
        ? 'If something is wrong, report it within 48 hours of delivery.'
        : 'The seller is paid only after you have your order.';
  }

  @override
  void initState() {
    super.initState();
    _changes = widget.watch(order.id).listen(
      (now) => setState(() => order = now),
      onError: (Object e) => debugPrint('Could not follow an order: $e'),
    );
    _app = AppLifecycleListener(onResume: _track);
    _track();
  }

  @override
  void dispose() {
    _changes.cancel();
    _app.dispose();
    _link.dispose();
    super.dispose();
  }

  /// Any news shows by itself, as the order changes.
  Future<void> _track() async {
    if (order.handover == null) return;
    try {
      await widget.track(order.id);
    } catch (e) {
      debugPrint('Could not ask where an order is: $e');
    }
  }

  Future<void> _do(Future<void> Function() what) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await what();
    } catch (e) {
      debugPrint('Could not change an order: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'That did not work. Please try again.');
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _send() {
    FocusScope.of(context).unfocus();
    final link = _link.text.trim();
    return _do(() => widget.send(order.id, trackingUrl: link.isEmpty ? null : link));
  }

  Future<void> _cancel() async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _CancelDialog(order: order, selling: selling),
    );
    if (reason != null && mounted) await _do(() => widget.cancel(order.id, reason));
  }

  Future<void> _review() async {
    final messenger = ScaffoldMessenger.of(context);
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LeaveReviewPage(
          orderId: order.id,
          about: selling ? ReviewRole.buyer : ReviewRole.seller,
        ),
      ),
    );
    if (sent == true) {
      messenger.showSnackBar(const SnackBar(content: Text('Thank you for your review.')));
    }
  }

  Future<void> _haveIt() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Do you have your order?'),
        content: const Text(
          'Say yes only once it is in your hands and you have looked at it. The seller is paid 48 '
          'hours later, unless you report a problem.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not yet')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes, I have it'),
          ),
        ],
      ),
    );
    if (sure == true && mounted) await _do(() => widget.step('haveIt', order.id));
  }

  Future<void> _answer() async {
    final words = await showDialog<String>(
      context: context,
      builder: (_) => const ProblemDialog(answering: true),
    );
    if (words != null && mounted) {
      await _do(() => widget.step('answerProblem', order.id, {'words': words}));
    }
  }

  Future<void> _report() async {
    final words = await showDialog<String>(context: context, builder: (_) => const ProblemDialog());
    if (words != null && mounted) {
      await _do(() => widget.step('reportProblem', order.id, {'words': words}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    Widget heading(String words) => Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 6),
          child: Semantics(
            header: true,
            child: Text(words, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
        );
    Widget line(String label, String value, {bool strong = false}) {
      final style = TextStyle(fontSize: 16, fontWeight: strong ? FontWeight.w700 : null);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(label, style: style)),
              const SizedBox(width: 12),
              Text(value, style: style),
            ],
          ),
        ),
      );
    }

    final delivery = order.delivery;
    final step = order.step;
    final to = order.deliverTo;
    return Scaffold(
      appBar: AppBar(title: Text('Order ${order.number}')),
      body: ListView(
        padding: pagePadding(context),
        children: [
          Text(
            order.status(selling: selling),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          if (order.bankIsChecking && step != OrderStep.cancelled)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: Icon(Icons.pause_circle_outline, color: scheme.onErrorContainer)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _explained,
                      style: TextStyle(fontSize: 16, height: 1.45, color: scheme.onErrorContainer),
                    ),
                  ),
                ],
              ),
            )
          else
            Text(_explained, style: quiet),
          if (order.hasProblem) ...[
            const SizedBox(height: 12),
            Text(
              '${order.problemBySeller == selling ? 'You' : selling ? 'The buyer' : 'The seller'} '
              'said: \u201c${order.problemWords}\u201d',
              style: const TextStyle(fontSize: 16, height: 1.45),
            ),
            if (order.problemAnswer case final answer?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${order.problemBySeller != selling ? 'You' : selling ? 'The buyer' : 'The seller'} '
                  'answered: \u201c$answer\u201d',
                  style: const TextStyle(fontSize: 16, height: 1.45),
                ),
              )
            else if (order.problemBySeller != selling)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OutlinedButton(
                  onPressed: _busy ? null : _answer,
                  child: const Text('Give your side'),
                ),
              ),
          ],
          if (order.canReview(selling: selling, now: DateTime.now()))
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: PrimaryButton(
                label: selling ? 'Review the buyer' : 'Review the seller',
                onPressed: _busy ? null : _review,
              ),
            ),
          if (!selling && order.buyerConfirms && !order.hasProblem && step.rank >= 0 && step != OrderStep.delivered)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: PrimaryButton(label: 'I have it', busy: _busy, onPressed: _haveIt),
            ),
          if (selling && order.isCollected && step == OrderStep.paid && !order.waitsForBank) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _busy ? null : () => _do(() => widget.step('markCollected', order.id)),
              child: const Text('The buyer has collected it'),
            ),
            const SizedBox(height: 6),
            Text('Press this at the handover. The buyer is asked to agree.', style: quiet),
          ],
          // Sellers follow their driver, and see their own position in the app they drive with.
          if (order.isLocal && step == OrderStep.onTheWay && (!selling || order.driver != null))
            LiveDelivery(
              orderId: order.id,
              who: order.driver?.name ?? 'The seller',
              watch: widget.watchLive,
            ),
          if (order.isLocal && !selling && step.rank >= OrderStep.onTheWay.rank && step != OrderStep.delivered)
            DeliveryProof(orderId: order.id, watch: widget.watchSecret, step: widget.step),
          if (step != OrderStep.cancelled && !order.isDigital) _Progress(order: order),
          if (order.at case final at?)
            Text('Ordered ${DateFormat('EEEE d MMMM').format(at)}', style: quiet),
          const SizedBox(height: 16),
          for (final item in order.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  _ItemPhoto(item.photo),
                  const SizedBox(width: 12),
                  Expanded(child: Text(item.name, style: const TextStyle(fontSize: 16))),
                  const SizedBox(width: 12),
                  Text(pounds(item.pence), style: const TextStyle(fontSize: 16)),
                ],
              ),
            ),
          if (!order.isDigital) heading('Delivery'),
          if (delivery != null) ...[
            Text(delivery.label, style: const TextStyle(fontSize: 16)),
            Text(delivery.when, style: quiet),
          ],
          if (to != null) ...[
            const SizedBox(height: 10),
            Text(to.name, style: const TextStyle(fontSize: 16)),
            Text(to.place, style: const TextStyle(fontSize: 16, height: 1.4)),
            if (to.note.isNotEmpty) Text(to.note, style: quiet),
          ],
          if (order.locker case final locker?) ...[
            const SizedBox(height: 10),
            Text(locker.name, style: const TextStyle(fontSize: 16)),
            Text(locker.place, style: const TextStyle(fontSize: 16, height: 1.4)),
          ],
          if (step.rank >= OrderStep.onTheWay.rank) ...[
            if (order.trackingNumber case final number?)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SelectableText('Tracking number: $number', style: quiet),
              ),
            if (order.trackingUrl case final url?)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication),
                  // A seller can give this link, so say where it goes.
                  child: Text('Track it on ${url.host}'),
                ),
              ),
          ],
          if (order.driver case Driver(connected: true, :final name?) when step != OrderStep.cancelled)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                step == OrderStep.delivered ? '$name delivered this' : '$name is delivering this',
                style: const TextStyle(fontSize: 16),
              ),
            ),
          if (order.photos.isNotEmpty) DeliveryPhotos(orderId: order.id, photos: order.photos),
          if (order.isLocal &&
              selling &&
              step.rank >= 0 &&
              step != OrderStep.delivered &&
              !order.waitsForBank)
            DeliverOrder(order: order, step: widget.step),
          if (selling &&
              step == OrderStep.paid &&
              !order.waitsForBank &&
              delivery != null &&
              !order.isLocal &&
              !order.isCollected) ...[
            heading('Send it'),
            if (delivery.method.isLive)
              SendParcel(
                orderId: order.id,
                method: delivery.method,
                handover: order.handover,
                trackingNumber: order.trackingNumber,
              ),
            if (delivery.method == DeliveryMethod.courier)
              WordsField(
                label: 'Tracking link, if you have one',
                controller: _link,
                limit: 500,
                keyboardType: TextInputType.url,
              ),
            const SizedBox(height: 12),
            if (!delivery.method.isLive || order.handover != null) ...[
              Text(
                'Press this once you have handed it over. The buyer is told straight away.',
                style: quiet,
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy ? null : _send,
                child: const Text('Mark as on the way'),
              ),
            ],
          ],
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: quiet.copyWith(color: scheme.error)),
              ),
            ),
          heading(
            selling
                ? (step == OrderStep.cancelled ? 'You would have received' : 'You receive')
                : 'You paid',
          ),
          if (selling) ...[
            line('Items', pounds(order.itemsPence)),
            if (order.sellerPence > order.itemsPence)
              line('For delivery', pounds(order.sellerPence - order.itemsPence)),
            line('Total', pounds(order.sellerPence), strong: true),
          ] else ...[
            line('Items', pounds(order.itemsPence)),
            line('Buyer fee', pounds(order.feePence - order.smallPence)),
            if (order.smallPence > 0) line('Small order fee', pounds(order.smallPence)),
            line('Delivery', order.deliveryPence == 0 ? 'Free' : pounds(order.deliveryPence)),
            line('Total', pounds(order.totalPence), strong: true),
          ],
          const SizedBox(height: 24),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatPage(otherUserId: selling ? order.buyerId : order.sellerId),
              ),
            ),
            child: Text(selling ? 'Message the buyer' : 'Message the seller'),
          ),
          if (!order.hasProblem && (step.rank >= OrderStep.onTheWay.rank || step == OrderStep.attempted))
            TextButton(
              onPressed: _busy ? null : _report,
              child: const Text('Report a problem'),
            ),
          if (_canCancel)
            TextButton(
              onPressed: _busy ? null : _cancel,
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              child: const Text('Cancel this order'),
            ),
        ],
      ),
    );
  }
}

/// Makes sure, and asks why. Returns the reason, which can be empty.
class _CancelDialog extends StatefulWidget {
  const _CancelDialog({required this.order, required this.selling});

  final Order order;
  final bool selling;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final money = pounds(widget.order.totalPence);
    return AlertDialog(
      title: const Text('Cancel this order?'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            !widget.selling
                ? 'You get $money back, to the way you paid.'
                : widget.order.step.rank < OrderStep.onTheWay.rank
                    ? 'The buyer gets $money back, and you are not paid. The item stays off sale '
                        'until you put it back.'
                    : 'You have already sent this. The buyer gets $money back and you are not paid, '
                        'even if the parcel still reaches them.',
          ),
          if (widget.selling)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'You cover what Stripe charged for the payment, about 1.5% plus 20p. It comes off '
                'your next payment.',
              ),
            ),
          const SizedBox(height: 16),
          WordsField(
            label: widget.selling ? 'Tell the buyer why' : 'Tell the seller why, if you like',
            controller: _reason,
            limit: 200,
            lines: 2,
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep it')),
        TextButton(
          onPressed: () => Navigator.pop(context, _reason.text.trim()),
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: const Text('Cancel order'),
        ),
      ],
    );
  }
}

/// Every step an order goes through, and how far it is.
class _Progress extends StatelessWidget {
  const _Progress({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final steps = [
      (OrderStep.paid, 'Paid'),
      if (order.isLocal) (OrderStep.ready, 'Ready'),
      if (!order.isCollected) (OrderStep.onTheWay, 'On the way'),
      if (order.isLocal) (OrderStep.arrived, 'Arrived'),
      if (order.isToLocker) (OrderStep.atLocker, 'In the locker'),
      (OrderStep.delivered, order.isToLocker || order.isCollected ? 'Collected' : 'Delivered'),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (step, label) in steps)
            Semantics(
              label: '$label, ${step.rank <= order.step.rank ? 'done' : 'not yet'}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      step.rank <= order.step.rank
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 20,
                      color: step.rank <= order.step.rank ? scheme.primary : scheme.outline,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: step == order.step ? FontWeight.w700 : null,
                          color: step.rank <= order.step.rank ? null : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (order.step != OrderStep.paid && order.news != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 30),
              child: Text(
                'Latest from the carrier: ${order.news}',
                style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shown once a payment went through.
class OrderPlacedPage extends StatelessWidget {
  const OrderPlacedPage({super.key, this.orders = 1});

  final int orders;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              children: [
                Expanded(
                  child: EmptyState(
                    title: orders == 1 ? 'Order confirmed' : '$orders orders confirmed',
                    message: '${orders == 1 ? 'The seller has' : 'The sellers have'} been told. '
                        'They are paid only after you have your order.',
                  ),
                ),
                PrimaryButton(
                  label: orders == 1 ? 'See your order' : 'See your orders',
                  onPressed: () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute<void>(builder: (_) => const OrdersPage()),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
