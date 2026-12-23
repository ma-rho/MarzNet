import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/pages/profile_page.dart';
import 'package:myapp/pages/user_profile_page.dart';
import 'package:myapp/services/cart_service.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/comment_section.dart';
import 'package:myapp/widgets/shop_bar.dart';
import 'package:myapp/widgets/user_avatar.dart';

class PostWidget extends StatefulWidget {
  final Map<String, dynamic> post;
  final String postId;

  const PostWidget({
    super.key,
    required this.post,
    required this.postId,
  });

  @override
  State<PostWidget> createState() => _PostWidgetState();
}

class _PostWidgetState extends State<PostWidget> {
  // Get the current user's ID
  final String? _currentUserId = FirebaseAuth.instance.currentUser?.uid;

  // Track the like status locally to manage the UI
  late bool _isLiked;
  late int _likeCount;

  @override
  void initState() {
    super.initState();
    // Initialize like status and count from the provided post data
    final List<dynamic> likes = widget.post['likes'] ?? [];
    _isLiked = _currentUserId != null && likes.contains(_currentUserId);
    _likeCount = likes.length;
  }

  Future<void> _likePost() async {
    // Check if the current user is logged in
    if (_currentUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be logged in to like posts.')),
      );
      return;
    }

    // Get the reference to the post in Firestore
    final postRef = FirebaseFirestore.instance.collection('posts').doc(widget.postId);
    final isCurrentlyLiked = _isLiked;
    final currentLikes = _likeCount;

    // Optimistically update the UI for a faster response
    setState(() {
      _isLiked = !_isLiked;
      _likeCount = _isLiked ? currentLikes + 1 : currentLikes - 1;
    });

    try {
      // Use a transaction to safely update the likes count and array
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final docSnapshot = await transaction.get(postRef);

        if (!docSnapshot.exists) {
          throw Exception("Post does not exist!");
        }

        final List<dynamic> likes = List.from(docSnapshot.data()?['likes'] ?? []);

        if (isCurrentlyLiked) {
          // Remove user ID if the post was previously liked
          likes.remove(_currentUserId);
        } else {
          // Add user ID if the post was not previously liked
          likes.add(_currentUserId);
        }

        transaction.update(postRef, {
          'likes': likes,
          'likeCount': likes.length, // Correcting the field name to `likeCount`
        });
      });
    } catch (e) {
      // Revert the UI on error to match the database state
      setState(() {
        _isLiked = isCurrentlyLiked;
        _likeCount = currentLikes;
      });
      debugPrint("Failed to like post: $e");
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to update like status. Please try again.')),
      );
    }
  }
  
  // New method to show the comment modal
  void _showCommentsModal() {
    if (_currentUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to read and add comments.')),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true, // Allows the bottom sheet to take full height
      builder: (BuildContext context) {
        return CommentSection(
          postId: widget.postId,
          postAuthorId: widget.post['authorId'],
          currentUserId: _currentUserId,
        );
      },
    );
  }

  void _onTapUsername() {
    if (_currentUserId == widget.post['authorId']) {
      Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const ProfilePage()),
          );
      return;
    }
    // Navigate to the user's profile page, passing the authorId as the userId
    Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (context) => UserProfilePage(
                              userUid: widget.post['authorId'],
                            ),
                          ),
                        );
  }

  Widget _buildPostMedia(String? mediaUrl) {
    if (mediaUrl != null && mediaUrl.isNotEmpty) {
      // Handle different media types if needed (e.g., video)
      return Image.network(
        mediaUrl,
        height: 300,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return Container(
            height: 300,
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: const Center(child: Text('This picture could not be loaded')),
          );
        },
      );
    }
    return const SizedBox.shrink();
  }

  // Playing music comes with the social features; until then, name the track.
  Widget _buildMusicTile(String title) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: scheme.surfaceContainer,
      padding: const EdgeInsets.all(24),
      child: Row(
        children: [
          Icon(Icons.music_note, size: 32, color: scheme.secondary),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              title.isEmpty ? 'Untitled track' : title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  /// Runs [action] for a signed-in person, and says so if it fails.
  Future<bool> _withCart(Future<void> Function(CartService cart) action) async {
    final messenger = ScaffoldMessenger.of(context);
    if (_currentUserId == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Sign in to add things to your cart.')),
      );
      return false;
    }
    HapticFeedback.selectionClick();
    try {
      await action(CartService.instance);
      return true;
    } catch (e) {
      debugPrint('Cart change failed: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not update your cart. Please try again.')),
      );
      return false;
    }
  }

  Future<void> _tapCart() async {
    if (CartService.instance.contains(widget.postId)) {
      await openCart(context);
    } else {
      await _withCart((cart) => cart.add(widget.postId));
    }
  }

  // Payments are not built yet, so buying leads to the cart, which says so.
  Future<void> _buy() async {
    final ready = CartService.instance.contains(widget.postId) ||
        await _withCart((cart) => cart.add(widget.postId));
    if (ready && mounted) await openCart(context);
  }

  Widget _buildShopBar(Price price) => ListenableBuilder(
        listenable: CartService.instance,
        builder: (context, _) => ShopBar(
          title: _text('productName').isEmpty ? 'Item for sale' : _text('productName'),
          price: price,
          inCart: CartService.instance.contains(widget.postId),
          isOwn: _currentUserId != null && _currentUserId == widget.post['authorId'],
          onCart: _tapCart,
          onBuy: _buy,
        ),
      );

  String _text(String field) {
    final value = widget.post[field];
    return value is String ? value.trim() : '';
  }

  @override
  Widget build(BuildContext context) {
    final String postType = widget.post['type'] ?? 'main_post';
    final price = Price.of(widget.post);
    final scheme = Theme.of(context).colorScheme;
    // Products describe themselves in "description", other posts in "caption".
    final words = [
      if (price == null) _text('productName'),
      _text('caption').isEmpty ? _text('description') : _text('caption'),
    ].where((t) => t.isNotEmpty).join('\n');
    final musicTitle = [_text('title'), _text('artist')].where((t) => t.isNotEmpty).join(' · ');

    return Container(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // User header with username and navigation
          FutureBuilder<DocumentSnapshot>(
            future: FirebaseFirestore.instance.collection('users').doc(widget.post['authorId']).get(),
            builder: (context, snapshot) {
              final author = snapshot.data?.data() as Map<String, dynamic>?;
              final username = author?['username'] as String? ?? 'MarzNet user';
              return ListTile(
                onTap: _onTapUsername,
                leading: UserAvatar(
                  name: username,
                  imageUrl: author?['profilePicUrl'] as String?,
                  radius: 18,
                ),
                title: Text(
                  username,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                trailing: const Icon(Icons.more_vert),
              );
            },
          ),

          // Post media (image/video)
          if (postType == 'music')
            _buildMusicTile(musicTitle)
          else
            _buildPostMedia(postImageUrl(widget.post)),

          if (price != null) _buildShopBar(price),

          // Action bar and post content
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        _isLiked ? Icons.favorite : Icons.favorite_border,
                        color: _isLiked ? scheme.tertiary : scheme.onSurface,
                      ),
                      onPressed: _likePost,
                    ),
                    Text('$_likeCount'),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.chat_bubble_outline),
                      onPressed: _showCommentsModal, // Updated to show the comment modal
                    ),
                    // Assuming comment count is stored in the post document
                    Text('${widget.post['commentCount'] ?? 0}'),
                    IconButton(
                      icon: const Icon(Icons.send_outlined),
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Caption
          if (words.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(words, style: const TextStyle(fontSize: 15, height: 1.4)),
            ),

          // A small separator for the next post
          const Divider(),
        ],
      ),
    );
  }
}