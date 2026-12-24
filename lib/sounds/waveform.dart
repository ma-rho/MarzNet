import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The shape of a sound. The part that has played is in coral, and [part] is
/// the stretch the preview covers.
class Waveform extends StatelessWidget {
  const Waveform({
    super.key,
    required this.bars,
    this.part = (0, 1),
    this.progress = 0,
    this.height = 72,
    this.onSeek,
    this.semanticLabel,
  });

  final List<int> bars;
  final (double, double) part;

  /// How far through [part] it is, from 0 to 1.
  final double progress;
  final double height;

  /// Tapping or dragging inside [part].
  final ValueChanged<double>? onSeek;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        void seek(Offset at) {
          final (start, end) = part;
          if (onSeek == null || end <= start) return;
          onSeek!(((at.dx / box.maxWidth - start) / (end - start)).clamp(0, 1).toDouble());
        }

        return Semantics(
          label: semanticLabel,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => seek(details.localPosition),
            onHorizontalDragUpdate: (details) => seek(details.localPosition),
            child: CustomPaint(
              size: Size(box.maxWidth, height),
              painter: WaveformPainter(
                bars: bars,
                part: part,
                progress: progress,
                played: scheme.secondary,
                ready: scheme.onSurface,
                rest: scheme.outlineVariant,
              ),
            ),
          ),
        );
      },
    );
  }
}

class WaveformPainter extends CustomPainter {
  const WaveformPainter({
    required this.bars,
    required this.part,
    required this.progress,
    required this.played,
    required this.ready,
    required this.rest,
  });

  final List<int> bars;
  final (double, double) part;
  final double progress;
  final Color played;
  final Color ready;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    // Join bars when there is no room for them all.
    final shown = math.min(bars.length, (size.width / 4).floor());
    if (shown < 1) return;
    final step = size.width / shown;
    final width = step * 0.62;
    final (start, end) = part;
    final line = start + (end - start) * progress;
    for (var i = 0; i < shown; i++) {
      final from = i * bars.length ~/ shown;
      final to = math.max(from + 1, (i + 1) * bars.length ~/ shown);
      final loud = bars.sublist(from, to).reduce(math.max).clamp(4, 100) / 100;
      final middle = (i + 0.5) / shown;
      final inPart = middle >= start && middle <= end;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset((i + 0.5) * step, size.height / 2),
            width: width,
            height: math.max(width, size.height * loud),
          ),
          Radius.circular(width / 2),
        ),
        Paint()
          ..color = !inPart
              ? rest
              : progress > 0 && middle <= line
                  ? played
                  : ready,
      );
    }
  }

  @override
  bool shouldRepaint(WaveformPainter old) =>
      old.progress != progress ||
      old.bars != bars ||
      old.part != part ||
      old.played != played ||
      old.ready != ready ||
      old.rest != rest;
}
