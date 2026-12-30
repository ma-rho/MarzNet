import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/pages/conversations_page.dart';
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/pages/story_viewer_page.dart';
import 'package:myapp/ads/adverts.dart';
import 'package:myapp/promote/promoted.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/reads_service.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/feed_video.dart' show MediaFinished;
import 'package:myapp/widgets/main_logo_widget.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_widget.dart';
import 'package:myapp/widgets/skeleton.dart';
import 'package:myapp/widgets/stories_row.dart';

/// Stories, then posts: a mix picked for this person, or only people they
/// follow.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final String? _me = FirebaseAuth.instance.currentUser?.uid;
  final _scroll = ScrollController();
  bool _following = false;
  Set<String> _followedInFeed = const {};
  final _tabs = GlobalKey();
  DateTime _touchedAt = DateTime.now();

  late Stream<Map<String, Map<String, dynamic>>> _storyRecords = StoryService.watch();

  final _promoted = PromotedMix();
  int _above = 0;
  late final _forYouFeed = FeedController(
    () async {
      _above = 0;
      await (_promoted.start(), _me == null ? Future<void>.value() : FollowService.instance.load()).wait;
      return MergedPager(everyone(), pageSize: 20, keep: (post) => !post.isStory);
    },
    arrange: (page) {
      final posts = _promoted.into(
        rankForYou(
          page,
          following: FollowService.instance.ids,
          now: DateTime.now(),
        ),
      );
      final above = _above;
      _above += posts.length;
      return Adverts.allowed
          ? withAdverts(
              posts,
              every: Promotions.instance.settings.value.adEvery,
              before: above,
            )
          : posts;
    },
  );

  late final _followingFeed = FeedController(() async {
    _followedInFeed = await FollowService.instance.load();
    return MergedPager(
      postsBy(_followedInFeed, whole: await FollowService.privateAmong(_followedInFeed)),
      keep: (post) => !post.isStory,
    );
  });

  FeedController get _feed => _following ? _followingFeed : _forYouFeed;

  @override
  void initState() {
    super.initState();
    _forYouFeed.loadMore();
    postAdded.addListener(_forYouFeed.refresh);
  }

  @override
  void dispose() {
    postAdded.removeListener(_forYouFeed.refresh);
    _forYouFeed.dispose();
    _followingFeed.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _show({required bool following}) {
    if (_following == following) return;
    HapticFeedback.selectionClick();
    setState(() => _following = following);
    if (!following) return;
    final changed = !setEquals(_followedInFeed, FollowService.instance.ids);
    if (_followingFeed.isFresh || changed) _followingFeed.refresh();
  }

  /// Goes on to the next post once a video, or a sound with photos, has played
  /// three times. Only when nobody touched anything meanwhile.
  bool _moveOn(MediaFinished finished, BuildContext post) {
    final box = post.findRenderObject();
    final top = _tabs.currentContext?.findRenderObject() as RenderBox? ??
        context.findRenderObject() as RenderBox?;
    if (box is! RenderBox ||
        top == null ||
        !_scroll.hasClients ||
        _scroll.position.isScrollingNotifier.value ||
        DateTime.now().difference(_touchedAt) < finished.lasted ||
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        !TickerMode.valuesOf(context).enabled ||
        // A screen reader would lose its place.
        MediaQuery.accessibleNavigationOf(context)) {
      return true;
    }
    final header = top.localToGlobal(Offset(0, _tabs.currentContext == null ? 0 : top.size.height)).dy;
    final next = _scroll.offset + box.localToGlobal(Offset(0, box.size.height)).dy - header;
    final to = next.clamp(_scroll.offset, _scroll.position.maxScrollExtent).toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(to);
    } else {
      _scroll.animateTo(to, duration: const Duration(milliseconds: 420), curve: Curves.easeInOut);
    }
    return true;
  }

  void _addStory() {
    final me = _me;
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to add a story.')),
      );
      return;
    }
    createStory(context, uid: me);
  }

  void _openStories(List<List<Story>> groups, int start) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => StoryViewerPage(
          groups: groups,
          start: start,
          currentUserId: _me,
          source: StorySource.live(_me),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const MainLogoWidget(size: 27),
        centerTitle: false,
        actions: [
          const CreateButton(),
          if (_me != null) const _InboxButton(),
          const SizedBox(width: 4),
        ],
      ),
      body: Listener(
        onPointerDown: (_) => _touchedAt = DateTime.now(),
        child: RefreshIndicator(
        onRefresh: () {
          HapticFeedback.lightImpact();
          // Starts the last 24 hours again from now.
          setState(() => _storyRecords = StoryService.watch());
          return _feed.refresh();
        },
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _stories()),
            if (_me != null)
              PinnedHeaderSliver(
                child: FeedTabs(
                  key: _tabs,
                  labels: const ['For you', 'Following'],
                  selected: _following ? 1 : 0,
                  onSelected: (index) => _show(following: index == 1),
                ),
              ),
            ListenableBuilder(listenable: _feed, builder: (context, _) => _posts()),
          ],
        ),
        ),
      ),
    );
  }

  Widget _stories() => StreamBuilder(
        stream: _storyRecords,
        builder: (context, snapshot) => ListenableBuilder(
          listenable: FollowService.instance,
          builder: (context, _) => StoriesRow(
            groups: Story.arrange(
              snapshot.data ?? const {},
              now: DateTime.now(),
              following: FollowService.instance.ids,
              me: _me,
            ),
            currentUserId: _me,
            loadPerson: People.instance.load,
            onAdd: _addStory,
            onOpen: _openStories,
          ),
        ),
      );

  Widget _posts() {
    final feed = _feed;
    if (feed.isFresh) {
      return SliverList.builder(itemCount: 2, itemBuilder: (_, __) => const PostSkeleton());
    }
    if (feed.posts.isEmpty && (feed.done || feed.failed)) {
      return SliverFillRemaining(hasScrollBody: false, child: _empty(feed));
    }
    final people = _following
        ? const <String>[]
        : suggestCreators(feed.posts, following: FollowService.instance.ids, me: _me);
    // Suggestions sit after the second post, once there are a few to show.
    final suggestAt = _me != null && people.length >= 2 && feed.posts.length > 2 ? 2 : -1;
    final extra = suggestAt < 0 ? 0 : 1;
    return SliverList.builder(
      itemCount: feed.posts.length + extra + 1,
      itemBuilder: (context, index) {
        if (index == suggestAt) return SuggestedCreators(people: people);
        final position = suggestAt >= 0 && index > suggestAt ? index - 1 : index;
        if (position >= feed.posts.length) {
          return FeedEnd(feed: feed, message: 'You\u2019re all caught up.');
        }
        final post = feed.posts[position];
        if (post.type == advertPlace) return AdvertSlot(key: ValueKey(post.id));
        if (post.type == promotedProfile) {
          return PromotedProfileCard(
            key: ValueKey(post.id),
            uid: post.authorId,
            boostId: post.data.boostId!,
          );
        }
        return Builder(
          key: ValueKey(post.id),
          builder: (context) => NotificationListener<MediaFinished>(
            onNotification: (finished) => _moveOn(finished, context),
            child: PostWidget(
              post: post.data,
              postId: post.id,
              showFollow: !_following,
            ),
          ),
        );
      },
    );
  }

  Widget _empty(FeedController feed) {
    if (feed.failed) {
      return EmptyState(
        title: 'Posts could not be loaded',
        message: 'Check your connection, then try again.',
        actionLabel: 'Try again',
        onAction: feed.refresh,
      );
    }
    if (!_following) {
      return const EmptyState(
        title: 'Nothing here yet',
        message: 'Posts will show up here. Share the first one with + at the top.',
      );
    }
    final people =
        suggestCreators(_forYouFeed.posts, following: FollowService.instance.ids, me: _me);
    return Column(
      children: [
        Expanded(
          child: EmptyState(
            title: 'Your feed starts with people',
            message: _followedInFeed.isEmpty
                ? 'Follow someone and their posts appear here.'
                : 'The people you follow have not posted yet.',
          ),
        ),
        if (people.isNotEmpty) SuggestedCreators(people: people),
      ],
    );
  }
}

class _InboxButton extends StatelessWidget {
  const _InboxButton();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ReadsService.instance,
        builder: (context, _) => InboxIcon(
          unread: ReadsService.instance.unreadChats,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ConversationsPage()),
          ),
        ),
      );
}

/// The Inbox icon, with how many conversations have something new.
class InboxIcon extends StatelessWidget {
  const InboxIcon({super.key, required this.unread, required this.onPressed});

  final int unread;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: unread == 0 ? 'Inbox' : 'Inbox, $unread unread',
      onPressed: onPressed,
      icon: Badge(
        isLabelVisible: unread > 0,
        backgroundColor: scheme.primary,
        textColor: scheme.onPrimary,
        // Clear of the icon's coral detail.
        offset: const Offset(9, -7),
        label: ExcludeSemantics(child: Text(unread > 9 ? '9+' : '$unread')),
        child: const MarzIcon(MarzIcons.chat, size: 26),
      ),
    );
  }
}

/// Text tabs with a thin line under the chosen one.
class FeedTabs extends StatelessWidget {
  const FeedTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SingleChildScrollView(
        // Only moves when large text or many tabs need more room.
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          children: [
            for (final (index, label) in labels.indexed)
              Semantics(
                button: true,
                selected: index == selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelected(index),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    margin: const EdgeInsets.only(right: 24),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          width: 2,
                          color: index == selected ? scheme.secondary : Colors.transparent,
                        ),
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: index == selected ? FontWeight.w700 : FontWeight.w500,
                        color: index == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
