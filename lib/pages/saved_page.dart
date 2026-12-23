import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_tile.dart';

/// The posts this person has saved. Only they can see the list.
class SavedPage extends StatefulWidget {
  const SavedPage({super.key});

  @override
  State<SavedPage> createState() => _SavedPageState();
}

class _SavedPageState extends State<SavedPage> {
  final Map<String, Future<FeedPost?>> _posts = {};

  Future<FeedPost?> _load(String id) async {
    final doc = await FirebaseFirestore.instance.collection('posts').doc(id).get();
    return doc.exists ? FeedPost.of(doc) : null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Saved')),
      body: ListenableBuilder(
        listenable: PostList.saved,
        builder: (context, _) {
          final ids = PostList.saved.postIds;
          if (ids.isEmpty) {
            return const EmptyState(
              title: 'Nothing saved yet',
              message: 'Tap the bookmark on any post to keep it here. Only you can see this.',
            );
          }
          return GridView.builder(
            gridDelegate: postGridDelegate,
            itemCount: ids.length,
            itemBuilder: (context, index) {
              final id = ids[index];
              return FutureBuilder(
                key: ValueKey(id),
                future: _posts.putIfAbsent(id, () => _load(id)),
                builder: (context, snapshot) {
                  final post = snapshot.data;
                  if (post != null) return PostTile(post: post, onTap: () => openPost(context, post));
                  if (snapshot.connectionState != ConnectionState.done) {
                    return ColoredBox(color: scheme.surfaceContainer);
                  }
                  return ColoredBox(
                    color: scheme.surfaceContainer,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Deleted',
                          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                        ),
                        TextButton(
                          onPressed: () => PostList.saved.remove(id),
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
