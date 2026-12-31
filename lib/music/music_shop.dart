import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:myapp/music/music.dart';
import 'package:myapp/music/music_item_page.dart';
import 'package:myapp/music/sell_music_page.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/sounds/sound.dart' show SoundGenre;
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [page] of the web app in the person's own browser.
Future<void> openInWebApp(BuildContext context, Uri site, String page) async {
  final messenger = ScaffoldMessenger.of(context);
  var opened = false;
  try {
    opened = await launchUrl(
      MusicShop.inWebApp(site, page),
      mode: LaunchMode.externalApplication,
    );
  } catch (e) {
    debugPrint('Could not open the web app: $e');
  }
  if (!opened) {
    messenger.showSnackBar(
      const SnackBar(content: Text('The MarzNet web app could not be opened.')),
    );
  }
}

void openMusicItem(BuildContext context, MusicItem item) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: '/music/item?id=${item.id}'),
        builder: (_) => MusicItemPage(id: item.id),
      ),
    );

void openSellMusic(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/music/sell'),
        builder: (_) => const SellMusicPage(),
      ),
    );

/// All the music for sale, with ways to narrow it down.
class MusicBrowser extends StatefulWidget {
  const MusicBrowser({super.key, this.query = '', this.load = MusicShop.load});

  final String query;
  final MusicLoader load;

  @override
  State<MusicBrowser> createState() => _MusicBrowserState();
}

class _MusicBrowserState extends State<MusicBrowser> {
  final List<MusicItem> _items = [];
  MusicKind? _kind;
  SoundGenre? _genre;
  bool _open = true;
  String? _next;
  bool _loading = false, _failed = false, _done = false;
  // Answers for an older search are thrown away.
  int _round = 0;

  Future<void> _more() async {
    if (_loading || _done) return;
    final round = _round;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.load(
        search: widget.query,
        kind: _kind,
        genre: _genre,
        after: _next,
      );
      if (!mounted || round != _round) return;
      setState(() {
        _open = page.site != null;
        _items.addAll(page.items);
        _next = page.next;
        _done = page.next == null;
      });
    } catch (e) {
      debugPrint('Could not load music for sale: $e');
      if (mounted && round == _round) setState(() => _failed = true);
    } finally {
      if (mounted && round == _round) setState(() => _loading = false);
    }
  }

  Future<void> _again() {
    _round++;
    setState(() {
      _items.clear();
      _next = null;
      _loading = false;
      _done = false;
    });
    return _more();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  @override
  void didUpdateWidget(MusicBrowser old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) unawaited(_again());
  }

  Widget _filters() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChips<MusicKind?>(
              options: const [null, ...MusicKind.values],
              label: (kind) => kind?.plural ?? 'All',
              selected: {_kind},
              onTap: (kind) {
                _kind = kind;
                unawaited(_again());
              },
            ),
            DropdownButton<SoundGenre?>(
              value: _genre,
              underline: const SizedBox.shrink(),
              items: [
                const DropdownMenuItem(child: Text('Any genre')),
                for (final genre in SoundGenre.values)
                  DropdownMenuItem(value: genre, child: Text(genre.label)),
              ],
              onChanged: (genre) {
                _genre = genre;
                unawaited(_again());
              },
            ),
          ],
        ),
      );

  Widget _nothing(BuildContext context) {
    if (_loading) return const Center(child: OrbitLoader(size: 48));
    if (_failed) {
      return EmptyState(
        title: 'Music could not be loaded',
        message: 'Check your connection, then try again.',
        actionLabel: 'Try again',
        onAction: _again,
      );
    }
    if (!_open) {
      return const EmptyState(
        title: 'Not open yet',
        message: 'You cannot buy beats, sample packs and presets yet.',
      );
    }
    final narrowed = _kind != null || _genre != null || widget.query.isNotEmpty;
    return narrowed
        ? const EmptyState(title: 'Nothing matches that', message: 'Try another word or genre.')
        : EmptyState(
            title: 'Nothing here yet',
            message: 'Beats, sample packs and presets appear here as people list them.',
            actionLabel: 'Sell yours',
            onAction: () => openSellMusic(context),
          );
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _filters(),
          Expanded(
            child: _items.isEmpty
                ? _nothing(context)
                : RefreshIndicator(
                    onRefresh: _again,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (moved) {
                        if (moved.metrics.extentAfter < 600 && !_failed) _more();
                        return false;
                      },
                      child: _grid(),
                    ),
                  ),
          ),
        ],
      );

  Widget _grid() => LayoutBuilder(
        builder: (context, box) {
          final columns = (box.maxWidth / 220).ceil().clamp(2, 6);
          final width = (box.maxWidth - 32 - 12 * (columns - 1)) / columns;
          return CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 16,
                    mainAxisExtent: width + MusicTile.wordsHeight(context),
                  ),
                  itemCount: _items.length,
                  itemBuilder: (context, index) => MusicTile(
                    item: _items[index],
                    onTap: () => openMusicItem(context, _items[index]),
                  ),
                ),
              ),
              // On a tall screen the first page may not fill it.
              if (_next != null && !_loading)
                SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 24),
                      child: OutlinedButton(onPressed: _more, child: const Text('Show more')),
                    ),
                  ),
                ),
              if (_loading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: 24),
                    child: Center(child: OrbitLoader(size: 32)),
                  ),
                ),
            ],
          );
        },
      );
}

/// The music shop as a page of its own, with an address people can share.
class MusicShopPage extends StatefulWidget {
  const MusicShopPage({super.key});

  @override
  State<MusicShopPage> createState() => _MusicShopPageState();
}

class _MusicShopPageState extends State<MusicShopPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Music and sounds'),
          actions: [
            TextButton(onPressed: () => openSellMusic(context), child: const Text('Sell yours')),
            const SizedBox(width: 8),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                maxLength: 60,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search by title or maker',
                  prefixIcon: Icon(Icons.search),
                  counterText: '',
                ),
                onSubmitted: (words) => setState(() => _query = words.trim()),
              ),
            ),
            Expanded(child: MusicBrowser(query: _query)),
          ],
        ),
      );
}

/// A row of music above everything else in the web app's shop. It is not there
/// when there is nothing to show.
class MusicShelf extends StatefulWidget {
  const MusicShelf({super.key, required this.query, required this.onAll, this.load = MusicShop.load});

  final String query;
  final VoidCallback onAll;
  final MusicLoader load;

  @override
  State<MusicShelf> createState() => _MusicShelfState();
}

class _MusicShelfState extends State<MusicShelf> {
  List<MusicItem> _items = const [];

  Future<void> _load() async {
    final query = widget.query;
    var items = const <MusicItem>[];
    try {
      items = (await widget.load(search: query)).items;
    } catch (e) {
      // The rest of the shop works without it.
      debugPrint('Could not load music for sale: $e');
    }
    if (mounted && query == widget.query) setState(() => _items = items);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(MusicShelf old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Music and sounds',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(onPressed: widget.onAll, child: const Text('See all')),
            ],
          ),
        ),
        SizedBox(
          height: 140 + MusicTile.wordsHeight(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _items.length.clamp(0, 10),
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) => SizedBox(
              width: 140,
              child: MusicTile(
                item: _items[index],
                onTap: () => openMusicItem(context, _items[index]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The picture of an item, or a note where it has none.
class MusicCover extends StatelessWidget {
  const MusicCover({super.key, required this.url, this.radius = 12});

  final String url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blank = ColoredBox(
      color: scheme.primaryContainer,
      child: Center(child: MarzIcon(MarzIcons.music, size: 36, color: scheme.onPrimaryContainer)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.expand(
        child: url.isEmpty
            ? blank
            : Image(
                image: networkPhoto(url, width: 900),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => blank,
              ),
      ),
    );
  }
}

class MusicTile extends StatelessWidget {
  const MusicTile({super.key, required this.item, required this.onTap});

  final MusicItem item;
  final VoidCallback onTap;

  /// The two lines under the picture.
  static double wordsHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(16) * 1.5 * 2 + 14;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '${item.title} by ${item.by}, ${item.kind.label}, ${item.price}',
        excludeSemantics: true,
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MusicCover(url: item.coverUrl),
                      Positioned(
                        left: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xB3000000),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            item.kind.label,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, height: 1.3),
                ),
                Text(
                  item.price,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Takes someone with music to sell to the page for it. On a phone that is in
/// the web app, and this is only there where the phone may open it.
class SellMusicTile extends StatefulWidget {
  const SellMusicTile({super.key, this.load = MusicShop.load});

  final MusicLoader load;

  @override
  State<SellMusicTile> createState() => _SellMusicTileState();
}

class _SellMusicTileState extends State<SellMusicTile> {
  Uri? _site;

  Future<void> _find() async {
    try {
      final site = (await widget.load(onlySite: true)).site;
      if (mounted) setState(() => _site = site);
    } catch (e) {
      debugPrint('Could not ask about the web app: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  Widget build(BuildContext context) {
    final site = _site;
    if (site == null) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const MarzIcon(MarzIcons.tag, size: 26),
      title: const Text('Sell this song, beat or sound'),
      subtitle: const Text(
        kIsWeb
            ? 'Put it in the shop, with a licence that is ready for you.'
            : 'Opens the MarzNet web app, where music is sold.',
      ),
      trailing: const Icon(kIsWeb ? Icons.chevron_right : Icons.open_in_new, size: 20),
      onTap: () =>
          kIsWeb ? openSellMusic(context) : openInWebApp(context, site, '/music/sell'),
    );
  }
}
