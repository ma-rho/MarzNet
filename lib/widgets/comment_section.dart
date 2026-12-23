// This file has been updated to handle the missing profilePicUrl field
// and to limit the height of the comment section to half the screen.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class CommentSection extends StatefulWidget {
  final String postId;
  final String postAuthorId;
  final String currentUserId;

  const CommentSection({
    super.key,
    required this.postId,
    required this.postAuthorId,
    required this.currentUserId,
  });

  @override
  State<CommentSection> createState() => _CommentSectionState();
}

class _CommentSectionState extends State<CommentSection> {
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocusNode = FocusNode();

  void _addComment() async {
    if (_commentController.text.trim().isEmpty) {
      return;
    }

    final String commentText = _commentController.text.trim();
    _commentController.clear();
    FocusScope.of(context).unfocus(); // Dismiss keyboard

    // Add comment to the 'comments' subcollection of the post
    final commentRef = FirebaseFirestore.instance
        .collection('posts')
        .doc(widget.postId)
        .collection('comments')
        .doc();

    // The comment and the count must be written together: the security rules
    // reject a count change that has no matching comment.
    final batch = FirebaseFirestore.instance.batch();
    batch.set(commentRef, {
      'text': commentText,
      'authorId': widget.currentUserId,
      'timestamp': FieldValue.serverTimestamp(),
    });

    // Update the comment count on the post document
    final postRef = FirebaseFirestore.instance.collection('posts').doc(widget.postId);
    batch.update(postRef, {
      'commentCount': FieldValue.increment(1),
      'lastCommentId': commentRef.id,
    });
    await batch.commit();
  }

  @override
  void dispose() {
    _commentController.dispose();
    _commentFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.5,
      child: Column(
        children: [
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('posts')
                  .doc(widget.postId)
                  .collection('comments')
                  .orderBy('timestamp', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return const Center(child: Text('Error loading comments.'));
                }
                final comments = snapshot.data?.docs ?? [];
                if (comments.isEmpty) {
                  return const Center(child: Text('No comments yet.'));
                }
                return ListView.builder(
                  shrinkWrap: true,
                  itemCount: comments.length,
                  itemBuilder: (context, index) {
                    final commentData = comments[index].data() as Map<String, dynamic>;
                    return FutureBuilder<DocumentSnapshot>(
                      future: FirebaseFirestore.instance.collection('users').doc(commentData['authorId']).get(),
                      builder: (context, userSnapshot) {
                        // Safely get username and profile picture, with fallbacks
                        final username = userSnapshot.data?.get('username') ?? 'User';
                        final profilePicUrl;
                        if (userSnapshot.data?.get('profilePicUrl') != null) {
                          profilePicUrl = userSnapshot.data?.get('profilePicUrl');
                        } else {
                          profilePicUrl = '';
                        }
                        
                        Widget avatar;
                        if (profilePicUrl != null && profilePicUrl.isNotEmpty) {
                          avatar = CircleAvatar(
                            backgroundImage: NetworkImage(profilePicUrl),
                          );
                        } else {
                          // Provide a default icon or placeholder if profilePicUrl is not available
                          avatar = const CircleAvatar(
                            child: Icon(Icons.person),
                          );
                        }
                        
                        return ListTile(
                          leading: avatar,
                          title: Text(username, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(commentData['text']),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _commentController,
                    focusNode: _commentFocusNode,
                    decoration: const InputDecoration(
                      hintText: 'Add a comment...',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _addComment(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send),
                  onPressed: _addComment,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
