import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:myapp/pages/follow_listings_page.dart';
import 'package:myapp/pages/photo_viewer_page.dart';
import 'package:myapp/pages/saved_page.dart';
import 'package:myapp/plus/links_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/services/pins.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/reviews.dart';
import 'package:myapp/shop/reviews_page.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// The parts of someone's profile.
enum StorefrontTab {
  posts('Posts', MarzIcons.grid, null, PostLayout.squares),
  videos('Videos', MarzIcons.videos, 'video', PostLayout.tall),
  music('Music', MarzIcons.music, 'music', PostLayout.tracks),
  shop('Shop', MarzIcons.bag, 'product', PostLayout.items),

  /// Only on your own profile, and only you can see it.
  saved('Saved', MarzIcons.bookmark, null, PostLayout.squares),

  /// Posts by others that this person was tagged in.
  tagged('Tagged', MarzIcons.tagged, null, PostLayout.squares);

  const StorefrontTab(this.label, this.icon, this.type, this.layout);

  final String label;
  final MarzIcons icon;

  /// The type of post it shows. Null for all of them.
  final String? type;
  final PostLayout layout;

  static List<StorefrontTab> of({required bool isOwn}) =>
      [for (final tab in values) if (isOwn || tab != saved) tab];

  (String, String) empty({required bool isOwn}) => switch (this) {
        posts => ('No posts yet', isOwn ? 'Tap + to share your first one.' : 'Check back soon.'),
        videos => ('No videos yet', isOwn ? 'Tap + to share one.' : 'Check back soon.'),
        music => (
            'No music yet',
            isOwn ? 'Tap + to add a song, beat or sound.' : 'Check back soon.',
          ),
        shop => (
            'Nothing for sale yet',
            isOwn ? 'Tap +, then Sell, to list an item.' : 'Check back soon.',
          ),
        saved => ('Nothing saved yet', ''),
        tagged => (
            'No tagged posts yet',
            isOwn ? 'Posts that others tag you in show up here.' : 'Check back soon.',
          ),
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
  bool get _seesAll => widget.isOwn || _follows;
  bool _askedBefore = false;

  @override
  void initState() {
    super.initState();
    _count();
    FollowService.instance.addListener(_followChanged);
    if (widget.isOwn) {
      postAdded.addListener(_refresh);
      Pins.changed.addListener(_refresh);
    }
    postRemoved.addListener(_count);
  }

  @override
  void dispose() {
    FollowService.instance.removeListener(_followChanged);
    postAdded.removeListener(_refresh);
    Pins.changed.removeListener(_refresh);
    postRemoved.removeListener(_count);
    _refreshed.dispose();
    super.dispose();
  }

  Future<void> _count() async {
    try {
      final stats = await ProfileService.stats(widget.uid, all: _seesAll);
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
    if (!widget.isOwn && mounted) setState(() {});
    _count();
  }

  Future<void> _refresh() {
    _refreshed.value++;
    return _count();
  }

  FeedController _feed(StorefrontTab tab) {
    final pinned = tab == StorefrontTab.posts
        ? PinnedFirst(() => Pins.of(widget.uid, isOwn: widget.isOwn))
        : null;
    return FeedController(
      () async {
        await pinned?.start();
        return MergedPager(
          switch (tab) {
            StorefrontTab.tagged => tagging(widget.uid, all: widget.isOwn),
            _ when tab.type == null =>
              postsBy([widget.uid], whole: {if (_seesAll) widget.uid}),
            _ => ofTypeBy(widget.uid, tab.type!, all: _seesAll),
          },
          pageSize: 24,
          showPaused: widget.isOwn,
          keep: (post) => !post.isStory,
        );
      },
      arrange: pinned?.into,
    );
  }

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
          final header = ProfileHeader(
            profile: profile,
            stats: _stats,
            actions: widget.actions,
            onFollowers: () => _openPeople('followers'),
            onFollowing: () => _openPeople('following'),
            onReviews: profile.isPrivate && !_seesAll
                ? null
                : () => openReviews(context, widget.uid, ratings: profile.ratings),
          );
          if (profile.isPrivate && !_seesAll) {
            if (!_askedBefore) {
              _askedBefore = true;
              FollowService.instance.checkAsked(widget.uid);
            }
            return PrivateProfile(header: header);
          }
          return StorefrontView(
            // Following someone can show more, so that starts afresh.
            key: ValueKey(_seesAll),
            isOwn: widget.isOwn,
            openFeed: _feed,
            refreshed: _refreshed,
            onRefresh: _refresh,
            header: header,
          );
        },
      );
}

/// What someone sees of a private account that they do not follow.
class PrivateProfile extends StatelessWidget {
  const PrivateProfile({super.key, required this.header});

  final Widget header;

  @override
  Widget build(BuildContext context) => CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: header),
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              title: 'This account is private',
              message: 'Ask to follow them to see what they share.',
            ),
          ),
        ],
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
  final _scroll = ScrollController();
  final _header = GlobalKey();

  /// How far each tab was scrolled.
  final Map<StorefrontTab, double> _places = {};

  /// Where a filter with little in it had to stop, though the profile was
  /// scrolled away.
  double? _stoppedAt;

  void _select(StorefrontTab tab) {
    if (tab == _tab) return;
    HapticFeedback.selectionClick();
    final now = _scroll.hasClients ? _scroll.offset : 0.0;
    final header = _header.currentContext?.size?.height ?? 0;
    final below = now >= header || now <= (_stoppedAt ?? -1);
    _places[_tab] = now;
    setState(() => _tab = tab);
    // The profile itself stays where it is. Below it, each tab has its place.
    final to = below ? math.max(header, _places[tab] ?? header) : now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final place = _scroll.position;
      final at = to.clamp(place.minScrollExtent, place.maxScrollExtent).toDouble();
      _stoppedAt = below && at < to ? at : null;
      _scroll.jumpTo(at);
    });
  }

  void _step(int by) {
    final tabs = StorefrontTab.of(isOwn: widget.isOwn);
    final next = tabs.indexOf(_tab) + by;
    if (next >= 0 && next < tabs.length) _select(tabs[next]);
  }

  @override
  void initState() {
    super.initState();
    widget.refreshed?.addListener(_reload);
  }

  @override
  void dispose() {
    widget.refreshed?.removeListener(_reload);
    _scroll.dispose();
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
      child: _FilterSwipe(
        // On the first one, a swipe to the right belongs to the main pages.
        canGoBack: _tab != tabs.first,
        onStep: _step,
        child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: KeyedSubtree(key: _header, child: widget.header)),
          PinnedHeaderSliver(
            child: StorefrontTabs(tabs: tabs, selected: _tab, onSelected: _select),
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
      ),
    );
  }
}

/// The parts of a profile as a row of icons, each with a name for whoever
/// cannot see it or holds it.
class StorefrontTabs extends StatelessWidget {
  const StorefrontTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });

  final List<StorefrontTab> tabs;
  final StorefrontTab selected;
  final ValueChanged<StorefrontTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          for (final tab in tabs)
            Expanded(
              child: Tooltip(
                message: tab.label,
                excludeFromSemantics: true,
                child: Semantics(
                  button: true,
                  selected: tab == selected,
                  label: tab.label,
                  excludeSemantics: true,
                  onTap: () => onSelected(tab),
                  child: InkWell(
                    onTap: () => onSelected(tab),
                    child: Container(
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            width: 2,
                            color: tab == selected ? scheme.secondary : Colors.transparent,
                          ),
                        ),
                      ),
                      child: MarzIcon(
                        tab.icon,
                        on: tab == selected,
                        size: 24,
                        color: tab == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Steps through the filters with a sideways swipe anywhere on the profile.
class _FilterSwipe extends StatelessWidget {
  const _FilterSwipe({required this.canGoBack, required this.onStep, required this.child});

  final bool canGoBack;
  final ValueChanged<int> onStep;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        gestures: {
          _SidewaysRecognizer: GestureRecognizerFactoryWithHandlers<_SidewaysRecognizer>(
            _SidewaysRecognizer.new,
            (swipe) => swipe
              ..canGoBack = canGoBack
              ..onEnd = (details) {
                final speed = details.primaryVelocity ?? 0;
                if (speed.abs() > 200) onStep(speed < 0 ? 1 : -1);
              },
          ),
        },
        child: child,
      );
}

/// Leaves a swipe to the right alone while there is nothing to go back to.
class _SidewaysRecognizer extends HorizontalDragGestureRecognizer {
  bool canGoBack = true;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      (canGoBack || globalDistanceMoved < 0) &&
      super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop);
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
    this.onReviews,
  });

  final Profile profile;

  /// Null until they have been counted.
  final ProfileStats? stats;
  final List<Widget> actions;
  final VoidCallback onFollowers;
  final VoidCallback onFollowing;

  /// Opens every review, when there are any to open.
  final VoidCallback? onReviews;

  /// As a seller first, as that is what buyers look for.
  (ReviewRole, Rating)? get _rating {
    for (final role in ReviewRole.values) {
      if (profile.ratings[role] case final rating? when !rating.isEmpty) return (role, rating);
    }
    return null;
  }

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
          Row(
            children: [
              Flexible(
                child: Text(
                  profile.username,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              if (profile.isPrivate)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(Icons.lock_outline, size: 18, semanticLabel: 'Private account'),
                ),
            ],
          ),
          if (profile.name.isNotEmpty && profile.name != profile.username)
            Text(
              profile.name,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
          if (_rating case (final role, final rating) when onReviews != null)
            RatingLine(
              rating: rating,
              asBuyer: role == ReviewRole.buyer,
              onTap: onReviews!,
            ),
          if (profile.bio.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(profile.bio, style: const TextStyle(fontSize: 15, height: 1.4)),
            ),
          if (profile.links.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: BioLinks(links: profile.links),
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
