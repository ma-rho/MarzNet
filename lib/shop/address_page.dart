import 'package:flutter/material.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// Someone's addresses. With [choosing], tapping one returns its ID.
class AddressesPage extends StatefulWidget {
  const AddressesPage({super.key, this.choosing = false, this.book = const AddressBook()});

  final bool choosing;
  final AddressBook book;

  @override
  State<AddressesPage> createState() => _AddressesPageState();
}

class _AddressesPageState extends State<AddressesPage> {
  late final _addresses = widget.book.watch();

  Future<void> _edit([SavedAddress? saved]) async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => AddressForm(saved: saved, book: widget.book)),
    );
    if (id != null && widget.choosing && mounted) Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.choosing ? 'Deliver to' : 'Addresses')),
        body: StreamBuilder(
          stream: _addresses,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const EmptyState(
                title: 'Your addresses could not be loaded',
                message: 'Check your connection, then open this again.',
              );
            }
            final addresses = snapshot.data;
            if (addresses == null) return const Center(child: OrbitLoader(size: 48));
            if (addresses.isEmpty) {
              return EmptyState(
                title: 'No addresses yet',
                message: 'Add where you would like things sent. Only you can see it until you buy '
                    'something.',
                actionLabel: 'Add an address',
                onAction: _edit,
              );
            }
            return ListView(
              children: [
                for (final saved in addresses)
                  ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                    leading: const Icon(Icons.place_outlined),
                    title: Text(saved.address.name),
                    subtitle: Text(saved.address.place),
                    trailing: IconButton(
                      tooltip: 'Edit ${saved.address.line1}',
                      icon: const Icon(Icons.edit_outlined, size: 22),
                      onPressed: () => _edit(saved),
                    ),
                    onTap: () => widget.choosing ? Navigator.pop(context, saved.id) : _edit(saved),
                  ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Add another address'),
                  onTap: _edit,
                ),
              ],
            );
          },
        ),
      );
}

/// Adds or changes an address. Returns its ID.
class AddressForm extends StatefulWidget {
  const AddressForm({super.key, this.saved, this.book = const AddressBook()});

  final SavedAddress? saved;
  final AddressBook book;

  @override
  State<AddressForm> createState() => _AddressFormState();
}

class _AddressFormState extends State<AddressForm> {
  late final _draft = AddressDraft(widget.saved?.address);
  late final _note = TextEditingController(text: widget.saved?.address.note);

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _draft.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _draft.tried = true;
      _error = null;
    });
    final address = _draft.read(note: _note.text.trim());
    if (address == null) return;
    setState(() => _saving = true);
    try {
      final id = await widget.book.save(address, id: widget.saved?.id);
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      debugPrint('Could not save an address: $e');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'That could not be saved. Check your connection, then try again.';
      });
    }
  }

  Future<void> _remove() async {
    setState(() => _saving = true);
    try {
      await widget.book.remove(widget.saved!.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('Could not remove an address: $e');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'That could not be removed. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.saved == null ? 'Add an address' : 'Edit address'),
            actions: [
              if (widget.saved != null)
                TextButton(onPressed: _saving ? null : _remove, child: const Text('Remove')),
            ],
          ),
          body: FormBody(
            busy: _saving,
            error: _error,
            button: 'Save address',
            onDone: _save,
            children: [
              ..._draft.fields(),
              WordsField(
                label: 'Help finding it, if needed',
                controller: _note,
                limit: 200,
                lines: 2,
              ),
            ],
          ),
        ),
      );
}

/// An address being typed.
class AddressDraft {
  AddressDraft([Address? old])
      : _name = TextEditingController(text: old?.name),
        _line1 = TextEditingController(text: old?.line1),
        _line2 = TextEditingController(text: old?.line2),
        _town = TextEditingController(text: old?.town),
        _postcode = TextEditingController(text: old?.postcode);

  final TextEditingController _name;
  final TextEditingController _line1;
  final TextEditingController _line2;
  final TextEditingController _town;
  final TextEditingController _postcode;

  /// Whether to point out what is missing.
  bool tried = false;

  void dispose() {
    for (final field in [_name, _line1, _line2, _town, _postcode]) {
      field.dispose();
    }
  }

  /// The address, or null while something is missing.
  Address? read({String note = ''}) {
    final postcode = tidyPostcode(_postcode.text);
    if (postcode == null || [_name, _line1, _town].any((field) => field.text.trim().isEmpty)) {
      return null;
    }
    return Address(
      name: _name.text.trim(),
      line1: _line1.text.trim(),
      line2: _line2.text.trim(),
      town: _town.text.trim(),
      postcode: postcode,
      note: note,
    );
  }

  String? _missing(TextEditingController field, String problem) =>
      tried && field.text.trim().isEmpty ? problem : null;

  List<Widget> fields({String nameLabel = 'Full name'}) => [
        WordsField(
          label: nameLabel,
          controller: _name,
          limit: 80,
          error: _missing(_name, 'Say who it is for.'),
        ),
        WordsField(
          label: 'House number and street',
          controller: _line1,
          limit: 100,
          error: _missing(_line1, 'Add the house number and street.'),
        ),
        WordsField(label: 'Flat or building, if any', controller: _line2, limit: 100),
        WordsField(
          label: 'Town or city',
          controller: _town,
          limit: 60,
          error: _missing(_town, 'Add the town or city.'),
        ),
        WordsField(
          label: 'Postcode',
          controller: _postcode,
          limit: 10,
          error: tried && tidyPostcode(_postcode.text) == null
              ? 'Enter a full UK postcode, like SE15 4QN.'
              : null,
        ),
      ];
}
