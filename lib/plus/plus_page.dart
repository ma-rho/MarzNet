import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/plus/billing.dart';
import 'package:myapp/plus/links_page.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/shop/fees.dart' show pounds;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

/// What comes with each kind of account.
const _table = [
  ('Posts, stories, Orbit and messages', true, true),
  ('Buying and selling physical things', true, true),
  ('Sharing your own music and sounds', true, true),
  ('Boosts bought one at a time', true, true),
  ('Selling music and digital items, once it opens', false, true),
  ('Boosts every month', false, true),
  ('Links under your bio', false, true),
  ('No adverts from other companies', false, true),
  ('New features first', false, true),
  ('First pick of future offers', false, true),
];

/// MarzNet Plus: what it is, what it costs, and how it stands.
class PlusPage extends StatefulWidget {
  const PlusPage({super.key, this.load = Server.plusState, this.billing});

  final Future<PlusState> Function() load;
  final Billing? billing;

  @override
  State<PlusPage> createState() => _PlusPageState();
}

class _PlusPageState extends State<PlusPage> {
  late final Billing _billing = widget.billing ?? AppStoreBilling.instance;
  late final StreamSubscription<BillingNews> _news;
  PlusState? _state;
  Map<String, StoreProduct> _products = const {};
  bool _failed = false;
  bool _busy = false;
  bool _restoring = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _news = _billing.news.listen(_heard);
    _load();
  }

  @override
  void dispose() {
    _news.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final state = await widget.load();
      if (!mounted) return;
      setState(() => _state = state);
      if (!state.open) return;
      final products = await _billing.products({state.plusProduct, ...state.boostProducts.keys});
      if (mounted) setState(() => _products = products);
    } catch (e) {
      debugPrint('Could not load MarzNet Plus: $e');
      if (mounted && _state == null) setState(() => _failed = true);
    }
  }

  void _heard(BillingNews news) {
    if (!mounted) return;
    setState(() {
      _busy = news.step == BillingStep.waiting;
      if (news.step != BillingStep.waiting) _restoring = false;
      _message = switch (news.step) {
        BillingStep.waiting => 'Waiting for the App Store.',
        BillingStep.done => 'Thank you. It is yours now.',
        BillingStep.cancelled => null,
        BillingStep.failed => news.problem,
      };
    });
    if (news.step == BillingStep.done) _load();
  }

  Future<void> _buy(String id, {required bool once}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _billing.buy(id, token: _state!.token, once: once);
    } catch (e) {
      debugPrint('Could not start to buy: $e');
      _heard((step: BillingStep.failed, problem: 'The App Store could not be opened. Try again.'));
    }
  }

  Future<void> _restore() async {
    setState(() {
      _restoring = true;
      _message = null;
    });
    try {
      await _billing.restore();
      // The store says nothing at all when there is nothing.
      await Future<void>.delayed(const Duration(seconds: 3));
      if (mounted && _restoring) {
        setState(() {
          _restoring = false;
          _message = 'The App Store has nothing to restore for this Apple Account.';
        });
      }
    } catch (e) {
      debugPrint('Could not restore: $e');
      _heard((step: BillingStep.failed, problem: 'That did not work. Please try again.'));
    }
  }

  Future<void> _manage() => launchUrl(
        Uri.parse('https://apps.apple.com/account/subscriptions'),
        mode: LaunchMode.externalApplication,
      );

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return Scaffold(
      appBar: AppBar(title: const Text('MarzNet Plus')),
      body: _failed
          ? EmptyState(
              title: 'MarzNet Plus could not be loaded',
              message: 'Check your connection, then try again.',
              actionLabel: 'Try again',
              onAction: _load,
            )
          : state == null
              ? const Center(child: OrbitLoader(size: 44))
              : !state.open
                  ? const EmptyState(
                      title: 'MarzNet Plus is not open yet',
                      message: 'We will say so in the app when it is.',
                    )
                  : _page(state),
    );
  }

  Widget _page(PlusState state) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.45, color: scheme.onSurfaceVariant);
    final product = _products[state.plusProduct];
    final boosts = [
      for (final id in state.boostProducts.keys)
        if (_products[id] case final found?) found,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (state.active) _status(state, quiet) else _offer(state, product, quiet),
        if (_message case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(message, style: const TextStyle(fontSize: 15, height: 1.4)),
            ),
          ),
        const SizedBox(height: 24),
        const _Compare(),
        const SizedBox(height: 12),
        Text(
          'Plus comes with ${state.included} boosts a month. They do not carry over to the next '
          'month. Boosts you buy one at a time never run out. You still see posts that other '
          'people on MarzNet promote. Selling music and other digital items is not open yet. When it '
          'is, you need Plus and the rights to what you sell.',
          style: quiet,
        ),
        if (boosts.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text(
            'Boosts one at a time',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text('You have ${state.monthly + state.bought}.', style: quiet),
          for (final boost in boosts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                state.boostProducts[boost.id] == 1
                    ? '1 boost'
                    : '${state.boostProducts[boost.id]} boosts',
              ),
              trailing: OutlinedButton(
                onPressed: _busy ? null : () => _buy(boost.id, once: true),
                child: Text(boost.price),
              ),
            ),
        ],
        const SizedBox(height: 16),
        TextButton(
          onPressed: _busy || _restoring ? null : _restore,
          child: Text(_restoring ? 'Looking' : 'Restore purchases'),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (final document in [LegalDocument.terms, LegalDocument.privacy])
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => LegalPage(document: document)),
                ),
                child: Text(document.title),
              ),
          ],
        ),
      ],
    );
  }

  Widget _offer(PlusState state, StoreProduct? product, TextStyle quiet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            product == null ? '${pounds(state.pricePence)} a month' : '${product.price} a month',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          if (product == null)
            Text(
              defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb
                  ? 'This is the planned price. The App Store does not sell it yet.'
                  : 'This is the planned price. You can start MarzNet Plus in the iPhone app, and '
                      'then use it on every phone you sign in to.',
              style: quiet,
            )
          else ...[
            Text(
              'It renews every month at this price until you cancel. Cancel at least a day before '
              'it renews, in the App Store under Subscriptions. You keep Plus until the month ends. '
              'Your Apple Account is charged when you confirm.',
              style: quiet,
            ),
            const SizedBox(height: 16),
            PrimaryButton(
              label: 'Get MarzNet Plus',
              busy: _busy,
              onPressed: () => _buy(state.plusProduct, once: false),
            ),
          ],
        ],
      );

  Widget _status(PlusState state, TextStyle quiet) {
    final date = state.until == null ? '' : DateFormat('d MMMM y').format(state.until!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'You have MarzNet Plus',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          state.paymentFailed
              ? 'The App Store could not take your payment. Update how you pay before $date to '
                  'keep Plus.'
              : state.autoRenew
                  ? 'It renews on $date.'
                  : 'You cancelled it. It ends on $date.',
          style: quiet,
        ),
        const SizedBox(height: 10),
        Text(
          '${state.monthly} of this month\u2019s boosts left'
          '${state.bought == 0 ? '' : ', and ${state.bought} more that you bought'}.',
          style: const TextStyle(fontSize: 16),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const LinksPage()),
          ),
          child: const Text('Links under your bio'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _manage, child: const Text('Manage or cancel')),
        const SizedBox(height: 6),
        Text(
          'Cancelling happens in the App Store. What you shared and sold stays, and links hide '
          'until you come back.',
          style: quiet,
        ),
      ],
    );
  }
}

class _Compare extends StatelessWidget {
  const _Compare();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const head = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);
    // The narrow columns grow with the text.
    final column = MediaQuery.textScalerOf(context).scale(44).clamp(44.0, 76.0);
    Widget mark(bool has) => SizedBox(
          width: column,
          child: Icon(
            has ? Icons.check_rounded : Icons.remove_rounded,
            size: 20,
            color: has ? scheme.primary : scheme.outline,
          ),
        );
    return Column(
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              const Expanded(child: Text('What you get', style: head)),
              SizedBox(width: column, child: const Text('Free', textAlign: TextAlign.center, style: head)),
              SizedBox(width: column, child: const Text('Plus', textAlign: TextAlign.center, style: head)),
            ],
          ),
        ),
        const SizedBox(height: 4),
        for (final (what, free, plus) in _table)
          Semantics(
            label: '$what: ${free ? 'free and Plus' : 'only with Plus'}',
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: Row(
                children: [
                  Expanded(child: Text(what, style: const TextStyle(fontSize: 15))),
                  mark(free),
                  mark(plus),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
