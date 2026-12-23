import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/pages/profile_page.dart'; // Ensure you have this import for navigation
import 'package:myapp/pages/user_profile_page.dart';
import 'package:myapp/widgets/comment_section.dart';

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
      print("Failed to like post: $e");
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
            color: Colors.grey[200],
            child: const Center(child: Text('Media not found')),
          );
        },
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildPostContent(String postType) {
    switch (postType) {
      case 'music':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.post['title'] ?? '',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            Text(
              'Artist: ${widget.post['artist'] ?? ''}',
              style: const TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 8),
            Text(widget.post['caption'] ?? ''),
          ],
        );
      case 'product':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.post['productName'] ?? '',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            Text(
              'Price: ${widget.post['currency'] ?? ''} ${widget.post['price']?.toStringAsFixed(2) ?? '0.00'}',
              style: const TextStyle(color: Colors.green),
            ),
            const SizedBox(height: 8),
            Text(widget.post['description'] ?? ''),
          ],
        );
      case 'main_post':
      case 'story':
      default:
        return Text(widget.post['caption'] ?? '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final String postType = widget.post['type'] ?? 'main_post';
    String? mediaUrl;

    switch (postType) {
      case 'main_post':
      case 'story':
        mediaUrl = widget.post['mediaUrl'];
        break;
      case 'music':
        mediaUrl = widget.post['musicUrl'];
        break;
      case 'product':
        mediaUrl = widget.post['productImageUrl'];
        break;
    }

    return Container(
      color: Colors.white, // Ensure background blends in
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // User header with username and navigation
          FutureBuilder<DocumentSnapshot>(
            future: FirebaseFirestore.instance.collection('users').doc(widget.post['authorId']).get(),
            builder: (context, snapshot) {
              String username = 'Unknown User';
              if (snapshot.connectionState == ConnectionState.done && snapshot.hasData) {
                username = snapshot.data?.get('username') ?? 'Unknown User';
              }
              return ListTile(
                onTap: _onTapUsername,
                leading: CircleAvatar(
                  backgroundColor: Colors.teal,
                  child: Text(
                    username.isNotEmpty ? username[0].toUpperCase() : '?',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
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
          _buildPostMedia(mediaUrl),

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
                        color: _isLiked ? Colors.red : Colors.grey,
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
                if (postType == "product")
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.teal,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      "Buy: ${widget.post['currency'] ?? ''} ${widget.post['price']?.toStringAsFixed(2) ?? '0.00'}",
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
              ],
            ),
          ),

          // Caption
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: RichText(
              text: TextSpan(
                style: DefaultTextStyle.of(context).style,
                children: <TextSpan>[
                  TextSpan(
                    text: '${widget.post['caption'] ?? ''}',
                  ),
                ],
              ),
            ),
          ),

          // A small separator for the next post
          const Divider(height: 1, color: Colors.grey),
        ],
      ),
    );
  }
}