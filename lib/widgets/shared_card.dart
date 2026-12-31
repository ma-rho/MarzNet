import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/message_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/settings/your_activity_page.dart' show PostRow;
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// What a card in a chat shows.
typedef SharedView = ({
  String title,
  String by,
  String? note,
  String? picture,
  MarzIcons icon,
  Future<void> Function(BuildContext context) open,
});

/// Reads the post or sound as it is now. Null when it is gone, or belongs to
/// someone this person blocked.
Future<SharedView?> loadShared(SharedThing thing) async {
  if (thing.kind == 'sound') {
    final sound = await SoundService.load(thing.id);
    return sound == null || blockedPeople.value.contains(sound.creatorId)
        ? null
        : viewOfSound(sound);
  }
  // Also null when it is for the followers of a private account.
  final post = await PostRow.loadPost(thing.id);
  if (post == null) return null;
  if (blockedPeople.value.contains(post.authorId)) return null;
  return viewOfPost(post, (await People.instance.load(post.authorId)).name);
}

SharedView viewOfSound(Sound sound) => (
      title: sound.title,
      by: sound.artist,
      note: 'Sound',
      picture: sound.artwork,
      icon: MarzIcons.music,
      open: (context) => openSound(context, sound),
    );

SharedView viewOfPost(FeedPost post, String author) {
  String text(String field) =>
      post.data[field] is String ? (post.data[field] as String).trim() : '';
  final kind = switch (post.type) {
    'video' => 'Video',
    'music' => 'Music',
    'product' => 'Item for sale',
    _ => 'Post',
  };
  final price = Price.of(post.data)?.label;
  final title = [text('productName'), text('title'), text('caption')]
      .firstWhere((words) => words.isNotEmpty, orElse: () => kind);
  final artist = text('artist');
  return (
    title: title,
    by: author,
    note: switch (post.type) {
      'product' when post.isSold => 'Sold',
      'product' => price,
      'music' when artist.isNotEmpty => artist,
      _ => PostSound.of(post.data)?.credit,
    },
    picture: PostMedia.thumbOf(post.data),
    icon: switch (post.type) {
      'video' => MarzIcons.orbit,
      'music' => MarzIcons.music,
      'product' => MarzIcons.bag,
      _ => MarzIcons.photo,
    },
    open: (context) => post.isVideo ? openVideos(context, post) : openPost(context, post),
  );
}

/// A shared post, item or sound inside a chat. Tapping it opens the real one.
class SharedCard extends StatefulWidget {
  const SharedCard({super.key, required this.thing, this.load = loadShared});

  final SharedThing thing;
  final Future<SharedView?> Function(SharedThing thing) load;

  @override
  State<SharedCard> createState() => _SharedCardState();
}

class _SharedCardState extends State<SharedCard> {
  late Future<SharedView?> _view = widget.load(widget.thing);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _view,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _Box(child: SizedBox(height: 72));
          }
          if (snapshot.hasError) {
            return _Box(
              onTap: () => setState(() => _view = widget.load(widget.thing)),
              child: const _Note('This did not load. Tap to try again.'),
            );
          }
          final view = snapshot.data;
          if (view == null) return const _Box(child: _Note('This is no longer available.'));
          return Semantics(
            button: true,
            label: [view.title, if (view.note != null) view.note!, 'by ${view.by}'].join(', '),
            excludeSemantics: true,
            onTap: () => view.open(context),
            child: _Box(onTap: () => view.open(context), child: _shown(context, view)),
          );
        },
      );

  Widget _shown(BuildContext context, SharedView view) {
    final scheme = Theme.of(context).colorScheme;
    final picture = view.picture;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (picture != null && picture.isNotEmpty)
          AspectRatio(
            aspectRatio: 1.15,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: networkPhoto(picture, width: 600),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      ColoredBox(color: scheme.surfaceContainerHighest),
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: MarzIcon(view.icon, size: 22, color: Colors.white, shadow: true),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (picture == null || picture.isEmpty) ...[
                MarzIcon(view.icon, size: 28),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      view.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                    if (view.note case final note?)
                      Text(
                        note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                    Text(
                      view.by,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 236,
      child: Material(
        color: scheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: InkWell(onTap: onTap, child: child),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          text,
          style: TextStyle(fontSize: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}
