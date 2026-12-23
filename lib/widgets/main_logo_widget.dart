import 'package:flutter/material.dart';
import 'package:myapp/app/theme.dart';

/// The MarzNet name, standing in until there is a logo.
class MainLogoWidget extends StatelessWidget {
  const MainLogoWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return const Text(
      'MarzNet',
      style: TextStyle(
        color: AppColors.brandDark,
        fontSize: 36,
        fontWeight: FontWeight.w800,
        letterSpacing: -1,
      ),
    );
  }
}
