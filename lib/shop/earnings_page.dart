import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/open_order.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:share_plus/share_plus.dart';

/// Something taken off a payment: what Stripe charged for an order that failed.
typedef Cost = ({String orderId, String number, String name, bool isDispute, int pence});

typedef PaidOrder = ({String orderId, String number, String name, int pence});

/// One payment to a seller's bank, which is also their invoice. Only the
/// server writes these.
class Payment {
  const Payment({
    required this.number,
    required this.lines,
    required this.ordersPence,
    required this.feePence,
    required this.totalPence,
    required this.month,
    required this.state,
    required this.madeAt,
    this.sentAt,
    this.arrivesAt,
    this.bankEnding,
    this.isClearing = false,
    this.costs = const [],
  });

  factory Payment.read(Map<String, dynamic> data) {
    int pence(Object? value) => value is num ? value.toInt() : 0;
    DateTime? date(Object? value) => value is Timestamp ? value.toDate() : null;
    final lines = data['lines'];
    return Payment(
      number: '${data['number']}',
      lines: [
        if (lines is List)
          for (final line in lines.whereType<Map<Object?, Object?>>())
            (
              orderId: '${line['orderId']}',
              number: '${line['number']}',
              name: '${line['name']}',
              pence: pence(line['pence']),
            ),
      ],
      ordersPence: pence(data['ordersPence']),
      feePence: pence(data['feePence']),
      totalPence: pence(data['totalPence']),
      month: '${data['month']}',
      state: '${data['state']}',
      madeAt: date(data['createdAt']) ?? DateTime.now(),
      sentAt: date(data['sentAt']),
      arrivesAt: date(data['arrivesAt']),
      bankEnding: data['bankEnding'] is String ? data['bankEnding'] as String : null,
      isClearing: data['clearing'] == true,
      costs: [
        if (data['charges'] case final List<Object?> charges)
          for (final one in charges.whereType<Map<Object?, Object?>>()) readCost(one, pence(one['pence'])),
      ],
    );
  }

  static Cost readCost(Map<Object?, Object?> data, int pence) => (
        orderId: '${data['orderId']}',
        number: '${data['number']}',
        name: '${data['name']}',
        isDispute: data['kind'] == 'dispute',
        pence: pence,
      );

  /// What the signed-in seller still has to cover.
  static Stream<List<Cost>> watchOwed() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return Stream.value(const []);
    return FirebaseFirestore.instance
        .collection('sellerCharges')
        .where('sellerId', isEqualTo: uid)
        .where('state', isEqualTo: 'due')
        .limit(50)
        .snapshots()
        .map(
          (list) => [
            for (final doc in list.docs)
              readCost(doc.data(), (doc.data()['left'] as num?)?.toInt() ?? 0),
          ],
        );
  }

  static Stream<List<Payment>> watch() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return Stream.value(const []);
    return FirebaseFirestore.instance
        .collection('payouts')
        .where('sellerId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .map((list) => [for (final doc in list.docs) Payment.read(doc.data())]);
  }

  final String number;
  final List<PaidOrder> lines;
  final int ordersPence;

  /// MarzNet's monthly charge, or nothing after the first payment in a month.
  final int feePence;
  final int totalPence;

  /// Such as "December 2026".
  final String month;
  final String state;
  final DateTime madeAt;
  final DateTime? sentAt;
  final DateTime? arrivesAt;
  final String? bankEnding;

  /// Buyers' card payments have not reached Stripe yet.
  final bool isClearing;

  /// Stripe's costs for orders that this seller caused to fail.
  final List<Cost> costs;

  String get status {
    final due = arrivesAt;
    return switch (state) {
      'arrived' => 'In your bank',
      'sent' when due != null => 'On its way, due ${DateFormat('EEE d MMM').format(due)}',
      'sent' => 'On its way',
      'failed' => 'Did not go through',
      _ when isClearing => 'Waiting for card payments to clear',
      _ => 'Being sent',
    };
  }

  /// The invoice in words, to keep or send on.
  String get asText => [
        'MarzNet invoice $number',
        'Date: ${DateFormat('d MMMM yyyy').format(madeAt)}',
        '',
        for (final line in lines) 'Order ${line.number}, ${line.name}: ${pounds(line.pence)}',
        '',
        'Your sales: ${pounds(ordersPence)}',
        if (feePence > 0) 'Monthly payment charge, $month: -${pounds(feePence)}',
        for (final cost in costs) '${costLabel(cost)}, order ${cost.number}: -${pounds(cost.pence)}',
        'Commission: ${pounds(0)}',
        'Sent to your bank: ${pounds(totalPence)}',
        if (bankEnding != null) 'Bank account ending $bankEnding',
      ].join('\n');
}

String costLabel(Cost cost) => cost.isDispute ? 'Lost bank dispute' : 'Refund cost';

/// The Friday that comes next, or today until the payments go out.
DateTime nextPayday(DateTime now) {
  final days = (DateTime.friday - now.weekday) % 7;
  return DateTime(now.year, now.month, now.day + (days == 0 && now.hour >= 9 ? 7 : days));
}

/// What a seller has made, and where that money is.
class EarningsPage extends StatefulWidget {
  const EarningsPage({
    super.key,
    this.sales = _sales,
    this.payments = Payment.watch,
    this.owed = Payment.watchOwed,
    this.clock = DateTime.now,
  });

  final Stream<List<Order>> Function() sales;
  final Stream<List<Payment>> Function() payments;
  final Stream<List<Cost>> Function() owed;
  final DateTime Function() clock;

  static Stream<List<Order>> _sales() => const OrdersPage().watch(selling: true);

  @override
  State<EarningsPage> createState() => _EarningsPageState();
}

class _EarningsPageState extends State<EarningsPage> {
  late final _sales = widget.sales();
  late final _payments = widget.payments();
  late final _owed = widget.owed();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Earnings')),
        body: StreamBuilder(
          stream: _sales,
          builder: (context, sales) => StreamBuilder(
            stream: _payments,
            builder: (context, payments) {
              if (sales.hasError || payments.hasError) {
                debugPrint('Could not load earnings: ${sales.error ?? payments.error}');
                return const EmptyState(
                  title: 'Your earnings could not be loaded',
                  message: 'Check your connection, then open this again.',
                );
              }
              if (!sales.hasData || !payments.hasData) {
                return const Center(child: OrbitLoader(size: 48));
              }
              return _all(sales.data!, payments.data!);
            },
          ),
        ),
      );

  Widget _all(List<Order> sales, List<Payment> payments) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    int sum(bool Function(Order order) which) =>
        sales.where(which).fold(0, (total, order) => total + order.sellerPence);
    final live = sales.where((order) => order.step != OrderStep.cancelled).toList();
    final ready = sum((order) => !order.onHold && order.money == 'released');
    final held = sum((order) => order.onHold);
    final waiting = live
        .where((order) => !order.onHold && (order.money == null || order.money == 'moving'))
        .fold(0, (total, order) => total + order.sellerPence);
    final fees = Fees.current;
    Widget amount(String label, String note, int pence) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      Text(note, style: quiet.copyWith(fontSize: 14)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  pounds(pence),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        );
    return ListView(
      padding: pagePadding(context),
      children: [
        Text('Ready to be paid', style: quiet),
        Text(pounds(ready), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          ready == 0
              ? 'MarzNet pays you every Friday, 48 hours or more after each delivery.'
              : ready < Payout.leastPence
                  ? 'Payments start at ${pounds(Payout.leastPence)}. This waits for your next sale, '
                      'for 60 days at most.'
                  : 'Goes to your bank on '
                      '${DateFormat('EEEE d MMMM').format(nextPayday(widget.clock()))}.',
          style: quiet,
        ),
        const SizedBox(height: 16),
        amount('Waiting', 'Until 48 hours after the buyer has the order', waiting),
        if (held > 0) amount('On hold', 'While a problem or a bank dispute is settled', held),
        StreamBuilder(
          stream: _owed,
          builder: (context, owed) {
            if (owed.hasError) debugPrint('Could not load costs: ${owed.error}');
            final costs = owed.data ?? const <Cost>[];
            if (costs.isEmpty) return const SizedBox();
            return amount(
              'To cover',
              [for (final cost in costs) '${costLabel(cost)}: ${cost.name}'].join('\n') +
                  '\nComes off your next payment',
              costs.fold(0, (total, cost) => total + cost.pence),
            );
          },
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Text(sellerFeeWords(fees), style: const TextStyle(fontSize: 15, height: 1.45)),
        ),
        const SizedBox(height: 24),
        Semantics(
          header: true,
          child: const Text(
            'Payments and invoices',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        if (payments.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Your first payment will be here.', style: quiet),
          ),
        for (final payment in payments)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              pounds(payment.totalPence),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              payment.status,
              style: payment.state == 'failed' ? TextStyle(color: scheme.error) : null,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(DateFormat('d MMM').format(payment.madeAt), style: quiet),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => InvoicePage(payment: payment)),
            ),
          ),
      ],
    );
  }
}

/// The rules for payments, as the server has them in functions/src/money.ts.
abstract final class Payout {
  static const leastPence = 500;
}

/// What selling costs, in words that show before and after signing up.
String sellerFeeWords(Fees fees) => fees.payoutPence == 0
    ? 'No commission. You get your full price.'
    : 'No commission. You get your full price, less one ${pounds(fees.payoutPence)} charge in any '
        'month MarzNet pays you. It comes off your first payment that month.';

/// What a seller agrees to. When these change, so does `sellerTerms` in
/// functions/src/charges.ts, and everyone is asked again.
List<String> sellerRules(Fees fees) => [
      sellerFeeWords(fees),
      'Buyers always get a full refund. If you cancel an order, or MarzNet settles a problem in the '
          'buyer\u2019s favour, you cover what Stripe charged for the card payment. That is about '
          '1.5% plus 20p of what they paid.',
      'If you never send an order and the buyer\u2019s bank takes the money back, you also cover '
          'Stripe\u2019s dispute fee, which is \u00a320.',
      'These costs come off your next payment, and each one is on your invoice.',
    ];

class SellerRules extends StatelessWidget {
  const SellerRules({super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: const Text(
              'Rules for sellers',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
          for (final rule in sellerRules(Fees.current))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ExcludeSemantics(child: Text('\u2022  ', style: TextStyle(fontSize: 15, height: 1.45))),
                  Expanded(child: Text(rule, style: const TextStyle(fontSize: 15, height: 1.45))),
                ],
              ),
            ),
        ],
      );
}

/// One payment, order by order.
class InvoicePage extends StatelessWidget {
  const InvoicePage({super.key, required this.payment, this.open = openOrder, this.share = _share});

  final Payment payment;
  final void Function(BuildContext context, String orderId) open;
  final Future<void> Function(BuildContext context, String words) share;

  static Future<void> _share(BuildContext context, String words) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: words,
        sharePositionOrigin:
            box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    Widget line(String label, String value, {bool strong = false, String? note}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(fontSize: 16, fontWeight: strong ? FontWeight.w700 : null),
                      ),
                      if (note != null) Text(note, style: quiet.copyWith(fontSize: 14)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  value,
                  style: TextStyle(fontSize: 16, fontWeight: strong ? FontWeight.w700 : null),
                ),
              ],
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Invoice')),
      body: ListView(
        padding: pagePadding(context),
        children: [
          SelectableText(
            payment.number,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text('From MarzNet, ${DateFormat('d MMMM yyyy').format(payment.madeAt)}', style: quiet),
          Text(
            payment.status,
            style: payment.state == 'failed' ? quiet.copyWith(color: scheme.error) : quiet,
          ),
          if (payment.state == 'failed')
            Text(
              'Open Sell on MarzNet in your menu to check your bank details with Stripe. MarzNet tries '
              'again on Friday.',
              style: quiet,
            ),
          const SizedBox(height: 16),
          for (final order in payment.lines)
            InkWell(
              onTap: () => open(context, order.orderId),
              child: line(order.name, pounds(order.pence), note: 'Order ${order.number}'),
            ),
          const Divider(height: 24),
          line('Your sales', pounds(payment.ordersPence)),
          for (final cost in payment.costs)
            line(
              costLabel(cost),
              '-${pounds(cost.pence)}',
              note: '${cost.name}, order ${cost.number}. What Stripe charged.',
            ),
          line('Commission', pounds(0)),
          if (payment.feePence > 0)
            line(
              'Monthly payment charge',
              '-${pounds(payment.feePence)}',
              note: 'Once in ${payment.month}, from your first payment',
            ),
          line(
            'Sent to your bank',
            pounds(payment.totalPence),
            strong: true,
            note: payment.bankEnding == null ? null : 'Account ending ${payment.bankEnding}',
          ),
          const SizedBox(height: 24),
          Builder(
            builder: (context) => OutlinedButton(
              onPressed: () => share(context, payment.asText),
              child: const Text('Share this invoice'),
            ),
          ),
        ],
      ),
    );
  }
}
