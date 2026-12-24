import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/listing_form.dart';
import 'package:myapp/widgets/form_controls.dart';

/// Changes the details of an item. Its photos, likes and comments stay.
/// Returns true once it has been saved.
class EditListingPage extends StatefulWidget {
  const EditListingPage({super.key, required this.post, this.save = Server.saveListing});

  final FeedPost post;
  final Future<void> Function(Map<String, dynamic> item, {String? id}) save;

  @override
  State<EditListingPage> createState() => _EditListingPageState();
}

class _EditListingPageState extends State<EditListingPage> {
  late final _form = ListingForm.of(widget.post);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final details = _form.read();
    setState(() => _error = details == null ? 'Some details are missing. They are marked above.' : null);
    if (details == null) return;
    setState(() => _saving = true);
    try {
      await widget.save(details.toMap(), id: widget.post.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ServerException ? e.message : 'That did not work. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Edit item')),
      body: Column(
        children: [
          Expanded(
            child: AbsorbPointer(
              absorbing: _saving,
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: ListingFields(form: _form),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(_error!, style: TextStyle(fontSize: 15, color: scheme.error)),
                      ),
                    ),
                  PrimaryButton(label: 'Save changes', busy: _saving, onPressed: _save),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
