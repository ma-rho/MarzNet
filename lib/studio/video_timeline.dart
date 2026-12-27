import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/video_edit.dart';

enum TimelineHandle { start, end, playhead }

String clockOf(Duration time) =>
    '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';

/// The whole video from end to end. Drag the coral ends to trim it, and
/// anywhere else to look through it.
class VideoTimeline extends StatefulWidget {
  const VideoTimeline({
    super.key,
    required this.frames,
    required this.whole,
    required this.edit,
    required this.position,
    required this.playing,
    required this.onPlay,
    required this.onDrag,
    required this.onRelease,
  });

  /// Pictures from the video, evenly spread. Empty while they load.
  final List<Uint8List> frames;
  final Duration whole;
  final VideoEdit edit;
  final Duration position;
  final bool playing;
  final VoidCallback onPlay;
  final void Function(TimelineHandle handle, Duration to) onDrag;
  final ValueChanged<TimelineHandle> onRelease;

  @override
  State<VideoTimeline> createState() => _VideoTimelineState();
}

class _VideoTimelineState extends State<VideoTimeline> {
  static const _height = 52.0, _grip = 14.0;

  TimelineHandle? _held;

  /// How far the finger was from what it picked up.
  double _apart = 0;

  double _across(Duration time, double width) =>
      _grip + (width - _grip * 2) * (time.inMilliseconds / widget.whole.inMilliseconds);

  Duration _timeAt(double x, double width) => Duration(
        milliseconds:
            ((x - _grip) / (width - _grip * 2) * widget.whole.inMilliseconds).round(),
      );

  void _pick(double x, double width) {
    final start = _across(widget.edit.start, width) - _grip / 2;
    final end = _across(widget.edit.end, width) + _grip / 2;
    final toStart = (x - start).abs(), toEnd = (x - end).abs();
    const reach = 26.0;
    if (toStart <= reach && toStart <= toEnd) {
      _held = TimelineHandle.start;
      _apart = x - _across(widget.edit.start, width);
    } else if (toEnd <= reach) {
      _held = TimelineHandle.end;
      _apart = x - _across(widget.edit.end, width);
    } else {
      _held = TimelineHandle.playhead;
      _apart = 0;
      _drag(x, width);
      return;
    }
    HapticFeedback.selectionClick();
  }

  void _drag(double x, double width) {
    final held = _held;
    if (held != null) widget.onDrag(held, _timeAt(x - _apart, width));
  }

  void _release() {
    final held = _held;
    _held = null;
    if (held != null) widget.onRelease(held);
  }

  void _nudge(TimelineHandle handle, Duration from, int seconds) {
    widget.onDrag(handle, from + Duration(seconds: seconds));
    widget.onRelease(handle);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final edit = widget.edit;
    final trimmed = edit.length < widget.whole;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: widget.playing ? 'Pause' : 'Play',
            onPressed: widget.onPlay,
            icon: Icon(
              widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: Colors.white,
              size: 30,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(_grip, 0, _grip, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          trimmed ? 'Keeping ${clockOf(edit.length)}' : 'Drag an end to trim',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ),
                      Text(
                        '${clockOf(widget.position)} / ${clockOf(widget.whole)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: _height,
                  child: LayoutBuilder(builder: (_, box) => _strip(scheme, box.maxWidth)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _strip(ColorScheme scheme, double width) {
    final edit = widget.edit;
    final start = _across(edit.start, width), end = _across(edit.end, width);
    final now = _across(widget.position, width).clamp(start, end);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragDown: (details) => _pick(details.localPosition.dx, width),
      onHorizontalDragUpdate: (details) => _drag(details.localPosition.dx, width),
      onHorizontalDragEnd: (_) => _release(),
      onHorizontalDragCancel: _release,
      child: Stack(
        children: [
          Positioned.fill(
            left: _grip,
            right: _grip,
            child: ExcludeSemantics(
              child: ColoredBox(
                color: scheme.surfaceContainerHighest,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final frame in widget.frames)
                      Expanded(
                        child: Image.memory(
                          frame,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _TrimPainter(start: start, end: end, now: now)),
            ),
          ),
          _handle('Start', TimelineHandle.start, edit.start, start - _grip),
          _handle('End', TimelineHandle.end, edit.end, end),
        ],
      ),
    );
  }

  /// Something for screen readers to move. Fingers use the whole strip.
  Widget _handle(String label, TimelineHandle handle, Duration time, double left) => Positioned(
        left: left,
        width: _grip,
        top: 0,
        bottom: 0,
        child: Semantics(
          slider: true,
          label: '$label of the video',
          value: clockOf(time),
          increasedValue: clockOf(time + const Duration(seconds: 1)),
          decreasedValue: clockOf(
            time > const Duration(seconds: 1) ? time - const Duration(seconds: 1) : Duration.zero,
          ),
          onIncrease: () => _nudge(handle, time, 1),
          onDecrease: () => _nudge(handle, time, -1),
          child: const SizedBox.expand(),
        ),
      );
}

class _TrimPainter extends CustomPainter {
  const _TrimPainter({required this.start, required this.end, required this.now});

  final double start;
  final double end;
  final double now;

  @override
  void paint(Canvas canvas, Size size) {
    const grip = _VideoTimelineState._grip;
    final left = start - grip, right = end + grip;
    final out = Paint()..color = const Color(0xB3000000);
    canvas
      ..drawRect(Rect.fromLTRB(0, 0, start, size.height), out)
      ..drawRect(Rect.fromLTRB(end, 0, size.width, size.height), out);
    // A coral frame around what is kept, with a thick grip at each end.
    final coral = Paint()..color = AppColors.coral;
    canvas.drawDRRect(
      RRect.fromLTRBR(left, 0, right, size.height, const Radius.circular(8)),
      RRect.fromLTRBR(start, 3, end, size.height - 3, const Radius.circular(2)),
      coral,
    );
    final line = Paint()
      ..color = AppColors.crater
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (final x in [start - grip / 2, end + grip / 2]) {
      canvas.drawLine(Offset(x, size.height / 2 - 8), Offset(x, size.height / 2 + 8), line);
    }
    canvas.drawRRect(
      RRect.fromLTRBR(now - 1.5, 0, now + 1.5, size.height, const Radius.circular(2)),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_TrimPainter old) => old.start != start || old.end != end || old.now != now;
}
