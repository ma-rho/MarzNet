import 'package:flutter/material.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/when_watched.dart';

/// Plays a music post. Nothing downloads until someone presses play, and it
/// stops when they scroll or move away.
class MusicPlayer extends StatefulWidget {
  const MusicPlayer({super.key, required this.url, required this.title, required this.artist});

  final String url;
  final String title;
  final String artist;

  @override
  State<MusicPlayer> createState() => _MusicPlayerState();
}

class _MusicPlayerState extends State<MusicPlayer> {
  late final _clip =
      ClipController(widget.url, maxPlays: 1, isMusic: true, playWhenReady: false);

  @override
  void dispose() {
    _clip.dispose();
    super.dispose();
  }

  void _watched(bool watched) {
    // Coming back should not start music by itself.
    if (!watched) _clip.pause();
    _clip.active = watched;
  }

  static String _time(Duration time) =>
      '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = widget.title.isEmpty ? 'Untitled track' : widget.title;
    return WhenWatched(
      onChanged: _watched,
      child: Container(
        color: scheme.surfaceContainer,
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
        child: ListenableBuilder(
          listenable: _clip,
          builder: (context, _) {
            final length = _clip.length;
            final known = _clip.ready && length > Duration.zero;
            final position = _clip.position > length ? length : _clip.position;
            final running = _clip.wanted && !_clip.ended && !_clip.failed;
            return Column(
              children: [
                Row(
                  children: [
                    IconButton.filled(
                      tooltip: running ? 'Pause $title' : 'Play $title',
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        fixedSize: const Size.square(56),
                      ),
                      onPressed: _clip.toggle,
                      icon: _clip.waiting
                          ? OrbitLoader(size: 26, color: scheme.onPrimary)
                          : Icon(running ? Icons.pause : Icons.play_arrow, size: 30),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                          ),
                          if (widget.artist.isNotEmpty)
                            Text(
                              widget.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Slider(
                  value: known ? position.inMilliseconds / length.inMilliseconds : 0,
                  semanticFormatterCallback: (_) => '${_time(position)} of ${_time(length)}',
                  onChanged: known ? (to) => _clip.seek(length * to) : null,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final text in [
                      if (_clip.failed)
                        'That track could not be played.'
                      else ...[
                        _time(known ? position : Duration.zero),
                        if (known) _time(length),
                      ],
                    ])
                      Text(text, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
