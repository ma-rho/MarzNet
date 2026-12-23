import 'package:flutter/material.dart';
import 'package:myapp/app/theme.dart';

/// The MarzNet wordmark.
class MainLogoWidget extends StatelessWidget {
  const MainLogoWidget({super.key, this.size = 46});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Text(
      'MarzNet',
      style: AppText.display(
        size: size,
        weight: 800,
        color: Theme.of(context).colorScheme.primary,
      ).copyWith(letterSpacing: size * -0.043),
    );
  }
}
