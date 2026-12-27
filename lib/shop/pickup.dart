import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/address_page.dart';
import 'package:myapp/widgets/form_controls.dart';

/// Where couriers collect what someone sells, and the number to call.
typedef Pickup = ({Address address, String phone});

/// The signed-in seller's pickup address, or null before they add one.
Stream<Pickup?> watchPickup() => FirebaseFirestore.instance
    .doc('users/${FirebaseAuth.instance.currentUser!.uid}/private/pickup')
    .snapshots()
    .map((doc) => switch (doc.data()) {
          final data? => (address: Address.read(data), phone: '${data['phone'] ?? ''}'),
          null => null,
        });

/// Adds or changes the pickup address. Returns true once it is saved.
class PickupPage extends StatefulWidget {
  const PickupPage({super.key, this.saved, this.save = Server.savePickup});

  final Pickup? saved;
  final Future<void> Function(Map<String, dynamic> pickup) save;

  static Future<bool> open(BuildContext context, Pickup? saved) async =>
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => PickupPage(saved: saved)),
      ) ??
      false;

  @override
  State<PickupPage> createState() => _PickupPageState();
}

class _PickupPageState extends State<PickupPage> {
  late final _address = AddressDraft(widget.saved?.address);
  late final _phone = TextEditingController(text: widget.saved?.phone);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _address.tried = true;
      _error = null;
    });
    final address = _address.read();
    if (address == null || _phone.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      await widget.save({...address.toMap()..remove('note'), 'phone': _phone.text.trim()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Could not save the pickup address: $e');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ServerException ? e.message : 'That did not work. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(title: const Text('Pickup address')),
          body: FormBody(
            busy: _saving,
            error: _error,
            button: 'Save pickup address',
            onDone: _save,
            children: [
              Text(
                'Royal Mail and Evri collect from here. It is also used to work out postage. '
                'Buyers never see it.',
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              ..._address.fields(nameLabel: 'First and last name'),
              WordsField(
                label: 'Phone number for the courier',
                controller: _phone,
                limit: 20,
                keyboardType: TextInputType.phone,
                error: _address.tried && _phone.text.trim().isEmpty ? 'Add a phone number.' : null,
              ),
            ],
          ),
        ),
      );
}

/// Shows the pickup address, or asks for one.
class PickupTile extends StatelessWidget {
  const PickupTile({super.key, required this.pickup, required this.onTap, this.inset = 16});

  final Pickup? pickup;
  final VoidCallback onTap;

  /// Zero where the page already has a margin.
  final double inset;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.symmetric(horizontal: inset, vertical: 4),
        leading: const Icon(Icons.place_outlined),
        title: const Text('Pickup address'),
        subtitle: Text(pickup?.address.place ?? 'Add one to use Royal Mail or Evri'),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );
}
