import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Stands in for the phone's player and records what it is told.
class FakePlayer extends VideoPlayerPlatform {
  final Map<int, String> urls = {};
  final Map<int, StreamController<VideoEvent>> _events = {};
  final Set<int> playing = {};
  final Set<int> disposed = {};
  final Map<int, double> volume = {};
  final Map<int, Duration> positions = {};
  bool broken = false;

  int idOf(String url) => urls.entries.lastWhere((entry) => entry.value == url).key;
  bool isPlaying(String url) => urls.containsValue(url) && playing.contains(idOf(url));
  void moveTo(String url, int seconds) => positions[idOf(url)] = Duration(seconds: seconds);

  void finish(String url) =>
      _events[idOf(url)]!.add(VideoEvent(eventType: VideoEventType.completed));

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = urls.length + 1;
    urls[id] = options.dataSource.uri!;
    _events[id] = StreamController<VideoEvent>();
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    if (broken) return Stream.error(PlatformException(code: 'error', message: 'cannot play'));
    _events[playerId]!.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 10),
        size: const Size(1080, 1920),
      ),
    );
    return _events[playerId]!.stream;
  }

  @override
  Future<void> play(int playerId) async => playing.add(playerId);
  @override
  Future<void> pause(int playerId) async => playing.remove(playerId);
  @override
  Future<void> dispose(int playerId) async {
    playing.remove(playerId);
    disposed.add(playerId);
  }

  @override
  Future<void> setVolume(int playerId, double volume) async => this.volume[playerId] = volume;
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId] ?? Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();
}
