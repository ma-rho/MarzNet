import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/widgets/post_widget.dart'; // Using the PostWidget now
import 'package:myapp/widgets/orbit.dart';

class PostDetailPage extends StatelessWidget {
  final String userId;

  const PostDetailPage({
    super.key,
    required this.userId,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Posts'),
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('posts')
            .where('authorId', isEqualTo: userId)
            .orderBy('timestamp', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: OrbitLoader(size: 48));
          }
          if (snapshot.hasError) {
            final errorMessage = snapshot.error.toString();
            String userMessage = 'Error loading posts.';
            if (errorMessage.contains('The query requires an index')) {
              userMessage = 'An index is missing for this query. Please create it to see your posts.';
            }
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  userMessage,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            );
          }
          final posts = [
            for (final doc in snapshot.data?.docs ?? [])
              if ((doc.data() as Map?)?['type'] != 'story') doc,
          ];
          if (posts.isEmpty) {
            return const Center(child: Text('No posts yet.'));
          }
          return ListView.builder(
            itemCount: posts.length,
            itemBuilder: (context, index) {
              final postData = (posts[index].data() as Map?)?.cast<String, dynamic>() ?? {};
              final postId = posts[index].id;
              // Now using the feature-rich PostWidget to display each post.
              return PostWidget(key: ValueKey(postId), post: postData, postId: postId);
            },
          );
        },
      ),
    );
  }
}
