import 'package:flutter/material.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/widgets/feed_video.dart' show MediaFinished;
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/when_watched.dart';

/// How a sound and a video's own sound share the space.
enum SoundMix {
  soundOnly('Only the sound', 100, 0),
  soundFirst('Both, sound louder', 100, 35),
  videoFirst('Both, video louder', 35, 100);

  const SoundMix(this.label, this.volume, this.ownVolume);

  final String label;

  /// Out of 100.
  final int volume;
  final int ownVolume;
}

/// Part of a library sound, chosen for something that is not shared yet.
class SoundChoice {
  const SoundChoice({
    required this.sound,
    required this.start,
    required this.length,
    this.mix = SoundMix.soundOnly,
  });

  final Sound sound;
  final Duration start;
  final Duration length;
  final SoundMix mix;

  /// What the server needs. It checks all of it again.
  Map<String, dynamic> toMap() => {
        'id': sound.id,
        'startMs': start.inMilliseconds,
        'lengthMs': length.inMilliseconds,
        'volume': mix.volume,
        'ownVolume': mix.ownVolume,
      };
}

/// The library sound on a shared post or story. Only the server writes it.
class PostSound {
  const PostSound({
    required this.id,
    required this.credit,
    this.length = Duration.zero,
    this.url,
    this.isSilent = false,
  });

  static PostSound? of(Map<String, dynamic> post) {
    final sound = post['sound'];
    if (sound is! Map || sound['id'] is! String) return null;
    String text(String key) => sound[key] is String ? (sound[key] as String).trim() : '';
    return PostSound(
      id: sound['id'] as String,
      credit: text('credit').isEmpty ? text('title') : text('credit'),
      length: Duration(
        milliseconds: sound['seconds'] is num ? ((sound['seconds'] as num) * 1000).round() : 0,
      ),
      url: text('url').isEmpty ? null : text('url'),
      isSilent: sound['silent'] == true,
    );
  }

  final String id;

  /// Names whoever made it. Some licences ask for this on every post.
  final String credit;

  final Duration length;

  /// Only for photos. A video has the sound inside it.
  final String? url;

  /// It was reported or removed, so the post no longer plays it.
  final bool isSilent;
}

/// Names a post's sound. Tapping it opens the sound.
class PostSoundLine extends StatelessWidget {
  const PostSoundLine({super.key, required this.sound, this.overPicture = false, this.onOpen});

  final PostSound sound;

  /// White with a shadow, to be read over a picture or video.
  final bool overPicture;

  /// Instead of opening the sound's page.
  final VoidCallback? onOpen;

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    Sound? found;
    try {
      found = await SoundService.load(sound.id);
    } catch (e) {
      debugPrint('Could not open a sound: $e');
    }
    if (found == null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('That sound is no longer available.')));
    } else if (context.mounted) {
      await openSound(context, found);
    }
  }

  @override
  Widget build(BuildContext context) => SoundLine(
        icon: sound.isSilent ? MarzIcons.muted : MarzIcons.music,
        words: sound.isSilent ? 'Sound removed' : sound.credit,
        overPicture: overPicture,
        onTap: sound.isSilent ? null : onOpen ?? () => _open(context),
      );
}

/// One line about a sound, with its icon.
class SoundLine extends StatelessWidget {
  const SoundLine({
    super.key,
    required this.icon,
    required this.words,
    this.overPicture = false,
    this.onTap,
  });

  final MarzIcons icon;
  final String words;
  final bool overPicture;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = overPicture ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      button: onTap != null,
      label: onTap == null ? words : 'Sound: $words',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MarzIcon(icon, size: 18, color: color, shadow: overPicture),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  words,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: color,
                    shadows: overPicture
                        ? const [Shadow(blurRadius: 8, color: Color(0x99000000))]
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the server found when it listened to a post's own sound.
enum OwnSound {
  /// Not checked, nothing to say, or it could not tell.
  unknown,

  /// Others may use it, unless the author says no.
  clear,

  /// It belongs to someone else, so the post has no sound.
  muted;

  static OwnSound of(Map<String, dynamic> post) {
    final audio = post['audio'];
    return values.asNameMap()[audio is Map ? audio['state'] : null] ?? unknown;
  }
}

/// Whether [me] can open a video's own sound, to use it in a post.
bool canUseOwnSound(Map<String, dynamic> post, String? me) =>
    me != null &&
    PostSound.of(post) == null &&
    OwnSound.of(post) == OwnSound.clear &&
    (post['reuseOff'] != true || post['authorId'] == me);

/// The line about a post's sound: a library sound, the video's own, or why it
/// has none. Takes no space when there is nothing to say.
class PostSoundInfo extends StatefulWidget {
  const PostSoundInfo({
    super.key,
    required this.postId,
    required this.post,
    required this.me,
    this.author = '',
    this.overPicture = false,
    this.padding = EdgeInsets.zero,
    this.find = Server.soundFromVideo,
    this.open,
  });

  final String postId;
  final Map<String, dynamic> post;
  final String? me;
  final String author;
  final bool overPicture;
  final EdgeInsets padding;
  final Future<String> Function(String postId) find;

  /// Instead of opening the sound's page.
  final Future<void> Function(String soundId)? open;

  @override
  State<PostSoundInfo> createState() => _PostSoundInfoState();
}

class _PostSoundInfoState extends State<PostSoundInfo> {
  bool _busy = false;

  Future<void> _useOwn() async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    void say(String message) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    setState(() => _busy = true);
    try {
      final id = await widget.find(widget.postId);
      if (widget.open case final open?) {
        await open(id);
      } else {
        final sound = await SoundService.load(id);
        if (sound == null) {
          say('That sound is no longer available.');
        } else if (mounted) {
          await openSound(context, sound);
        }
      }
    } on ServerException catch (e) {
      say(e.message);
    } catch (e) {
      debugPrint('Could not open a sound: $e');
      say('That did not work. Please try again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post, over = widget.overPicture;
    final Widget line;
    if (PostSound.of(post) case final sound?) {
      line = PostSoundLine(sound: sound, overPicture: over);
    } else if (OwnSound.of(post) == OwnSound.muted) {
      line = SoundLine(icon: MarzIcons.muted, words: 'Sound off: it needs permission', overPicture: over);
    } else if (canUseOwnSound(post, widget.me)) {
      line = SoundLine(
        icon: MarzIcons.music,
        words: _busy
            ? 'Getting the sound ready'
            : ['Original sound', if (widget.author.isNotEmpty) widget.author].join(' by '),
        overPicture: over,
        onTap: _useOwn,
      );
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: widget.padding,
      child: Align(alignment: Alignment.centerLeft, child: line),
    );
  }
}

/// Plays a photo post's sound while the photos can be seen. It follows the
/// same mute choice as videos, and nothing downloads while that is on.
class SoundWithPhotos extends StatefulWidget {
  const SoundWithPhotos({super.key, required this.url, required this.child});

  final String url;
  final Widget child;

  @override
  State<SoundWithPhotos> createState() => _SoundWithPhotosState();
}

class _SoundWithPhotosState extends State<SoundWithPhotos> {
  late final ClipController _clip = ClipController(widget.url)
    ..onEnded = () => MediaFinished(_clip.length * _clip.maxPlays).dispatch(context);
  bool _watched = false;

  @override
  void initState() {
    super.initState();
    Playback.muted.addListener(_apply);
  }

  @override
  void dispose() {
    Playback.muted.removeListener(_apply);
    _clip.dispose();
    super.dispose();
  }

  void _apply() {
    final heard = _watched && !Playback.muted.value;
    // Another post may have paused it since.
    if (heard) _clip.play();
    _clip.active = heard;
  }

  @override
  Widget build(BuildContext context) => WhenWatched(
        onChanged: (watched) {
          _watched = watched;
          _apply();
        },
        child: widget.child,
      );
}
