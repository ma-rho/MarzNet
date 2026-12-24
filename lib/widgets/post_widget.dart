import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/feed_video.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/music_player.dart';
import 'package:myapp/widgets/photo_carousel.dart';
import 'package:myapp/widgets/post_actions.dart';
import 'package:myapp/widgets/shop_bar.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// One post in a feed.
class PostWidget extends StatefulWidget {
  const PostWidget({
    super.key,
    required this.post,
    required this.postId,
    this.showFollow = false,
    this.onDeleted,
  });

  final Map<String, dynamic> post;
  final String postId;

  /// Offers to follow the author, where people meet someone new.
  final bool showFollow;

  /// Called once the author has deleted this post.
  final VoidCallback? onDeleted;

  @override
  State<PostWidget> createState() => _PostWidgetState();
}

class _PostWidgetState extends State<PostWidget> with PostActions {
  @override
  String get postId => widget.postId;
  @override
  Map<String, dynamic> get givenPost => widget.post;
  @override
  VoidCallback? get onPostDeleted => widget.onDeleted;

  @override
  void didUpdateWidget(PostWidget old) {
    super.didUpdateWidget(old);
    if (!identical(old.post, widget.post)) updatePost(widget.post);
  }

  @override
  Widget build(BuildContext context) {
    final price = Price.of(post);
    // Products describe themselves in "description", other posts in "caption".
    final words = [
      if (price == null) postText('productName'),
      postText('caption').isEmpty ? postText('description') : postText('caption'),
    ].where((t) => t.isNotEmpty).join('\n');
    final comments = post['commentCount'] is num ? (post['commentCount'] as num).toInt() : 0;
    final media = PostMedia.of(post);
    final label = words.isEmpty ? null : words;

    return FutureBuilder(
      future: authorId.isEmpty ? null : People.instance.load(authorId),
      builder: (context, snapshot) {
        final author = snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(author),
            if (post['type'] == 'music' && postText('musicUrl').isNotEmpty)
              MusicPlayer(
                url: postText('musicUrl'),
                title: postText('title'),
                artist: postText('artist'),
              )
            else if (media.isNotEmpty)
              GestureDetector(
                onDoubleTap: doubleTapLike,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (media.first.isVideo)
                      FeedVideo(
                        media: media.first,
                        semanticLabel: label,
                        onOpen: () => openVideos(context, FeedPost(id: postId, data: post)),
                      )
                    else
                      PhotoCarousel(photos: media, semanticLabel: label),
                    if (hearts > 0) LikeBurst(key: ValueKey(hearts)),
                  ],
                ),
              ),
            if (price != null)
              ListenableBuilder(
                listenable: PostList.cart,
                builder: (context, _) => ShopBar(
                  title: postText('productName').isEmpty ? 'Item for sale' : postText('productName'),
                  price: price,
                  inCart: PostList.cart.contains(postId),
                  isOwn: isOwn,
                  onCart: tapCart,
                  onBuy: buy,
                ),
              ),
            if (price == null && postText('productId').isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: LinkedItem(
                  key: ValueKey('item ${postText('productId')}'),
                  itemId: postText('productId'),
                ),
              ),
            _actions(comments),
            if (words.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Caption(author: author?.name ?? '', text: words),
              ),
            if (comments > 0)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openComments,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text(
                    comments == 1 ? 'View 1 comment' : 'View all $comments comments',
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
          ],
        );
      },
    );
  }

  Widget _header(Person? author) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: authorId.isEmpty ? null : () => openProfile(context, authorId),
                child: Row(
                  children: [
                    UserAvatar(name: author?.name ?? '', imageUrl: author?.imageUrl, radius: 18),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        author?.name ?? '',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      '  ·  ${shortAge(FeedPost(id: postId, data: post).postedAt)}',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.showFollow) FollowButton(uid: authorId, compact: true),
            IconButton(
              tooltip: 'More options',
              icon: const Icon(CupertinoIcons.ellipsis, size: 20),
              onPressed: openPostMenu,
            ),
          ],
        ),
      );

  Widget _actions(int comments) {
    final scheme = Theme.of(context).colorScheme;
    const count = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: isLiked ? 'Unlike' : 'Like',
            color: isLiked ? scheme.tertiary : scheme.onSurface,
            icon: Icon(isLiked ? CupertinoIcons.heart_fill : CupertinoIcons.heart, size: 25),
            onPressed: toggleLike,
          ),
          if (likeCount > 0) Text('$likeCount', style: count),
          IconButton(
            tooltip: 'Comments',
            color: scheme.onSurface,
            icon: const Icon(CupertinoIcons.chat_bubble, size: 24),
            onPressed: openComments,
          ),
          if (comments > 0) Text('$comments', style: count),
          Builder(
            builder: (button) => IconButton(
              tooltip: 'Share',
              color: scheme.onSurface,
              icon: const Icon(CupertinoIcons.paperplane, size: 23),
              onPressed: sharing ? null : () => share(button),
            ),
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: PostList.saved,
            builder: (context, _) {
              final saved = PostList.saved.contains(postId);
              return IconButton(
                tooltip: saved ? 'Remove from saved' : 'Save',
                color: saved ? scheme.primary : scheme.onSurface,
                icon: Icon(
                  saved ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
                  size: 23,
                ),
                onPressed: () => changeList(
                  () => PostList.saved.toggle(postId),
                  signIn: 'Sign in to save posts.',
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// The heart that answers a double tap.
class LikeBurst extends StatelessWidget {
  const LikeBurst({super.key});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: TweenAnimationBuilder(
        tween: Tween<double>(begin: 0, end: 1),
        duration: const Duration(milliseconds: 650),
        builder: (context, t, child) => Opacity(
          opacity: t < 0.6 ? 1 : (1 - t) / 0.4,
          child: Transform.scale(
            scale: 0.6 + 0.4 * Curves.elasticOut.transform((t / 0.6).clamp(0, 1)),
            child: child,
          ),
        ),
        child: const Icon(
          CupertinoIcons.heart_fill,
          size: 96,
          color: Colors.white,
          shadows: [Shadow(blurRadius: 16, color: Color(0x66000000))],
        ),
      ),
    );
  }
}
