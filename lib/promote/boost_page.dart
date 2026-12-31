import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/pages/post_detail_page.dart' show openPostById;
import 'package:myapp/plus/plus_page.dart';
import 'package:myapp/promote/promotions.dart' hide Boost;
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/linked_item.dart' show itemName;
import 'package:myapp/widgets/orbit.dart';

/// What the server says someone can do with boosts.
typedef BoostChoices = ({
  bool open,
  int daysPerCredit,
  int mostCredits,
  int monthly,
  int bought,
  DateTime? renewsAt,
  int recentDevices,
});

typedef StartBoost = Future<DateTime> Function(String id, {String? postId, required int credits});

/// Opens the page to boost [post], or the person's own profile when it is null.
Future<void> openBoost(BuildContext context, {FeedPost? post}) async {
  final messenger = ScaffoldMessenger.of(context);
  final until = await Navigator.of(context).push<DateTime>(
    MaterialPageRoute(builder: (_) => BoostPage(post: post)),
  );
  if (until != null) {
    messenger.showSnackBar(
      SnackBar(content: Text('Your boost runs until ${DateFormat('EEEE d MMMM').format(until)}.')),
    );
  }
}

/// Chooses how long to boost something, and shows what that takes.
class BoostPage extends StatefulWidget {
  const BoostPage({
    super.key,
    this.post,
    this.load = Server.boostChoices,
    this.start = Server.startBoost,
    this.newId = _newId,
  });

  final FeedPost? post;
  final Future<BoostChoices> Function() load;
  final StartBoost start;
  final String Function() newId;

  static String _newId() => FirebaseFirestore.instance.collection('boosts').doc().id;

  @override
  State<BoostPage> createState() => _BoostPageState();
}

class _BoostPageState extends State<BoostPage> {
  late Future<BoostChoices> _choices = widget.load();

  /// Kept, so trying again after a lost answer does not start a second one.
  late final String _id = widget.newId();
  int _credits = 1;
  bool _busy = false;
  String? _error;

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final until = await widget.start(_id, postId: widget.post?.id, credits: _credits);
      if (mounted) Navigator.pop(context, until);
    } catch (e) {
      debugPrint('Could not start a boost: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ServerException
            ? e.message
            : 'That did not work. Nothing was used, so please try again.';
      });
    }
  }

  Widget _what() {
    final post = widget.post;
    final scheme = Theme.of(context).colorScheme;
    final picture = post == null ? null : PostMedia.thumbOf(post.data);
    final caption = post?.data['caption'];
    final name = switch (post) {
      null => 'Your profile',
      final item when item.type == 'product' => itemName(item),
      _ when caption is String && caption.trim().isNotEmpty => caption.trim(),
      _ => 'Your post',
    };
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox.square(
            dimension: 64,
            child: picture == null
                ? ColoredBox(
                    color: scheme.surfaceContainer,
                    child: const Icon(Icons.campaign_outlined),
                  )
                : Image(
                    image: networkPhoto(picture, width: 200),
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, __, ___) => ColoredBox(color: scheme.surfaceContainer),
                  ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Boost')),
        body: FutureBuilder(
          future: _choices,
          builder: (context, snapshot) {
            final choices = snapshot.data;
            if (snapshot.hasError) {
              return EmptyState(
                title: 'Boosts could not be loaded',
                message: 'Check your connection, then try again.',
                actionLabel: 'Try again',
                onAction: () => setState(() {
                  _choices = widget.load();
                }),
              );
            }
            if (choices == null) return const Center(child: OrbitLoader(size: 44));
            if (!choices.open) {
              return const EmptyState(
                title: 'Boosts are not open yet',
                message: 'We will say so in the app when they are.',
              );
            }
            return _form(choices);
          },
        ),
      );

  Widget _form(BoostChoices choices) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.45, color: scheme.onSurfaceVariant);
    final have = choices.monthly + choices.bought;
    final days = _credits * choices.daysPerCredit;
    final people = NumberFormat.decimalPattern('en_GB').format(choices.recentDevices);
    String boosts(int count) => count == 1 ? '1 boost' : '$count boosts';
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: MergeSemantics(
            child: Row(
              children: [
                Expanded(child: Text(label, style: const TextStyle(fontSize: 16))),
                const SizedBox(width: 12),
                Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _what(),
        const SizedBox(height: 24),
        const Text('How long', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (var credits = 1; credits <= choices.mostCredits; credits++)
              ChoiceChip(
                label: Text('${credits * choices.daysPerCredit} days'),
                selected: _credits == credits,
                onSelected: _busy ? null : (_) => setState(() => _credits = credits),
              ),
          ],
        ),
        const SizedBox(height: 16),
        line('This uses', boosts(_credits)),
        line('You have', boosts(have)),
        if (choices.monthly > 0 && choices.renewsAt != null)
          Text(
            '${choices.monthly} from MarzNet Plus, until '
            '${DateFormat('d MMMM').format(choices.renewsAt!)}. These are used first.',
            style: quiet,
          ),
        const SizedBox(height: 16),
        Text('Who could see it', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(
          '$people ${choices.recentDevices == 1 ? 'phone' : 'phones'} opened MarzNet in the last '
          'week, so it cannot reach more than about that many. How many people see it in '
          '$days days depends on who opens their feed. You will see the real numbers here.',
          style: quiet,
        ),
        const SizedBox(height: 16),
        Text(
          'It is marked as Promoted. Stopping early does not give the boost back.',
          style: quiet,
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
            ),
          ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: have < _credits ? 'Not enough boosts' : 'Boost for $days days',
          busy: _busy,
          onPressed: have < _credits ? null : _start,
        ),
        if (have < _credits && Promotions.instance.settings.value.plusOn)
          TextButton(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PlusPage()),
              );
              if (mounted) {
                setState(() {
                  _choices = widget.load();
                });
              }
            },
            child: const Text('Get more boosts'),
          ),
      ],
    );
  }
}

/// One boost and how it went.
typedef BoostRecord = ({
  String id,
  String? postId,
  String status,
  DateTime startedAt,
  DateTime endsAt,
  int credits,
  int views,
  int taps,
});

/// Everything someone boosted, with what is really known about each.
class YourBoostsPage extends StatefulWidget {
  const YourBoostsPage({super.key, this.load = _load, this.stop = Server.stopBoost});

  final Future<List<BoostRecord>> Function() load;
  final Future<void> Function(String id) stop;

  static Future<List<BoostRecord>> _load() async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return const [];
    final store = FirebaseFirestore.instance;
    final found = await store
        .collection('boosts')
        .where('ownerId', isEqualTo: me)
        .orderBy('startAt', descending: true)
        .limit(50)
        .get();
    return Future.wait([
      for (final doc in found.docs)
        store.collection('boostStats').doc(doc.id).get().then((stats) {
          int number(String name) => (stats.data()?[name] as num?)?.toInt() ?? 0;
          DateTime time(String name) => (doc.data()[name] as Timestamp).toDate();
          return (
            id: doc.id,
            postId: doc.data()['postId'] as String?,
            status: '${doc.data()['status']}',
            startedAt: time('startAt'),
            endsAt: time('endAt'),
            credits: number('credits'),
            views: number('views'),
            taps: number('taps'),
          );
        }),
    ]);
  }

  @override
  State<YourBoostsPage> createState() => _YourBoostsPageState();
}

class _YourBoostsPageState extends State<YourBoostsPage> {
  late Future<List<BoostRecord>> _boosts = widget.load();

  Future<void> _refresh() async {
    final fresh = widget.load();
    setState(() {
      _boosts = fresh;
    });
    await fresh.then((_) {}, onError: (_) {});
  }

  Future<void> _stop(BoostRecord boost) async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop this boost?'),
        content: const Text('It does not come back to your boosts.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Stop')),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await widget.stop(boost.id);
      if (mounted) await _refresh();
    } catch (e) {
      debugPrint('Could not stop a boost: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('That did not work. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Your boosts'),
          actions: [
            IconButton(
              tooltip: 'Boost your profile',
              icon: const Icon(Icons.add),
              onPressed: () async {
                await openBoost(context);
                if (mounted) await _refresh();
              },
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: FutureBuilder(
          future: _boosts,
          builder: (context, snapshot) {
            final boosts = snapshot.data;
            if (snapshot.hasError) {
              return EmptyState(
                title: 'Your boosts could not be loaded',
                message: 'Check your connection, then try again.',
                actionLabel: 'Try again',
                onAction: _refresh,
              );
            }
            if (boosts == null) return const Center(child: OrbitLoader(size: 44));
            if (boosts.isEmpty) {
              return const EmptyState(
                title: 'No boosts yet',
                message: 'Open the menu on one of your posts to boost it.',
              );
            }
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 24),
                children: [for (final boost in boosts) _row(boost)],
              ),
            );
          },
        ),
      );

  Widget _row(BoostRecord boost) {
    final running = boost.status == 'running' && boost.endsAt.isAfter(DateTime.now());
    final date = DateFormat('d MMM');
    return ListTile(
      minVerticalPadding: 12,
      title: Text(
        boost.postId == null ? 'Your profile' : 'A post',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${running ? 'Running until ${date.format(boost.endsAt)}' : boost.status == 'stopped' ? 'Stopped' : 'Finished'}'
        ', started ${date.format(boost.startedAt)}\n'
        'Seen by ${boost.views}, opened by ${boost.taps}, used ${boost.credits}',
      ),
      trailing: running
          ? TextButton(onPressed: () => _stop(boost), child: const Text('Stop'))
          : null,
      onTap: boost.postId == null ? null : () => openPostById(context, boost.postId!),
    );
  }
}
