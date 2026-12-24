import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Zooms its child under two fingers, and springs back when they let go.
///
/// One finger still scrolls, taps and swipes whatever this sits in.
class PinchZoom extends StatefulWidget {
  const PinchZoom({super.key, required this.child, this.lift = false, this.onZooming});

  final Widget child;

  /// Shows the zoomed child above the rest of the page, for things in a list.
  final bool lift;

  /// Told when a pinch starts, and once the child is back in place.
  final ValueChanged<bool>? onZooming;

  @override
  State<PinchZoom> createState() => _PinchZoomState();
}

/// Where the child has been moved to: [scale] around [from], then by [shift].
typedef _Zoom = ({double scale, Offset from, Offset shift});

const _none = (scale: 1.0, from: Offset.zero, shift: Offset.zero);

class _PinchZoomState extends State<PinchZoom> with SingleTickerProviderStateMixin {
  static const _largest = 5.0;

  late final _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 200))
    ..addListener(_springBack)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
  final _zoom = ValueNotifier<_Zoom>(_none);
  _Zoom _letGoAt = _none;
  bool _active = false;
  OverlayEntry? _lifted;

  @override
  void dispose() {
    _lifted?.remove();
    _lifted?.dispose();
    _back.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _start(ScaleStartDetails details) {
    // Lifting one of two fingers starts again with the other; that is no pinch.
    if (details.pointerCount < 2) return;
    _back.stop();
    _zoom.value = (scale: 1, from: details.localFocalPoint, shift: Offset.zero);
    if (_active) return;
    setState(() => _active = true);
    if (widget.lift) _liftUp();
    widget.onZooming?.call(true);
  }

  void _update(ScaleUpdateDetails details) {
    if (!_active || details.pointerCount < 2) return;
    final from = _zoom.value.from;
    _zoom.value = (
      scale: details.scale.clamp(1, _largest).toDouble(),
      from: from,
      shift: details.localFocalPoint - from,
    );
  }

  void _end(ScaleEndDetails details) {
    if (!_active || _back.isAnimating) return;
    _letGoAt = _zoom.value;
    _back.forward(from: 0);
  }

  void _springBack() {
    final left = 1 - Curves.easeOut.transform(_back.value);
    _zoom.value = (
      scale: lerpDouble(1, _letGoAt.scale, left)!,
      from: _letGoAt.from,
      shift: _letGoAt.shift * left,
    );
  }

  void _finish() {
    _lifted?.remove();
    _lifted?.dispose();
    _lifted = null;
    _zoom.value = _none;
    setState(() => _active = false);
    widget.onZooming?.call(false);
  }

  void _liftUp() {
    final overlay = Overlay.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final place = box.localToGlobal(
          Offset.zero,
          ancestor: overlay.context.findRenderObject(),
        ) &
        box.size;
    _lifted = OverlayEntry(
      builder: (_) => IgnorePointer(
        child: ExcludeSemantics(
          child: Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder(
                  valueListenable: _zoom,
                  builder: (context, zoom, _) => ColoredBox(
                    color: Colors.black.withValues(alpha: (zoom.scale - 1).clamp(0, 0.75)),
                  ),
                ),
              ),
              Positioned.fromRect(rect: place, child: _zoomed()),
            ],
          ),
        ),
      ),
    );
    overlay.insert(_lifted!);
  }

  Widget _zoomed() => ValueListenableBuilder(
        valueListenable: _zoom,
        builder: (context, zoom, child) {
          final move = zoom.from + zoom.shift - zoom.from * zoom.scale;
          return Transform(
            transform: Matrix4.identity()
              ..translateByDouble(move.dx, move.dy, 0, 1)
              ..scaleByDouble(zoom.scale, zoom.scale, 1, 1),
            child: child,
          );
        },
        child: widget.child,
      );

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        gestures: {
          PinchRecognizer: GestureRecognizerFactoryWithHandlers<PinchRecognizer>(
            () => PinchRecognizer(debugOwner: this),
            (recognizer) => recognizer
              ..onStart = _start
              ..onUpdate = _update
              ..onEnd = _end,
          ),
        },
        // Kept in place while lifted, so the list does not move.
        child: widget.lift
            ? Opacity(opacity: _active ? 0 : 1, child: widget.child)
            : _zoomed(),
      );
}

/// Takes over as soon as a second finger lands, and never for one finger, so
/// it wins against scrolling without getting in its way.
class PinchRecognizer extends ScaleGestureRecognizer {
  PinchRecognizer({super.debugOwner});

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerDownEvent && pointerCount >= 2) resolve(GestureDisposition.accepted);
  }

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.accepted && pointerCount < 2) return;
    super.resolve(disposition);
  }
}
