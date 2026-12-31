import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/live_delivery.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/web/browser.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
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

/// Someone the seller sent with a private link. They have no account.
class Driver {
  const Driver({required this.connected, this.name, this.until});

  static Driver? read(Object? data) {
    if (data is! Map) return null;
    final until = data['expiresAt'];
    return Driver(
      connected: data['state'] == 'connected',
      name: data['name'] is String ? data['name'] as String : null,
      until: until is Timestamp ? until.toDate() : null,
    );
  }

  /// Whether they accepted the delivery.
  final bool connected;
  final String? name;

  /// When their link stops working.
  final DateTime? until;

  bool get hasLapsed => until != null && until!.isBefore(DateTime.now());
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
  const DeliverOrder({
    super.key,
    required this.order,
    required this.step,
    this.scan = _scan,
    this.makeLink = Server.makeDriverLink,
    this.share = _share,
    this.takePhoto = _takePhoto,
  });

  final Order order;
  final LocalStep step;

  /// Reads a QR code. Null when they went back.
  final Future<String?> Function(BuildContext context) scan;

  final Future<String> Function(String orderId) makeLink;
  final Future<void> Function(BuildContext context, String words) share;

  /// A small photo, or null when they went back.
  final Future<Uint8List?> Function() takePhoto;

  static Future<void> _share(BuildContext context, String words) async {
    // iPads open the sheet next to whatever was tapped.
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: words,
        sharePositionOrigin:
            box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  /// Made small by the phone's own camera tools, without where it was taken.
  static Future<Uint8List?> _takePhoto() async {
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 75,
      requestFullMetadata: false,
    );
    if (photo == null) return null;
    final bytes = await photo.readAsBytes();
    if (kIsWeb) {
      return (await Browser.shrinkPhoto(bytes, shortSide: 960, quality: 0.8, seeThrough: false))
          .bytes;
    }
    return FlutterImageCompress.compressWithList(bytes, quality: 80);
  }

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

  Future<void> _sendDriver() async {
    setState(() {
      _busy = 'driver';
      _error = null;
    });
    try {
      final link = await widget.makeLink(order.id);
      if (!mounted) return;
      await widget.share(
        context,
        'Please deliver an order for me. Open this on the phone you will take with you: $link\n'
        'It works for 24 hours, and only on the first phone that accepts it.',
      );
    } catch (e) {
      debugPrint('No driver link: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'The link could not be shared.');
      }
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _addPhoto() async {
    try {
      final photo = await widget.takePhoto();
      if (photo != null && mounted) {
        await _do('addDeliveryPhoto', {'photo': base64Encode(photo)});
      }
    } catch (e) {
      debugPrint('No delivery photo: $e');
      if (mounted) setState(() => _error = 'The camera cannot be used. Allow it in your phone\u2019s settings.');
    }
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
    final driver = order.driver;
    final out = order.step == OrderStep.onTheWay || order.step == OrderStep.arrived;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 6),
          child: Semantics(
            header: true,
            child: Text(
              driver != null ? 'Your driver' : out ? 'Hand it over' : 'Deliver it',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (driver != null) ...[
          Text(
            switch (driver) {
              Driver(hasLapsed: true) => 'The link has run out. Send a new one, or cancel it.',
              Driver(connected: true) => out
                  ? '${driver.name} is on the way, and finishes the delivery with the buyer\u2019s '
                      'PIN or QR code.'
                  : '${driver.name} accepted the delivery and has not set off yet.',
              _ => 'Waiting for your driver to open the link and accept.',
            },
            style: quiet,
          ),
          _button('Send a new link', _sendDriver),
          _button('Cancel the link', () => _do('revokeDriverLink')),
          const SizedBox(height: 8),
          Text('Cancel the link to deliver it yourself.', style: quiet),
        ] else if (!out) ...[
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
          _button('Send a driver instead', _sendDriver),
        ] else ...[
          Text(
            'Give the buyer their order first. Then ask for the PIN on their order page, or scan '
            'their QR code.',
            style: quiet,
          ),
          if (order.step == OrderStep.onTheWay) ShareMyLocation(orderId: order.id),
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
          _button('Add a photo', _addPhoto),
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

/// Photos from the door, for the buyer and seller only.
class DeliveryPhotos extends StatefulWidget {
  const DeliveryPhotos({
    super.key,
    required this.orderId,
    required this.photos,
    this.load = Server.deliveryPhoto,
  });

  final String orderId;
  final List<String> photos;
  final Future<Uint8List> Function(String orderId, String photo) load;

  @override
  State<DeliveryPhotos> createState() => _DeliveryPhotosState();
}

class _DeliveryPhotosState extends State<DeliveryPhotos> {
  final _loaded = <String, Future<Uint8List>>{};

  void _open(Uint8List photo) => showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: InteractiveViewer(child: Image.memory(photo, semanticLabel: 'Delivery photo')),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final blank = ColoredBox(color: Theme.of(context).colorScheme.surfaceContainer);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final id in widget.photos)
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: SizedBox.square(
                dimension: 72,
                child: FutureBuilder(
                  future: _loaded.putIfAbsent(id, () => widget.load(widget.orderId, id)),
                  builder: (context, snapshot) => switch (snapshot.data) {
                    null => blank,
                    final photo => InkWell(
                        onTap: () => _open(photo),
                        child: Image.memory(
                          photo,
                          fit: BoxFit.cover,
                          semanticLabel: 'Delivery photo',
                          errorBuilder: (_, __, ___) => blank,
                        ),
                      ),
                  },
                ),
              ),
            ),
        ],
      ),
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
  const ProblemDialog({super.key, this.answering = false});

  /// Whether the other person reported it, and this is their side.
  final bool answering;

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
        title: Text(widget.answering ? 'Give your side' : 'Report a problem'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.answering
                  ? 'You can answer once. MarzNet reads both sides before deciding.'
                  : 'The money for this order stays on hold until MarzNet settles it. Try messaging '
                      'the other person first.',
            ),
            const SizedBox(height: 16),
            WordsField(label: widget.answering ? 'What happened?' : 'What is wrong?', controller: _words, limit: 1000, lines: 4),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(
            onPressed: () => Navigator.pop(context, _words.text.trim()),
            child: Text(widget.answering ? 'Send' : 'Report'),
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
