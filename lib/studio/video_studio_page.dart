import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/services/playback.dart' show videoAt;
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/studio_canvas.dart';
import 'package:myapp/studio/studio_history.dart';
import 'package:myapp/studio/studio_panels.dart';
import 'package:myapp/studio/studio_shell.dart';
import 'package:myapp/studio/video_edit.dart';
import 'package:myapp/studio/video_maker.dart';
import 'package:myapp/studio/video_timeline.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:video_player/video_player.dart';

/// Opens [video] in MarzNet Studio. Gives back the finished video, or null if
/// it was left as it was.
Future<StudioVideo?> openVideoStudio(BuildContext context, StudioVideo video) =>
    Navigator.of(context).push<StudioVideo>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => VideoStudioPage(video: video),
      ),
    );

class VideoStudioPage extends StatefulWidget {
  const VideoStudioPage({super.key, required this.video, this.maker});

  final StudioVideo video;
  final VideoMaker? maker;

  @override
  State<VideoStudioPage> createState() => _VideoStudioPageState();
}

class _VideoStudioPageState extends State<VideoStudioPage> with StudioCanvas<VideoStudioPage> {
  static const _tools = [
    StudioTool.sound,
    StudioTool.crop,
    StudioTool.filters,
    StudioTool.text,
    StudioTool.stickers,
    StudioTool.draw,
    StudioTool.adjust,
    StudioTool.cover,
  ];
  static const _frameCount = 8;

  late final _maker = widget.maker ?? VideoMaker();
  late final _history = StudioHistory(widget.video.edit);
  late final _player = videoAt(widget.video.original.path);
  List<Uint8List> _frames = const [];

  bool _failed = false;
  bool _comparing = false;
  String? _busy;

  /// A finger is on the timeline.
  bool _dragging = false;

  /// Whether it plays when nothing is in the way.
  bool _wanted = true;

  // One jump at a time, always to the latest place asked for.
  Duration? _jump;
  bool _jumping = false;

  Duration get _whole => widget.video.details.length;
  VideoEdit get _value => _history.value;
  bool get _ready => _player.value.isInitialized;

  @override
  PhotoEdit get edit => _value.picture;
  @override
  Size get pictureSize => _player.value.size;
  @override
  void previewEdit(PhotoEdit edit) => _history.preview(_value.copyWith(picture: edit));
  @override
  void commitEdit() => _history.commit();

  @override
  void initState() {
    super.initState();
    countOverlays(widget.video.edit.picture);
    _history.addListener(_edited);
    _open();
    _loadFrames();
  }

  @override
  void dispose() {
    _history.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await _player.initialize();
      if (!mounted) return;
      await _player.setVolume(_value.muted ? 0 : 1);
      if (_value.start > Duration.zero) await _player.seekTo(_value.start);
      if (!mounted) return;
      _player.addListener(_follow);
      setState(() {});
      if (_wanted) unawaited(_player.play());
    } catch (e) {
      debugPrint('Could not open a video: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _loadFrames() async {
    try {
      final frames = await _maker.frames(widget.video.original, [
        for (var i = 0; i < _frameCount; i++) _whole * ((i + 0.5) / _frameCount),
      ]);
      if (mounted) setState(() => _frames = frames);
    } catch (e) {
      // Trimming works without them.
      debugPrint('Could not read frames: $e');
    }
  }

  void _edited() {
    unawaited(_player.setVolume(_value.muted ? 0 : 1));
    setState(() {});
  }

  // --- Playing ---

  /// Goes round the part that is kept.
  void _follow() {
    final now = _player.value;
    if (!mounted) return;
    if (!_dragging && tool != StudioTool.cover && (now.isPlaying || now.isCompleted)) {
      final over = now.position >= _value.end || now.isCompleted;
      final early = now.position < _value.start - const Duration(milliseconds: 300);
      if ((over || early) && !_jumping) {
        _goTo(_value.start);
        if (_wanted && _busy == null) unawaited(_player.play());
      }
    }
    setState(() {});
  }

  Future<void> _goTo(Duration to) async {
    _jump = to;
    if (_jumping) return;
    _jumping = true;
    try {
      while (_jump != null && mounted) {
        final next = _jump!;
        _jump = null;
        await _player.seekTo(next);
      }
    } finally {
      _jumping = false;
    }
  }

  void _play(bool wanted) {
    if (!_ready) return;
    setState(() => _wanted = wanted);
    if (!wanted) {
      unawaited(_player.pause());
      return;
    }
    // Looking for a cover holds it still.
    if (tool == StudioTool.cover) setState(() => tool = null);
    final now = _player.value.position;
    if (now >= _value.end || now < _value.start) _goTo(_value.start);
    unawaited(_player.play());
  }

  void _toggle() => _play(!_player.value.isPlaying);

  void _drag(TimelineHandle handle, Duration to) {
    if (!_ready) return;
    _dragging = true;
    unawaited(_player.pause());
    final details = widget.video.details;
    switch (handle) {
      case TimelineHandle.start:
        _history.preview(_value.startingAt(to, details));
        _goTo(_value.start);
      case TimelineHandle.end:
        _history.preview(_value.endingAt(to, details));
        _goTo(_value.end);
      case TimelineHandle.playhead:
        _seekWithin(to);
    }
  }

  void _seekWithin(Duration to) {
    final edit = _value;
    final at = to < edit.start ? edit.start : (to > edit.end ? edit.end : to);
    if (tool == StudioTool.cover) _history.preview(edit.copyWith(cover: at));
    _goTo(at);
  }

  void _released(TimelineHandle handle) {
    _dragging = false;
    _history.commit();
    if (tool == StudioTool.cover) return;
    // A moment before the new end, to see how it finishes.
    if (handle == TimelineHandle.end) {
      final before = _value.end - const Duration(seconds: 2);
      _goTo(before < _value.start ? _value.start : before);
    }
    if (_wanted) unawaited(_player.play());
  }

  void _choose(StudioTool chosen) {
    if (chosen == StudioTool.sound) {
      HapticFeedback.selectionClick();
      _history.change(_value.copyWith(muted: !_value.muted));
      return;
    }
    final leavingCover = tool == StudioTool.cover;
    chooseTool(chosen);
    if (tool == StudioTool.cover) {
      unawaited(_player.pause());
      _goTo(_value.cover ?? _value.start);
    } else if (leavingCover && _wanted) {
      unawaited(_player.play());
    }
  }

  // --- Leaving ---

  Future<void> _close() async {
    if (_busy != null) return;
    final navigator = Navigator.of(context);
    if (!identical(_value, widget.video.edit)) {
      unawaited(_player.pause());
      final leave = await askToLeave(context);
      if (!mounted) return;
      if (!leave) {
        if (_wanted && tool != StudioTool.cover) unawaited(_player.play());
        return;
      }
    }
    navigator.pop();
  }

  Future<void> _done() async {
    if (_busy != null) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final video = widget.video, edit = _value;
    if (identical(edit, video.edit) && video.canShare) return navigator.pop(video);
    setState(() {
      unpick();
      _busy = 'Making your video';
    });
    await _player.pause();
    try {
      final finished = edit.changes(video.details)
          ? await _maker.make(
              video.original,
              edit,
              size: pictureSize,
              details: video.details,
              onProgress: (done) {
                if (mounted && _busy != null) {
                  setState(() => _busy = 'Making your video, ${(done * 100).clamp(0, 99).round()}%');
                }
              },
            )
          : null;
      if (!mounted) {
        await VideoMaker.discard(finished);
        return;
      }
      if (finished == null && edit.changes(video.details)) {
        setState(() => _busy = null);
        return;
      }
      navigator.pop(
        StudioVideo(
          original: video.original,
          details: video.details,
          edit: edit,
          finished: finished,
        ),
      );
    } catch (e) {
      debugPrint('Could not make a video: $e');
      if (!mounted) return;
      setState(() => _busy = null);
      messenger.showSnackBar(
        const SnackBar(content: Text('Your video could not be made. Please try again.')),
      );
    }
  }

  // --- Building ---

  @override
  Widget build(BuildContext context) => StudioShell(
        busy: _busy,
        onStop: _maker.cancel,
        onClose: _close,
        onDone: _ready ? _done : null,
        actions: historyActions(
          _history,
          comparing: _comparing,
          onCompare: (comparing) => setState(() => _comparing = comparing),
        ),
        menu: [
          ('Start again', () => _history.change(VideoEdit.of(widget.video.details))),
        ],
        preview: _ready ? _video() : _waiting(),
        strip: _ready
            ? VideoTimeline(
                frames: _frames,
                whole: _whole,
                edit: _value,
                position: _player.value.position,
                playing: _player.value.isPlaying,
                onPlay: _toggle,
                onDrag: _drag,
                onRelease: _released,
              )
            : null,
        panel: _ready ? _panel() : null,
        tray: StudioTray(
          children: [
            for (final each in _tools)
              StudioTrayButton(
                icon: each == StudioTool.sound && _value.muted ? MarzIcons.muted : each.icon,
                label: each == StudioTool.sound && _value.muted ? 'Muted' : each.label,
                selected: tool == each,
                onPressed: _ready ? () => _choose(each) : null,
              ),
          ],
        ),
      );

  Widget _waiting() => Center(
        child: _failed
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'This video could not be opened here. Close this to go back.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              )
            : const OrbitLoader(size: 48, color: Colors.white),
      );

  static Widget _coloured(PhotoLook look, Widget child) => look.isUntouched
      ? child
      : ColorFiltered(colorFilter: ColorFilter.matrix(look.mix.matrix), child: child);

  Widget _video() => canvas(
        label: 'Your video',
        onEmptyTap: _toggle,
        builder: (frame) => Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: Transform(
                transform: edit.crop.place(pictureSize, frame).matrix(frame),
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: pictureSize.width,
                  maxWidth: pictureSize.width,
                  minHeight: pictureSize.height,
                  maxHeight: pictureSize.height,
                  child: _coloured(
                    _comparing ? const PhotoLook() : edit.look,
                    VideoPlayer(_player),
                  ),
                ),
              ),
            ),
            ClipRect(
              child: CustomPaint(
                painter: _comparing
                    ? null
                    : _OverPainter(edit: edit, overlays: tool != StudioTool.crop),
              ),
            ),
            CustomPaint(painter: guides(comparing: _comparing)),
          ],
        ),
      );

  Widget? _panel() {
    if (tool == StudioTool.cover) {
      final from = _value.start.inMilliseconds, to = _value.end.inMilliseconds;
      final at = _value.cover ?? _value.start;
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              'Choose the picture people see before it plays.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14),
            ),
          ),
          StudioSlider(
            label: 'Cover',
            value: at.inMilliseconds.toDouble(),
            min: from.toDouble(),
            max: to.toDouble(),
            rest: from.toDouble(),
            read: (value) => clockOf(Duration(milliseconds: value.round())),
            onChanged: (value, {required finished}) {
              _seekWithin(Duration(milliseconds: value.round()));
              if (finished) _history.commit();
            },
          ),
        ],
      );
    }
    return canvasPanel(
      canStraighten: false,
      adjustments: VideoEdit.adjustments,
      sample: (filter) => _frames.isEmpty
          ? const ColoredBox(color: Color(0xFF25302D))
          : _coloured(
              edit.look.filtered(filter),
              Image.memory(
                _frames[_frames.length ~/ 3],
                fit: BoxFit.cover,
                cacheWidth: 160,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF25302D)),
              ),
            ),
    );
  }
}

/// The drawing, text, stickers and dark corners over the video.
class _OverPainter extends CustomPainter {
  const _OverPainter({required this.edit, required this.overlays});

  final PhotoEdit edit;
  final bool overlays;

  @override
  void paint(Canvas canvas, Size size) =>
      PhotoPainter.paintOver(canvas, size, edit, overlays: overlays);

  @override
  bool shouldRepaint(_OverPainter old) =>
      !identical(old.edit, edit) || old.overlays != overlays;
}
