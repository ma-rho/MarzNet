import 'package:flutter/material.dart';

class MainLogoWidget extends StatelessWidget {
  const MainLogoWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return const Icon(
      Icons.local_car_wash,
      color: Colors.teal,
      size: 60,
    );
  }
}