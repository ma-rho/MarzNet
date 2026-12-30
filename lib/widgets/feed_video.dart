import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/network_photo.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/pinch_zoom.dart';
import 'package:myapp/widgets/tag_layer.dart';
import 'package:myapp/widgets/when_watched.dart';
import 'package:video_player/video_player.dart';

/// A video in the Home feed. It plays silently while it is in view; tapping it
/// opens the full-screen feed.
class FeedVideo extends StatefulWidget {
  const FeedVideo({
    super.key,
    required this.media,
    required this.onOpen,
    this.semanticLabel,
    this.spots = const [],
  });

  final PostMedia media;
  final VoidCallback onOpen;
  final String? semanticLabel;

  /// Tags that sit on it.
  final List<TagSpot> spots;

  @override
  State<FeedVideo> createState() => _FeedVideoState();
}

class _FeedVideoState extends State<FeedVideo> {
  late final ClipController _clip = ClipController(widget.media.url)
    ..onEnded = () => MediaFinished(_clip.length * _clip.maxPlays).dispatch(context);

  @override
  void dispose() {
    _clip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WhenWatched(
        onChanged: (watched) => _clip.active = watched,
        child: AspectRatio(
          aspectRatio: NetworkPhoto.limit(widget.media.shape ?? 1),
          child: Semantics(
            button: true,
            label: 'Video${widget.semanticLabel == null ? '' : ', ${widget.semanticLabel}'}',
            onTap: widget.onOpen,
            child: GestureDetector(
              onTap: _clipTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PinchZoom(
                    lift: true,
                    child: ClipView(clip: _clip, media: widget.media, fit: BoxFit.cover),
                  ),
                  if (widget.spots.isNotEmpty)
                    TagLayer(
                      spots: widget.spots,
                      clip: _clip,
                      place: (space) => pictureIn(widget.media.shape, space, BoxFit.cover),
                    ),
                  const Positioned(right: 8, bottom: 8, child: MuteButton()),
                ],
              ),
            ),
          ),
        ),
      );

  void _clipTap() => _clip.ended || _clip.failed ? _clip.play() : widget.onOpen();
}

/// Sent up from a video, or a sound with photos, after its last play.
class MediaFinished extends Notification {
  const MediaFinished(this.lasted);

  /// How long all of its plays took.
  final Duration lasted;
}

/// The moving picture, with its still behind it until it is ready.
class ClipView extends StatelessWidget {
  const ClipView({super.key, required this.clip, required this.media, required this.fit});

  final ClipController clip;
  final PostMedia media;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: clip,
        builder: (context, _) {
          final player = clip.player;
          return Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              if (media.poster != null)
                Image(
                  image: networkPhoto(media.poster!, width: 1080),
                  fit: fit,
                  excludeFromSemantics: true,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              if (player != null)
                ClipRect(
                  child: FittedBox(
                    fit: fit,
                    child: SizedBox(
                      width: player.value.size.width,
                      height: player.value.size.height,
                      child: VideoPlayer(player),
                    ),
                  ),
                ),
              if (clip.failed)
                const _Mark(Icons.refresh, 'This video did not load. Tap to try again.')
              else if (clip.ended)
                const _Mark(Icons.replay, null)
              else if (!clip.wanted)
                const _Mark(Icons.play_arrow_rounded, null)
              else if (clip.waiting)
                const Center(child: OrbitLoader(size: 44, color: Colors.white)),
            ],
          );
        },
      );
}

class _Mark extends StatelessWidget {
  const _Mark(this.icon, this.text);

  final IconData icon;
  final String? text;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: const BoxDecoration(color: Color(0x80000000), shape: BoxShape.circle),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Icon(icon, size: 40, color: Colors.white),
                ),
              ),
              if (text != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    text!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      shadows: [Shadow(blurRadius: 6)],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

/// Turns the sound of every video on or off.
class MuteButton extends StatelessWidget {
  const MuteButton({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: Playback.muted,
        builder: (context, muted, _) => IconButton(
          tooltip: muted ? 'Turn sound on' : 'Turn sound off',
          style: IconButton.styleFrom(
            backgroundColor: const Color(0x80000000),
            foregroundColor: Colors.white,
          ),
          icon: MarzIcon(muted ? MarzIcons.muted : MarzIcons.sound, size: size),
          onPressed: () => Playback.muted.value = !muted,
        ),
      );
}
