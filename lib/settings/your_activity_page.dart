import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/pages/saved_page.dart';
import 'package:myapp/services/comment_service.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/interactions.dart';
import 'package:myapp/services/like_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/settings/privacy_page.dart';
import 'package:myapp/settings/profile_menu.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/linked_item.dart' show itemName;
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';

/// What someone did on MarzNet, where others put them, and who can do that.
/// Only they can see any of it.
class YourActivityPage extends StatelessWidget {
  const YourActivityPage({super.key});

  @override
  Widget build(BuildContext context) {
    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: const Text('Your Activity')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const MenuHeading('What you did'),
          MenuEntry(
            icon: Icons.favorite_border,
            title: 'Likes',
            onTap: () => open(const LikesPage()),
          ),
          MenuEntry(
            icon: Icons.chat_bubble_outline,
            title: 'Comments',
            onTap: () => open(const YourCommentsPage()),
          ),
          MenuEntry(
            icon: Icons.bookmark_border,
            title: 'Recently saved',
            onTap: () => open(const SavedPage()),
          ),
          const MenuHeading('Where others put you'),
          MenuEntry(
            icon: Icons.person_pin_outlined,
            title: 'Tags',
            onTap: () => open(const YourTagsPage()),
          ),
          MenuEntry(
            icon: Icons.alternate_email,
            title: 'Mentions',
            onTap: () => open(const MentionsPage()),
          ),
          MenuEntry(
            icon: Icons.tune,
            title: 'How others can interact with you',
            onTap: () => open(const InteractionsPage()),
          ),
          MenuEntry(
            icon: Icons.person_add_alt,
            title: 'Follow requests',
            onTap: () => openFollowRequests(context),
          ),
          const MenuHeading('Your account'),
          MenuEntry(
            icon: Icons.history,
            title: 'Account history',
            onTap: () => open(const AccountHistoryPage()),
          ),
        ],
      ),
    );
  }
}

String? get _me => FirebaseAuth.instance.currentUser?.uid;

/// Loads the next few things, and says whether that was all of them.
typedef NextPage<T> = Future<({List<T> found, bool done})> Function();

/// A list that loads more near its end, where things can be taken out.
class ActivityList<T> extends StatefulWidget {
  const ActivityList({
    super.key,
    required this.open,
    required this.row,
    required this.emptyTitle,
    required this.emptyMessage,
  });

  /// Starts from the top.
  final NextPage<T> Function() open;

  /// One line. Its last argument runs a change, and takes the line out if that
  /// works.
  final Widget Function(
    BuildContext context,
    T thing,
    Future<void> Function(Future<void> Function() change, String done) takeOut,
  ) row;
  final String emptyTitle;
  final String emptyMessage;

  @override
  State<ActivityList<T>> createState() => _ActivityListState<T>();
}

class _ActivityListState<T> extends State<ActivityList<T>> {
  late NextPage<T> _next = widget.open();
  final List<T> _things = [];
  bool _loading = false;
  bool _failed = false;
  bool _done = false;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading || _done) return;
    final run = _run;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await _next();
      if (!mounted || run != _run) return;
      _things.addAll(page.found);
      _done = page.done;
    } catch (e) {
      debugPrint('Could not load activity: $e');
      if (!mounted || run != _run) return;
      _failed = true;
    }
    setState(() => _loading = false);
    // A page can hold nothing that still shows.
    if (_things.isEmpty && !_done && !_failed) await _load();
  }

  Future<void> _refresh() async {
    _run++;
    _next = widget.open();
    _things.clear();
    _loading = _done = false;
    await _load();
  }

  Future<void> _takeOut(T thing, Future<void> Function() change, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    String said;
    try {
      await change();
      said = done;
      if (mounted) setState(() => _things.remove(thing));
    } on ServerException catch (e) {
      said = e.message;
    } catch (e) {
      debugPrint('Could not change activity: $e');
      said = 'That did not work. Please try again.';
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    if (_things.isEmpty) {
      if (_loading) return const Center(child: OrbitLoader(size: 44));
      return _failed
          ? EmptyState(
              title: 'This could not be loaded',
              message: 'Check your connection, then try again.',
              actionLabel: 'Try again',
              onAction: _refresh,
            )
          : EmptyState(title: widget.emptyTitle, message: widget.emptyMessage);
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (scroll) {
          if (scroll.metrics.extentAfter < 400 && !_failed) _load();
          return false;
        },
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 4, bottom: 24),
          itemCount: _things.length + (_done ? 0 : 1),
          itemBuilder: (context, index) => index < _things.length
              ? KeyedSubtree(
                  key: ObjectKey(_things[index]),
                  child: widget.row(
                    context,
                    _things[index],
                    (change, done) => _takeOut(_things[index], change, done),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(12),
                  child: Center(
                    child: _loading
                        ? const OrbitLoader(size: 32)
                        : TextButton(
                            onPressed: _load,
                            child: Text(_failed ? 'Try again' : 'Show more'),
                          ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// One post, with what happened on it.
class PostRow extends StatefulWidget {
  const PostRow({
    super.key,
    this.post,
    this.postId,
    this.words,
    this.time,
    required this.action,
    required this.icon,
    required this.onAction,
    this.load = loadPost,
    this.loadPerson,
  }) : assert(post != null || postId != null);

  final FeedPost? post;
  final String? postId;

  /// What was said. The post's own words when it is null.
  final String? words;
  final DateTime? time;

  /// What the button does, in words.
  final String action;
  final IconData icon;
  final VoidCallback onAction;
  final Future<FeedPost?> Function(String id) load;
  final Future<Person> Function(String uid)? loadPerson;

  /// Null once it is gone, or not for this person to see.
  static Future<FeedPost?> loadPost(String id) async {
    try {
      final doc = await FirebaseFirestore.instance.collection('posts').doc(id).get();
      return doc.exists ? FeedPost.of(doc) : null;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  @override
  State<PostRow> createState() => _PostRowState();
}

class _PostRowState extends State<PostRow> {
  late final Future<(FeedPost?, Person?)> _shown = _load();

  Future<(FeedPost?, Person?)> _load() async {
    final post = widget.post ?? await widget.load(widget.postId!);
    if (post == null) return (null, null);
    return (post, await (widget.loadPerson ?? People.instance.load)(post.authorId));
  }

  static String _about(FeedPost post) {
    String text(String field) =>
        post.data[field] is String ? (post.data[field] as String).trim() : '';
    if (post.type == 'product') return itemName(post);
    final words = [text('caption'), text('title')].where((one) => one.isNotEmpty).firstOrNull;
    return words ??
        switch (post.type) {
          'video' => 'A video',
          'music' => 'A track',
          _ => 'A photo',
        };
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _shown,
        builder: (context, snapshot) {
          final scheme = Theme.of(context).colorScheme;
          final (post, person) = snapshot.data ?? (null, null);
          final waiting = !snapshot.hasData && !snapshot.hasError;
          final picture = post == null ? null : PostMedia.thumbOf(post.data);
          final blank = ColoredBox(
            color: scheme.surfaceContainer,
            child: post?.isMusic == true
                ? const Center(child: MarzIcon(MarzIcons.music, size: 22))
                : null,
          );
          final time = widget.time == null ? '' : ' · ${shortAge(widget.time!)}';
          return ListTile(
            minVerticalPadding: 8,
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(
                dimension: 52,
                child: picture == null
                    ? blank
                    : Image(
                        image: networkPhoto(picture, width: 200),
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, __, ___) => blank,
                      ),
              ),
            ),
            title: Text(
              widget.words ??
                  (post == null ? (waiting ? '' : 'This post is not available') : _about(post)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              waiting
                  ? ''
                  : post == null
                      ? 'It was deleted, or you cannot see it$time'
                      : 'By ${person?.name ?? 'someone'}$time',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: widget.action,
              icon: Icon(widget.icon),
              onPressed: widget.onAction,
            ),
            onTap: post == null ? null : () => openPost(context, post),
          );
        },
      );
}

NextPage<FeedPost> _posts(List<PostSource> sources) {
  final pager = MergedPager(sources, pageSize: 20, keep: (post) => !post.isStory);
  return () async {
    final found = await pager.next();
    return (found: found, done: pager.done);
  };
}

/// The posts someone likes. The heart takes a like away.
class LikesPage extends StatelessWidget {
  const LikesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('Likes')),
      body: me == null
          ? const SizedBox.shrink()
          : ActivityList<FeedPost>(
              open: () => _posts(likedBy(me)),
              emptyTitle: 'No likes yet',
              emptyMessage: 'Posts you like show up here. Only you can see this list.',
              row: (context, post, takeOut) => PostRow(
                post: post,
                action: 'Take away your like',
                icon: Icons.favorite,
                onAction: () => takeOut(
                  () => changeLike(post.id, me, like: false),
                  'Your like was taken away.',
                ),
              ),
            ),
    );
  }
}

/// The posts someone was tagged in, where they can take themselves off.
class YourTagsPage extends StatelessWidget {
  const YourTagsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      body: me == null
          ? const SizedBox.shrink()
          : ActivityList<FeedPost>(
              open: () => _posts(tagging(me, all: true)),
              emptyTitle: 'No tags yet',
              emptyMessage: 'Posts that others tag you in show up here.',
              row: (context, post, takeOut) => PostRow(
                post: post,
                action: 'Take me off this post',
                icon: Icons.person_remove_outlined,
                onAction: () => takeOut(
                  () => Server.takeMeOff(post.id),
                  'You were taken off this post.',
                ),
              ),
            ),
    );
  }
}

/// Pages through a query, newest first.
NextPage<QueryDocumentSnapshot<Map<String, dynamic>>> docPages(Query<Map<String, dynamic>> query) {
  const size = 20;
  QueryDocumentSnapshot<Map<String, dynamic>>? last;
  return () async {
    final page = last == null ? query : query.startAfterDocument(last!);
    final found = (await page.limit(size).get()).docs;
    if (found.isNotEmpty) last = found.last;
    return (found: found, done: found.length < size);
  };
}

/// Every comment someone wrote, wherever it is.
class YourCommentsPage extends StatelessWidget {
  const YourCommentsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('Comments')),
      body: me == null
          ? const SizedBox.shrink()
          : ActivityList<QueryDocumentSnapshot<Map<String, dynamic>>>(
              open: () => docPages(
                FirebaseFirestore.instance
                    .collectionGroup('comments')
                    .where('authorId', isEqualTo: me)
                    .orderBy('timestamp', descending: true),
              ),
              emptyTitle: 'No comments yet',
              emptyMessage: 'Comments you write show up here.',
              row: (context, doc, takeOut) {
                final comment = Comment.of(doc.id, doc.data());
                final postId = doc.reference.parent.parent!.id;
                return PostRow(
                  postId: postId,
                  words: comment.text,
                  time: comment.postedAt,
                  action: 'Delete this comment',
                  icon: Icons.delete_outline,
                  onAction: () async {
                    if (!await _sure(context)) return;
                    await takeOut(
                      () => CommentService(postId).delete(comment.id),
                      'Your comment was deleted.',
                    );
                  },
                );
              },
            ),
    );
  }

  static Future<bool> _sure(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete this comment?'),
          content: const Text('This cannot be undone.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ??
      false;
}

/// Posts and comments that mention someone, where they can undo the link.
class MentionsPage extends StatelessWidget {
  const MentionsPage({super.key});

  static Mention _read(Map<String, dynamic> data) => (
        postId: '${data['postId']}',
        commentId: data['commentId'] is String ? data['commentId'] as String : null,
        by: '${data['by']}',
        at: (data['at'] as Timestamp?)?.toDate() ?? DateTime.now(),
      );

  /// The comment's words, or null for the post's own.
  static Future<String?> _words(Mention mention) async {
    final commentId = mention.commentId;
    if (commentId == null) return null;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('posts')
          .doc(mention.postId)
          .collection('comments')
          .doc(commentId)
          .get();
      return doc.data()?['text'] as String? ?? 'This comment was deleted';
    } on FirebaseException {
      return 'This comment is not available';
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('Mentions')),
      body: me == null
          ? const SizedBox.shrink()
          : ActivityList<(Mention, String?)>(
              open: () {
                final next = docPages(
                  FirebaseFirestore.instance
                      .collection('users')
                      .doc(me)
                      .collection('mentions')
                      .orderBy('at', descending: true),
                );
                return () async {
                  final page = await next();
                  final mentions = [for (final doc in page.found) _read(doc.data())];
                  final words = await Future.wait(mentions.map(_words));
                  return (
                    found: [for (final (i, one) in mentions.indexed) (one, words[i])],
                    done: page.done,
                  );
                };
              },
              emptyTitle: 'No mentions yet',
              emptyMessage: 'When someone writes @ and your username, it shows up here.',
              row: (context, thing, takeOut) {
                final (mention, words) = thing;
                return PostRow(
                  postId: mention.postId,
                  words: words,
                  time: mention.at,
                  action: 'Remove this mention',
                  icon: Icons.link_off,
                  onAction: () => takeOut(
                    () => Server.takeMeOff(
                      mention.postId,
                      mention: true,
                      commentId: mention.commentId,
                    ),
                    'Your name no longer leads to you there.',
                  ),
                );
              },
            ),
    );
  }
}

/// What changed on someone's account, and what MarzNet told them about it. It
/// never holds a password, an address or where they were.
class AccountHistoryPage extends StatelessWidget {
  const AccountHistoryPage({super.key, this.load = _load});

  final Future<List<HistoryEntry>> Function() load;

  static Future<List<HistoryEntry>> _load() async {
    final me = _me;
    if (me == null) return const [];
    final person = FirebaseFirestore.instance.collection('users').doc(me);
    DateTime time(Object? value) => value is Timestamp ? value.toDate() : DateTime.now();
    final (user, changes, told) = await (
      person.get(),
      person.collection('history').orderBy('at', descending: true).limit(100).get(),
      person.collection('notifications').orderBy('createdAt', descending: true).limit(200).get(),
    ).wait;
    final joined = user.data()?['createdAt'];
    return [
      for (final doc in changes.docs)
        if (AccountChange(
          what: '${doc.data()['what']}',
          from: '${doc.data()['from'] ?? ''}',
          to: '${doc.data()['to'] ?? ''}',
          at: time(doc.data()['at']),
        ) case final change)
          (title: change.title, note: change.note, at: change.at),
      for (final doc in told.docs)
        if (doc.data()['kind'] == 'account')
          (
            title: '${doc.data()['title'] ?? 'MarzNet'}',
            note: '${doc.data()['body'] ?? ''}',
            at: time(doc.data()['createdAt']),
          ),
      if (joined is Timestamp) (title: 'You joined MarzNet', note: '', at: joined.toDate()),
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Account history')),
        body: ActivityList<HistoryEntry>(
          open: () => () async => (found: await load(), done: true),
          emptyTitle: 'Nothing yet',
          emptyMessage: 'Changes to your account show up here.',
          row: (context, entry, _) => ListTile(
            title: Text(entry.title, style: const TextStyle(fontWeight: FontWeight.w500)),
            subtitle: Text(
              [
                if (entry.note.isNotEmpty) entry.note,
                DateFormat('d MMMM y, HH:mm').format(entry.at),
              ].join('\n'),
            ),
          ),
        ),
      );
}

typedef HistoryEntry = ({String title, String note, DateTime at});

/// Who can tag and mention someone.
class InteractionsPage extends StatefulWidget {
  const InteractionsPage({super.key, this.load, this.save});

  final Future<InteractionChoices> Function()? load;
  final Future<void> Function(InteractionChoices choices)? save;

  @override
  State<InteractionsPage> createState() => _InteractionsPageState();
}

class _InteractionsPageState extends State<InteractionsPage> {
  InteractionChoices? _choices;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final choices = await (widget.load?.call() ?? Interactions.load(_me!));
      if (mounted) setState(() => _choices = choices);
    } catch (e) {
      debugPrint('Could not load who can interact: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _choose(InteractionChoices choices) async {
    final before = _choices;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _choices = choices);
    try {
      await (widget.save?.call(choices) ?? Interactions.save(_me!, choices));
    } catch (e) {
      debugPrint('Could not save who can interact: $e');
      if (mounted) setState(() => _choices = before);
      messenger.showSnackBar(
        const SnackBar(content: Text('That could not be saved. Please try again.')),
      );
    }
  }

  List<Widget> _group(String title, WhoCan now, ValueChanged<WhoCan> onChosen) => [
        MenuHeading(title),
        RadioGroup<WhoCan>(
          groupValue: now,
          onChanged: (who) {
            if (who != null && who != now) onChosen(who);
          },
          child: Column(
            children: [
              for (final who in WhoCan.values)
                RadioListTile(value: who, title: Text(who.label)),
            ],
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    return Scaffold(
      appBar: AppBar(title: const Text('How others can interact with you')),
      body: _failed
          ? EmptyState(
              title: 'This could not be loaded',
              message: 'Check your connection, then try again.',
              actionLabel: 'Try again',
              onAction: _load,
            )
          : choices == null
              ? const Center(child: OrbitLoader(size: 44))
              : ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    ..._group(
                      'Who can tag you',
                      choices.tag,
                      (who) => _choose((tag: who, mention: choices.mention)),
                    ),
                    ..._group(
                      'Who can mention you',
                      choices.mention,
                      (who) => _choose((tag: choices.tag, mention: who)),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: Text(
                        'Followers are people who follow you. This counts for new posts and '
                        'comments. To undo an older one, open Tags or Mentions.',
                      ),
                    ),
                  ],
                ),
    );
  }
}
