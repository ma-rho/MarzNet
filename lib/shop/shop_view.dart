import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/music/music.dart';
import 'package:myapp/music/music_shop.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_grid.dart';

/// Everything for sale, by category, with filters. Part of Discover.
class ShopView extends StatefulWidget {
  const ShopView({
    super.key,
    this.query = '',
    this.open,
    this.following,
    this.music = MusicShop.load,
    this.inWebApp = kIsWeb,
    this.openWebApp = openInWebApp,
  });

  final String query;

  /// Loads the items for a choice of filters. Tests give their own.
  final PostSource Function(ShopFilters filters, String query)? open;

  /// Who the person follows. Tests give their own.
  final Future<Set<String>> Function()? following;

  /// Finds the music that is for sale. Tests give their own.
  final MusicLoader music;

  /// Whether music is sold here. A phone opens the web app for it.
  final bool inWebApp;
  final Future<void> Function(BuildContext context, Uri site, String page) openWebApp;

  @override
  State<ShopView> createState() => _ShopViewState();
}

class _ShopViewState extends State<ShopView> {
  // How far to look when the database cannot sort or search by itself.
  static const _depth = 120;

  ShopFilters _filters = const ShopFilters();

  /// Where the web app is, once it is known that this phone may open it.
  Uri? _site;

  /// Whether music shows instead of things that get posted.
  bool _music = false;
  late FeedController _feed = _open();

  FeedController _open() {
    final filters = _filters;
    final query = widget.query;
    final feed = FeedController(() async {
      final following = filters.followedOnly
          ? await (widget.following ?? FollowService.instance.load)()
          : const <String>{};
      return MergedPager(
        [widget.open?.call(filters, query) ?? filters.source(query: query)],
        pageSize: 24,
        keep: (post) => filters.matches(post, query: query, following: following),
      );
    })
      ..loadMore();
    if (query.isNotEmpty && filters.sort != ShopSort.newest) feed.loadUpTo(_depth);
    return feed;
  }

  void _restart() {
    final old = _feed;
    setState(() => _feed = _open());
    // Its listeners are still attached until this frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _refresh() => _feed.refresh();

  Future<void> _askMusic() async {
    try {
      final site = (await widget.music(onlySite: true)).site;
      if (mounted) setState(() => _site = site);
    } catch (e) {
      debugPrint('Could not ask about music for sale: $e');
    }
  }

  void _openMusic() {
    if (widget.inWebApp) return setState(() => _music = true);
    widget.openWebApp(context, _site!, '/music');
  }

  void _use(ShopFilters filters) {
    _music = false;
    _filters = filters;
    _restart();
  }

  Future<void> _chooseFilters() async {
    final chosen = await chooseFilters(context, _filters);
    if (chosen != null && mounted) _use(chosen);
  }

  @override
  void initState() {
    super.initState();
    postAdded.addListener(_refresh);
    unawaited(_askMusic());
  }

  @override
  void didUpdateWidget(ShopView old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _restart();
  }

  @override
  void dispose() {
    postAdded.removeListener(_refresh);
    _feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          ShopBarFilters(
            filters: _filters,
            onChanged: _use,
            onMore: _chooseFilters,
            music: _music,
            onMusic: _site == null ? null : _openMusic,
          ),
          Expanded(
            child: _music
                ? MusicBrowser(query: widget.query, load: widget.music)
                : ListenableBuilder(listenable: _feed, builder: (context, _) => _items(context)),
          ),
        ],
      );

  /// Only above everything, as the filters are for things that get posted.
  bool get _showsShelf =>
      widget.inWebApp && _site != null && _filters.category == null && _filters.count == 0;

  Widget _shelf() => MusicShelf(
        query: widget.query,
        load: widget.music,
        onAll: _openMusic,
      );

  Widget _nothing() {
    final narrowed = _filters.count > 0 || _filters.category != null;
    return EmptyState(
      title: widget.query.isEmpty ? 'Nothing here yet' : 'No items for \u201c${widget.query}\u201d',
      message: narrowed || widget.query.isNotEmpty
          ? 'Try another word or fewer filters.'
          : 'Items appear here as people list them.',
      actionLabel: narrowed ? 'Clear filters' : null,
      onAction: narrowed ? () => _use(const ShopFilters()) : null,
    );
  }

  Widget _items(BuildContext context) {
    if (_feed.isFresh) return const Center(child: OrbitLoader(size: 48));
    final items = _filters.arrange(_feed.posts);
    if (items.isEmpty) {
      if (_feed.failed) {
        return EmptyState(
          title: 'The shop could not be loaded',
          message: 'Check your connection, then try again.',
          actionLabel: 'Try again',
          onAction: _feed.refresh,
        );
      }
      if (_feed.done) {
        if (_showsShelf) return ListView(children: [_shelf(), _nothing()]);
        return _nothing();
      }
    }
    return RefreshIndicator(
      onRefresh: _feed.refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (_showsShelf) SliverToBoxAdapter(child: _shelf()),
          ItemGrid(items: items, onOpen: (item) => openPost(context, item)),
          SliverFeedEnd(feed: _feed),
        ],
      ),
    );
  }
}

/// The categories, and the button for every other filter.
class ShopBarFilters extends StatelessWidget {
  const ShopBarFilters({
    super.key,
    required this.filters,
    required this.onChanged,
    required this.onMore,
    this.music = false,
    this.onMusic,
  });

  final ShopFilters filters;
  final ValueChanged<ShopFilters> onChanged;
  final VoidCallback onMore;

  /// Whether music shows, and how to get there. Null when this phone may not
  /// open the web app for it.
  final bool music;
  final VoidCallback? onMusic;

  Widget _chip(BuildContext context, String label, bool selected, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: selected ? scheme.primary : scheme.onSurfaceVariant,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(44, 44),
        ),
        onPressed: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
            child: Row(
              children: [
                _chip(context, 'Everything', !music && filters.category == null, () => onChanged(filters.inCategory(null))),
                if (onMusic case final open?) _chip(context, 'Music and sounds', music, open),
                for (final category in ItemCategory.values)
                  _chip(
                    context,
                    category.label,
                    !music && category == filters.category,
                    () => onChanged(filters.inCategory(category)),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: filters.count == 0 ? 'Filters' : 'Filters, ${filters.count} on',
          onPressed: onMore,
          icon: Badge(
            isLabelVisible: filters.count > 0,
            backgroundColor: scheme.secondary,
            textColor: scheme.onSecondary,
            label: Text('${filters.count}'),
            child: const Icon(Icons.tune),
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}
