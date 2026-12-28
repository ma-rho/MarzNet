import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// The seller takes it somewhere, or the carrier comes for it.
enum Handover { dropoff, pickup }

/// A label to print and stick on a parcel.
class ParcelLabel {
  const ParcelLabel({required this.pdf, this.trackingNumber, this.isTest = false});

  factory ParcelLabel.read(Map<String, dynamic> data) => ParcelLabel(
        pdf: base64Decode(data['pdf'] as String),
        trackingNumber: data['trackingNumber'] as String?,
        isTest: data['test'] == true,
      );

  final Uint8List pdf;
  final String? trackingNumber;

  /// Whether no carrier would take it.
  final bool isTest;
}

/// Where a seller chooses how to hand a parcel over, and gets its label.
class SendParcel extends StatefulWidget {
  const SendParcel({
    super.key,
    required this.orderId,
    required this.method,
    this.handover,
    this.trackingNumber,
    this.make = Server.makeLabel,
    this.show = _share,
  });

  final String orderId;
  final DeliveryMethod method;

  /// What they chose before.
  final Handover? handover;
  final String? trackingNumber;
  final Future<ParcelLabel> Function(String orderId, Handover handover) make;
  final Future<void> Function(BuildContext context, ParcelLabel label) show;

  /// The phone's own sheet, to print the label, save it or send it to a computer.
  static Future<void> _share(BuildContext context, ParcelLabel label) async {
    // iPads open the sheet next to whatever was tapped.
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(label.pdf, mimeType: 'application/pdf')],
        fileNameOverrides: const ['marznet-label.pdf'],
        sharePositionOrigin:
            box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  @override
  State<SendParcel> createState() => _SendParcelState();
}

class _SendParcelState extends State<SendParcel> {
  static final _collection = Uri.parse('https://send.royalmail.com/collect/youritems');

  late Handover _handover = widget.handover ?? Handover.dropoff;
  late bool _made = widget.handover != null;
  late String? _tracking = widget.trackingNumber;
  bool _test = false;
  bool _busy = false;
  String? _error;

  Future<void> _get() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final label = await widget.make(widget.orderId, _handover);
      if (!mounted) return;
      setState(() {
        _made = true;
        _tracking = label.trackingNumber;
        _test = label.isTest;
      });
      await widget.show(context, label);
    } catch (e) {
      debugPrint('No label: $e');
      if (mounted) {
        setState(() => _error = e is ServerException ? e.message : 'The label could not be opened.');
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    final royalMail = widget.method == DeliveryMethod.royalMail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (royalMail)
          RadioGroup<Handover>(
            groupValue: _handover,
            onChanged: (value) {
              if (value != null && !_busy) setState(() => _handover = value);
            },
            child: const Column(
              children: [
                RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  value: Handover.dropoff,
                  title: Text('Drop it off'),
                  subtitle: Text('At a Post Office or a parcel postbox'),
                ),
                RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  value: Handover.pickup,
                  title: Text('Have it picked up'),
                  subtitle: Text('You book it with Royal Mail and pay them 30p'),
                ),
              ],
            ),
          )
        else
          Text(
            'Drop it at any InPost locker near you. InPost takes it to the buyer\u2019s '
            'locker. InPost does not pick up from your home.',
            style: quiet,
          ),
        const SizedBox(height: 12),
        PrimaryButton(
          label: _made ? 'Open the label' : 'Get the label',
          busy: _busy,
          onPressed: _get,
        ),
        const SizedBox(height: 8),
        Text('Print it, then stick it on the parcel.', style: quiet),
        if (_test)
          Text(
            'This is a test label. No carrier will take it, so do not post anything with it.',
            style: quiet.copyWith(color: scheme.error),
          ),
        if (_error case final error?)
          Semantics(
            liveRegion: true,
            child: Text(error, style: quiet.copyWith(color: scheme.error)),
          ),
        if (_made && _handover == Handover.pickup) ...[
          const SizedBox(height: 12),
          Text(
            _tracking == null
                ? 'Royal Mail asks for the tracking number on the label.'
                : 'Royal Mail asks for this tracking number, then your address and a day.',
            style: quiet,
          ),
          if (_tracking case final number?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(number),
              trailing: const Icon(Icons.copy_outlined, size: 20),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: number));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Tracking number copied')));
              },
            ),
          OutlinedButton(
            onPressed: () => launchUrl(_collection, mode: LaunchMode.externalApplication),
            child: const Text('Book the collection'),
          ),
        ],
      ],
    );
  }
}
