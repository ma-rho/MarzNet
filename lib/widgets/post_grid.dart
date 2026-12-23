import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/widgets/post_tile.dart';

/// Everything one person has posted, except stories.
class PostGrid extends StatelessWidget {
  final String userId;

  const PostGrid({super.key, required this.userId});

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty) {
      return const Center(
        child: Text('User not logged in.'),
      );
    }
    
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('posts')
          .where('authorId', isEqualTo: userId)
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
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

        final posts = snapshot.data?.docs ?? [];
        if (posts.isEmpty) {
          return const Center(child: Text('No posts yet.'));
        }

        final shown = [
          for (final doc in posts)
            if (FeedPost.of(doc as DocumentSnapshot<Map<String, dynamic>>) case final post
                when !post.isStory)
              post,
        ];
        if (shown.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('No posts yet.')),
          );
        }
        return GridView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: postGridDelegate,
          itemCount: shown.length,
          itemBuilder: (context, index) => PostTile(
            post: shown[index],
            onTap: () => openPost(context, shown[index]),
          ),
        );
      },
    );
  }
}
