import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/shop_bar.dart';

// This is a simplified version of the PostGrid that focuses only on showing image previews.
// You can build a more complex widget to handle different post types.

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

        final postsWithMedia = posts.where((doc) {
          final postData = (doc.data() as Map?)?.cast<String, dynamic>() ?? {};
          return postData['type'] != 'story' && postImageUrl(postData) != null;
        }).toList();

        if (postsWithMedia.isEmpty) {
          return const Center(child: Text('No posts with media found.'));
        }

        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 2,
            mainAxisSpacing: 2,
            childAspectRatio: 1.0,
          ),
          itemCount: postsWithMedia.length,
          itemBuilder: (context, index) {
            final postData = (postsWithMedia[index].data() as Map?)?.cast<String, dynamic>() ?? {};
            //final postId = postsWithMedia[index].id;
            final mediaUrl = postImageUrl(postData)!;
            final price = Price.of(postData);

            return GestureDetector(
              onTap: () {
                // Here you would navigate to the PostDetailPage
                // Example:
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => PostDetailPage(
                      userId: userId,
                    ),
                  ),
                );
              },
              child: AspectRatio(
                aspectRatio: 1.0,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                  mediaUrl,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) {
                      return child;
                    }
                    return Center(
                      child: CircularProgressIndicator(
                        value: loadingProgress.expectedTotalBytes != null
                            ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
                            : null,
                      ),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) {
                    return Container(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      child: const Center(
                        child: Icon(Icons.error_outline),
                      ),
                    );
                  },
                ),
                    if (price != null)
                      Positioned(left: 6, bottom: 6, child: PriceTag(price)),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
