import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/promote/boost_page.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/like_service.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/message_service.dart';
import 'package:myapp/services/pins.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/services/share_service.dart';
import 'package:myapp/shop/checkout_page.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/widgets/comment_section.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/widgets/share_sheet.dart';

/// Everything someone can do with a post: like, comment, share, save, buy and
/// delete. Shared by the post card and the full-screen video feed.
mixin PostActions<T extends StatefulWidget> on State<T> {
  String get postId;
  Map<String, dynamic> get givenPost;

  /// Called once the author has deleted this post.
  VoidCallback? get onPostDeleted => null;

  final String? me = FirebaseAuth.instance.currentUser?.uid;
  late Map<String, dynamic> post = givenPost;
  late bool isLiked;
  late int likeCount;
  bool liking = false;
  bool sharing = false;
  int hearts = 0;

  DocumentReference<Map<String, dynamic>> get postRef =>
      FirebaseFirestore.instance.collection('posts').doc(postId);
  String get authorId => postText('authorId');
  bool get isOwn => me != null && me == authorId;

  /// Set when this shows because someone promoted it.
  String? get boostId => givenPost.boostId;

  /// They did something with it, which counts for a promoted post.
  void engaged() => Promotions.instance.seen(boostId, opened: true);

  @override
  void initState() {
    super.initState();
    readLikes();
  }

  /// Takes in a newer copy of the post from a feed.
  void updatePost(Map<String, dynamic> newer) {
    if (identical(post, newer)) return;
    post = newer;
    if (!liking) readLikes();
  }

  void readLikes() {
    final likes = post['likes'] is List ? post['likes'] as List : const [];
    isLiked = me != null && likes.contains(me);
    likeCount = likes.length;
  }

  String postText(String field) {
    final value = post[field];
    return value is String ? value.trim() : '';
  }

  void say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> toggleLike() async {
    if (me == null) return say('Sign in to like posts.');
    if (liking) return;
    final wasLiked = isLiked;
    if (!wasLiked) engaged();
    HapticFeedback.lightImpact();
    setState(() {
      liking = true;
      isLiked = !wasLiked;
      likeCount += wasLiked ? -1 : 1;
    });
    try {
      final likes = await changeLike(postId, me!, like: !wasLiked);
      post = {...post, 'likes': likes};
    } catch (e) {
      debugPrint('Failed to like post: $e');
      if (mounted) say('That did not work. Please try again.');
    }
    liking = false;
    if (mounted) setState(readLikes);
  }

  void doubleTapLike() {
    if (me == null) return say('Sign in to like posts.');
    setState(() => hearts++);
    if (!isLiked) toggleLike();
  }

  Future<void> openComments() async {
    final reader = me;
    if (reader == null) return say('Sign in to read and add comments.');
    if (commentsAreOff(post)) return say('Comments are turned off for this post.');
    engaged();
    await showComments(
      context,
      CommentSection(postId: postId, postAuthorId: authorId, currentUserId: reader),
    );
    // Pick up the new count.
    try {
      final latest = (await postRef.get()).data();
      if (mounted && latest != null) setState(() => post = latest);
    } catch (e) {
      debugPrint('Could not refresh the post: $e');
    }
  }

  /// To people on MarzNet, or outside it.
  Future<void> share(BuildContext button) async {
    engaged();
    final sender = me;
    if (sender == null) return _shareOutside(button);
    await showShareSheet(
      context,
      thing: SharedThing.post(postId),
      me: sender,
      outside: () {
        if (button.mounted) _shareOutside(button);
      },
    );
  }

  Future<void> _shareOutside(BuildContext button) async {
    if (sharing) return;
    setState(() => sharing = true);
    try {
      await sharePost(button, post);
    } catch (e) {
      debugPrint('Could not share: $e');
      if (mounted) say('That could not be shared. Please try again.');
    }
    if (mounted) setState(() => sharing = false);
  }

  /// Changes one of the person's lists, and says so if it fails.
  Future<bool> changeList(Future<void> Function() change, {required String signIn}) async {
    if (me == null) {
      say(signIn);
      return false;
    }
    HapticFeedback.selectionClick();
    try {
      await change();
      return true;
    } catch (e) {
      debugPrint('List change failed: $e');
      if (mounted) say('That did not work. Please try again.');
      return false;
    }
  }

  static const _cartSignIn = 'Sign in to add things to your cart.';

  Future<void> tapCart() async {
    engaged();
    if (PostList.cart.contains(postId)) return openCart(context);
    if (me != null && !await _canBuy()) return;
    await changeList(() => PostList.cart.add(postId), signIn: _cartSignIn);
  }

  /// Asks before the cart or checkout, as lists do not know about each seller.
  /// The server decides in the end, so a failed look-up stops nobody.
  Future<bool> _canBuy() async {
    var open = true;
    try {
      open = (await DeliverySummary.load(authorId)).canSell;
    } catch (e) {
      debugPrint('Could not check the seller: $e');
    }
    if (!mounted) return false;
    if (!open) say('This is not available to buy yet. The seller is still signing up.');
    return open;
  }

  /// Straight to the checkout with this item alone. The cart stays as it is.
  Future<void> buy() async {
    engaged();
    if (me == null) return say('Sign in to buy things.');
    if (!await _canBuy() || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => CheckoutPage(postIds: [postId])),
    );
  }

  Future<void> _pin({required bool on}) async {
    try {
      final room = await Pins.set(me!, postId, on: on);
      if (!mounted) return;
      say(
        !room
            ? 'You can pin $mostPinned posts. Unpin one first.'
            : on
                ? 'Pinned to the top of your profile.'
                : 'No longer pinned.',
      );
    } catch (e) {
      debugPrint('Could not pin a post: $e');
      if (mounted) say('That did not work. Please try again.');
    }
  }

  Future<void> openPostMenu() async {
    // Without an answer the choice stays grey, and the rest still works.
    final pinned = isOwn ? Pins.has(me!, postId) : null;
    final delete = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isOwn)
              FutureBuilder(
                future: pinned,
                builder: (context, snapshot) => ListTile(
                  leading: Icon(
                    snapshot.data == true ? Icons.push_pin : Icons.push_pin_outlined,
                  ),
                  title: Text(
                    snapshot.data == true ? 'Unpin from your profile' : 'Pin to your profile',
                  ),
                  enabled: snapshot.hasData,
                  onTap: () {
                    Navigator.pop(context);
                    _pin(on: snapshot.data != true);
                  },
                ),
              ),
            if (isOwn && Promotions.instance.settings.value.boostsOn)
              ListTile(
                leading: const Icon(Icons.campaign_outlined),
                title: const Text('Boost'),
                onTap: () {
                  Navigator.pop(context);
                  openBoost(this.context, post: FeedPost(id: postId, data: post));
                },
              ),
            if (isOwn && post['type'] != 'product')
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline),
                title: Text(commentsAreOff(post) ? 'Turn on comments' : 'Turn off comments'),
                onTap: () {
                  Navigator.pop(context);
                  _switchComments();
                },
              ),
            if (isOwn && OwnSound.of(post) == OwnSound.clear)
              ListTile(
                leading: const Icon(Icons.music_note_outlined),
                title: Text(
                  post['reuseOff'] == true ? 'Let others use its sound' : 'Stop others using its sound',
                ),
                onTap: () {
                  Navigator.pop(context);
                  _switchReuse();
                },
              ),
            if (isOwn && OwnSound.of(post) == OwnSound.muted)
              ListTile(
                leading: const Icon(Icons.music_off_outlined),
                title: const Text('I may use this sound'),
                onTap: () {
                  Navigator.pop(context);
                  _askForSound();
                },
              ),
            if (me != null && taggedPeople(post).contains(me))
              ListTile(
                leading: const Icon(Icons.person_remove_outlined),
                title: const Text('Remove me from this post'),
                onTap: () {
                  Navigator.pop(context);
                  _untagMe();
                },
              ),
            if (isOwn)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete post'),
                textColor: Theme.of(context).colorScheme.error,
                iconColor: Theme.of(context).colorScheme.error,
                onTap: () => Navigator.pop(context, true),
              )
            else ...[
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('View profile'),
                onTap: () {
                  Navigator.pop(context);
                  openProfile(this.context, authorId);
                },
              ),
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Report'),
                onTap: () {
                  Navigator.pop(context);
                  reportThing(this.context, kind: 'post', id: postId);
                },
              ),
              ListTile(
                leading: const Icon(Icons.block),
                title: const Text('Block this person'),
                onTap: () {
                  Navigator.pop(context);
                  toggleBlock(this.context, authorId, blocked: false);
                },
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (delete == true && mounted) await deletePost();
  }

  Future<void> _change(Map<String, dynamic> change, String done) =>
      _do(() => postRef.update(change), done);

  Future<void> _do(Future<void> Function() change, String done) async {
    try {
      await change();
      final latest = (await postRef.get()).data();
      if (!mounted) return;
      if (latest != null) setState(() => post = latest);
      say(done);
    } on ServerException catch (e) {
      if (mounted) say(e.message);
    } catch (e) {
      debugPrint('Could not change the post: $e');
      if (mounted) say('That did not work. Please try again.');
    }
  }

  Future<void> _switchComments() {
    final off = !commentsAreOff(post);
    return _change(
      {'commentsOff': off},
      off ? 'Comments are off. Nobody can see or add them.' : 'Comments are on again.',
    );
  }

  Future<void> _switchReuse() {
    final on = post['reuseOff'] == true;
    return _do(
      () => Server.shareVideoSound(postId, on: on),
      on ? 'Others can use its sound again.' : 'Nobody new can use its sound. Posts that already do keep it.',
    );
  }

  Future<void> _askForSound() async {
    final words = await showDialog<String>(context: context, builder: (_) => const AskForSound());
    if (words == null || !mounted) return;
    await _do(
      () => Server.askAboutVideo(postId, words),
      'Thank you. We will look, and tell you in your activity.',
    );
  }

  Future<void> _untagMe() =>
      _do(() => Server.takeMeOff(postId), 'You were taken off this post.');

  Future<void> deletePost() async {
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
      await postRef.delete();
      unawaited(MediaUploadService().deleteFiles(PostMedia.filesOf(post)));
      if (mounted) say('Post deleted.');
      postRemoved.value = postId;
      onPostDeleted?.call();
    } catch (e) {
      debugPrint('Could not delete the post: $e');
      if (mounted) say('That could not be deleted. Please try again.');
    }
  }
}

/// Asks why someone may use a sound that was silenced. Returns their words.
class AskForSound extends StatefulWidget {
  const AskForSound({super.key});

  @override
  State<AskForSound> createState() => _AskForSoundState();
}

class _AskForSoundState extends State<AskForSound> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Why may you use it?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('For example, you made it, or you have a licence. MarzNet reads what you write.'),
              const SizedBox(height: 14),
              TextField(
                controller: _words,
                maxLength: 500,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Your reason'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: _words.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, _words.text.trim()),
            child: const Text('Send'),
          ),
        ],
      );
}
