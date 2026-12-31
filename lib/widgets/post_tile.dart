import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/pins.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/shop_bar.dart';

/// One post in a grid.
class PostTile extends StatelessWidget {
  const PostTile({super.key, required this.post, required this.onTap});

  final FeedPost post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = PostMedia.thumbOf(post.data);
    final media = PostMedia.of(post.data);
    final mark = post.isVideo
        ? Icons.play_arrow_rounded
        : media.length > 1
            ? Icons.collections_outlined
            : null;
    final price = post.isForSale ? Price.of(post.data) : null;
    final title = [post.data['productName'], post.data['title'], post.data['caption']]
        .whereType<String>()
        .firstWhere((text) => text.trim().isNotEmpty, orElse: () => 'Post');
    return Semantics(
      button: true,
      label: '${post.isPinned ? 'Pinned. ' : ''}${price == null ? title : '$title, ${price.label}'}',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: scheme.surfaceContainer,
              child: url != null
                  ? Image(
                      image: networkPhoto(url, width: 500),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          post.isMusic
                              ? MarzIcon(MarzIcons.music, color: scheme.onSurface)
                              : Icon(Icons.notes, color: scheme.secondary),
                          const SizedBox(height: 6),
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            if (price != null) Positioned(left: 6, bottom: 6, child: PriceTag(price)),
            if (post.isPinned)
              const Positioned(
                left: 6,
                top: 6,
                child: Icon(
                  Icons.push_pin,
                  size: 18,
                  color: Colors.white,
                  shadows: [Shadow(blurRadius: 6, color: Color(0x99000000))],
                ),
              ),
            if (mark != null)
              Positioned(
                right: 6,
                top: 6,
                child: Icon(
                  mark,
                  size: post.isVideo ? 26 : 18,
                  color: Colors.white,
                  shadows: const [Shadow(blurRadius: 6, color: Color(0x99000000))],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The grid every page uses for posts.
const postGridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 180,
  crossAxisSpacing: 2,
  mainAxisSpacing: 2,
);
