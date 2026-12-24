import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/orbit.dart';

/// Listings that other posts point to. Each is read once while the app is
/// open; the cart always reads the current price again.
class LinkedItems {
  LinkedItems._();

  static final LinkedItems instance = LinkedItems._();

  final Map<String, Future<FeedPost?>> _items = {};

  /// Null when it was deleted or is no longer for sale.
  Future<FeedPost?> load(String id) => _items.putIfAbsent(id, () async {
        try {
          final doc = await FirebaseFirestore.instance.collection('posts').doc(id).get();
          if (!doc.exists) return null;
          final item = FeedPost.of(doc);
          return item.isForSale ? item : null;
        } catch (e) {
          // Not remembered, so it is tried again next time.
          _items.remove(id);
          debugPrint('Could not load a linked item: $e');
          return null;
        }
      });

  void forget(String id) => _items.remove(id);
}

String itemName(FeedPost item) => switch (item.data['productName']) {
      final String name when name.trim().isNotEmpty => name.trim(),
      _ => 'Item for sale',
    };

/// The item for sale that a post points to. Shows nothing once it is gone.
class LinkedItem extends StatefulWidget {
  const LinkedItem({super.key, required this.itemId, this.overVideo = false, this.load});

  final String itemId;

  /// Smaller and always dark, to sit on a full-screen video.
  final bool overVideo;
  final Future<FeedPost?> Function(String id)? load;

  @override
  State<LinkedItem> createState() => _LinkedItemState();
}

class _LinkedItemState extends State<LinkedItem> {
  late final Future<FeedPost?> _item = (widget.load ?? LinkedItems.instance.load)(widget.itemId);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _item,
        builder: (context, snapshot) {
          final item = snapshot.data;
          if (item == null) return const SizedBox.shrink();
          return ItemCard(
            item: item,
            overVideo: widget.overVideo,
            onTap: () => openPost(context, item),
          );
        },
      );
}

/// A small card with an item's picture, name and price.
class ItemCard extends StatelessWidget {
  const ItemCard({
    super.key,
    required this.item,
    required this.onTap,
    this.overVideo = false,
    this.trailing,
  });

  final FeedPost item;
  final VoidCallback onTap;
  final bool overVideo;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picture = PostMedia.thumbOf(item.data);
    final price = Price.of(item.data)?.label ?? '';
    final size = overVideo ? 40.0 : 52.0;
    return Semantics(
      button: true,
      label: '${itemName(item)}, $price. View item.',
      excludeSemantics: trailing == null,
      child: Material(
        color: overVideo ? const Color(0xB30B1110) : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              mainAxisSize: overVideo ? MainAxisSize.min : MainAxisSize.max,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox.square(
                    dimension: size,
                    child: picture == null
                        ? ColoredBox(color: scheme.surfaceContainerHighest)
                        : Image(
                            image: networkPhoto(picture, width: 200),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                ColoredBox(color: scheme.surfaceContainerHighest),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  fit: overVideo ? FlexFit.loose : FlexFit.tight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        itemName(item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: overVideo ? Colors.white : scheme.onSurface,
                        ),
                      ),
                      Text(
                        price,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: overVideo ? Colors.white : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                trailing ??
                    Icon(
                      Icons.chevron_right,
                      color: overVideo ? Colors.white : scheme.onSurfaceVariant,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks which of your own listings a post should point to.
Future<FeedPost?> chooseItem(BuildContext context) {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return Future.value();
  final items = MergedPager(postsBy([uid]), pageSize: 50, keep: (post) => post.isForSale).next();
  return showModalBottomSheet<FeedPost>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ItemPicker(items: items),
  );
}

class ItemPicker extends StatelessWidget {
  const ItemPicker({super.key, required this.items});

  final Future<List<FeedPost>> items;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
          child: FutureBuilder(
            future: items,
            builder: (context, snapshot) {
              final found = snapshot.data;
              final Widget body;
              if (found != null && found.isNotEmpty) {
                body = ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: found.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) => ItemCard(
                    item: found[index],
                    onTap: () => Navigator.pop(context, found[index]),
                  ),
                );
              } else {
                body = Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  child: Center(
                    heightFactor: 1,
                    child: snapshot.connectionState != ConnectionState.done
                        ? const OrbitLoader()
                        : Text(
                            snapshot.hasError
                                ? 'Your items could not be loaded. Please try again.'
                                : 'You have nothing for sale yet. List an item with Sell first.',
                            textAlign: TextAlign.center,
                          ),
                  ),
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Text(
                      'Link one of your items',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Flexible(child: body),
                ],
              );
            },
          ),
        ),
      );
}
