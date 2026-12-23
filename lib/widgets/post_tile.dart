import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/shop_bar.dart';

/// One post in a grid.
class PostTile extends StatelessWidget {
  const PostTile({super.key, required this.post, required this.onTap});

  final FeedPost post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = postImageUrl(post.data);
    final price = Price.of(post.data);
    final title = [post.data['productName'], post.data['title'], post.data['caption']]
        .whereType<String>()
        .firstWhere((text) => text.trim().isNotEmpty, orElse: () => 'Post');
    return Semantics(
      button: true,
      label: price == null ? title : '$title, ${price.label}',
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
                          Icon(
                            post.isMusic ? Icons.music_note : Icons.notes,
                            color: scheme.secondary,
                          ),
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
