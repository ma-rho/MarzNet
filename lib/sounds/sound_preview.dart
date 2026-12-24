import 'package:flutter/material.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/widgets/orbit.dart';

/// Plays one preview at a time, whichever list it was started from.
class SoundPreview extends ChangeNotifier {
  SoundPreview({this.onPlayed});

  static final SoundPreview instance = SoundPreview(onPlayed: SoundService.played);

  final void Function(String id)? onPlayed;

  String? _id;
  ClipController? _clip;

  bool isCurrent(String id) => _id == id;
  bool isPlaying(String id) =>
      _id == id && _clip != null && _clip!.wanted && !_clip!.ended && !_clip!.failed;
  bool isLoading(String id) => _id == id && (_clip?.waiting ?? false);
  bool hasFailed(String id) => _id == id && (_clip?.failed ?? false);

  /// How far through its preview a sound is, from 0 to 1.
  double progress(String id) {
    final clip = _clip;
    if (_id != id || clip == null || clip.length == Duration.zero) return 0;
    return (clip.position.inMilliseconds / clip.length.inMilliseconds).clamp(0, 1).toDouble();
  }

  void toggle(Sound sound) {
    if (_id == sound.id && _clip != null) return _clip!.toggle();
    _drop();
    _id = sound.id;
    _clip = ClipController(sound.previewUrl, maxPlays: 1, isMusic: true)
      ..addListener(notifyListeners)
      ..active = true;
    onPlayed?.call(sound.id);
    notifyListeners();
  }

  void seek(double to) {
    final clip = _clip;
    if (clip != null && clip.ready) clip.seek(clip.length * to);
  }

  /// Call when the page with the list or player is left.
  void stop() {
    if (_clip == null) return;
    _drop();
    notifyListeners();
  }

  void _drop() {
    final clip = _clip;
    _clip = null;
    _id = null;
    if (clip == null) return;
    clip
      ..removeListener(notifyListeners)
      ..pause()
      ..dispose();
  }
}

/// Play or pause, with a ring while it loads.
class PreviewButton extends StatelessWidget {
  const PreviewButton({super.key, required this.sound, this.size = 44, this.preview});

  final Sound sound;
  final double size;
  final SoundPreview? preview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final player = preview ?? SoundPreview.instance;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final playing = player.isPlaying(sound.id);
        return IconButton.filled(
          tooltip: playing ? 'Pause ${sound.title}' : 'Play ${sound.title}',
          style: IconButton.styleFrom(
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            fixedSize: Size.square(size),
            minimumSize: Size.square(size),
            padding: EdgeInsets.zero,
          ),
          onPressed: sound.previewUrl.isEmpty ? null : () => player.toggle(sound),
          icon: player.isLoading(sound.id)
              ? OrbitLoader(size: size * 0.5, color: scheme.onPrimary)
              : Icon(playing ? Icons.pause : Icons.play_arrow, size: size * 0.55),
        );
      },
    );
  }
}
