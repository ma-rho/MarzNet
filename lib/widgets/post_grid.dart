import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/widgets/linked_item.dart' show itemName;
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_tile.dart';
import 'package:myapp/widgets/shop_bar.dart';

/// How a list of posts is laid out.
enum PostLayout { squares, tall, tracks, items }

/// Someone's posts, for a page that scrolls. Loads more near the end.
class PostGrid extends StatelessWidget {
  const PostGrid({
    super.key,
    required this.feed,
    required this.layout,
    required this.emptyTitle,
    required this.emptyMessage,
  });

  final FeedController feed;
  final PostLayout layout;
  final String emptyTitle;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: feed,
        builder: (context, _) {
          final posts = feed.posts;
          if (feed.isFresh) {
            return const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: OrbitLoader(size: 40)),
              ),
            );
          }
          if (posts.isEmpty && (feed.done || feed.failed)) {
            return SliverFillRemaining(
              hasScrollBody: false,
              child: feed.failed
                  ? EmptyState(
                      title: 'Posts could not be loaded',
                      message: 'Check your connection, then try again.',
                      actionLabel: 'Try again',
                      onAction: feed.refresh,
                    )
                  : EmptyState(title: emptyTitle, message: emptyMessage),
            );
          }
          return SliverMainAxisGroup(
            slivers: [
              _posts(context, posts),
              SliverFeedEnd(feed: feed),
            ],
          );
        },
      );

  Widget _posts(BuildContext context, List<FeedPost> posts) => switch (layout) {
        PostLayout.squares => SliverGrid.builder(
            gridDelegate: postGridDelegate,
            itemCount: posts.length,
            itemBuilder: (context, index) => PostTile(
              post: posts[index],
              onTap: () => openPost(context, posts[index]),
            ),
          ),
        PostLayout.tall => SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 180,
              crossAxisSpacing: 2,
              mainAxisSpacing: 2,
              childAspectRatio: 0.62,
            ),
            itemCount: posts.length,
            itemBuilder: (context, index) => PostTile(
              post: posts[index],
              // Swiping carries on through the same person's videos.
              onTap: () => openVideos(context, posts[index], more: feed),
            ),
          ),
        PostLayout.tracks => SliverList.builder(
            itemCount: posts.length,
            itemBuilder: (context, index) => TrackRow(
              post: posts[index],
              onTap: () => openPost(context, posts[index]),
            ),
          ),
        PostLayout.items => ItemGrid(items: posts, onOpen: (item) => openPost(context, item)),
      };
}

/// Items for sale, two or more to a row.
class ItemGrid extends StatelessWidget {
  const ItemGrid({super.key, required this.items, required this.onOpen});

  final List<FeedPost> items;
  final ValueChanged<FeedPost> onOpen;

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        sliver: SliverLayoutBuilder(
          builder: (context, box) {
            final columns = (box.crossAxisExtent / 200).ceil().clamp(2, 5);
            final width = (box.crossAxisExtent - 12 * (columns - 1)) / columns;
            // Room for a name and a price, however large the text is.
            final words = MediaQuery.textScalerOf(context).scale(16) * 1.5 * 2 + 14;
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 12,
                mainAxisSpacing: 16,
                mainAxisExtent: width + words,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) => ItemTile(
                key: ValueKey(items[index].id),
                post: items[index],
                onTap: () => onOpen(items[index]),
              ),
            );
          },
        ),
      );
}

/// An item for sale, with its name and price under the picture.
class ItemTile extends StatelessWidget {
  const ItemTile({super.key, required this.post, required this.onTap});

  final FeedPost post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picture = PostMedia.thumbOf(post.data);
    final price = Price.of(post.data)?.label ?? 'No longer for sale';
    final blank = ColoredBox(color: scheme.surfaceContainer);
    final status = post.isSold
        ? ItemStatus.sold
        : post.isPaused
            ? ItemStatus.paused
            : null;
    return Semantics(
      button: true,
      label: '${itemName(post)}, $price${status == null ? '' : ', ${status.label}'}',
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
                    picture == null
                        ? blank
                        : Image(
                            image: networkPhoto(picture, width: 600),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => blank,
                          ),
                    if (status != null) Positioned(left: 8, top: 8, child: StatusTag(status)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              itemName(post),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, height: 1.3),
            ),
            Text(
              price,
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

/// A music post in a list.
class TrackRow extends StatelessWidget {
  const TrackRow({super.key, required this.post, required this.onTap});

  final FeedPost post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String text(String field) =>
        post.data[field] is String ? (post.data[field] as String).trim() : '';
    final artist = text('artist');
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(child: MarzIcon(MarzIcons.music, color: scheme.onPrimaryContainer)),
      ),
      title: Text(
        text('title').isEmpty ? 'Untitled track' : text('title'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      subtitle: artist.isEmpty
          ? null
          : Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
    );
  }
}
