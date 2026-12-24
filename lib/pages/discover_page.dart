import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_tile.dart';

enum DiscoverCategory {
  all('All'),
  creators('Creators'),
  videos('Videos'),
  photos('Photos'),
  music('Music'),
  products('Products');

  const DiscoverCategory(this.label);

  final String label;

  bool includes(FeedPost post) => switch (this) {
        all => true,
        creators => false,
        videos => post.isVideo,
        photos => post.isPhoto,
        music => post.isMusic,
        products => post.isForSale,
      };

  /// Only this kind of post is asked for, so rare kinds load as fast as any.
  List<PostSource> get sources => switch (this) {
        all || creators => everyone(),
        videos => ofType('video'),
        photos => ofType('main_post'),
        music => ofType('music'),
        products => ofType('product'),
      };
}

enum ProductSort {
  newest('Newest'),
  cheapest('Price, low to high'),
  dearest('Price, high to low');

  const ProductSort(this.label);

  final String label;
}

/// What to show from [posts], in order.
List<FeedPost> discoverResults(
  List<FeedPost> posts, {
  required DiscoverCategory category,
  String query = '',
  ProductSort sort = ProductSort.newest,
  double? maxPrice,
}) {
  final found = [
    for (final post in posts)
      if (category.includes(post) && post.matches(query)) post,
  ];
  if (category != DiscoverCategory.products) return found;
  double price(FeedPost post) => Price.of(post.data)!.amount;
  final affordable = [
    for (final post in found)
      if (maxPrice == null || price(post) <= maxPrice) post,
  ];
  return switch (sort) {
    ProductSort.newest => affordable,
    ProductSort.cheapest => affordable..sort((a, b) => price(a).compareTo(price(b))),
    ProductSort.dearest => affordable..sort((a, b) => price(b).compareTo(price(a))),
  };
}

/// Usernames keep their capitals in the database and it only matches exact
/// starts, so look for the likely spellings of what was typed.
Set<String> usernameSpellings(String query) {
  final typed = query.trim();
  if (typed.isEmpty) return const {};
  final lower = typed.toLowerCase();
  return {typed, lower, typed.toUpperCase(), lower[0].toUpperCase() + lower.substring(1)};
}

/// Search, and everything people have shared, by kind.
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key});

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  // Searching and sorting work on this many recent posts. A search service
  // takes over when there are more than that.
  static const _searchDepth = 200;

  final _search = TextEditingController();
  // One feed for each kind, started when it is first opened.
  final Map<DiscoverCategory, FeedController> _feeds = {};
  Timer? _typing;
  String _query = '';
  Map<String, Person> _people = const {};
  bool _searchingPeople = false;
  DiscoverCategory _category = DiscoverCategory.all;
  ProductSort _sort = ProductSort.newest;
  double? _maxPrice;

  FeedController get _feed {
    // Creators are found among everyone's posts, so they share that feed.
    final kind = _category == DiscoverCategory.creators ? DiscoverCategory.all : _category;
    return _feeds.putIfAbsent(
      kind,
      () => FeedController(
        () async => MergedPager(kind.sources, pageSize: 30, keep: (post) => !post.isStory),
      )..loadMore(),
    );
  }

  void _refreshAll() {
    for (final feed in _feeds.values) {
      feed.refresh();
    }
  }

  @override
  void initState() {
    super.initState();
    postAdded.addListener(_refreshAll);
  }

  @override
  void dispose() {
    postAdded.removeListener(_refreshAll);
    _typing?.cancel();
    _search.dispose();
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    super.dispose();
  }

  void _typed(String text) {
    _typing?.cancel();
    setState(() {});
    _typing = Timer(const Duration(milliseconds: 300), () => _find(text.trim()));
  }

  void _clear() {
    _typing?.cancel();
    _search.clear();
    _find('');
  }

  Future<void> _find(String query) async {
    setState(() {
      _query = query;
      _people = const {};
      _searchingPeople = query.isNotEmpty;
    });
    if (query.isEmpty) return;
    unawaited(_feed.loadUpTo(_searchDepth));
    try {
      final users = FirebaseFirestore.instance.collection('users');
      final results = await Future.wait([
        for (final spelling in usernameSpellings(query))
          users
              .where('username', isGreaterThanOrEqualTo: spelling)
              .where('username', isLessThanOrEqualTo: '$spelling\uf8ff')
              .limit(10)
              .get(),
      ]);
      if (!mounted || _query != query) return;
      setState(() => _people = {
            for (final result in results)
              for (final user in result.docs) user.id: People.fromUser(user.data()),
          });
    } catch (e) {
      debugPrint('Could not search people: $e');
    }
    if (mounted && _query == query) setState(() => _searchingPeople = false);
  }

  void _choose(DiscoverCategory category) {
    HapticFeedback.selectionClick();
    setState(() => _category = category);
    if (_query.isNotEmpty || _sort != ProductSort.newest) _feed.loadUpTo(_searchDepth);
  }

  Future<void> _filterProducts() async {
    final chosen = await showModalBottomSheet<(ProductSort, double?)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ProductFilters(sort: _sort, maxPrice: _maxPrice),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _sort = chosen.$1;
      _maxPrice = chosen.$2;
    });
    // Sorting by price only makes sense over many items.
    if (_sort != ProductSort.newest) unawaited(_feed.loadUpTo(_searchDepth));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: TextField(
                controller: _search,
                onChanged: _typed,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: 'Search people, posts and items',
                  prefixIcon: const Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: MarzIcon(MarzIcons.search, size: 22),
                    ),
                  ),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _clear,
                        ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
            CategoryBar(
              selected: _category,
              onSelected: _choose,
              filtering: _sort != ProductSort.newest || _maxPrice != null,
              onFilter: _category == DiscoverCategory.products ? _filterProducts : null,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListenableBuilder(listenable: _feed, builder: (context, _) => _results()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results() {
    if (_feed.isFresh) return const Center(child: OrbitLoader(size: 48));
    if (_feed.failed && _feed.posts.isEmpty) {
      return EmptyState(
        title: 'Posts could not be loaded',
        message: 'Check your connection, then try again.',
        actionLabel: 'Try again',
        onAction: _feed.refresh,
      );
    }
    final me = FirebaseAuth.instance.currentUser?.uid;
    final searching = _query.isNotEmpty;
    final onlyPeople = _category == DiscoverCategory.creators;
    final people = searching
        ? _people.keys.toList()
        : onlyPeople
            ? suggestCreators(_feed.posts, following: const {}, me: me, limit: 30)
            : const <String>[];
    final showPeople = onlyPeople || (searching && _category == DiscoverCategory.all);
    final posts = discoverResults(
      _feed.posts,
      category: _category,
      query: _query,
      sort: _sort,
      maxPrice: _maxPrice,
    );
    final nothing = posts.isEmpty && (!showPeople || people.isEmpty);
    if (nothing) {
      if (_searchingPeople || _feed.loading) return const Center(child: OrbitLoader(size: 48));
      if (_feed.done || searching || onlyPeople || _feed.posts.length >= _searchDepth) {
        return EmptyState(
          title: searching ? 'No results for \u201c$_query\u201d' : 'Nothing here yet',
          message: searching
              ? 'Try another word, or look in All.'
              : 'This fills up as people share.',
        );
      }
    }
    return RefreshIndicator(
      onRefresh: _feed.refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (showPeople)
            SliverList.builder(
              itemCount: onlyPeople || people.length < 4 ? people.length : 4,
              itemBuilder: (context, index) => CreatorRow(
                key: ValueKey(people[index]),
                uid: people[index],
                person: _people[people[index]],
              ),
            ),
          SliverGrid.builder(
            gridDelegate: postGridDelegate,
            itemCount: posts.length,
            itemBuilder: (context, index) => PostTile(
              key: ValueKey(posts[index].id),
              post: posts[index],
              onTap: () => posts[index].isVideo
                  ? openVideos(context, posts[index])
                  : openPost(context, posts[index]),
            ),
          ),
          if (!onlyPeople) SliverFeedEnd(feed: _feed),
        ],
      ),
    );
  }
}

/// The kinds of post, in one row that scrolls sideways.
class CategoryBar extends StatefulWidget {
  const CategoryBar({
    super.key,
    required this.selected,
    required this.onSelected,
    this.filtering = false,
    this.onFilter,
  });

  final DiscoverCategory selected;
  final ValueChanged<DiscoverCategory> onSelected;

  /// Marks the filter button while it is narrowing the list.
  final bool filtering;
  final VoidCallback? onFilter;

  @override
  State<CategoryBar> createState() => _CategoryBarState();
}

class _CategoryBarState extends State<CategoryBar> {
  final _chips = {for (final category in DiscoverCategory.values) category: GlobalKey()};

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(CategoryBar old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _reveal();
  }

  /// Keeps the chosen kind in view, once the filter button has made room.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final chip = _chips[widget.selected]!.currentContext;
        if (!mounted || chip == null) return;
        Scrollable.ensureVisible(
          chip,
          alignment: 0.5,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final category in DiscoverCategory.values)
                  Padding(
                    key: _chips[category],
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(category.label),
                      selected: category == widget.selected,
                      onSelected: (_) => widget.onSelected(category),
                      showCheckmark: false,
                      labelStyle: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: category == widget.selected ? scheme.onPrimary : scheme.onSurface,
                      ),
                      selectedColor: scheme.primary,
                      backgroundColor: scheme.surfaceContainer,
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (widget.onFilter != null)
          IconButton(
            tooltip: 'Filter products',
            onPressed: widget.onFilter,
            icon: Badge(
              isLabelVisible: widget.filtering,
              smallSize: 8,
              backgroundColor: scheme.secondary,
              child: const Icon(Icons.tune),
            ),
          ),
      ],
    );
  }
}

class ProductFilters extends StatefulWidget {
  const ProductFilters({super.key, required this.sort, required this.maxPrice});

  final ProductSort sort;
  final double? maxPrice;

  @override
  State<ProductFilters> createState() => _ProductFiltersState();
}

class _ProductFiltersState extends State<ProductFilters> {
  late ProductSort _sort = widget.sort;
  late final _price = TextEditingController(
    text: widget.maxPrice == null ? '' : widget.maxPrice!.toStringAsFixed(0),
  );

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  void _apply() {
    final price = double.tryParse(_price.text.trim());
    Navigator.pop(context, (_sort, price != null && price > 0 ? price : null));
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
            const Text('Sort by', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            for (final sort in ProductSort.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(sort.label),
                selected: sort == _sort,
                trailing: sort == _sort ? const Icon(Icons.check) : null,
                onTap: () => setState(() => _sort = sort),
              ),
            const SizedBox(height: 8),
            const Text(
              'Highest price',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(hintText: 'Any price'),
            ),
            const SizedBox(height: 16),
            Text(
              'Digital items: coming soon',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
              onPressed: _apply,
              child: const Text('Show products'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, (ProductSort.newest, null)),
              child: const Text('Clear filters'),
            ),
          ],
        ),
      ),
    );
  }
}
