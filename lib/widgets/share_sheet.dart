import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/services/message_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/people_finder.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Shares [thing] with people on MarzNet, or through the phone with [outside].
Future<void> showShareSheet(
  BuildContext context, {
  required SharedThing thing,
  required String me,
  VoidCallback? outside,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final done = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ShareSheet(thing: thing, me: me, outside: outside),
  );
  if (done == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(done)));
}

/// People to send something to, and an optional message.
class ShareSheet extends StatefulWidget {
  const ShareSheet({
    super.key,
    required this.thing,
    required this.me,
    this.outside,
    this.messages = const MessageService(),
    this.find = findPeople,
    this.loadPerson,
  });

  /// The most people at once, so that sharing is not a way to send spam.
  static const most = 10;

  final SharedThing thing;
  final String me;
  final VoidCallback? outside;
  final MessageService messages;
  final Future<Map<String, Person>> Function(String query) find;
  final Future<Person> Function(String uid)? loadPerson;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  final _words = TextEditingController();
  late Future<List<String>> _suggested = widget.messages.suggestions();

  /// Who was chosen, each with the ID of their message.
  final Map<String, String> _chosen = {};
  bool _sending = false;
  String? _problem;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<Person> _person(String uid) => (widget.loadPerson ?? People.instance.load)(uid);

  void _choose(String uid) {
    if (_sending) return;
    HapticFeedback.selectionClick();
    setState(() {
      _problem = null;
      if (_chosen.remove(uid) != null) return;
      if (_chosen.length >= ShareSheet.most) {
        _problem = 'You can send it to ${ShareSheet.most} people at a time.';
        return;
      }
      _chosen[uid] = widget.messages.newId();
    });
  }

  Future<void> _send() async {
    if (_sending || _chosen.isEmpty) return;
    setState(() {
      _sending = true;
      _problem = null;
    });
    final people = Map.of(_chosen), sent = <String>[];
    await Future.wait([
      for (final MapEntry(key: uid, value: id) in people.entries)
        widget.messages
            .send(to: uid, id: id, text: _words.text.trim(), shared: widget.thing)
            .then((_) => sent.add(uid))
            .catchError((Object e) => debugPrint('Could not share: $e')),
    ]);
    if (!mounted) return;
    if (sent.length == people.length) {
      HapticFeedback.lightImpact();
      return Navigator.of(context).pop(
        sent.length == 1 ? 'Sent.' : 'Sent to ${sent.length} people.',
      );
    }
    // Those who have it are not sent it again.
    sent.forEach(_chosen.remove);
    setState(() {
      _sending = false;
      _problem = sent.isEmpty
          ? 'That could not be sent. Check your connection, then try again.'
          : 'Sent to ${sent.length}, but not to the people still chosen. They may not take messages from you.';
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        // Above the keyboard.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
          heightFactor: 0.78,
          child: Column(
            children: [
              Expanded(
                child: PeopleFinder(
                  hint: 'Search people',
                  me: widget.me,
                  find: widget.find,
                  chosen: _chosen.keys.toSet(),
                  onChosen: (uid, _) => _choose(uid),
                  child: _suggestions(),
                ),
              ),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      problem,
                      style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: _chosen.isEmpty ? _elsewhere() : _message(),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _elsewhere() => widget.outside == null
      ? const SizedBox.shrink()
      : SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const MarzIcon(MarzIcons.share, size: 22),
            label: const Text('Share outside MarzNet'),
            onPressed: () {
              Navigator.of(context).pop();
              widget.outside!();
            },
          ),
        );

  Widget _message() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _words,
            enabled: !_sending,
            minLines: 1,
            maxLines: 3,
            maxLength: 1000,
            buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Add a message'),
          ),
          const SizedBox(height: 10),
          PrimaryButton(
            label: _chosen.length == 1 ? 'Send' : 'Send to ${_chosen.length} people',
            busy: _sending,
            onPressed: _send,
          ),
        ],
      );

  Widget _suggestions() => FutureBuilder(
        future: _suggested,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: OrbitLoader(size: 44));
          }
          final people = snapshot.data;
          if (people == null) {
            return EmptyState(
              title: 'Your people could not be loaded',
              message: 'You can still search above.',
              actionLabel: 'Try again',
              onAction: () => setState(() => _suggested = widget.messages.suggestions()),
            );
          }
          if (people.isEmpty) {
            return const EmptyState(
              title: 'Nobody here yet',
              message: 'People you write to or follow show up here. Search to find someone.',
            );
          }
          return LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: (box.maxWidth / (92 * scale.clamp(1, 1.5))).floor().clamp(2, 8),
                  mainAxisExtent: 76 + 22 * scale,
                ),
                itemCount: people.length,
                itemBuilder: (context, index) => _Face(
                  key: ValueKey(people[index]),
                  person: _person(people[index]),
                  chosen: _chosen.containsKey(people[index]),
                  onTap: () => _choose(people[index]),
                ),
              );
            },
          );
        },
      );
}

class _Face extends StatefulWidget {
  const _Face({super.key, required this.person, required this.chosen, required this.onTap});

  final Future<Person> person;
  final bool chosen;
  final VoidCallback onTap;

  @override
  State<_Face> createState() => _FaceState();
}

class _FaceState extends State<_Face> {
  // Kept, so that choosing someone does not make their picture blink.
  late final _person = widget.person;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder(
      future: _person,
      builder: (context, snapshot) {
        final name = snapshot.data?.name ?? '';
        return Semantics(
          button: true,
          selected: widget.chosen,
          label: name,
          excludeSemantics: true,
          onTap: widget.onTap,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: widget.onTap,
            child: Column(
              children: [
                const SizedBox(height: 6),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          width: 2,
                          color: widget.chosen ? scheme.secondary : Colors.transparent,
                        ),
                      ),
                      child: UserAvatar(name: name, imageUrl: snapshot.data?.imageUrl, radius: 26),
                    ),
                    if (widget.chosen)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: CircleAvatar(
                          radius: 11,
                          backgroundColor: scheme.primary,
                          child: Icon(Icons.check, size: 15, color: scheme.onPrimary),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
