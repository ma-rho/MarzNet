import 'package:flutter/material.dart';

/// Grey shapes that hold a post's place while it loads.
class PostSkeleton extends StatelessWidget {
  const PostSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colour = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget bar(double width, double height, [double radius = 6]) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(radius)),
        );
    return Semantics(
      label: 'Loading',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(children: [bar(36, 36, 18), const SizedBox(width: 10), bar(120, 12)]),
          ),
          AspectRatio(aspectRatio: 1, child: ColoredBox(color: colour)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [bar(180, 12), const SizedBox(height: 10), bar(240, 12)],
            ),
          ),
        ],
      ),
    );
  }
}
