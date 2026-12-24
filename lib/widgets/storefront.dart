import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:myapp/pages/follow_listings_page.dart';
import 'package:myapp/pages/home_page.dart' show FeedTabs;
import 'package:myapp/pages/photo_viewer_page.dart';
import 'package:myapp/pages/saved_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// The parts of someone's profile.
enum StorefrontTab {
  posts('Posts', null, PostLayout.squares),
  videos('Videos', 'video', PostLayout.tall),
  music('Music', 'music', PostLayout.tracks),
  shop('Shop', 'product', PostLayout.items),

  /// Only on your own profile, and only you can see it.
  saved('Saved', null, PostLayout.squares);

  const StorefrontTab(this.label, this.type, this.layout);

  final String label;

  /// The type of post it shows. Null for all of them.
  final String? type;
  final PostLayout layout;

  static List<StorefrontTab> of({required bool isOwn}) =>
      [for (final tab in values) if (isOwn || tab != saved) tab];

  (String, String) empty({required bool isOwn}) => switch (this) {
        posts => ('No posts yet', isOwn ? 'Share your first one with + on Home.' : 'Check back soon.'),
        videos => ('No videos yet', isOwn ? 'Share one with + on Home.' : 'Check back soon.'),
        music => (
            'No music yet',
            isOwn ? 'Add a song, beat or sound with + on Home.' : 'Check back soon.',
          ),
        shop => (
            'Nothing for sale yet',
            isOwn ? 'List an item with + on Home, then Sell.' : 'Check back soon.',
          ),
        saved => ('Nothing saved yet', ''),
      };
}

/// A profile with its posts and shop, for [uid]. Loads everything it shows.
class Storefront extends StatefulWidget {
  const Storefront({super.key, required this.uid, required this.isOwn, required this.actions});

  final String uid;
  final bool isOwn;

  /// The buttons under the bio.
  final List<Widget> actions;

  @override
  State<Storefront> createState() => _StorefrontState();
}

class _StorefrontState extends State<Storefront> {
  late final Stream<Profile?> _profile = ProfileService.watch(widget.uid);
  final _refreshed = ValueNotifier(0);
  ProfileStats? _stats;
  late bool _follows = FollowService.instance.follows(widget.uid);

  @override
  void initState() {
    super.initState();
    _count();
    FollowService.instance.addListener(_followChanged);
    if (widget.isOwn) postAdded.addListener(_refresh);
    postRemoved.addListener(_count);
  }

  @override
  void dispose() {
    FollowService.instance.removeListener(_followChanged);
    postAdded.removeListener(_refresh);
    postRemoved.removeListener(_count);
    _refreshed.dispose();
    super.dispose();
  }

  Future<void> _count() async {
    try {
      final stats = await ProfileService.stats(widget.uid);
      if (mounted) setState(() => _stats = stats);
    } catch (e) {
      // The old numbers, or none, are better than an error here.
      debugPrint('Could not count a profile: $e');
    }
  }

  /// Your own numbers move when you follow anyone; others' when it is them.
  void _followChanged() {
    final follows = FollowService.instance.follows(widget.uid);
    if (!widget.isOwn && follows == _follows) return;
    _follows = follows;
    _count();
  }

  Future<void> _refresh() {
    _refreshed.value++;
    return _count();
  }

  FeedController _feed(StorefrontTab tab) => FeedController(
        () async => MergedPager(
          tab.type == null ? postsBy([widget.uid]) : ofTypeBy(widget.uid, tab.type!),
          pageSize: 24,
          showPaused: widget.isOwn,
          keep: (post) => !post.isStory,
        ),
      );

  void _openPeople(String list) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FollowListingsPage(userId: widget.uid, listType: list),
        ),
      );

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: _profile,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          if (profile == null) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: OrbitLoader(size: 44));
            }
            return EmptyState(
              title: snapshot.hasError ? 'This profile could not be loaded' : 'No such profile',
              message: snapshot.hasError
                  ? 'Check your connection, then try again.'
                  : 'The account may have been closed.',
            );
          }
          return StorefrontView(
            isOwn: widget.isOwn,
            openFeed: _feed,
            refreshed: _refreshed,
            onRefresh: _refresh,
            header: ProfileHeader(
              profile: profile,
              stats: _stats,
              actions: widget.actions,
              onFollowers: () => _openPeople('followers'),
              onFollowing: () => _openPeople('following'),
            ),
          );
        },
      );
}

/// The layout of a profile, apart from where its posts come from.
class StorefrontView extends StatefulWidget {
  const StorefrontView({
    super.key,
    required this.header,
    required this.isOwn,
    required this.openFeed,
    required this.onRefresh,
    this.refreshed,
  });

  final Widget header;
  final bool isOwn;

  /// Makes the feed behind a tab, the first time it is opened.
  final FeedController Function(StorefrontTab tab) openFeed;
  final Future<void> Function() onRefresh;

  /// Reloads the tabs whenever it changes.
  final Listenable? refreshed;

  @override
  State<StorefrontView> createState() => _StorefrontViewState();
}

class _StorefrontViewState extends State<StorefrontView> {
  final Map<StorefrontTab, FeedController> _feeds = {};
  StorefrontTab _tab = StorefrontTab.posts;

  @override
  void initState() {
    super.initState();
    widget.refreshed?.addListener(_reload);
  }

  @override
  void dispose() {
    widget.refreshed?.removeListener(_reload);
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    super.dispose();
  }

  void _reload() {
    for (final feed in _feeds.values) {
      feed.refresh();
    }
  }

  FeedController _feed(StorefrontTab tab) =>
      _feeds.putIfAbsent(tab, () => widget.openFeed(tab)..loadMore());

  @override
  Widget build(BuildContext context) {
    final tabs = StorefrontTab.of(isOwn: widget.isOwn);
    final (title, message) = _tab.empty(isOwn: widget.isOwn);
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: widget.header),
          PinnedHeaderSliver(
            child: FeedTabs(
              labels: [for (final tab in tabs) tab.label],
              selected: tabs.indexOf(_tab),
              onSelected: (index) {
                if (tabs[index] == _tab) return;
                HapticFeedback.selectionClick();
                setState(() => _tab = tabs[index]);
              },
            ),
          ),
          if (_tab == StorefrontTab.saved)
            const SavedPosts()
          else
            PostGrid(
              key: ValueKey(_tab),
              feed: _feed(_tab),
              layout: _tab.layout,
              emptyTitle: title,
              emptyMessage: message,
            ),
        ],
      ),
    );
  }
}

/// Who this is: picture, numbers, names and bio.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.profile,
    required this.stats,
    required this.actions,
    required this.onFollowers,
    required this.onFollowing,
  });

  final Profile profile;

  /// Null until they have been counted.
  final ProfileStats? stats;
  final List<Widget> actions;
  final VoidCallback onFollowers;
  final VoidCallback onFollowing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picture = profile.imageUrl;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: picture == null
                    ? null
                    : () => openPhotos(context, [PostMedia(url: picture)]),
                child: UserAvatar(name: profile.username, imageUrl: picture, radius: 40),
              ),
              const SizedBox(width: 12),
              Expanded(child: _Stat('Posts', stats?.posts)),
              Expanded(child: _Stat('Followers', stats?.followers, onTap: onFollowers)),
              Expanded(child: _Stat('Following', stats?.following, onTap: onFollowing)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            profile.username,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          if (profile.name.isNotEmpty && profile.name != profile.username)
            Text(
              profile.name,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
          if (profile.bio.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(profile.bio, style: const TextStyle(fontSize: 15, height: 1.4)),
            ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                for (final (index, action) in actions.indexed) ...[
                  if (index > 0) const SizedBox(width: 10),
                  Expanded(child: action),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.onTap});

  final String label;
  final int? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        label: value == null ? label : '$value $label',
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                Text(
                  value == null ? '–' : NumberFormat.compact(locale: 'en_GB').format(value),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                FittedBox(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
