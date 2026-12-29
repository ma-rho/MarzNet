import 'dart:io';

import 'package:audio_decoder/audio_decoder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/sounds/waveform.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// Where a cut starts and ends.
typedef SoundPart = ({Duration start, Duration end});

/// Part of a recording, ready to upload. [part] is null for all of it.
typedef TrimmedSound = ({Uint8List bytes, SoundPart? part});

/// Reads and cuts recordings with the phone's own tools.
class SoundCutter {
  const SoundCutter();

  Future<Duration> lengthOf(String path) async => (await AudioDecoder.getAudioInfo(path)).duration;

  /// Only phones can cut a file, as browsers cannot make M4A.
  static bool canCut(String? path) => !kIsWeb && path != null;

  Future<({Duration length, List<int> bars})> open(String path) async {
    final (info, shape) = await (
      AudioDecoder.getAudioInfo(path),
      AudioDecoder.getWaveform(path, numberOfSamples: 100),
    ).wait;
    return (length: info.duration, bars: [for (final loud in shape) (loud * 100).round()]);
  }

  /// All of it if [part] is null, exactly as it was. Otherwise an M4A.
  Future<Uint8List> cut(String path, SoundPart? part) async {
    if (part == null) return File(path).readAsBytes();
    // Through WAV, so the sound is only compressed once, and at high quality.
    final folder = await Directory.systemTemp.createTemp('trim');
    try {
      final wav = '${folder.path}/part.wav';
      final m4a = '${folder.path}/part.m4a';
      await AudioDecoder.trim(path, wav, start: part.start, end: part.end);
      await AudioDecoder.convertTo(
        wav,
        m4a,
        format: AudioFormat.m4a,
        options: const M4aOptions(bitRate: 256000),
      );
      return await File(m4a).readAsBytes();
    } finally {
      await folder.delete(recursive: true);
    }
  }
}

/// The name a trimmed file goes by, as it is always an M4A.
String trimmedName(String name) => '${name.replaceFirst(RegExp(r'\.\w+$'), '')}.m4a';

/// "1:05.5"
String preciseTime(Duration time) {
  final tenths = (time.inMilliseconds / 100).round();
  final seconds = (tenths ~/ 10) % 60;
  return '${tenths ~/ 600}:${'$seconds'.padLeft(2, '0')}.${tenths % 10}';
}

/// Chooses which part of a recording to use. Returns null if nothing changed.
class SoundTrimPage extends StatefulWidget {
  const SoundTrimPage({
    super.key,
    required this.path,
    this.part,
    this.longest,
    this.cutter = const SoundCutter(),
  });

  final String path;

  /// What was chosen last time.
  final SoundPart? part;

  /// The most that can be chosen, or null for all of it.
  final Duration? longest;
  final SoundCutter cutter;

  static Future<TrimmedSound?> open(
    BuildContext context,
    String path, {
    SoundPart? part,
    Duration? longest,
  }) =>
      Navigator.of(context).push<TrimmedSound>(
        MaterialPageRoute(
          builder: (_) => SoundTrimPage(path: path, part: part, longest: longest),
        ),
      );

  @override
  State<SoundTrimPage> createState() => _SoundTrimPageState();
}

class _SoundTrimPageState extends State<SoundTrimPage> {
  static const _shortest = 1000;
  static const _nudge = 500;

  late final ClipController _clip = ClipController(
    Uri.file(widget.path).toString(),
    maxPlays: 1,
    isMusic: true,
    playWhenReady: false,
  );

  List<int> _bars = const [];

  // All in thousandths of a second.
  int _length = 0;
  int _start = 0;
  int _end = 0;
  bool _cutting = false;
  String? _error;

  bool get _playing => _clip.wanted && !_clip.ended && !_clip.failed;
  bool get _whole => _start == 0 && _end == _length;
  int get _most => widget.longest?.inMilliseconds ?? _length;

  @override
  void initState() {
    super.initState();
    _clip
      ..active = true
      ..addListener(_follow);
    _open();
  }

  @override
  void dispose() {
    _clip
      ..removeListener(_follow)
      ..pause()
      ..dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final (:length, :bars) = await widget.cutter.open(widget.path);
      if (!mounted) return;
      setState(() {
        _bars = bars;
        _length = length.inMilliseconds;
        _start = (widget.part?.start.inMilliseconds ?? 0).clamp(0, _length);
        _end = (widget.part?.end.inMilliseconds ?? _length)
            .clamp(_start, (_start + _most).clamp(_start, _length));
      });
    } catch (e) {
      debugPrint('Could not read a sound: $e');
      if (mounted) setState(() => _error = 'This file could not be opened for trimming.');
    }
  }

  /// Stops at the end of the part, ready to play it again.
  void _follow() {
    if (!mounted) return;
    if (_playing && _clip.position.inMilliseconds >= _end) _clip.pause();
    setState(() {});
  }

  Future<void> _togglePlay() async {
    if (_playing) return _clip.pause();
    await _clip.load();
    if (!mounted || _clip.failed) return;
    final at = _clip.position.inMilliseconds;
    if (at < _start || at >= _end - 100) await _clip.seek(Duration(milliseconds: _start));
    if (mounted) _clip.play();
  }

  void _choose(int start, int end) {
    if (_playing) _clip.pause();
    final movedStart = start != _start;
    final shortest = _shortest.clamp(0, _length);
    setState(() {
      if (movedStart) {
        _start = start.clamp(0, _end - shortest);
        // The other end comes along once the part is as long as it can be.
        if (_end - _start > _most) _end = _start + _most;
      } else {
        _end = end.clamp(_start + shortest, _length);
        if (_end - _start > _most) _start = _end - _most;
      }
    });
    // So that Play starts from what was just chosen.
    if (_clip.ready) _clip.seek(Duration(milliseconds: _start));
  }

  Future<void> _done() async {
    if (_cutting) return;
    _clip.pause();
    setState(() {
      _cutting = true;
      _error = null;
    });
    final part = _whole
        ? null
        : (start: Duration(milliseconds: _start), end: Duration(milliseconds: _end));
    try {
      final bytes = await widget.cutter.cut(widget.path, part);
      if (mounted) Navigator.pop(context, (bytes: bytes, part: part));
    } catch (e) {
      debugPrint('Could not trim a sound: $e');
      if (!mounted) return;
      setState(() {
        _cutting = false;
        _error = 'That part could not be cut out. Please try again.';
      });
    }
  }

  Widget _edge(String label, int at, void Function(int by) move) {
    final scheme = Theme.of(context).colorScheme;
    final time = preciseTime(Duration(milliseconds: at));
    return Expanded(
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          FittedBox(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '$label half a second earlier',
                  onPressed: () => move(-_nudge),
                  icon: const Icon(Icons.remove),
                ),
                Text(
                  time,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                IconButton(
                  tooltip: '$label half a second later',
                  onPressed: () => move(_nudge),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = _length > 0;
    final chosen = _end - _start;
    final played = chosen <= 0
        ? 0.0
        : ((_clip.position.inMilliseconds - _start) / chosen).clamp(0.0, 1.0).toDouble();
    return PopScope(
      canPop: !_cutting,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Trim'),
          actions: [
            if (ready && !_whole && _length <= _most)
              TextButton(
                onPressed: _cutting
                    ? null
                    : () => setState(() {
                          _clip.pause();
                          _start = 0;
                          _end = _length;
                        }),
                child: const Text('Use it all'),
              ),
          ],
        ),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _cutting,
            child: Column(
              children: [
                Expanded(
                  child: !ready
                      ? Center(child: _error == null ? const OrbitLoader() : const SizedBox())
                      : Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 560),
                              child: Column(
                                children: [
                                  // The slider's track is inset by the same amount.
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 24),
                                    child: Waveform(
                                      bars: _bars,
                                      height: 120,
                                      part: (_start / _length, _end / _length),
                                      progress: played,
                                      semanticLabel: 'The shape of the sound',
                                      onSeek: (to) => _clip.seek(
                                        Duration(milliseconds: _start + (chosen * to).round()),
                                      ),
                                    ),
                                  ),
                                  RangeSlider(
                                    max: _length.toDouble(),
                                    values: RangeValues(_start.toDouble(), _end.toDouble()),
                                    activeColor: scheme.secondary,
                                    inactiveColor: scheme.outlineVariant,
                                    semanticFormatterCallback: (at) =>
                                        preciseTime(Duration(milliseconds: at.round())),
                                    onChanged: (range) =>
                                        _choose(range.start.round(), range.end.round()),
                                  ),
                                  const SizedBox(height: 8),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    child: Row(
                                      children: [
                                        _edge('Start', _start, (by) => _choose(_start + by, _end)),
                                        _edge('End', _end, (by) => _choose(_start, _end + by)),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  IconButton.filled(
                                    tooltip: _playing ? 'Pause' : 'Play this part',
                                    style: IconButton.styleFrom(
                                      backgroundColor: scheme.primary,
                                      foregroundColor: scheme.onPrimary,
                                      fixedSize: const Size.square(64),
                                    ),
                                    onPressed: _togglePlay,
                                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 34),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '${preciseTime(Duration(milliseconds: chosen))} chosen'
                                    '${_length > _most ? ', up to ${preciseTime(widget.longest!)}' : ''}',
                                    style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                                  ),
                                  if (_clip.failed)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        'This cannot be played here, but it can still be trimmed.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: scheme.onSurfaceVariant),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: PrimaryButton(
                    label: _whole ? 'Use the whole sound' : 'Use this part',
                    busy: _cutting,
                    onPressed: ready ? _done : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the trimmer, below a chosen file.
class TrimButton extends StatelessWidget {
  const TrimButton({super.key, required this.part, required this.onPressed});

  final SoundPart? part;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.content_cut, size: 20),
          label: Text(
            part == null
                ? 'Trim'
                : 'Trimmed to ${preciseTime(part!.start)} \u2013 ${preciseTime(part!.end)}',
          ),
        ),
      );
}
