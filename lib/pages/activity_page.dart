import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/promote/boost_page.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/services/reads_service.dart';
import 'package:myapp/settings/privacy_page.dart';
import 'package:myapp/shop/open_order.dart';
import 'package:myapp/shop/reviews_page.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Who commented on, liked and followed the signed-in person.
class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  final _activity = ActivityService.instance;
  Set<Object> _new = const {};

  @override
  void initState() {
    super.initState();
    _refresh();
    // While this tab is hidden, a dot on it means there is more to load here.
    _activity.hasNew.addListener(_seeNew);
  }

  @override
  void dispose() {
    _activity.hasNew.removeListener(_seeNew);
    super.dispose();
  }

  /// The kinds folded away, until the app closes.
  static final _folded = <String>{};

  List<Widget> _group(String title, List<Widget> rows, {int fresh = 0}) {
    if (rows.isEmpty) return const [];
    final open = !_folded.contains(title);
    return [
      ActivityHeading(
        title: title,
        count: rows.length,
        fresh: fresh,
        open: open,
        onTap: () => setState(() {
          open ? _folded.add(title) : _folded.remove(title);
        }),
      ),
      if (open) ...rows,
    ];
  }

  Future<void> _refresh() async {
    await _activity.load();
    if (mounted) _seeNew();
  }

  /// Keeps the marks on screen after telling the account they were seen.
  void _seeNew() {
    final fresh = <Object>{
      ..._activity.comments.where(_activity.isNew),
      ..._activity.messages.where(_activity.isNewMessage),
    };
    if (fresh.isEmpty || !mounted) return;
    setState(() => _new = fresh);
    ReadsService.instance.markActivitySeen();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Activity'), centerTitle: false),
      body: ListenableBuilder(
        listenable: _activity,
        builder: (context, _) {
          if (!_activity.loaded) {
            return _activity.failed
                ? EmptyState(
                    title: 'Activity could not be loaded',
                    message: 'Check your connection, then try again.',
                    actionLabel: 'Try again',
                    onAction: _refresh,
                  )
                : const Center(child: OrbitLoader(size: 48));
          }
          final empty =
              _activity.comments.isEmpty &&
                  _activity.liked.isEmpty &&
                  _activity.followers.isEmpty &&
                  _activity.messages.isEmpty;
          return RefreshIndicator(
            onRefresh: _refresh,
            child: empty
                ? const CustomScrollView(
                    physics: AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyState(
                          title: 'Nothing yet',
                          message: 'Comments, likes and new followers show up here.',
                        ),
                      ),
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      ..._group(
                        'From MarzNet',
                        fresh: _activity.messages.where(_new.contains).length,
                        [
                          for (final message in _activity.messages)
                            MessageRow(message: message, isNew: _new.contains(message)),
                        ],
                      ),
                      ..._group(
                        'Comments',
                        fresh: _activity.comments.where(_new.contains).length,
                        [
                          for (final comment in _activity.comments)
                            _CommentRow(comment: comment, isNew: _new.contains(comment)),
                        ],
                      ),
                      ..._group('Likes', [
                        for (final post in _activity.liked) _LikesRow(post: post),
                      ]),
                      ..._group('Followers', [
                        for (final uid in _activity.followers)
                          CreatorRow(key: ValueKey(uid), uid: uid, subtitle: 'Follows you'),
                      ]),
                      const SizedBox(height: 24),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

/// The name of one kind of activity. Tapping it folds that kind away or opens
/// it again.
class ActivityHeading extends StatelessWidget {
  const ActivityHeading({
    super.key,
    required this.title,
    required this.count,
    required this.open,
    required this.onTap,
    this.fresh = 0,
  });

  final String title;
  final int count;

  /// How many are new.
  final int fresh;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      header: true,
      button: true,
      expanded: open,
      label: '$title, $count${fresh == 0 ? '' : ', $fresh new'}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: const TextStyle(fontSize: 15),
                    children: [
                      TextSpan(text: title, style: const TextStyle(fontWeight: FontWeight.w700)),
                      TextSpan(
                        text: '   $count',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              if (fresh > 0 && !open)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '$fresh new',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                ),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: Icon(Icons.expand_more, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Something about the person's account or orders.
class MessageRow extends StatelessWidget {
  const MessageRow({super.key, required this.message, this.isNew = false});

  final AccountMessage message;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final order = message.orderId, post = message.postId;
    final VoidCallback? open = message.asksToFollow
        ? () => openFollowRequests(context)
        : message.isReview
            ? () => openMyReviews(context)
            : message.isBoost
                ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const YourBoostsPage()),
                    )
                : order != null
                    ? () => openOrder(context, order)
                    : post != null
                        ? () => openPostById(context, post)
                        : null;
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 12,
            child: isNew
                ? Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Semantics(
                      label: 'New',
                      child: CircleAvatar(radius: 4, backgroundColor: scheme.secondary),
                    ),
                  )
                : null,
          ),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: const TextStyle(fontSize: 15, height: 1.4),
                children: [
                  TextSpan(
                    text: message.title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: '  ${shortAge(message.sentAt)}\n',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  TextSpan(text: message.body),
                ],
              ),
            ),
          ),
          if (open != null)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 2),
              child: Icon(Icons.chevron_right, size: 20, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
    if (open == null) return row;
    return InkWell(
      onTap: open,
      child: row,
    );
  }
}

class _CommentRow extends StatelessWidget {
  const _CommentRow({required this.comment, required this.isNew});

  final ActivityComment comment;
  final bool isNew;

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: People.instance.load(comment.authorId),
        builder: (context, snapshot) => _Row(
          person: snapshot.data,
          isNew: isNew,
          text: 'commented: \u201c${comment.text}\u201d',
          age: shortAge(comment.postedAt),
          post: comment.post,
        ),
      );
}

class _LikesRow extends StatelessWidget {
  const _LikesRow({required this.post});

  final FeedPost post;

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final people = [for (final uid in post.likes) if (uid is String && uid != me) uid];
    if (people.isEmpty) return const SizedBox.shrink();
    final others = people.length - 1;
    return FutureBuilder(
      future: People.instance.load(people.last),
      builder: (context, snapshot) => _Row(
        person: snapshot.data,
        text: switch (others) {
          0 => 'liked your post',
          1 => 'and 1 other liked your post',
          _ => 'and $others others liked your post',
        },
        post: post,
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.person,
    required this.text,
    required this.post,
    this.age,
    this.isNew = false,
  });

  final Person? person;
  final String text;
  final FeedPost post;
  final String? age;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = postImageUrl(post.data);
    return InkWell(
      onTap: () => openPost(context, post),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
        child: Row(
          children: [
            SizedBox(
              width: 12,
              child: isNew
                  ? Semantics(
                      label: 'New',
                      child: CircleAvatar(radius: 4, backgroundColor: scheme.secondary),
                    )
                  : null,
            ),
            UserAvatar(name: person?.name ?? '', imageUrl: person?.imageUrl, radius: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  style: const TextStyle(fontSize: 15, height: 1.35),
                  children: [
                    TextSpan(
                      text: '${person?.name ?? ''} ',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: text),
                    if (age != null)
                      TextSpan(
                        text: '  $age',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox.square(
                dimension: 44,
                child: url == null
                    ? ColoredBox(
                        color: scheme.surfaceContainer,
                        child: post.isMusic
                            ? Center(
                                child: MarzIcon(
                                  MarzIcons.music,
                                  size: 20,
                                  color: scheme.onSurface,
                                ),
                              )
                            : Icon(Icons.notes, size: 20, color: scheme.secondary),
                      )
                    : Image(
                        image: networkPhoto(url, width: 132),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => ColoredBox(color: scheme.surfaceContainer),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
