import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/studio/photo_edit.dart';

/// Everything done to a video in MarzNet Studio.
///
/// Like [PhotoEdit] it is a list of instructions, so the original is never
/// changed and can always be edited again.
@immutable
class VideoEdit {
  const VideoEdit({
    this.start = Duration.zero,
    required this.end,
    this.muted = false,
    this.cover,
    this.picture = const PhotoEdit(),
  });

  /// All of [video], or its first minute when it is longer than that.
  factory VideoEdit.of(VideoDetails video) =>
      VideoEdit(end: isTooLong(video) ? VideoLimits.length : video.length);

  /// The shortest part that can be kept.
  static const least = Duration(seconds: 1);

  /// The colour changes a video can have. The others look at more than one
  /// pixel at a time, which phones do not do for video.
  static const adjustments = [
    Adjustment.brightness,
    Adjustment.contrast,
    Adjustment.saturation,
    Adjustment.warmth,
    Adjustment.vignette,
    Adjustment.fade,
  ];

  /// The part that is kept, as times in the original.
  final Duration start;
  final Duration end;
  final bool muted;

  /// The moment shown before it plays, as a time in the original.
  final Duration? cover;

  /// The crop, colours, drawing, text and stickers.
  final PhotoEdit picture;

  Duration get length => end - start;

  /// [cover] as a time in the finished video.
  Duration? get coverInClip => cover == null ? null : cover! - start;

  /// Whether a new file is needed. A cover alone does not need one.
  bool changes(VideoDetails original) =>
      start > Duration.zero || end < original.length || muted || !picture.isUntouched;

  VideoEdit copyWith({
    Duration? start,
    Duration? end,
    bool? muted,
    Duration? cover,
    PhotoEdit? picture,
  }) {
    final from = start ?? this.start, to = end ?? this.end;
    return VideoEdit(
      start: from,
      end: to,
      muted: muted ?? this.muted,
      cover: _within(cover ?? this.cover, from, to),
      picture: picture ?? this.picture,
    );
  }

  /// Starts at [to]. When that would keep too much, the end comes along.
  VideoEdit startingAt(Duration to, VideoDetails original) {
    final from = _within(to, Duration.zero, end - least)!;
    final furthest = from + VideoLimits.length;
    return copyWith(
      start: from,
      end: end > furthest && isTooLong(original) ? furthest : end,
    );
  }

  /// Ends at [to]. When that would keep too much, the start comes along.
  VideoEdit endingAt(Duration to, VideoDetails original) {
    final until = _within(to, start + least, original.length)!;
    final earliest = until - VideoLimits.length;
    return copyWith(
      start: start < earliest && isTooLong(original) ? earliest : start,
      end: until,
    );
  }

  static Duration? _within(Duration? time, Duration from, Duration to) => time == null
      ? null
      : time < from || to < from
          ? from
          : time > to
              ? to
              : time;
}

/// A video on its way to being shared: the original, what was done to it and
/// the finished file.
class StudioVideo {
  const StudioVideo({
    required this.original,
    required this.details,
    required this.edit,
    this.finished,
  });

  final XFile original;

  /// What is known about the original.
  final VideoDetails details;
  final VideoEdit edit;

  /// Null while there is nothing to do to the original.
  final XFile? finished;

  /// What gets shared.
  XFile get file => finished ?? original;

  bool get canShare => finished != null || !isTooLong(details);
}
