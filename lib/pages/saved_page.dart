import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/settings/your_activity_page.dart' show PostRow;
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_row.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/post_tile.dart';

/// The posts this person has saved. Only they can see the list.
class SavedPage extends StatelessWidget {
  const SavedPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Saved'),
          actions: const [CreateButton(), SizedBox(width: 4)],
        ),
        body: const CustomScrollView(slivers: [SavedPosts()]),
      );
}

/// What to look at among saved things.
enum _Kind {
  posts('Everything'),
  items('Items'),
  sounds('Sounds');

  const _Kind(this.label);

  final String label;
}

/// Saved posts as a grid, for a page that scrolls.
class SavedPosts extends StatefulWidget {
  const SavedPosts({super.key});

  @override
  State<SavedPosts> createState() => _SavedPostsState();
}

class _SavedPostsState extends State<SavedPosts> {
  final Map<String, Future<FeedPost?>> _posts = {};

  Future<FeedPost?> _load(String id) => PostRow.loadPost(id);

  _Kind _kind = _Kind.posts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([PostList.saved, PostList.sounds]),
        builder: (context, _) {
          final ids = PostList.saved.postIds;
          if (ids.isEmpty && PostList.sounds.postIds.isEmpty) {
            return const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                title: 'Nothing saved yet',
                message: 'Tap the bookmark on a post, an item or a sound to keep it here. Only you can see this.',
              ),
            );
          }
          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: ChoiceChips<_Kind>(
                    options: _Kind.values,
                    label: (kind) => kind.label,
                    selected: {_kind},
                    onTap: (kind) => setState(() => _kind = kind),
                  ),
                ),
              ),
              switch (_kind) {
                _Kind.posts => _everything(ids),
                _Kind.items => _items(ids),
                _Kind.sounds => _sounds(PostList.sounds.postIds),
              },
            ],
          );
        },
      );

  Widget _items(List<String> ids) => FutureBuilder(
        // A new list whenever something is saved or removed.
        key: ValueKey(ids.join(',')),
        future: Future.wait([for (final id in ids) _posts.putIfAbsent(id, () => _load(id))]),
        builder: (context, snapshot) {
          final posts = snapshot.data;
          if (posts == null) {
            return SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Center(
                  child: snapshot.hasError
                      ? const Text('Your saved items could not be loaded.')
                      : const OrbitLoader(size: 40),
                ),
              ),
            );
          }
          final items = [
            for (final post in posts)
              if (post != null && post.type == 'product' && !post.isPaused) post,
          ];
          if (items.isEmpty) {
            return const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                title: 'No saved items yet',
                message: 'Save things for sale to find them here.',
              ),
            );
          }
          return ItemGrid(items: items, onOpen: (item) => openPost(context, item));
        },
      );

  Widget _sounds(List<String> ids) => FutureBuilder(
        key: ValueKey('sounds ${ids.join(',')}'),
        future: _soundsOf(ids),
        builder: (context, snapshot) {
          final sounds = snapshot.data;
          if (sounds == null) {
            return SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Center(
                  child: snapshot.hasError
                      ? const Text('Your saved sounds could not be loaded.')
                      : const OrbitLoader(size: 40),
                ),
              ),
            );
          }
          if (sounds.isEmpty) {
            return const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                title: 'No saved sounds yet',
                message: 'Open a sound and tap the bookmark to keep it here.',
              ),
            );
          }
          return SliverList.builder(
            itemCount: sounds.length,
            itemBuilder: (context, index) => SoundRow(
              key: ValueKey(sounds[index].id),
              sound: sounds[index],
              onOpen: () => openSound(context, sounds[index]),
            ),
          );
        },
      );

  List<String> _soundIds = const [];
  Future<List<Sound>>? _loaded;

  /// Loads again only when something was saved or removed.
  Future<List<Sound>> _soundsOf(List<String> ids) {
    if (_loaded == null || !listEquals(ids, _soundIds)) {
      _soundIds = ids;
      _loaded = SoundService.loadAll(ids);
    }
    return _loaded!;
  }

  Widget _everything(List<String> ids) {
    if (ids.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          title: 'No saved posts yet',
          message: 'Tap the bookmark on any post to keep it here.',
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return SliverGrid.builder(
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
                    'Not available',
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
  }
}
