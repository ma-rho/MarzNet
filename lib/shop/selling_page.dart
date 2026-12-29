import 'package:flutter/material.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/shop/earnings_page.dart';
import 'package:myapp/shop/selling.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

/// Where someone signs up to sell, and sees how it is going.
class SellingPage extends StatefulWidget {
  const SellingPage({
    super.key,
    this.check = Server.checkSelling,
    this.start = Server.startSelling,
    this.agree = Server.agreeToSell,
    this.open = _open,
  });

  final Future<SellerState> Function() check;
  final Future<Uri> Function({String? born, bool agreed}) start;
  final Future<void> Function() agree;
  final Future<bool> Function(Uri page) open;

  /// In the phone's own browser, as Stripe asks for.
  static Future<bool> _open(Uri page) => launchUrl(page, mode: LaunchMode.externalApplication);

  @override
  State<SellingPage> createState() => _SellingPageState();
}

class _SellingPageState extends State<SellingPage> {
  final _born = TextEditingController();
  late final AppLifecycleListener _app;

  SellerState? _state;
  bool _busy = false;
  bool _tried = false;
  bool _agrees = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // They come back from Stripe's page.
    _app = AppLifecycleListener(onResume: _check);
    _check();
  }

  @override
  void dispose() {
    _app.dispose();
    _born.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final state = await widget.check();
      if (mounted) {
        setState(() {
          _state = state;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('Could not check selling: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'That could not be loaded.');
      }
    }
  }

  Future<void> _start() async {
    FocusScope.of(context).unfocus();
    final born = _state!.started ? null : readBirthday(_born.text);
    setState(() {
      _tried = true;
      _error = null;
    });
    if (!_state!.started && (born == null || !_agrees)) return;
    setState(() => _busy = true);
    try {
      final page = await widget.start(born: born, agreed: _agrees);
      if (!await widget.open(page)) throw const ServerException('Your browser could not be opened.');
      if (mounted) setState(() => _state = SellerState(started: true, agreed: _agrees || _state!.agreed));
    } catch (e) {
      debugPrint('Could not start selling: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'That did not work. Please try again.');
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _agree() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.agree();
      await _check();
    } catch (e) {
      debugPrint('Could not agree to the rules: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'That did not work. Please try again.');
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Selling')),
        body: _error == null
            ? const Center(child: OrbitLoader(size: 48))
            : EmptyState(
                title: 'Selling could not be opened',
                message: _error!,
                actionLabel: 'Try again',
                onAction: () {
                  setState(() => _error = null);
                  _check();
                },
              ),
      );
    }
    final (title, words, button) = switch (state) {
      SellerState(checksPassed: true, agreed: false) => (
          'Agree to the rules to sell',
          'Stripe has checked your details. Nobody can buy from you until you read the rules below '
              'and agree to them.',
          null,
        ),
      SellerState(checksPassed: true, moreNeeded: true) => (
          'You can sell, but Stripe needs more',
          'People can buy from you now. Send Stripe what it asks for soon, so your payouts do not '
              'stop.',
          'Open Stripe',
        ),
      SellerState(checksPassed: true) => (
          'You can sell',
          'People can buy what you list. Your money is released after the buyer has their order.',
          null,
        ),
      SellerState(submitted: true, moreNeeded: false) => (
          'Stripe is checking your details',
          'This usually takes a few minutes. You can list items while you wait, and people can buy '
              'them once this is done.',
          null,
        ),
      SellerState(started: true) => (
          'Finish signing up',
          'Stripe needs a little more before people can buy from you.',
          'Carry on',
        ),
      _ => (
          'Sign up to sell',
          'Stripe, the company that handles MarzNet\u2019s payments, checks who you are and pays '
              'you. Have your bank details ready, and perhaps a photo ID. MarzNet never sees them.',
          'Continue to Stripe',
        ),
    };
    final quiet = TextStyle(
      fontSize: 16,
      height: 1.45,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Selling')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Semantics(
              header: true,
              child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 8),
            Text(words, style: quiet),
            const SizedBox(height: 24),
            const SellerRules(),
            const SizedBox(height: 16),
            if (state.started && !state.agreed) ...[
              PrimaryButton(label: 'I agree to these rules', busy: _busy, onPressed: _agree),
              const SizedBox(height: 16),
            ],
            if (!state.started) ...[
              LabelledField(
                label: 'Date of birth',
                controller: _born,
                keyboardType: TextInputType.datetime,
                textInputAction: TextInputAction.done,
                enabled: !_busy,
                errorText: _tried && readBirthday(_born.text) == null
                    ? 'Enter it as day, month and year, like 17/05/1990.'
                    : null,
                onSubmitted: (_) => _start(),
              ),
              const SizedBox(height: 8),
              Text(
                'Day, month and year, like 17/05/1990. You must be 18 or over to sell. MarzNet '
                'passes it to Stripe and does not keep it.',
                style: quiet.copyWith(fontSize: 14),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('I agree to the rules for sellers'),
                subtitle: _tried && !_agrees
                    ? Text(
                        'Tick this to carry on.',
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      )
                    : null,
                value: _agrees,
                onChanged: _busy ? null : (now) => setState(() => _agrees = now ?? false),
              ),
              const SizedBox(height: 16),
            ],
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
            if (button != null) PrimaryButton(label: button, busy: _busy, onPressed: _start),
            if (state.checksPassed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.payments_outlined),
                title: const Text('Earnings'),
                subtitle: const Text('Your money, payments and invoices'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const EarningsPage()),
                ),
              ),
            if (state.checksPassed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('Delivery options'),
                subtitle: const Text('How you deliver what you sell'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const DeliverySettingsPage()),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// On a seller's own item, while nobody can buy it yet.
class SignUpToSellNote extends StatelessWidget {
  const SignUpToSellNote({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Nobody can buy this until you finish signing up to sell.',
              style: TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w600),
            ),
            TextButton(onPressed: onOpen, child: const Text('Finish signing up')),
          ],
        ),
      );
}
