import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/shop/item_page.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_widget.dart';

Future<void> openPost(BuildContext context, FeedPost post) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            post.type == 'product' ? ItemPage(post: post) : PostDetailPage(post: post),
      ),
    );

/// Opens a post from its ID, or says that it is gone.
Future<void> openPostById(BuildContext context, String id) async {
  FeedPost? post;
  try {
    final doc = await FirebaseFirestore.instance.collection('posts').doc(id).get();
    if (doc.exists) post = FeedPost.of(doc);
  } catch (e) {
    debugPrint('Could not open a post: $e');
  }
  if (!context.mounted) return;
  if (post != null) return openPost(context, post);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('That post is no longer here.')));
}

/// The post that was tapped, followed by the rest from the same person.
class PostDetailPage extends StatefulWidget {
  const PostDetailPage({super.key, required this.post});

  final FeedPost post;

  @override
  State<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends State<PostDetailPage> {
  late final _more = FeedController(
    () async => MergedPager(
      postsBy(
        [widget.post.authorId],
        whole: {
          if (FollowService.instance.seesAll(widget.post.authorId)) widget.post.authorId,
        },
      ),
      keep: (post) => !post.isStory && post.id != widget.post.id,
    ),
  )..loadMore();

  @override
  void dispose() {
    _more.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Post'),
          actions: const [CreateButton(), SizedBox(width: 4)],
        ),
        body: ListenableBuilder(
          listenable: _more,
          builder: (context, _) => ListView.builder(
            itemCount: _more.posts.length + 2,
            itemBuilder: (context, index) {
              if (index == 0) {
                return PostWidget(
                  key: ValueKey(widget.post.id),
                  post: widget.post.data,
                  postId: widget.post.id,
                  showFollow: true,
                  onDeleted: () {
                    if (context.mounted) Navigator.of(context).pop();
                  },
                );
              }
              if (index <= _more.posts.length) {
                final post = _more.posts[index - 1];
                return PostWidget(
                  key: ValueKey(post.id),
                  post: post.data,
                  postId: post.id,
                );
              }
              return FeedEnd(feed: _more);
            },
          ),
        ),
      );
}

/// [FeedEnd] for a page made of slivers.
///
/// Flutter builds a lone sliver even when it is far below the screen, which
/// would load every page at once. This waits until it is nearly reached.
class SliverFeedEnd extends StatelessWidget {
  const SliverFeedEnd({super.key, required this.feed});

  final FeedController feed;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
        builder: (context, box) => SliverToBoxAdapter(
          child: box.remainingCacheExtent > 0 ? FeedEnd(feed: feed) : const SizedBox(height: 80),
        ),
      );
}

/// The last thing in a feed. Coming into view, it loads the next page.
class FeedEnd extends StatefulWidget {
  const FeedEnd({super.key, required this.feed, this.message});

  final FeedController feed;

  /// Shown once there is nothing more.
  final String? message;

  @override
  State<FeedEnd> createState() => _FeedEndState();
}

class _FeedEndState extends State<FeedEnd> {
  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    if (!feed.done && !feed.loading && !feed.failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) feed.loadMore();
      });
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Center(
        child: feed.failed
            ? TextButton(onPressed: feed.loadMore, child: const Text('Could not load more. Try again'))
            : feed.done
                ? Text(
                    widget.message ?? '',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  )
                : const OrbitLoader(size: 32),
      ),
    );
  }
}
