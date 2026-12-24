import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_preview.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// A sound's picture, or an icon in its place.
class SoundArt extends StatelessWidget {
  const SoundArt({super.key, required this.sound, required this.size});

  final Sound sound;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blank = ColoredBox(
      color: scheme.primaryContainer,
      child: Center(
        child: MarzIcon(
          sound.kind.hasGenre ? MarzIcons.music : MarzIcons.sound,
          size: size * 0.45,
          color: scheme.onPrimaryContainer,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size / 5),
      child: SizedBox.square(
        dimension: size,
        child: sound.artwork == null
            ? blank
            : Image(
                image: networkPhoto(sound.artwork!, width: (size * 3).round()),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => blank,
              ),
      ),
    );
  }
}

/// One sound in a list. Tapping it opens it; the button plays it here.
class SoundRow extends StatelessWidget {
  const SoundRow({super.key, required this.sound, required this.onOpen, this.preview});

  final Sound sound;
  final VoidCallback onOpen;
  final SoundPreview? preview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final about = [
      if (sound.artist.isNotEmpty) sound.artist,
      sound.genre?.label ?? sound.kind.label,
      clock(sound.length),
    ].join('  ·  ');
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
        child: Row(
          children: [
            SoundArt(sound: sound, size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sound.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sound.isWithdrawn ? 'Withdrawn  ·  $about' : about,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            PreviewButton(sound: sound, preview: preview),
          ],
        ),
      ),
    );
  }
}
