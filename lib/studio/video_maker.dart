import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/video_edit.dart';
import 'package:myapp/web/web_video.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_video_editor/pro_video_editor.dart' as pro;

/// Which part of a video's frame is kept, and the size it ends up.
@visibleForTesting
typedef VideoFrame = ({int x, int y, int width, int height, int outWidth, int outHeight});

/// Works out [crop] in whole pixels of a video of [size].
@visibleForTesting
VideoFrame frameOf(PhotoCrop crop, ui.Size size) {
  // Phones can only save videos with even sides.
  int even(double value) => math.max(2, (value + 0.01).floor() ~/ 2 * 2);
  final kept = crop.pixels(size), turned = crop.quarterTurns.isOdd;
  final width = even(math.min(turned ? kept.height : kept.width, size.width));
  final height = even(math.min(turned ? kept.width : kept.height, size.height));
  int from(double centre, int side, double whole) =>
      (centre * whole - side / 2).round().clamp(0, whole.floor() - side);
  // As large as it will be shared, and never larger than it was.
  final shrink = math.min(1.0, VideoMaker.shortSide / math.min(width, height));
  final outWidth = even(width * shrink), outHeight = even(height * shrink);
  return (
    x: from(crop.centre.dx, width, size.width),
    y: from(crop.centre.dy, height, size.height),
    width: width,
    height: height,
    outWidth: turned ? outHeight : outWidth,
    outHeight: turned ? outWidth : outHeight,
  );
}

/// Makes the finished video on the phone, using its own video hardware.
class VideoMaker {
  static const shortSide = 1080;

  /// Well above what is shared, as sharing compresses it once more.
  static const _bitsPerSecond = 14000000;

  String? _task;
  bool _cancelled = false;

  /// Small pictures of [video] at each of [times], for the timeline.
  Future<List<Uint8List>> frames(XFile video, List<Duration> times) => kIsWeb
      ? WebVideo.frames(video, times)
      : pro.ProVideoEditor.instance.getThumbnails(
        pro.ThumbnailConfigs(
          video: pro.EditorVideo.file(File(video.path)),
          timestamps: times,
          outputSize: const ui.Size.square(160),
          jpegQuality: 75,
        ),
      );

  /// Does [edit] to [video], whose picture is [size]. Null when cancelled.
  Future<XFile?> make(
    XFile video,
    VideoEdit edit, {
    required ui.Size size,
    required VideoDetails details,
    ValueChanged<double>? onProgress,
  }) async {
    _cancelled = false;
    final picture = edit.picture;
    final frame = frameOf(picture.crop, size);
    final over = await _over(picture, frame);
    if (_cancelled) return null;
    if (kIsWeb) {
      final made = await WebVideo.make(
        video,
        edit: WebVideo.editOf(
          start: edit.start,
          end: edit.end,
          muted: edit.muted,
          frame: frame,
          size: size,
          turns: picture.crop.quarterTurns,
          flipped: picture.crop.flipped,
          colours: picture.look.isUntouched ? null : picture.look.mix.matrix,
          cover: edit.coverInClip ?? Duration.zero,
        ),
        over: over,
        onProgress: onProgress,
        cancelled: () => _cancelled,
      );
      return _cancelled ? null : XFile(made.url!);
    }
    final folder = await getTemporaryDirectory();
    final id = 'studio_${DateTime.now().microsecondsSinceEpoch}';
    final path = '${folder.path}/$id.mp4';
    final whole = frame.width == size.width && frame.height == size.height;
    final shrunk = math.min(frame.width, frame.height) > shortSide;
    pro.VideoRenderData task({required bool flatten}) => pro.VideoRenderData(
          id: flatten ? id : '${id}b',
          videoSegments: [
            pro.VideoSegment(
              video: pro.EditorVideo.file(File(video.path)),
              startTime: edit.start > Duration.zero ? edit.start : null,
              endTime: edit.end < details.length ? edit.end : null,
            ),
          ],
          enableAudio: !edit.muted,
          transform: pro.ExportTransform(
            x: whole ? null : frame.x,
            y: whole ? null : frame.y,
            width: whole ? null : frame.width,
            height: whole ? null : frame.height,
            rotateTurns: picture.crop.quarterTurns,
            flipX: picture.crop.flipped,
          ),
          qualityConfig: shrunk
              ? pro.VideoQualityConfig.custom(
                  bitrate: _bitsPerSecond,
                  resolution: ui.Size(frame.outWidth.toDouble(), frame.outHeight.toDouble()),
                )
              : null,
          colorFilters: [
            if (!picture.look.isUntouched) pro.ColorFilter(matrix: picture.look.mix.matrix),
          ],
          imageLayers: [
            if (over != null) pro.ImageLayer(image: pro.EditorLayerImage.memory(over)),
          ],
          bitrate: _bitsPerSecond,
          // Ordinary colours, which every phone can show.
          toneMapHdrToSdr: flatten,
        );
    try {
      try {
        await _run(task(flatten: true), path, onProgress);
      } on pro.RenderCanceledException {
        rethrow;
      } catch (e) {
        // Some older phones cannot flatten colours themselves. Sharing the
        // video does it for them afterwards.
        debugPrint('Trying the video again: $e');
        if (_cancelled) throw const pro.RenderCanceledException();
        await _run(task(flatten: false), path, onProgress);
      }
      return XFile(path);
    } on pro.RenderCanceledException {
      await discard(XFile(path));
      return null;
    } catch (_) {
      await discard(XFile(path));
      rethrow;
    } finally {
      _task = null;
    }
  }

  Future<void> _run(
    pro.VideoRenderData task,
    String path,
    ValueChanged<double>? onProgress,
  ) async {
    _task = task.id;
    final progress = task.progressStream.listen((now) => onProgress?.call(now.progress));
    try {
      await pro.ProVideoEditor.instance.renderVideoToFile(path, task);
    } finally {
      await progress.cancel();
    }
  }

  /// The drawing, text and stickers as a see-through picture, or null when
  /// there are none.
  Future<Uint8List?> _over(PhotoEdit picture, VideoFrame frame) async {
    if (picture.strokes.isEmpty &&
        picture.overlays.isEmpty &&
        picture.look.of(Adjustment.vignette) == 0) {
      return null;
    }
    final recorder = ui.PictureRecorder();
    PhotoPainter.paintOver(
      ui.Canvas(recorder),
      ui.Size(frame.outWidth.toDouble(), frame.outHeight.toDouble()),
      picture,
    );
    final drawn = recorder.endRecording();
    final image = await drawn.toImage(frame.outWidth, frame.outHeight);
    drawn.dispose();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    final task = _task;
    if (task == null) return;
    try {
      await pro.ProVideoEditor.instance.cancel(task);
    } catch (e) {
      // It had just finished.
      debugPrint('Nothing to cancel: $e');
    }
  }

  /// Deletes a file made by [make] once it is no longer needed.
  static Future<void> discard(XFile? made) async {
    if (made == null) return;
    try {
      if (kIsWeb) return await WebVideo.discard(made);
      await File(made.path).delete();
    } catch (_) {
      // The phone clears these away by itself too.
    }
  }
}
