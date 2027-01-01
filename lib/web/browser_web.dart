import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:myapp/web/wave_file.dart';
import 'package:web/web.dart' as web;

/// The browser's own tools for files, video and sound. Everything here stays
/// on the person's computer.
abstract final class Browser {
  /// Leaves MarzNet for [page], in the same tab.
  static void goTo(Uri page) {
    if (!page.isScheme('https')) throw ArgumentError('Only safe pages are opened.');
    web.window.location.assign('$page');
  }

  /// Saves [file], which its server sends as a download.
  static void saveFrom(Uri file) {
    if (!file.isScheme('https')) throw ArgumentError('Only safe files are saved.');
    _link('$file').click();
  }

  static void saveFile(Uint8List bytes, {required String name, required String type}) {
    final url = web.URL.createObjectURL(_blob(bytes, type));
    (_link(url)..download = name).click();
    // The browser needs it for a moment longer.
    Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  }

  static web.HTMLAnchorElement _link(String url) =>
      (web.document.createElement('a') as web.HTMLAnchorElement)
        ..href = url
        ..rel = 'noopener';

  static web.Blob _blob(Uint8List bytes, String type) =>
      web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: type));

  /// Waits until [target] says [name], or that something went wrong.
  static Future<void> _heard(web.EventTarget target, String name) {
    final done = Completer<void>();
    void finish([Object? problem]) {
      if (done.isCompleted) return;
      problem == null ? done.complete() : done.completeError(problem);
    }

    final well = ((web.Event _) => finish()).toJS;
    final badly = ((web.Event _) => finish(StateError('The browser could not do it: $name'))).toJS;
    target
      ..addEventListener(name, well)
      ..addEventListener('error', badly);
    return done.future.timeout(const Duration(seconds: 20)).whenComplete(() {
      target
        ..removeEventListener(name, well)
        ..removeEventListener('error', badly);
    });
  }

  static Future<web.HTMLVideoElement> _open(String url) async {
    final video = web.document.createElement('video') as web.HTMLVideoElement
      ..muted = true
      ..playsInline = true
      ..preload = 'auto';
    final ready = _heard(video, 'loadedmetadata');
    video
      ..src = url
      ..load();
    await ready;
    return video;
  }

  static void _close(web.HTMLVideoElement video) => video
    ..removeAttribute('src')
    ..load();

  static Future<({int width, int height, Duration length})> videoShape(String url) async {
    final video = await _open(url);
    try {
      final seconds = video.duration;
      return (
        width: video.videoWidth,
        height: video.videoHeight,
        // A video that was recorded in a browser may not say how long it is.
        length: seconds.isFinite
            ? Duration(milliseconds: (seconds * 1000).round())
            : Duration.zero,
      );
    } finally {
      _close(video);
    }
  }

  /// The video at each of [times], as JPEGs.
  static Future<List<Uint8List>> videoStills(
    String url,
    List<Duration> times, {
    int longSide = 1920,
    double quality = 0.92,
  }) async {
    final video = await _open(url);
    try {
      // Safari only draws a video that has started.
      try {
        await video.play().toDart;
      } catch (_) {
        // Others draw it anyway.
      }
      video.pause();
      final most = math.max(video.videoWidth, video.videoHeight);
      final scale = most > longSide ? longSide / most : 1.0;
      final width = math.max(1, (video.videoWidth * scale).round());
      final height = math.max(1, (video.videoHeight * scale).round());
      final stills = <Uint8List>[];
      for (final time in times) {
        final there = _heard(video, 'seeked');
        // Going to where it already is says nothing.
        video.currentTime = math.max(0.001, time.inMilliseconds / 1000);
        await there;
        final canvas = _canvas(width, height);
        _pen(canvas).drawImage(video, 0, 0, width, height);
        stills.add((await _save(canvas, 'image/jpeg', quality)).bytes);
      }
      return stills;
    } finally {
      _close(video);
    }
  }

  static web.HTMLCanvasElement _canvas(int width, int height) =>
      web.document.createElement('canvas') as web.HTMLCanvasElement
        ..width = width
        ..height = height;

  static web.CanvasRenderingContext2D _pen(web.HTMLCanvasElement canvas) =>
      canvas.getContext('2d') as web.CanvasRenderingContext2D;

  static Future<({Uint8List bytes, String type})> _save(
    web.HTMLCanvasElement canvas,
    String type,
    double quality,
  ) async {
    final saved = Completer<web.Blob>();
    canvas.toBlob(
      ((web.Blob? blob) {
        blob == null
            ? saved.completeError(StateError('The picture could not be saved.'))
            : saved.complete(blob);
      }).toJS,
      type,
      quality.toJS,
    );
    final blob = await saved.future;
    final bytes = (await blob.arrayBuffer().toDart).toDart.asUint8List();
    return (bytes: bytes, type: blob.type);
  }

  /// Reads MP3, M4A and WAV.
  static Future<SoundSamples> decodeSound(Uint8List bytes) async {
    const rate = 44100;
    final reader = web.OfflineAudioContext(2.toJS, 1, rate);
    // Reading it takes the numbers away, so it gets a copy.
    final sound = await reader.decodeAudioData(Uint8List.fromList(bytes).buffer.toJS).toDart;
    return SoundSamples(
      rate: rate,
      sides: [
        for (var side = 0; side < math.min(2, sound.numberOfChannels); side++)
          sound.getChannelData(side).toDart,
      ],
    );
  }

  /// Makes a photo smaller, and leaves out where it was taken.
  static Future<({Uint8List bytes, String extension})> shrinkPhoto(
    Uint8List bytes, {
    required int shortSide,
    required double quality,
    required bool seeThrough,
  }) async {
    final photo = await web.window.createImageBitmap(_blob(bytes, '')).toDart;
    try {
      final shortest = math.min(photo.width, photo.height);
      final scale = shortest > shortSide ? shortSide / shortest : 1.0;
      final width = math.max(1, (photo.width * scale).round());
      final height = math.max(1, (photo.height * scale).round());
      final canvas = _canvas(width, height);
      _pen(canvas)
        ..imageSmoothingQuality = 'high'
        ..drawImage(photo, 0, 0, width, height);
      final made = await _save(canvas, seeThrough ? 'image/webp' : 'image/jpeg', quality);
      return (
        bytes: made.bytes,
        // Safari makes a PNG when it is asked for WebP.
        extension: switch (made.type) {
          'image/webp' => '.webp',
          'image/png' => '.png',
          _ => '.jpg',
        },
      );
    } finally {
      photo.close();
    }
  }
}
