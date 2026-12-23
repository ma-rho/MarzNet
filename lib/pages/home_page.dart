import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/pages/story_viewer_page.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/main_logo_widget.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_widget.dart';
import 'package:myapp/widgets/stories_row.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final String? _uid = FirebaseAuth.instance.currentUser?.uid;
  final Stream<QuerySnapshot<Map<String, dynamic>>> _posts = FirebaseFirestore.instance
      .collection('posts')
      .orderBy('timestamp', descending: true)
      .snapshots();

  Future<Person> _loadPerson(String uid) async {
    final user = (await FirebaseFirestore.instance.collection('users').doc(uid).get()).data();
    return (
      name: user?['username'] as String? ?? 'MarzNet user',
      imageUrl: user?['profilePicUrl'] as String?,
    );
  }

  void _addStory() {
    final uid = _uid;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to add a story.')),
      );
      return;
    }
    createStory(context, uid: uid);
  }

  void _openStories(List<List<Story>> groups, int start, ValueChanged<String> onSeen) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => StoryViewerPage(
          groups: groups,
          start: start,
          currentUserId: _uid,
          loadPerson: _loadPerson,
          onSeen: onSeen,
          onDelete: StoryService().delete,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const MainLogoWidget(size: 27),
        centerTitle: false,
        actions: const [CartButton(), SizedBox(width: 4)],
      ),
      body: StreamBuilder(
        stream: _posts,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const EmptyState(
              title: 'Something went wrong',
              message: 'Check your connection, then open MarzNet again.',
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: OrbitLoader(size: 48));
          }
          final now = DateTime.now();
          final docs = snapshot.data!.docs;
          final posts = [for (final doc in docs) if (doc.data()['type'] != 'story') doc];
          final stories = Story.byAuthor([
            for (final doc in docs)
              if (Story.fromPost(doc.id, doc.data(), now: now) case final story?) story,
          ]);
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: StoriesRow(
                  groups: stories,
                  currentUserId: _uid,
                  loadPerson: _loadPerson,
                  onAdd: _addStory,
                  onOpen: _openStories,
                ),
              ),
              if (posts.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    title: 'Nothing here yet',
                    message: 'Posts will show up here. Share the first one from Create.',
                  ),
                )
              else
                SliverList.builder(
                  itemCount: posts.length,
                  itemBuilder: (context, index) => PostWidget(
                    key: ValueKey(posts[index].id),
                    post: posts[index].data(),
                    postId: posts[index].id,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
