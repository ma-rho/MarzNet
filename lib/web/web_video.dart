import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/services/server.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/web/browser.dart';
import 'package:uuid/uuid.dart';

/// Video in a browser. The person's own computer shows it, and MarzNet's
/// server makes the finished file, as browsers cannot.
abstract final class WebVideo {
  static const _most = 300 * 1024 * 1024;

  /// What the server made, by its address, so that nothing is made twice.
  static final _made = <String, PreparedVideo>{};

  static Future<VideoDetails> details(XFile video) async {
    if (_made[video.path] case final made?) return made.details;
    final bytes = await video.length();
    if (bytes >= _most) {
      throw const VideoException('That video is too large. In a browser it can be up to 300 MB.');
    }
    try {
      final shape = await Browser.videoShape(video.path);
      return (width: shape.width, height: shape.height, length: shape.length, bytes: bytes);
    } catch (e) {
      debugPrint('Could not open a video: $e');
      throw const VideoException(
        'Your browser cannot open that video. Try an MP4, or share it from the phone app.',
      );
    }
  }

  static Future<Uint8List> still(XFile video, Duration at) async =>
      _made[video.path]?.poster ?? (await Browser.videoStills(video.path, [at])).single;

  static Future<List<Uint8List>> frames(XFile video, List<Duration> times) =>
      Browser.videoStills(video.path, times, longSide: 160, quality: 0.75);

  /// Sends [video], and has the server make one that every phone can play.
  static Future<PreparedVideo> make(
    XFile video, {
    Map<String, Object?> edit = const {},
    Uint8List? over,
    ValueChanged<double>? onProgress,
    bool Function()? cancelled,
  }) async {
    if (_made[video.path] case final made?) return made;
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final (end, type) = _kindOf(video);
    final file = FirebaseStorage.instance.ref('video_uploads/$uid/${const Uuid().v4()}.$end');
    final sending = file.putData(await video.readAsBytes(), SettableMetadata(contentType: type));
    final heard = sending.snapshotEvents.listen(
      (now) {
        if (cancelled?.call() ?? false) sending.cancel();
        // Making it is the other half of the wait.
        if (now.totalBytes > 0) onProgress?.call(now.bytesTransferred / now.totalBytes / 2);
      },
      // The upload itself says what went wrong.
      onError: (_) {},
    );
    try {
      await sending;
    } catch (_) {
      if (cancelled?.call() ?? false) throw const VideoException('Cancelled.');
      rethrow;
    } finally {
      await heard.cancel();
    }
    final Map<String, dynamic> made;
    try {
      made = await Server.ask(
        'makeVideo',
        {'path': file.fullPath, 'edit': edit, if (over != null) 'over': base64Encode(over)},
        wait: const Duration(minutes: 9),
      );
    } on ServerException catch (e) {
      throw VideoException(e.message);
    }
    if (cancelled?.call() ?? false) throw const VideoException('Cancelled.');
    final url = made['url'] as String;
    return _made[url] = (
      url: url,
      bytes: Uint8List(0),
      poster: base64Decode(made['still'] as String),
      details: (
        width: (made['width'] as num).toInt(),
        height: (made['height'] as num).toInt(),
        length: Duration(milliseconds: (made['ms'] as num).toInt()),
        bytes: (made['bytes'] as num).toInt(),
      ),
    );
  }

  static (String, String) _kindOf(XFile video) {
    final name = video.name.toLowerCase();
    if (name.endsWith('.mov')) return ('mov', 'video/quicktime');
    if (name.endsWith('.webm') || video.mimeType == 'video/webm') return ('webm', 'video/webm');
    return ('mp4', 'video/mp4');
  }

  /// Takes a finished video away again when it is not shared after all.
  static Future<void> discard(XFile? video) async {
    final made = _made.remove(video?.path);
    if (made?.url case final url?) await FirebaseStorage.instance.refFromURL(url).delete();
  }

  /// Made, and not part of a post yet.
  static bool isWaiting(String url) => _made.containsKey(url);

  /// Once it is part of a post, it stays.
  static void keepAll() => _made.clear();

  /// What was done in the editor, as the server reads it.
  static Map<String, Object?> editOf({
    required Duration start,
    required Duration end,
    required bool muted,
    required ({int x, int y, int width, int height, int outWidth, int outHeight}) frame,
    required ui.Size size,
    required int turns,
    required bool flipped,
    required List<double>? colours,
    required Duration cover,
  }) {
    final whole = frame.width >= size.width.floor() && frame.height >= size.height.floor();
    return {
      'startMs': start.inMilliseconds,
      'endMs': math.max(start.inMilliseconds + 100, end.inMilliseconds),
      'muted': muted,
      if (!whole)
        'crop': {'x': frame.x, 'y': frame.y, 'width': frame.width, 'height': frame.height},
      'size': {'width': frame.outWidth, 'height': frame.outHeight},
      'turns': turns,
      'flipped': flipped,
      if (colours != null) 'colours': colours,
      'coverMs': cover.inMilliseconds,
    };
  }
}
