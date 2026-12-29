import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/local_delivery.dart';
import 'package:myapp/shop/orders_page.dart' show pagePadding;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// Whether this person is one of MarzNet's staff. The server checks again.
Future<bool> isStaff() async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return false;
  try {
    return (await FirebaseFirestore.instance.doc('staff/$uid').get()).exists;
  } catch (e) {
    debugPrint('Could not check for staff: $e');
    return false;
  }
}

/// A problem with an order, as staff see it. It has no address.
class Case {
  const Case({
    required this.orderId,
    required this.number,
    required this.name,
    required this.status,
    required this.buyer,
    required this.seller,
    required this.byBuyer,
    required this.words,
    required this.totalPence,
    required this.sellerPence,
    required this.events,
    this.answer,
    this.at,
    this.photos = const [],
    this.canDecide = true,
    this.bankReason,
    this.answerBy,
  });

  factory Case.read(Map<Object?, Object?> data) {
    DateTime? date(Object? value) => DateTime.tryParse('$value')?.toLocal();
    final events = data['events'];
    final photos = data['photos'];
    final bank = data['bank'];
    return Case(
      orderId: '${data['orderId']}',
      number: '${data['number']}',
      name: '${data['name']}',
      status: '${data['status']}'.replaceAll('_', ' '),
      buyer: '${data['buyer']}',
      seller: '${data['seller']}',
      byBuyer: data['by'] == 'buyer',
      words: data['words'] is String ? data['words']! as String : '',
      canDecide: data['canDecide'] != false,
      bankReason: bank is Map ? '${bank['reason'] ?? 'not given'}'.replaceAll('_', ' ') : null,
      answerBy: bank is Map ? date(bank['answerBy']) : null,
      answer: data['answer'] is String ? data['answer']! as String : null,
      totalPence: (data['totalPence'] as num?)?.toInt() ?? 0,
      sellerPence: (data['sellerPence'] as num?)?.toInt() ?? 0,
      at: date(data['at']),
      photos: [if (photos is List) for (final one in photos) '$one'],
      events: [
        if (events is List)
          for (final event in events.whereType<Map<Object?, Object?>>())
            (what: '${event['what']}'.replaceAll('_', ' '), by: '${event['by']}', at: date(event['at'])),
      ],
    );
  }

  final String orderId;
  final String number;
  final String name;
  final String status;
  final String buyer;
  final String seller;

  /// Whether the buyer reported it, rather than the seller.
  final bool byBuyer;
  final String words;
  final String? answer;
  final int totalPence;
  final int sellerPence;
  final DateTime? at;
  final List<String> photos;

  /// Whether staff can settle it here, rather than the buyer's bank.
  final bool canDecide;

  /// Why the bank is checking the payment, or null when it is not.
  final String? bankReason;
  final DateTime? answerBy;
  final List<({String what, String by, DateTime? at})> events;
}

typedef Decide = Future<void> Function(
  String orderId,
  String outcome,
  String words, {
  bool sellerPays,
});

/// Problems that wait for MarzNet's staff, oldest first.
class CasesPage extends StatefulWidget {
  const CasesPage({super.key, this.load = Server.staffCases, this.decide = Server.decideCase});

  final Future<List<Case>> Function() load;
  final Decide decide;

  @override
  State<CasesPage> createState() => _CasesPageState();
}

class _CasesPageState extends State<CasesPage> {
  late Future<List<Case>> _cases = widget.load();

  Future<void> _again() async {
    setState(() {
      _cases = widget.load();
    });
    await _cases.then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _open(Case one) async {
    final settled = await Navigator.of(context).push(
      MaterialPageRoute<bool>(builder: (_) => CasePage(one: one, decide: widget.decide)),
    );
    if (settled == true && mounted) await _again();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Problems to settle')),
        body: FutureBuilder(
          future: _cases,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: OrbitLoader(size: 48));
            }
            final cases = snapshot.data;
            if (cases == null) {
              return EmptyState(
                title: 'The problems could not be loaded',
                message: 'Check your connection, then try again.',
                actionLabel: 'Try again',
                onAction: _again,
              );
            }
            if (cases.isEmpty) {
              return const EmptyState(
                title: 'Nothing to settle',
                message: 'Problems that buyers and sellers report will be here.',
              );
            }
            return RefreshIndicator(
              onRefresh: _again,
              child: ListView(
                children: [
                  for (final one in cases)
                    ListTile(
                      title: Text(one.name),
                      subtitle: Text(
                        one.canDecide
                            ? '${one.byBuyer ? 'Buyer' : 'Seller'}: ${one.words}'
                            : 'Bank dispute: ${one.bankReason}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(pounds(one.totalPence)),
                      onTap: () => _open(one),
                    ),
                ],
              ),
            );
          },
        ),
      );
}

class CasePage extends StatefulWidget {
  const CasePage({super.key, required this.one, required this.decide});

  final Case one;
  final Decide decide;

  @override
  State<CasePage> createState() => _CasePageState();
}

class _CasePageState extends State<CasePage> {
  final _reason = TextEditingController();
  bool _busy = false;
  bool _sellerPays = true;
  String? _error;

  Case get one => widget.one;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _decide(String outcome, String title, String words) async {
    FocusScope.of(context).unfocus();
    if (_reason.text.trim().length < 10) {
      setState(() => _error = 'Give a reason first, in a few words.');
      return;
    }
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, do it')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.decide(
        one.orderId,
        outcome,
        _reason.text.trim(),
        sellerPays: _sellerPays,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Could not settle a problem: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is ServerException ? e.message : 'That did not work. Please try again.';
        });
      }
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
    Widget side(String who, String? words) => Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(who, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(words ?? 'Has not answered yet.', style: const TextStyle(fontSize: 16, height: 1.45)),
            ],
          ),
        );
    final buyer = 'The buyer, ${one.buyer}';
    final seller = 'The seller, ${one.seller}';
    final total = pounds(one.totalPence);
    final share = pounds(one.sellerPence);
    return Scaffold(
      appBar: AppBar(title: Text('Order ${one.number}')),
      body: ListView(
        padding: pagePadding(context),
        children: [
          Text(one.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text('Status: ${one.status}. The buyer paid $total.', style: quiet),
          const SizedBox(height: 16),
          if (one.bankReason case final reason?)
            side(
              'The buyer\u2019s bank is checking this payment',
              'Reason: $reason. Answer it in Stripe, under Disputes'
              '${one.answerBy == null ? '' : ', by ${DateFormat('d MMMM').format(one.answerBy!)}'}. '
              'Use the photos and dates below. The seller\u2019s money stays on hold until then.\n\n'
              'Fighting it costs another \u00a320, which you get back only if you win.'
              '${one.totalPence < 2000 ? ' For a payment this small, accepting it is usually cheaper.' : ''}',
            ),
          if (one.canDecide) ...[
            side(one.byBuyer ? buyer : seller, one.words),
            side(one.byBuyer ? seller : buyer, one.answer),
          ],
          if (one.photos.isNotEmpty) DeliveryPhotos(orderId: one.orderId, photos: one.photos),
          heading('What happened'),
          for (final event in one.events)
            Text(
              [
                if (event.at case final at?) DateFormat('d MMM, HH:mm').format(at),
                '${event.what} (${event.by})',
              ].join('  '),
              style: quiet,
            ),
          if (one.canDecide) ...[
          heading('Your decision'),
          WordsField(
            label: 'Reason, which both of them see',
            controller: _reason,
            limit: 500,
            lines: 3,
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: quiet.copyWith(color: scheme.error)),
              ),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('The seller caused this'),
            subtitle: const Text(
              'After a refund, they cover Stripe\u2019s card fee. Untick it if a carrier lost the '
              'parcel, for example.',
            ),
            value: _sellerPays,
            onChanged: _busy ? null : (now) => setState(() => _sellerPays = now ?? true),
          ),
          const SizedBox(height: 8),
          for (final (outcome, label, title, words) in [
            ('refund', 'Refund the buyer $total', 'Refund the buyer?',
              'The buyer gets $total back and the seller is not paid. This cannot be undone.'),
            ('pay', 'Pay the seller $share', 'Pay the seller?',
              'The order counts as delivered, and $share joins the seller\u2019s next payment.'),
            ('go_on', 'Close it and let the order go on', 'Let the order go on?',
              'Nobody is paid or refunded because of this. The order carries on as it was.'),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton(
                onPressed: _busy ? null : () => _decide(outcome, title, words),
                child: Text(label, textAlign: TextAlign.center),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
