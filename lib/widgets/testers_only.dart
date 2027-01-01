import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Why someone cannot join while MarzNet is being tested, and how they can.
class TestersOnly extends StatelessWidget {
  const TestersOnly({super.key, required this.email, required this.signUp});

  final String email;
  final Uri? signUp;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Only testers can join for now',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Sign up as a tester with $email, then come back and try again.',
              style: const TextStyle(fontSize: 15, height: 1.35),
            ),
            if (signUp case final page?) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => launchUrl(page, mode: LaunchMode.externalApplication),
                child: const Text('Open the testers page'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
