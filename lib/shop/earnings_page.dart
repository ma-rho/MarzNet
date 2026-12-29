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
        'Commission: ${pounds(0)}',
        'Sent to your bank: ${pounds(totalPence)}',
        if (bankEnding != null) 'Bank account ending $bankEnding',
      ].join('\n');
}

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
    this.clock = DateTime.now,
  });

  final Stream<List<Order>> Function() sales;
  final Stream<List<Payment>> Function() payments;
  final DateTime Function() clock;

  static Stream<List<Order>> _sales() => const OrdersPage().watch(selling: true);

  @override
  State<EarningsPage> createState() => _EarningsPageState();
}

class _EarningsPageState extends State<EarningsPage> {
  late final _sales = widget.sales();
  late final _payments = widget.payments();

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
              'Open Settings, then Selling, to check your bank details with Stripe. MarzNet tries '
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
