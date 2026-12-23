import 'dart:math' as math;

import 'package:flutter/material.dart';

/// MarzNet's own mark: a thin open ring with a small moon.
class OrbitPainter extends CustomPainter {
  const OrbitPainter({
    required this.ring,
    required this.moon,
    this.angle = -math.pi / 4,
    this.strokeWidth = 2,
    this.moonRadius = 4,
    this.gap = 0.33,
  });

  final Color ring;
  final Color moon;
  final double angle;
  final double strokeWidth;
  final double moonRadius;

  /// Half the opening around the moon, in radians.
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - math.max(moonRadius, strokeWidth);
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: radius),
      angle + gap,
      2 * math.pi - 2 * gap,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..color = ring,
    );
    canvas.drawCircle(
      centre + Offset(math.cos(angle), math.sin(angle)) * radius,
      moonRadius,
      Paint()..color = moon,
    );
  }

  @override
  bool shouldRepaint(OrbitPainter old) =>
      old.angle != angle || old.ring != ring || old.moon != moon;
}

/// The loading indicator. It holds still when the phone asks for less motion.
class OrbitLoader extends StatefulWidget {
  const OrbitLoader({super.key, this.size = 40, this.color});

  final double size;
  final Color? color;

  @override
  State<OrbitLoader> createState() => _OrbitLoaderState();
}

class _OrbitLoaderState extends State<OrbitLoader> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final moon = widget.color ?? scheme.secondary;
    return Semantics(
      label: 'Loading',
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _turn,
          builder: (context, _) => CustomPaint(
            painter: OrbitPainter(
              ring: moon.withValues(alpha: 0.35),
              moon: moon,
              angle: -math.pi / 4 + _turn.value * 2 * math.pi,
              moonRadius: widget.size / 9,
            ),
          ),
        ),
      ),
    );
  }
}

/// What a screen shows when there is nothing in it, or it could not load.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: CustomPaint(
                size: const Size.square(76),
                painter: OrbitPainter(
                  ring: scheme.primaryContainer,
                  moon: scheme.secondary,
                  moonRadius: 6,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, height: 1.4, color: scheme.onSurfaceVariant),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
