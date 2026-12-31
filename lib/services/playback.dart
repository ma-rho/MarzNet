import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

/// A player for a video that was chosen or made on this phone or computer.
VideoPlayerController videoAt(String path) => kIsWeb
    ? VideoPlayerController.networkUrl(Uri.parse(path))
    : VideoPlayerController.file(File(path));

/// Makes sure only one thing with sound plays at a time.
abstract final class Playback {
  /// Videos start silent, as people may be anywhere. One choice for all.
  static final ValueNotifier<bool> muted = ValueNotifier(true);

  static ClipController? _heard;

  static void _claim(ClipController clip) {
    if (identical(_heard, clip)) return;
    _heard?.pause();
    _heard = clip;
  }

  static void _release(ClipController clip) {
    if (identical(_heard, clip)) _heard = null;
  }
}

/// Plays one video or piece of music, from the internet or a file on the phone.
///
/// It plays only while [active], which is whether someone can see it. After
/// [maxPlays] it stops, so a phone left on a video does not keep downloading
/// it, and tells [onEnded], so a feed can move on.
class ClipController extends ChangeNotifier {
  ClipController(this.url, {this.maxPlays = 3, this.isMusic = false, bool playWhenReady = true})
      : _wanted = playWhenReady {
    if (!isMusic) Playback.muted.addListener(_applyVolume);
  }

  final String url;
  final int maxPlays;

  /// Music is always heard; videos follow [Playback.muted].
  final bool isMusic;

  VideoPlayerController? _player;
  Future<void>? _loading;
  bool _active = false;
  bool _wanted;
  bool _failed = false;
  bool _ended = false;
  bool _disposed = false;
  int _plays = 0;
  Duration _lastPosition = Duration.zero;

  /// The player, once it can show something.
  VideoPlayerController? get player => ready ? _player : null;
  bool get ready => _player?.value.isInitialized ?? false;
  bool get failed => _failed;

  /// It has played [maxPlays] times and waits to be started again.
  bool get ended => _ended;

  /// The person has not paused it. It may still be waiting to be seen.
  bool get wanted => _wanted;
  bool get waiting => _active && _wanted && !_failed && (!ready || _player!.value.isBuffering);
  bool get playing => ready && _player!.value.isPlaying;
  Duration get position => _player?.value.position ?? Duration.zero;
  Duration get length => _player?.value.duration ?? Duration.zero;
  bool get _audible => isMusic || !Playback.muted.value;

  /// Told each time it stops after its last play.
  VoidCallback? onEnded;

  /// Someone is busy with it, so its plays are counted from the start again.
  void keepGoing() => _plays = 0;

  /// Gets the start of the clip ready without playing it.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    _failed = false;
    final address = Uri.parse(url);
    // Do not stop someone's own music for a silent video.
    final options = VideoPlayerOptions(mixWithOthers: !isMusic);
    final player = address.isScheme('file')
        ? VideoPlayerController.file(File.fromUri(address), videoPlayerOptions: options)
        : VideoPlayerController.networkUrl(address, videoPlayerOptions: options);
    _player = player;
    try {
      await player.initialize();
      if (_disposed) return;
      player.addListener(_follow);
      // The phone repeats it without a gap; _follow counts how often.
      await player.setLooping(maxPlays > 1);
      await player.setVolume(_audible ? 1 : 0);
    } catch (e) {
      debugPrint('Could not play a file: $e');
      _player = null;
      _loading = null;
      _failed = true;
      unawaited(player.dispose());
    }
    _apply();
    _notify();
  }

  /// Whether it can be seen now.
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    if (value && _wanted) load();
    _apply();
    _notify();
  }

  void play() {
    _wanted = true;
    if (_ended) {
      _ended = false;
      _plays = 0;
      _lastPosition = Duration.zero;
      _player?.seekTo(Duration.zero);
    }
    load();
    _apply();
    _notify();
  }

  void pause() {
    _wanted = false;
    _apply();
    _notify();
  }

  void toggle() => playing || (_wanted && !_ended && !_failed) ? pause() : play();

  Future<void> seek(Duration to) async {
    _ended = false;
    await _player?.seekTo(to);
    _notify();
  }

  void _apply() {
    if (!ready || _disposed) return;
    if (_active && _wanted && !_ended) {
      if (_audible) Playback._claim(this);
      _player!.play();
    } else {
      _player!.pause();
      Playback._release(this);
    }
  }

  void _applyVolume() {
    if (!ready) return;
    _player!.setVolume(_audible ? 1 : 0);
    if (_active && _wanted && _audible) Playback._claim(this);
    _notify();
  }

  void _follow() {
    final value = _player!.value;
    var justEnded = false;
    if (value.hasError && !_failed) {
      _failed = true;
      Playback._release(this);
    } else if (!_ended) {
      // Jumping back by more than half means it started over.
      final restarted =
          maxPlays > 1 && _lastPosition - value.position > value.duration * 0.5;
      if (restarted) _plays++;
      if (value.isCompleted || _plays >= maxPlays) {
        justEnded = _ended = true;
        _player!.pause();
        Playback._release(this);
      }
    }
    _lastPosition = value.position;
    _notify();
    if (justEnded && _active) onEnded?.call();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    Playback.muted.removeListener(_applyVolume);
    Playback._release(this);
    _player?.removeListener(_follow);
    // A player that is still starting has to finish before it can go.
    final player = _player;
    // Silence it now, as letting go of it takes a moment.
    if (player != null && player.value.isPlaying) unawaited(player.pause());
    if (player != null) unawaited((_loading ?? Future<void>.value()).whenComplete(player.dispose));
    super.dispose();
  }
}
