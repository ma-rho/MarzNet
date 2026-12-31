import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/network_photo.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

/// A beat, sample pack or set of presets. They are sold on MarzNet's website.
class DigitalItem {
  const DigitalItem({
    required this.id,
    required this.title,
    required this.by,
    required this.kind,
    required this.coverUrl,
    required this.fromPence,
  });

  /// Null when something the app needs is missing.
  static DigitalItem? read(Object? value) {
    if (value is! Map) return null;
    String text(String name) => value[name] is String ? value[name] as String : '';
    final prices = [
      if (value['licences'] case final List<Object?> licences)
        for (final one in licences)
          if (one case {'totalPence': final num pence}) pence.toInt(),
    ]..sort();
    if (text('id').isEmpty || text('title').isEmpty || prices.isEmpty) return null;
    return DigitalItem(
      id: text('id'),
      title: text('title'),
      by: text('by'),
      kind: switch (text('kind')) { 'beat' => 'Beat', 'samples' => 'Sample pack', _ => 'Presets' },
      coverUrl: text('coverUrl'),
      fromPence: prices.first,
    );
  }

  final String id;
  final String title;
  final String by;
  final String kind;
  final String coverUrl;

  /// The cheapest licence, with MarzNet's fee, as the website shows it.
  final int fromPence;

  String get price => 'From \u00a3${(fromPence / 100).toStringAsFixed(2)}';
}

/// Some of what is for sale. [site] is null when this phone may not be sent
/// to the website, and then there are no items either.
typedef DigitalPage = ({Uri? site, List<DigitalItem> items, String? next});

typedef DigitalLoader = Future<DigitalPage> Function({String search, String? after, bool onlySite});

/// Where the app meets the shop for music on the website.
abstract final class DigitalShop {
  static Future<DigitalPage> load({String search = '', String? after, bool onlySite = false}) async {
    // Nobody can shop from the app anywhere else.
    final phone = switch (defaultTargetPlatform) { TargetPlatform.iOS => 'ios', _ => 'android' };
    final found = await Server.digitalShop({
      'phone': phone,
      if (search.isNotEmpty) 'search': search,
      if (after != null) 'after': after,
      if (onlySite) 'count': 0,
    });
    final site = found['site'] is String ? Uri.tryParse(found['site'] as String) : null;
    return (
      site: site != null && site.isScheme('https') ? site : null,
      items: site == null || found['items'] is! List
          ? const <DigitalItem>[]
          : [...(found['items'] as List).map(DigitalItem.read).nonNulls],
      next: found['next'] is String ? found['next'] as String : null,
    );
  }

  static Uri item(Uri site, String id) =>
      site.replace(path: '/shop/item', queryParameters: {'id': id});
  static Uri sell(Uri site) => site.replace(path: '/sell');

  /// Opens the person's own browser, where they may be signed in already.
  static Future<void> open(BuildContext context, Uri page) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(page, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Could not open the website: $e');
    }
    if (!opened) {
      messenger.showSnackBar(const SnackBar(content: Text('The website could not be opened.')));
    }
  }
}

/// A row of music above everything else in the shop. It is not there when
/// there is nothing to show.
class DigitalShelf extends StatefulWidget {
  const DigitalShelf({super.key, required this.query, required this.onAll, this.load = DigitalShop.load});

  final String query;
  final VoidCallback onAll;
  final DigitalLoader load;

  @override
  State<DigitalShelf> createState() => _DigitalShelfState();
}

class _DigitalShelfState extends State<DigitalShelf> {
  DigitalPage? _page;

  Future<void> _load() async {
    final query = widget.query;
    try {
      final page = await widget.load(search: query);
      if (mounted && query == widget.query) setState(() => _page = page);
    } catch (e) {
      // The rest of the shop works without it.
      debugPrint('Could not load music for sale: $e');
      if (mounted && query == widget.query) setState(() => _page = null);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(DigitalShelf old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    if (page == null || page.site == null || page.items.isEmpty) return const SizedBox.shrink();
    final words = MediaQuery.textScalerOf(context).scale(16) * 1.5 * 2 + 14;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              const Expanded(
                child: Text('Music and sounds', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              TextButton(onPressed: widget.onAll, child: const Text('See all')),
            ],
          ),
        ),
        SizedBox(
          height: 140 + words,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: page.items.length.clamp(0, 10),
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) => SizedBox(
              width: 140,
              child: DigitalTile(
                item: page.items[index],
                onTap: () => DigitalShop.open(context, DigitalShop.item(page.site!, page.items[index].id)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// All the music for sale, a page at a time.
class DigitalGrid extends StatefulWidget {
  const DigitalGrid({super.key, required this.query, this.load = DigitalShop.load});

  final String query;
  final DigitalLoader load;

  @override
  State<DigitalGrid> createState() => _DigitalGridState();
}

class _DigitalGridState extends State<DigitalGrid> {
  final List<DigitalItem> _items = [];
  Uri? _site;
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
      final page = await widget.load(search: widget.query, after: _next);
      if (!mounted || round != _round) return;
      setState(() {
        _site = page.site;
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
  void didUpdateWidget(DigitalGrid old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) unawaited(_again());
  }

  @override
  Widget build(BuildContext context) {
    final site = _site;
    if (_items.isEmpty || site == null) {
      if (_loading) return const Center(child: OrbitLoader(size: 48));
      if (_failed) {
        return EmptyState(
          title: 'Music could not be loaded',
          message: 'Check your connection, then try again.',
          actionLabel: 'Try again',
          onAction: _again,
        );
      }
      return EmptyState(
        title: site != null && widget.query.isNotEmpty ? 'No music for \u201c${widget.query}\u201d' : 'Nothing here yet',
        message: site != null && widget.query.isNotEmpty
            ? 'Try another word.'
            : 'Beats, sample packs and presets appear here as people list them.',
      );
    }
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    return RefreshIndicator(
      onRefresh: _again,
      child: NotificationListener<ScrollNotification>(
        onNotification: (moved) {
          if (moved.metrics.extentAfter < 600 && !_failed) _more();
          return false;
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  'You buy these on the MarzNet website, which opens in your browser.',
                  style: TextStyle(fontSize: 14, height: 1.4, color: quiet),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              sliver: SliverLayoutBuilder(
                builder: (context, box) {
                  final columns = (box.crossAxisExtent / 200).ceil().clamp(2, 5);
                  final width = (box.crossAxisExtent - 12 * (columns - 1)) / columns;
                  final words = MediaQuery.textScalerOf(context).scale(16) * 1.5 * 2 + 14;
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 16,
                      mainAxisExtent: width + words,
                    ),
                    itemCount: _items.length,
                    itemBuilder: (context, index) => DigitalTile(
                      item: _items[index],
                      onTap: () => DigitalShop.open(context, DigitalShop.item(site, _items[index].id)),
                    ),
                  );
                },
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
        ),
      ),
    );
  }
}

class DigitalTile extends StatelessWidget {
  const DigitalTile({super.key, required this.item, required this.onTap});

  final DigitalItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blank = ColoredBox(
      color: scheme.primaryContainer,
      child: Center(child: MarzIcon(MarzIcons.music, size: 36, color: scheme.onPrimaryContainer)),
    );
    return Semantics(
      link: true,
      label: '${item.title} by ${item.by}, ${item.kind}, ${item.price}. Opens the MarzNet website.',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    item.coverUrl.isEmpty
                        ? blank
                        : Image(
                            image: networkPhoto(item.coverUrl, width: 600),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => blank,
                          ),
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
                          item.kind,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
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
    );
  }
}

/// Sends someone who has music to sell to the website, where that is done.
class SellMusicTile extends StatefulWidget {
  const SellMusicTile({super.key, this.load = DigitalShop.load});

  final DigitalLoader load;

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
      debugPrint('Could not ask about the website: $e');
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
      subtitle: const Text('Opens the MarzNet website, where music is sold.'),
      trailing: const Icon(Icons.open_in_new, size: 20),
      onTap: () => DigitalShop.open(context, DigitalShop.sell(site)),
    );
  }
}
