import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:v_video_compressor/v_video_compressor.dart';

/// A video that cannot be shared, with the reason in plain words.
class VideoException implements Exception {
  const VideoException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What is known about a chosen video.
typedef VideoDetails = ({int width, int height, Duration length, int bytes});

/// A video that is ready to upload.
typedef PreparedVideo = ({Uint8List bytes, Uint8List poster, VideoDetails details});

/// The limits that keep video sharp on a phone without a large bill.
abstract final class VideoLimits {
  static const length = Duration(seconds: 60);

  /// Longer videos can be opened in the editor and cut down to [length].
  static const longestToTrim = Duration(minutes: 10);

  /// Up to 1080p at this rate, a full minute is about 31 MB.
  static const bitsPerSecond = 4000000;

  /// Must stay under the limit in storage.rules.
  static const uploadBytes = 48 * 1024 * 1024;
}

/// Why [video] cannot be shared, or null when it can.
String? videoProblem(VideoDetails? video, {bool canTrim = false}) {
  if (video == null || video.width <= 0 || video.length <= Duration.zero) {
    return 'That video could not be opened. Please try another one.';
  }
  if (canTrim) {
    return video.length > VideoLimits.longestToTrim
        ? 'That video is over 10 minutes long. Please choose a shorter one.'
        : null;
  }
  return isTooLong(video) ? 'Videos can be up to 60 seconds long. Please trim this one.' : null;
}

/// Phones often record a fraction over the length asked for.
bool isTooLong(VideoDetails video) =>
    video.length > VideoLimits.length + const Duration(seconds: 1);

class VideoPrep {
  final _compressor = VVideoCompressor();
  bool _cancelled = false;

  static VideoDetails? _details(VVideoInfo? info) => info == null
      ? null
      : (
          width: info.width,
          height: info.height,
          length: Duration(milliseconds: info.durationMillis),
          bytes: info.fileSizeBytes,
        );

  /// Reads [video] and checks that it can be shared, or with [canTrim] that it
  /// can be once it is trimmed.
  Future<VideoDetails> check(XFile video, {bool canTrim = false}) async {
    if (kIsWeb) throw const VideoException('Sharing video works in the phone app only.');
    final details = _details(await _compressor.getVideoInfo(video.path));
    final problem = videoProblem(details, canTrim: canTrim);
    if (problem != null) throw VideoException(problem);
    return details!;
  }

  /// Checks [video] and makes a still picture to show before it is shared.
  Future<({VideoDetails details, Uint8List still})> preview(XFile video, {Duration? cover}) async {
    final details = await check(video);
    try {
      return (details: details, still: await _still(video.path, details, cover));
    } finally {
      await _compressor.cleanupFiles(clearCache: false);
    }
  }

  Future<Uint8List> _still(String path, VideoDetails details, Duration? cover) async {
    final length = details.length.inMilliseconds;
    // A little way in, as many videos open on a black frame, and a moment
    // before the end, as there may be nothing at the very end.
    final at = cover == null
        ? (length / 3).round().clamp(0, 1000)
        : cover.inMilliseconds.clamp(0, length > 100 ? length - 100 : 0);
    final still = await _compressor.getVideoThumbnail(
      path,
      VVideoThumbnailConfig(timeMs: at, maxWidth: 1920, maxHeight: 1920, quality: 95),
    );
    if (still == null) {
      throw const VideoException('That video could not be read. Please try another one.');
    }
    return XFile(still.thumbnailPath).readAsBytes();
  }

  /// Shrinks [video] to at most 1080p and makes its still picture.
  ///
  /// The result is always an ordinary H.264 file, so it plays on every phone,
  /// and starts before it has fully downloaded. [cover] is the moment for the
  /// still picture.
  Future<PreparedVideo> prepare(
    XFile video, {
    Duration? cover,
    ValueChanged<double>? onProgress,
  }) async {
    _cancelled = false;
    final original = await check(video);
    try {
      var file = await _shrink(
        video.path,
        const VVideoCompressionConfig(
          quality: VVideoCompressQuality.high,
          fallbackToOriginalIfNotSmaller: false,
          advanced: VVideoAdvancedConfig(videoBitrate: VideoLimits.bitsPerSecond),
        ),
        onProgress,
      );
      var details = _details(await _compressor.getVideoInfo(file));
      if (!_isWhole(details, original) || details!.bytes > VideoLimits.uploadBytes) {
        // An iPhone treats the size as a promise and may stop early to keep
        // it. Losing some sharpness is better than losing the end.
        file = await _shrink(
          video.path,
          const VVideoCompressionConfig(
            quality: VVideoCompressQuality.medium,
            fallbackToOriginalIfNotSmaller: false,
          ),
          onProgress,
        );
        details = _details(await _compressor.getVideoInfo(file));
      }
      if (!_isWhole(details, original) || details!.bytes > VideoLimits.uploadBytes) {
        throw const VideoException('That video could not be made small enough to share.');
      }
      return (
        bytes: await XFile(file).readAsBytes(),
        poster: await _still(file, details, cover),
        details: details,
      );
    } finally {
      // The copies are only needed until they are read.
      await _compressor.cleanupFiles(deleteCompressedVideos: true, clearCache: false);
    }
  }

  static bool _isWhole(VideoDetails? result, VideoDetails original) =>
      result != null && result.length >= original.length - const Duration(seconds: 1);

  Future<String> _shrink(
    String path,
    VVideoCompressionConfig config,
    ValueChanged<double>? onProgress,
  ) async {
    if (_cancelled) throw const VideoException('Cancelled.');
    final result = await _compressor.compressVideo(path, config, onProgress: onProgress);
    if (_cancelled) throw const VideoException('Cancelled.');
    if (result == null) {
      throw const VideoException('That video could not be prepared. Please try another one.');
    }
    return result.compressedFilePath;
  }

  Future<void> cancel() async {
    _cancelled = true;
    await _compressor.cancelCompression();
  }
}
