import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_row.dart';
import 'package:myapp/sounds/sound_trim_page.dart' show preciseTime;
import 'package:myapp/sounds/waveform.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// What a sound is being chosen for.
class SoundUse {
  const SoundUse({this.video, this.sells = false, this.me});

  /// How long the video is. Null for photos.
  final Duration? video;

  /// Whether the post links to something for sale.
  final bool sells;
  final String? me;

  /// Whether [sound] can go on it. The server has the final say.
  bool allows(Sound sound) =>
      sound.isLive &&
      (sound.creatorId == me && me != null ||
          sound.allowReuse && (!sells || sound.allowCommercial));

  /// The longest part of [sound] that fits, in thousandths of a second.
  int longest(Sound sound) => [
        sound.length.inMilliseconds,
        sound.creatorId == me && me != null ? 60000 : sound.maxClipSeconds * 1000,
        video?.inMilliseconds ?? 60000,
      ].reduce(math.min);
}

/// Fetches a whole sound for choosing a part of it, as a file on the phone.
Future<Uri> fetchSound(String id) async {
  final bytes = await Server.hearSound(id);
  // Browsers have no files, so the sound goes in its address.
  if (kIsWeb) return Uri.dataFromBytes(bytes, mimeType: 'audio/mp4');
  final folder = await Directory.systemTemp.createTemp('sound');
  final file = File('${folder.path}/sound.m4a');
  await file.writeAsBytes(bytes);
  return file.uri;
}

/// Chooses which part of a sound to use, and how loud it is beside a video.
class SoundPartPage extends StatefulWidget {
  const SoundPartPage({
    super.key,
    required this.sound,
    required this.use,
    this.fetch = fetchSound,
  });

  final Sound sound;
  final SoundUse use;

  /// Gets the whole sound, to listen to while choosing.
  final Future<Uri> Function(String id) fetch;

  static Future<SoundChoice?> open(BuildContext context, Sound sound, SoundUse use) =>
      Navigator.of(context).push<SoundChoice>(
        MaterialPageRoute(builder: (_) => SoundPartPage(sound: sound, use: use)),
      );

  @override
  State<SoundPartPage> createState() => _SoundPartPageState();
}

class _SoundPartPageState extends State<SoundPartPage> {
  static const _nudge = 500;

  Uri? _file;
  ClipController? _clip;
  bool _failed = false;

  late final int _whole = math.max(1000, widget.sound.length.inMilliseconds);
  late final int _most = widget.use.longest(widget.sound).clamp(1000, _whole);

  /// Photos can have a shorter part than is allowed. A video sets its own.
  late final List<int> _lengths = [
    if (widget.use.video == null)
      for (final seconds in [5, 10, 15, 30, 60])
        if (seconds * 1000 < _most) seconds * 1000,
    _most,
  ];
  late int _length = _lengths.contains(15000) ? 15000 : _lengths.last;

  // Where the preview starts is usually the liveliest part.
  late int _start = (widget.sound.previewPart.$1 * _whole).round().clamp(0, _whole - _length);
  SoundMix _mix = SoundMix.soundFirst;

  bool get _playing => _clip != null && _clip!.wanted && !_clip!.ended && !_clip!.failed;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _clip
      ?..removeListener(_follow)
      ..pause()
      ..dispose();
    if (_file case final file? when file.isScheme('file')) {
      unawaited(File.fromUri(file).parent.delete(recursive: true).then((_) {}, onError: (_) {}));
    }
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() => _failed = false);
    try {
      final file = await widget.fetch(widget.sound.id);
      if (!mounted) return;
      setState(() {
        _file = file;
        _clip = ClipController('$file', maxPlays: 1, isMusic: true, playWhenReady: false)
          ..active = true
          ..addListener(_follow);
      });
    } catch (e) {
      debugPrint('Could not open a sound: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Stops at the end of the part, ready to play it again.
  void _follow() {
    if (!mounted) return;
    if (_playing && _clip!.position.inMilliseconds >= _start + _length) _clip!.pause();
    setState(() {});
  }

  Future<void> _togglePlay() async {
    final clip = _clip!;
    if (_playing) return clip.pause();
    await clip.load();
    if (!mounted || clip.failed) return;
    await clip.seek(Duration(milliseconds: _start));
    if (mounted) clip.play();
  }

  void _choose({int? start, int? length}) {
    if (_playing) _clip!.pause();
    setState(() {
      _length = length ?? _length;
      _start = (start ?? _start).clamp(0, _whole - _length);
    });
  }

  void _done() {
    _clip?.pause();
    Navigator.pop(
      context,
      SoundChoice(
        sound: widget.sound,
        start: Duration(milliseconds: _start),
        length: Duration(milliseconds: _length),
        mix: _mix,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sound = widget.sound;
    final quiet = TextStyle(fontSize: 14, height: 1.4, color: scheme.onSurfaceVariant);
    final played = _clip == null
        ? 0.0
        : ((_clip!.position.inMilliseconds - _start) / _length).clamp(0.0, 1.0).toDouble();
    final video = widget.use.video;
    return Scaffold(
      appBar: AppBar(title: const Text('Choose the part')),
      body: FormBody(
        button: 'Use this part',
        onDone: _done,
        children: [
          Row(
            children: [
              SoundArt(sound: sound, size: 56),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sound.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                    if (sound.artist.isNotEmpty) Text(sound.artist, style: quiet),
                  ],
                ),
              ),
            ],
          ),
          if (_lengths.length > 1) ...[
            const FieldLabel('How long'),
            ChoiceChips<int>(
              options: _lengths,
              label: (length) => '${(length / 1000).round()} sec',
              selected: {_length},
              onTap: (length) => _choose(length: length),
            ),
          ],
          Waveform(
            bars: sound.waveform,
            height: 96,
            part: (_start / _whole, (_start + _length) / _whole),
            progress: played,
            semanticLabel: 'The shape of the sound',
          ),
          if (_whole > _length)
            Row(
              children: [
                IconButton(
                  tooltip: 'Half a second earlier',
                  onPressed: () => _choose(start: _start - _nudge),
                  icon: const Icon(Icons.remove),
                ),
                Expanded(
                  child: Slider(
                    max: (_whole - _length).toDouble(),
                    value: _start.toDouble(),
                    semanticFormatterCallback: (at) =>
                        'Starts at ${preciseTime(Duration(milliseconds: at.round()))}',
                    onChanged: (at) => _choose(start: at.round()),
                  ),
                ),
                IconButton(
                  tooltip: 'Half a second later',
                  onPressed: () => _choose(start: _start + _nudge),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          Center(
            child: _clip == null && !_failed
                ? const SizedBox.square(dimension: 64, child: Center(child: OrbitLoader(size: 40)))
                : _failed || _clip!.failed
                    ? TextButton(
                        onPressed: _clip == null ? _fetch : _togglePlay,
                        child: const Text('It could not be played. Try again'),
                      )
                    : IconButton.filled(
                        tooltip: _playing ? 'Pause' : 'Play this part',
                        style: IconButton.styleFrom(
                          backgroundColor: scheme.primary,
                          foregroundColor: scheme.onPrimary,
                          fixedSize: const Size.square(64),
                        ),
                        onPressed: _togglePlay,
                        icon: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 34),
                      ),
          ),
          Text(
            '${preciseTime(Duration(milliseconds: _start))} to '
            '${preciseTime(Duration(milliseconds: _start + _length))}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (video != null) ...[
            if (video.inMilliseconds - _length > 500)
              Text(
                'Your video is ${(video.inMilliseconds / 1000).round()} seconds long, so the '
                'sound ends before it does.',
                style: quiet,
              ),
            const FieldLabel('Your video\u2019s own sound'),
            ChoiceChips<SoundMix>(
              options: SoundMix.values,
              label: (mix) => mix.label,
              selected: {_mix},
              onTap: (mix) => setState(() => _mix = mix),
            ),
          ],
        ],
      ),
    );
  }
}

/// A row that adds a sound, or shows the chosen one.
class AddSoundTile extends StatelessWidget {
  const AddSoundTile({
    super.key,
    required this.choice,
    required this.onChoose,
    required this.onRemove,
  });

  final SoundChoice? choice;
  final VoidCallback? onChoose;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final chosen = choice;
    if (chosen == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onChoose,
          icon: const Icon(Icons.music_note_outlined, size: 22),
          label: const Text('Add a sound'),
        ),
      );
    }
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onTap: onChoose,
        leading: SoundArt(sound: chosen.sound, size: 44),
        title: Text(chosen.sound.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            '${(chosen.length.inMilliseconds / 1000).round()} seconds',
            if (chosen.sound.artist.isNotEmpty) chosen.sound.artist,
          ].join('  ·  '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: IconButton(
          tooltip: 'Remove the sound',
          icon: const Icon(Icons.close, size: 20),
          onPressed: onRemove,
        ),
      ),
    );
  }
}
