import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/widgets/post_widget.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/widgets/main_logo_widget.dart';
import 'package:myapp/widgets/orbit.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const MainLogoWidget(size: 27),
        centerTitle: false,
        actions: [
          const CartButton(),
          const SizedBox(width: 4),
        ],
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('posts')
            .orderBy('timestamp', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: OrbitLoader(size: 48));
          }
          if (snapshot.hasError) {
            return const Center(child: Text('Something went wrong'));
          }

          final allDocs = snapshot.data?.docs ?? [];
          final storyDocs = allDocs
              .where((doc) => (doc.data() as Map<String, dynamic>)['type'] == 'story')
              .toList();
          final postDocs = allDocs
              .where((doc) => (doc.data() as Map<String, dynamic>)['type'] != 'story')
              .toList();

          if (postDocs.isEmpty && storyDocs.isEmpty) {
            return const EmptyState(
              title: 'Nothing here yet',
              message: 'Posts will show up here. Share the first one from Create.',
            );
          }
          return ListView.builder(
            itemCount: postDocs.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Container(
                  height: 100,
                  color: Theme.of(context).scaffoldBackgroundColor,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: storyDocs.length + 1,
                    itemBuilder: (context, storyIndex) {
                      if (storyIndex == 0) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8.0),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              children: [
                                CircleAvatar(
                                  radius: 30,
                                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                                  child: Icon(Icons.add, size: 30, color: Theme.of(context).colorScheme.primary),
                                ),
                                SizedBox(height: 4),
                                Text('Your Story', style: TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        );
                      }
                      final story = storyDocs[storyIndex - 1].data() as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        child: SizedBox(
                          width: 60,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircleAvatar(
                                radius: 30,
                                backgroundImage: NetworkImage(story['mediaUrl']),
                              ),
                              SizedBox(height: 4),
                              Text(
                                story['user'] ?? 'User',
                                style: TextStyle(fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                );
              }
              final postDoc = postDocs[index - 1];
              final post = postDoc.data() as Map<String, dynamic>;
              // Pass the document ID to the PostWidget
              return PostWidget(
                key: ValueKey(postDoc.id),
                post: post,
                postId: postDoc.id,
              );
            },
          );
        },
      ),
    );
  }
}
