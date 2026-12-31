import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/comment_service.dart' show mentionsOf;
import 'package:myapp/promote/promoted.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/feed_video.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/music_player.dart';
import 'package:myapp/widgets/photo_carousel.dart';
import 'package:myapp/widgets/post_actions.dart';
import 'package:myapp/widgets/shop_bar.dart';
import 'package:myapp/widgets/tag_layer.dart';
import 'package:myapp/widgets/tag_pages.dart';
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
        return SeenBoost(
          boostId: boostId,
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (boostId != null)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: PromotedLabel(),
              ),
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
                        spots: tagSpots(post),
                        onOpen: () {
                          engaged();
                          openVideos(context, FeedPost(id: postId, data: post));
                        },
                      )
                    else
                      _photos(media, label),
                    if (taggedPeople(post) case final people when people.isNotEmpty)
                      Positioned(
                        left: 8,
                        // Above the dots, when there are several photos.
                        bottom: media.length > 1 ? 23 : 8,
                        child: TaggedPeopleButton(uids: people),
                      ),
                    if (hearts > 0) LikeBurst(key: ValueKey(hearts)),
                  ],
                ),
              ),
            PostSoundInfo(
              postId: postId,
              post: post,
              me: me,
              author: author?.name ?? '',
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            ),
            if (price != null)
              ListenableBuilder(
                listenable: PostList.cart,
                builder: (context, _) => ShopBar(
                  title: postText('productName').isEmpty ? 'Item for sale' : postText('productName'),
                  price: price,
                  inCart: PostList.cart.contains(postId),
                  isOwn: isOwn,
                  isSold: FeedPost(id: postId, data: post).isSold,
                  onOpen: () {
                    engaged();
                    openPost(context, FeedPost(id: postId, data: post));
                  },
                  onCart: tapCart,
                  onBuy: buy,
                ),
              ),
            if (taggedItems(post) case final items when price == null && items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: TaggedItems(ids: items),
              ),
            if (taggedPeople(post) case final people when people.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TaggedPeopleLine(key: ValueKey(people.join()), uids: people),
              ),
            _actions(comments),
            if (words.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Caption(
                  author: author?.name ?? '',
                  text: words,
                  mentions: mentionsOf(post),
                ),
              ),
            if (comments > 0 && !commentsAreOff(post))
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
          ),
        );
      },
    );
  }

  Widget _photos(List<PostMedia> media, String? label) {
    final photos = PhotoCarousel(
      photos: media,
      semanticLabel: label,
      spots: tagSpots(post),
    );
    final url = PostSound.of(post)?.url;
    if (url == null) return photos;
    return SoundWithPhotos(
      key: ValueKey(url),
      url: url,
      child: Stack(
        children: [photos, const Positioned(right: 8, bottom: 8, child: MuteButton())],
      ),
    );
  }

  Widget _header(Person? author) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: authorId.isEmpty
                    ? null
                    : () {
                        engaged();
                        openProfile(context, authorId);
                      },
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
            color: scheme.onSurface,
            icon: MarzIcon(MarzIcons.heart, on: isLiked, size: 26),
            onPressed: toggleLike,
          ),
          if (likeCount > 0) Text('$likeCount', style: count),
          if (!commentsAreOff(post)) ...[
            IconButton(
              tooltip: 'Comments',
              color: scheme.onSurface,
              icon: const MarzIcon(MarzIcons.comment, size: 25),
              onPressed: openComments,
            ),
            if (comments > 0) Text('$comments', style: count),
          ],
          Builder(
            builder: (button) => IconButton(
              tooltip: 'Share',
              color: scheme.onSurface,
              icon: const MarzIcon(MarzIcons.share, size: 25),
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
                color: scheme.onSurface,
                icon: MarzIcon(MarzIcons.bookmark, on: saved, size: 25),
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
        child: const MarzIcon(MarzIcons.heart, size: 96, color: Colors.white, shadow: true),
      ),
    );
  }
}
