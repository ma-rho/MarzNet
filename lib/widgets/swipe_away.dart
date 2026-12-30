import 'package:flutter/material.dart';

/// Lets someone swipe a full-screen page to the left to close it. It follows
/// the finger, and springs back when they change their mind.
class SwipeAway extends StatefulWidget {
  const SwipeAway({super.key, required this.onClose, required this.child, this.enabled = true});

  final VoidCallback onClose;
  final Widget child;
  final bool enabled;

  @override
  State<SwipeAway> createState() => _SwipeAwayState();
}

class _SwipeAwayState extends State<SwipeAway> with SingleTickerProviderStateMixin {
  /// How far it has gone to the left, as a share of the width.
  late final _gone = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));

  @override
  void dispose() {
    _gone.dispose();
    super.dispose();
  }

  void _move(DragUpdateDetails details) {
    final width = context.size?.width ?? 1;
    _gone.value -= (details.primaryDelta ?? 0) / width;
  }

  void _end(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    if (_gone.value > 0 && speed < 300 && (speed < -500 || _gone.value > 0.3)) {
      widget.onClose();
    } else {
      _gone.animateBack(0, curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onHorizontalDragUpdate: widget.enabled ? _move : null,
        onHorizontalDragEnd: widget.enabled ? _end : null,
        onHorizontalDragCancel: () => _gone.animateBack(0),
        child: AnimatedBuilder(
          animation: _gone,
          builder: (context, child) => FractionalTranslation(
            translation: Offset(-_gone.value, 0),
            child: child,
          ),
          child: widget.child,
        ),
      );
}
