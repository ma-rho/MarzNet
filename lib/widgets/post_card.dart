import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/pages/user_profile_page.dart';
import 'package:myapp/widgets/comment_section.dart';

class PostCard extends StatelessWidget {
  final String postId;
  final Map<String, dynamic> postData;
  final String userId;

  const PostCard({
    super.key,
    required this.postId,
    required this.postData,
    required this.userId,
  });

  Future<void> _toggleLike(String currentUserId) async {
    final postRef = FirebaseFirestore.instance.collection('posts').doc(postId);
    final likes = List<String>.from(postData['likes'] ?? []);

    if (likes.contains(currentUserId)) {
      likes.remove(currentUserId);
    } else {
      likes.add(currentUserId);
    }

    try {
      await postRef.update({'likes': likes});
    } catch (e) {
      print('Error updating likes: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Check if postData is valid before building the widget
    if (postData.isEmpty) {
      return const SizedBox.shrink(); // Return an empty widget if data is invalid
    }
    
    final currentUserId = userId; // Use the userId passed to the widget
    final likes = List<String>.from(postData['likes'] ?? []);
    final isLiked = likes.contains(currentUserId);
    final isImagePost = (postData['postType'] == 'image');
    final mediaUrl = postData['mediaUrl'] ?? '';
    final caption = postData['caption'] ?? '';
    final authorId = postData['authorId'] ?? '';
    final timestamp = postData['timestamp'] as Timestamp?;

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => UserProfilePage(userUid: authorId),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Text(
                'By: ${postData['authorName'] ?? 'Unknown'}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          if (isImagePost && mediaUrl.isNotEmpty)
            Image.network(
              mediaUrl,
              height: 200,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                return const Center(child: Icon(Icons.error));
              },
            ),
          if (!isImagePost)
            Container(
              height: 200,
              color: Colors.grey[300],
              child: Center(child: Text(caption)),
            ),
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        isLiked ? Icons.favorite : Icons.favorite_border,
                        color: isLiked ? Colors.red : Colors.grey,
                      ),
                      onPressed: () => _toggleLike(currentUserId),
                    ),
                    Text('${likes.length}'),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.comment),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => CommentSection(
                              postId: postId,
                              postAuthorId: authorId,
                              currentUserId: currentUserId,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                if (timestamp != null)
                  Text(
                    '${timestamp.toDate().day}/${timestamp.toDate().month}/${timestamp.toDate().year}',
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
