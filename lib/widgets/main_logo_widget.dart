import 'package:flutter/material.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// The MarzNet wordmark, with the planet above it where there is room.
class MainLogoWidget extends StatelessWidget {
  const MainLogoWidget({super.key, this.size = 46, this.planet = false});

  /// As large as text of this size.
  final double size;
  final bool planet;

  @override
  Widget build(BuildContext context) {
    // Capitals are about seven tenths of a font's size.
    final height = size * 0.7 / WordmarkPainter.capitals;
    return Semantics(
      label: 'MarzNet',
      image: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (planet) ...[
            CustomPaint(size: Size.square(size * 1.6), painter: const _Planet()),
            SizedBox(height: size * 0.36),
          ],
          CustomPaint(
            size: Size(height * WordmarkPainter.shape, height),
            painter: WordmarkPainter(ink: Theme.of(context).colorScheme.onSurface),
          ),
        ],
      ),
    );
  }
}

class _Planet extends CustomPainter {
  const _Planet();

  @override
  void paint(Canvas canvas, Size size) => paintPlanet(canvas, size.shortestSide);

  @override
  bool shouldRepaint(_Planet old) => false;
}
