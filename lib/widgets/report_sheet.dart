import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/block_service.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/widgets/form_controls.dart';

/// Why someone reports something. The server has the same list in
/// functions/src/report.ts.
enum ReportReason {
  scam('scam', 'Scam or fraud'),
  fakeItem('fake_item', 'Fake or misleading item'),
  notAllowed('not_allowed', 'Something that may not be sold'),
  harassment('harassment', 'Bullying or harassment'),
  hate('hate', 'Hate'),
  nudity('nudity', 'Nudity or sexual content'),
  violence('violence', 'Violence or threats'),
  selfHarm('self_harm', 'Suicide or self-harm'),
  copyright('copyright', 'Uses my work without permission'),
  spam('spam', 'Spam'),
  other('other', 'Something else');

  const ReportReason(this.id, this.label);

  final String id;
  final String label;
}

bool _signedIn(BuildContext context, String what) {
  if (FirebaseAuth.instance.currentUser != null) return true;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sign in to $what.')));
  return false;
}

/// Reports a post or a person. [kind] is "post", "person", "sound" or "review".
Future<void> reportThing(BuildContext context, {required String kind, required String id}) async {
  if (!_signedIn(context, 'report this')) return;
  final messenger = ScaffoldMessenger.of(context);
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ReportSheet(
      onSend: (reason, details) =>
          Server.report(kind: kind, id: id, reason: reason.id, details: details),
    ),
  );
  if (sent == true) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Thanks. We will look at your report.')),
    );
  }
}

class ReportSheet extends StatefulWidget {
  const ReportSheet({super.key, required this.onSend});

  final Future<void> Function(ReportReason reason, String details) onSend;

  @override
  State<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<ReportSheet> {
  final _details = TextEditingController();
  ReportReason? _reason;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final reason = _reason;
    if (reason == null) return setState(() => _error = 'Choose a reason.');
    if (reason == ReportReason.other && _details.text.trim().isEmpty) {
      return setState(() => _error = 'Tell us what is wrong.');
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSend(reason, _details.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is ServerException ? e.message : 'That did not work. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'What is wrong?',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              'They are not told who reported them.',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            for (final reason in ReportReason.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                title: Text(reason.label),
                selected: reason == _reason,
                trailing: reason == _reason ? const Icon(Icons.check) : null,
                onTap: _sending ? null : () => setState(() => _reason = reason),
              ),
            const SizedBox(height: 12),
            WordsField(
              label: 'Anything else we should know',
              controller: _details,
              limit: 1000,
              lines: 2,
            ),
            const SizedBox(height: 12),
            Text(
              'If someone is in danger now, call the emergency services first.',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: TextStyle(fontSize: 15, color: scheme.error)),
                ),
              ),
            const SizedBox(height: 12),
            PrimaryButton(label: 'Send report', busy: _sending, onPressed: _send),
          ],
        ),
      ),
    );
  }
}

/// Blocks someone after asking, or unblocks them.
Future<void> toggleBlock(BuildContext context, String uid, {required bool blocked}) async {
  if (!_signedIn(context, 'block people')) return;
  final messenger = ScaffoldMessenger.of(context);
  if (!blocked) {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Block this person?'),
        content: const Text(
          'You will not see their posts. They cannot message you, comment on your posts '
          'or follow you. They are not told.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Block'),
          ),
        ],
      ),
    );
    if (sure != true) return;
  }
  try {
    await (blocked ? BlockService.instance.unblock(uid) : BlockService.instance.block(uid));
    messenger.showSnackBar(SnackBar(content: Text(blocked ? 'Unblocked.' : 'Blocked.')));
  } catch (e) {
    debugPrint('Could not change who is blocked: $e');
    messenger.showSnackBar(
      const SnackBar(content: Text('That did not work. Please try again.')),
    );
  }
}
