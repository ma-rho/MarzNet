import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// Asks the server for one step of a delivery.
typedef LocalStep = Future<void> Function(
  String endpoint,
  String orderId, [
  Map<String, dynamic> more,
]);

/// What a buyer gives at the door. Only they can read it.
class DeliverySecret {
  const DeliverySecret({required this.pin, required this.code, required this.expiresAt});

  final String pin;
  final String code;
  final DateTime expiresAt;

  static Stream<DeliverySecret?> watch(String orderId) => FirebaseFirestore.instance
          .doc('orders/$orderId/private/buyer')
          .snapshots()
          .map((doc) {
        final data = doc.data();
        final until = data?['expiresAt'];
        if (data == null || until is! Timestamp) return null;
        return DeliverySecret(
          pin: '${data['pin']}',
          code: '${data['code']}',
          expiresAt: until.toDate(),
        );
      });
}

/// The buyer's PIN and QR code, while the order is on its way.
class DeliveryProof extends StatefulWidget {
  const DeliveryProof({super.key, required this.orderId, required this.watch, required this.step});

  final String orderId;
  final Stream<DeliverySecret?> Function(String orderId) watch;
  final LocalStep step;

  @override
  State<DeliveryProof> createState() => _DeliveryProofState();
}

class _DeliveryProofState extends State<DeliveryProof> {
  late final _secret = widget.watch(widget.orderId);
  bool _busy = false;
  String? _error;

  Future<void> _renew() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.step('newDeliveryPin', widget.orderId);
    } catch (e) {
      debugPrint('No new PIN: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'That did not work. Please try again.');
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return StreamBuilder(
      stream: _secret,
      builder: (context, snapshot) {
        final found = snapshot.data;
        final secret = found != null && found.expiresAt.isAfter(DateTime.now()) ? found : null;
        return Container(
          margin: const EdgeInsets.only(top: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Column(
            children: [
              const Text(
                'Your delivery PIN',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              if (secret != null) ...[
                const SizedBox(height: 4),
                Semantics(
                  label: secret.pin.split('').join(' '),
                  excludeSemantics: true,
                  child: FittedBox(
                    child: Text(
                      '${secret.pin.substring(0, 3)} ${secret.pin.substring(3)}',
                      style: const TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Scanners need dark on light, whatever the app's colours are.
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(
                    data: 'marznet:${secret.code}',
                    size: 168,
                    padding: EdgeInsets.zero,
                    semanticsLabel: 'Delivery QR code',
                  ),
                ),
              ] else if (snapshot.connectionState != ConnectionState.waiting)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('You need a new one. The last one has run out.'),
                ),
              const SizedBox(height: 12),
              const Text(
                'Give the PIN or show the code only once you have your order in your hands. It '
                'proves that it was delivered.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.4, fontWeight: FontWeight.w600),
              ),
              TextButton(
                onPressed: _busy ? null : _renew,
                child: const Text('Make a new PIN'),
              ),
              if (_error case final error?)
                Semantics(
                  liveRegion: true,
                  child: Text(error, style: TextStyle(color: scheme.error)),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// What a seller does next with an order they deliver themselves.
class DeliverOrder extends StatefulWidget {
  const DeliverOrder({super.key, required this.order, required this.step, this.scan = _scan});

  final Order order;
  final LocalStep step;

  /// Reads a QR code. Null when they went back.
  final Future<String?> Function(BuildContext context) scan;

  static Future<String?> _scan(BuildContext context) => Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const ScanPage()),
      );

  @override
  State<DeliverOrder> createState() => _DeliverOrderState();
}

class _DeliverOrderState extends State<DeliverOrder> {
  final _pin = TextEditingController();
  String? _busy;
  String? _error;

  Order get order => widget.order;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _do(String endpoint, [Map<String, dynamic> more = const {}]) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = endpoint;
      _error = null;
    });
    try {
      await widget.step(endpoint, order.id, more);
      _pin.clear();
    } catch (e) {
      debugPrint('$endpoint did not work: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'That did not work. Please try again.');
      }
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _scanned() async {
    final code = await widget.scan(context);
    if (code != null && mounted) await _do('confirmDelivery', {'code': code});
  }

  Future<void> _attempted() async {
    final said = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _AttemptDialog(),
    );
    if (said != null && mounted) await _do('reportAttempt', said);
  }

  void _directions() => launchUrl(
        Uri.https('www.google.com', '/maps/dir/', {
          'api': '1',
          'destination': order.deliverTo!.place,
        }),
        mode: LaunchMode.externalApplication,
      );

  Widget _button(String label, VoidCallback onPressed) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: OutlinedButton(onPressed: _busy == null ? onPressed : null, child: Text(label)),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    final out = order.step == OrderStep.onTheWay || order.step == OrderStep.arrived;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 6),
          child: Semantics(
            header: true,
            child: Text(
              out ? 'Hand it over' : 'Deliver it',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (!out) ...[
          Text(
            'Press Start delivery when you set off. The buyer is told, and gets a PIN and QR code '
            'to give you at the door.',
            style: quiet,
          ),
          const SizedBox(height: 12),
          PrimaryButton(
            label: order.step == OrderStep.attempted ? 'Start delivery again' : 'Start delivery',
            busy: _busy == 'startDelivery',
            onPressed: _busy == null ? () => _do('startDelivery') : null,
          ),
          if (order.step == OrderStep.paid) _button('Mark as ready', () => _do('markReady')),
        ] else ...[
          Text(
            'Give the buyer their order first. Then ask for the PIN on their order page, or scan '
            'their QR code.',
            style: quiet,
          ),
          const SizedBox(height: 12),
          LabelledField(
            label: 'The buyer\u2019s PIN',
            controller: _pin,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            enabled: _busy == null,
            onSubmitted: (_) => _do('confirmDelivery', {'pin': _pin.text}),
          ),
          const SizedBox(height: 12),
          PrimaryButton(
            label: 'Confirm delivery',
            busy: _busy == 'confirmDelivery',
            onPressed: _busy == null ? () => _do('confirmDelivery', {'pin': _pin.text}) : null,
          ),
          _button('Scan the QR code', _scanned),
          if (order.step == OrderStep.onTheWay) _button('I have arrived', () => _do('markArrived')),
          if (order.deliverTo != null) _button('Directions', _directions),
          _button('I could not deliver it', _attempted),
        ],
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(error, style: quiet.copyWith(color: scheme.error)),
            ),
          ),
      ],
    );
  }
}

/// Why a delivery failed, and when to try again.
class _AttemptDialog extends StatefulWidget {
  const _AttemptDialog();

  @override
  State<_AttemptDialog> createState() => _AttemptDialogState();
}

class _AttemptDialogState extends State<_AttemptDialog> {
  static const _reasons = {
    'out': 'Nobody was in',
    'refused': 'They refused it',
    'no_pin': 'They had no PIN or QR code',
    'other': 'Something else',
  };

  final _words = TextEditingController();
  String _reason = 'out';
  DateTime? _next;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = await showDatePicker(
      context: context,
      initialDate: _next ?? today.add(const Duration(days: 1)),
      firstDate: today,
      lastDate: today.add(const Duration(days: 14)),
    );
    if (day != null && mounted) setState(() => _next = day);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('What happened?'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RadioGroup<String>(
              groupValue: _reason,
              onChanged: (value) => setState(() => _reason = value ?? _reason),
              child: Column(
                children: [
                  for (final MapEntry(:key, :value) in _reasons.entries)
                    RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      value: key,
                      title: Text(value),
                    ),
                ],
              ),
            ),
            WordsField(label: 'Anything to add?', controller: _words, limit: 300, lines: 2),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _choose,
              child: Text(
                _next == null ? 'Choose another day' : 'Trying again ${DateFormat('EEE d MMM').format(_next!)}',
              ),
            ),
            const SizedBox(height: 12),
            const Text('The buyer is told. The order stays open, and nobody is paid yet.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(
            onPressed: () => Navigator.pop(context, {
              'reason': _reason,
              'words': _words.text.trim(),
              if (_next != null) 'nextTry': DateFormat('yyyy-MM-dd').format(_next!),
            }),
            child: const Text('Save'),
          ),
        ],
      );
}

/// Asks what is wrong with an order. Returns the words.
class ProblemDialog extends StatefulWidget {
  const ProblemDialog({super.key});

  @override
  State<ProblemDialog> createState() => _ProblemDialogState();
}

class _ProblemDialogState extends State<ProblemDialog> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Report a problem'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'The money for this order stays on hold until MarzNet settles it. Try messaging the '
              'other person first.',
            ),
            const SizedBox(height: 16),
            WordsField(label: 'What is wrong?', controller: _words, limit: 1000, lines: 4),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(
            onPressed: () => Navigator.pop(context, _words.text.trim()),
            child: const Text('Report'),
          ),
        ],
      );
}

/// The camera, looking for a QR code. Returns what it says.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _found = false;

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  void _see(BarcodeCapture seen) {
    final code = seen.barcodes.map((one) => one.rawValue).nonNulls.firstOrNull;
    // It keeps seeing the same code while the page closes.
    if (code == null || _found) return;
    _found = true;
    Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scan the QR code')),
        body: Column(
          children: [
            Expanded(
              child: MobileScanner(
                controller: _camera,
                onDetect: _see,
                errorBuilder: (context, error) => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'The camera cannot be used. Allow it in your phone\u2019s settings, or go back '
                      'and type the PIN.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
            const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'Point it at the code on the buyer\u2019s order page.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      );
}
