import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/orbit.dart';

typedef PrivacyChange = Future<({bool isPrivate, int forSale})> Function(bool on, {bool unlist});

/// Makes an account private, so that only followers see what it shares.
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, this.load = _load, this.change = Server.setPrivate});

  final Future<bool> Function() load;
  final PrivacyChange change;

  static Future<bool> _load() =>
      ProfileService.isPrivate(FirebaseAuth.instance.currentUser!.uid);

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  bool? _private;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final now = await widget.load();
      if (mounted) {
        setState(() {
          _private = now;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('Could not load who sees the account: $e');
      if (mounted) setState(() => _error = 'This could not be loaded. Please try again.');
    }
  }

  Future<void> _set(bool on, {bool unlist = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    var forSale = 0;
    String? error;
    try {
      final done = await widget.change(on, unlist: unlist);
      forSale = done.forSale;
      if (mounted) setState(() => _private = done.isPrivate);
    } on ServerException catch (e) {
      error = e.message;
    } catch (e) {
      debugPrint('Could not change who sees the account: $e');
      error = 'That did not work. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (forSale > 0 && await _agreesToUnlist(forSale) && mounted) await _set(true, unlist: true);
  }

  Future<bool> _agreesToUnlist(int count) async {
    final things = count == 1 ? 'your item' : 'your $count items';
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Take $things off sale?'),
            content: const Text(
              'A private account cannot sell. They are kept as paused, and you can put them '
              'back on sale once your account is public again.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Stay public'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Take off sale'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isPrivate = _private;
    return Scaffold(
      appBar: AppBar(title: const Text('Private account')),
      body: isPrivate == null && _error == null
          ? const Center(child: OrbitLoader(size: 44))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                if (isPrivate != null)
                  SwitchListTile(
                    title: const Text('Private account'),
                    subtitle: Text(
                      isPrivate
                          ? 'Only followers see what you share'
                          : 'Everyone sees what you share',
                    ),
                    value: isPrivate,
                    onChanged: _busy ? null : _set,
                  ),
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
                    ),
                  ),
                if (isPrivate == null)
                  Center(child: TextButton(onPressed: _start, child: const Text('Try again'))),
                for (final line in const [
                  'New people have to ask to follow you. Those who follow you now stay, and you '
                      'can remove them from your list of followers.',
                  'Your posts, videos, music and stories are hidden from everyone else. People '
                      'you tag can still see that post.',
                  'Your name, picture and bio stay public. So do sounds you added to Sounds.',
                  'You cannot sell from a private account. Orders have to finish first, and '
                      'anything for sale has to come off sale.',
                ])
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Text(
                      line,
                      style: TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
    );
  }
}

void openFollowRequests(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const FollowRequestsPage()),
    );

/// The people who asked to follow a private account.
class FollowRequestsPage extends StatefulWidget {
  const FollowRequestsPage({super.key, this.watch = _watch, this.answer = Server.answerFollow});

  final Stream<List<String>> Function() watch;
  final Future<void> Function(String uid, {required bool accept}) answer;

  static Stream<List<String>> _watch() => FirebaseFirestore.instance
      .collection('users')
      .doc(FirebaseAuth.instance.currentUser!.uid)
      .collection('followRequests')
      .orderBy('askedAt', descending: true)
      .limit(100)
      .snapshots()
      .map((found) => [for (final doc in found.docs) doc.id]);

  @override
  State<FollowRequestsPage> createState() => _FollowRequestsPageState();
}

class _FollowRequestsPageState extends State<FollowRequestsPage> {
  late final _requests = widget.watch();

  /// Answered, but not gone from the list yet.
  final Set<String> _busy = {};

  Future<void> _answer(String uid, {required bool accept}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy.add(uid));
    try {
      await widget.answer(uid, accept: accept);
    } catch (e) {
      debugPrint('Could not answer a follow request: $e');
      if (mounted) setState(() => _busy.remove(uid));
      messenger.showSnackBar(
        const SnackBar(content: Text('That did not work. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Follow requests')),
        body: StreamBuilder(
          stream: _requests,
          builder: (context, snapshot) {
            final people = snapshot.data;
            if (snapshot.hasError) {
              return const EmptyState(
                title: 'Requests could not be loaded',
                message: 'Check your connection, then open this page again.',
              );
            }
            if (people == null) return const Center(child: OrbitLoader(size: 44));
            if (people.isEmpty) {
              return const EmptyState(
                title: 'No requests',
                message: 'When your account is private, people who ask to follow you show up here.',
              );
            }
            return ListView(
              children: [
                for (final uid in people)
                  CreatorRow(
                    key: ValueKey(uid),
                    uid: uid,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton.filled(
                          tooltip: 'Accept',
                          style: IconButton.styleFrom(
                            foregroundColor: Theme.of(context).colorScheme.onPrimary,
                          ),
                          icon: const Icon(Icons.check, size: 20),
                          onPressed: _busy.contains(uid) ? null : () => _answer(uid, accept: true),
                        ),
                        IconButton(
                          tooltip: 'Decline',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _busy.contains(uid) ? null : () => _answer(uid, accept: false),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      );
}
