import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/services/share_service.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/comment_section.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/network_photo.dart';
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

class _PostWidgetState extends State<PostWidget> {
  final String? _me = FirebaseAuth.instance.currentUser?.uid;
  late Map<String, dynamic> _post = widget.post;
  late bool _isLiked;
  late int _likeCount;
  bool _liking = false;
  bool _sharing = false;
  int _hearts = 0;

  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('posts').doc(widget.postId);
  String get _authorId => _text('authorId');
  bool get _isOwn => _me != null && _me == _authorId;

  @override
  void initState() {
    super.initState();
    _readLikes();
  }

  @override
  void didUpdateWidget(PostWidget old) {
    super.didUpdateWidget(old);
    if (identical(old.post, widget.post)) return;
    _post = widget.post;
    if (!_liking) _readLikes();
  }

  void _readLikes() {
    final likes = _post['likes'] is List ? _post['likes'] as List : const [];
    _isLiked = _me != null && likes.contains(_me);
    _likeCount = likes.length;
  }

  String _text(String field) {
    final value = _post[field];
    return value is String ? value.trim() : '';
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _toggleLike() async {
    if (_me == null) return _say('Sign in to like posts.');
    if (_liking) return;
    final wasLiked = _isLiked;
    HapticFeedback.lightImpact();
    setState(() {
      _liking = true;
      _isLiked = !wasLiked;
      _likeCount += wasLiked ? -1 : 1;
    });
    try {
      final likes = await FirebaseFirestore.instance.runTransaction((transaction) async {
        final post = await transaction.get(_ref);
        if (!post.exists) throw StateError('This post was deleted.');
        final likes = {...?(post.data()?['likes'] as List?)};
        wasLiked ? likes.remove(_me) : likes.add(_me);
        transaction.update(_ref, {'likes': likes.toList(), 'likeCount': likes.length});
        return likes.toList();
      });
      _post = {..._post, 'likes': likes};
    } catch (e) {
      debugPrint('Failed to like post: $e');
      if (mounted) _say('That did not work. Please try again.');
    }
    _liking = false;
    if (mounted) setState(_readLikes);
  }

  void _doubleTap() {
    if (_me == null) return _say('Sign in to like posts.');
    setState(() => _hearts++);
    if (!_isLiked) _toggleLike();
  }

  Future<void> _openComments() async {
    final me = _me;
    if (me == null) return _say('Sign in to read and add comments.');
    await showComments(
      context,
      CommentSection(postId: widget.postId, postAuthorId: _authorId, currentUserId: me),
    );
    // Pick up the new count.
    try {
      final post = (await _ref.get()).data();
      if (mounted && post != null) setState(() => _post = post);
    } catch (e) {
      debugPrint('Could not refresh the post: $e');
    }
  }

  Future<void> _share(BuildContext button) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      await sharePost(button, _post);
    } catch (e) {
      debugPrint('Could not share: $e');
      if (mounted) _say('That could not be shared. Please try again.');
    }
    if (mounted) setState(() => _sharing = false);
  }

  /// Changes one of the person's lists, and says so if it fails.
  Future<bool> _change(Future<void> Function() change, {required String signIn}) async {
    if (_me == null) {
      _say(signIn);
      return false;
    }
    HapticFeedback.selectionClick();
    try {
      await change();
      return true;
    } catch (e) {
      debugPrint('List change failed: $e');
      if (mounted) _say('That did not work. Please try again.');
      return false;
    }
  }

  static const _cartSignIn = 'Sign in to add things to your cart.';

  Future<void> _tapCart() async {
    if (PostList.cart.contains(widget.postId)) return openCart(context);
    await _change(() => PostList.cart.add(widget.postId), signIn: _cartSignIn);
  }

  // Payments are not built yet, so buying leads to the cart, which says so.
  Future<void> _buy() async {
    final ready = PostList.cart.contains(widget.postId) ||
        await _change(() => PostList.cart.add(widget.postId), signIn: _cartSignIn);
    if (ready && mounted) await openCart(context);
  }

  Future<void> _openMenu() async {
    final delete = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isOwn)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete post'),
                textColor: Theme.of(context).colorScheme.error,
                iconColor: Theme.of(context).colorScheme.error,
                onTap: () => Navigator.pop(context, true),
              )
            else
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('View profile'),
                onTap: () {
                  Navigator.pop(context);
                  openProfile(this.context, _authorId);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (delete == true && mounted) await _delete();
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this post?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await _ref.delete();
      unawaited(MediaUploadService().deleteFiles(postFiles(_post)));
      if (mounted) _say('Post deleted.');
      postRemoved.value = widget.postId;
      widget.onDeleted?.call();
    } catch (e) {
      debugPrint('Could not delete the post: $e');
      if (mounted) _say('That could not be deleted. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final price = Price.of(_post);
    // Products describe themselves in "description", other posts in "caption".
    final words = [
      if (price == null) _text('productName'),
      _text('caption').isEmpty ? _text('description') : _text('caption'),
    ].where((t) => t.isNotEmpty).join('\n');
    final comments = _post['commentCount'] is num ? (_post['commentCount'] as num).toInt() : 0;
    final url = postImageUrl(_post);

    return FutureBuilder(
      future: _authorId.isEmpty ? null : People.instance.load(_authorId),
      builder: (context, snapshot) {
        final author = snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(author),
            if (_post['type'] == 'music')
              _MusicTile(title: _text('title'), artist: _text('artist'))
            else if (url != null)
              GestureDetector(
                onDoubleTap: _doubleTap,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    NetworkPhoto(url: url, semanticLabel: words.isEmpty ? 'Photo' : words),
                    if (_hearts > 0) _LikeBurst(key: ValueKey(_hearts)),
                  ],
                ),
              ),
            if (price != null)
              ListenableBuilder(
                listenable: PostList.cart,
                builder: (context, _) => ShopBar(
                  title: _text('productName').isEmpty ? 'Item for sale' : _text('productName'),
                  price: price,
                  inCart: PostList.cart.contains(widget.postId),
                  isOwn: _isOwn,
                  onCart: _tapCart,
                  onBuy: _buy,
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
                onTap: _openComments,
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
                onTap: _authorId.isEmpty ? null : () => openProfile(context, _authorId),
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
                      '  ·  ${shortAge(FeedPost(id: widget.postId, data: _post).postedAt)}',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.showFollow) FollowButton(uid: _authorId, compact: true),
            IconButton(
              tooltip: 'More options',
              icon: const Icon(CupertinoIcons.ellipsis, size: 20),
              onPressed: _openMenu,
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
            tooltip: _isLiked ? 'Unlike' : 'Like',
            color: _isLiked ? scheme.tertiary : scheme.onSurface,
            icon: Icon(_isLiked ? CupertinoIcons.heart_fill : CupertinoIcons.heart, size: 25),
            onPressed: _toggleLike,
          ),
          if (_likeCount > 0) Text('$_likeCount', style: count),
          IconButton(
            tooltip: 'Comments',
            color: scheme.onSurface,
            icon: const Icon(CupertinoIcons.chat_bubble, size: 24),
            onPressed: _openComments,
          ),
          if (comments > 0) Text('$comments', style: count),
          Builder(
            builder: (button) => IconButton(
              tooltip: 'Share',
              color: scheme.onSurface,
              icon: const Icon(CupertinoIcons.paperplane, size: 23),
              onPressed: _sharing ? null : () => _share(button),
            ),
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: PostList.saved,
            builder: (context, _) {
              final saved = PostList.saved.contains(widget.postId);
              return IconButton(
                tooltip: saved ? 'Remove from saved' : 'Save',
                color: saved ? scheme.primary : scheme.onSurface,
                icon: Icon(
                  saved ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
                  size: 23,
                ),
                onPressed: () => _change(
                  () => PostList.saved.toggle(widget.postId),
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

// The player comes with video; until then, name the track.
class _MusicTile extends StatelessWidget {
  const _MusicTile({required this.title, required this.artist});

  final String title;
  final String artist;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainer,
      padding: const EdgeInsets.all(24),
      child: Row(
        children: [
          Icon(Icons.music_note, size: 32, color: scheme.secondary),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? 'Untitled track' : title,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
                if (artist.isNotEmpty)
                  Text(artist, style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The heart that answers a double tap.
class _LikeBurst extends StatelessWidget {
  const _LikeBurst({super.key});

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
