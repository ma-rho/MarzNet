import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/studio_history.dart';
import 'package:myapp/studio/studio_panels.dart';
import 'package:myapp/studio/studio_shell.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';

/// What the photos are for, which decides the tools on offer.
enum PhotoPurpose {
  post(PhotoTool.values),
  story(PhotoTool.values),

  /// Buyers should see the item as it is, so there are no filters or stickers.
  listing([PhotoTool.crop, PhotoTool.adjust, PhotoTool.text, PhotoTool.draw]);

  const PhotoPurpose(this.tools);

  final List<PhotoTool> tools;
}

enum PhotoTool {
  crop('Crop', MarzIcons.crop),
  adjust('Adjust', MarzIcons.adjust),
  filters('Filters', MarzIcons.filter),
  text('Text', MarzIcons.text),
  draw('Draw', MarzIcons.draw),
  stickers('Stickers', MarzIcons.sticker);

  const PhotoTool(this.label, this.icon);

  final String label;
  final MarzIcons icon;
}

/// Opens [photos] in MarzNet Studio. Gives back the finished photos in their
/// new order, or null if they were left as they were.
Future<List<StudioPhoto>?> openPhotoStudio(
  BuildContext context,
  List<StudioPhoto> photos, {
  required PhotoPurpose purpose,
  int start = 0,
}) =>
    Navigator.of(context).push<List<StudioPhoto>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PhotoStudioPage(photos: photos, purpose: purpose, start: start),
      ),
    );

class PhotoStudioPage extends StatefulWidget {
  const PhotoStudioPage({
    super.key,
    required this.photos,
    required this.purpose,
    this.start = 0,
    this.finish = finishPhoto,
  });

  final List<StudioPhoto> photos;
  final PhotoPurpose purpose;
  final int start;

  /// Makes the finished picture.
  final Future<Uint8List> Function(Uint8List original, PhotoEdit edit) finish;

  @override
  State<PhotoStudioPage> createState() => _PhotoStudioPageState();
}

/// One photo while it is being edited. Each has its own undo.
class _Desk {
  _Desk(this.photo) : history = StudioHistory(photo.edit);

  final StudioPhoto photo;
  final StudioHistory<PhotoEdit> history;
  ui.Image? preview;
  bool failed = false;

  void dispose() {
    history.dispose();
    preview?.dispose();
  }
}

class _PhotoStudioPageState extends State<PhotoStudioPage> {
  static const _previewSide = 1600;

  late final List<_Desk> _desks = [for (final photo in widget.photos) _Desk(photo)];
  late _Desk _desk = _desks[widget.start.clamp(0, _desks.length - 1)];
  PhotoPainter? _painter;

  PhotoTool? _tool;
  int? _selected;
  int _nextId = 1;
  bool _comparing = false;
  bool _reordered = false;
  String? _busy;

  Brush _brush = Brush.pen;
  Color _drawColour = AppColors.coral;
  double _drawWidth = 0.014;

  // Where a pinch started.
  PhotoCrop _cropAtStart = const PhotoCrop();
  StudioOverlay? _heldAtStart;
  Offset _touchAtStart = Offset.zero;
  int? _pen;

  StudioHistory<PhotoEdit> get _history => _desk.history;
  PhotoEdit get _edit => _history.value;
  StudioOverlay? get _picked => _edit.overlay(_selected);

  bool get _changed =>
      _reordered || _desks.any((desk) => !identical(desk.history.value, desk.photo.edit));

  @override
  void initState() {
    super.initState();
    for (final desk in _desks) {
      desk.history.addListener(_refresh);
      for (final overlay in desk.photo.edit.overlays) {
        _nextId = math.max(_nextId, overlay.id + 1);
      }
    }
    _open();
  }

  @override
  void dispose() {
    for (final desk in _desks) {
      desk.dispose();
    }
    super.dispose();
  }

  void _refresh() => setState(() {});

  /// Gets the painter and the photos ready, the one on screen first.
  Future<void> _open() async {
    try {
      final painter = await PhotoPainter.load();
      if (mounted) setState(() => _painter = painter);
    } catch (e) {
      debugPrint('Could not start the photo editor: $e');
      if (mounted) setState(() => _desk.failed = true);
      return;
    }
    for (final desk in [_desk, ..._desks.where((desk) => desk != _desk)]) {
      if (!mounted) return;
      if (desk.preview != null) continue;
      try {
        final preview = await readPhoto(desk.photo.original, longest: _previewSide);
        if (!mounted) return preview.dispose();
        setState(() => desk.preview = preview);
      } catch (e) {
        debugPrint('Could not open a photo: $e');
        if (mounted) setState(() => desk.failed = true);
      }
    }
  }

  Size get _photoSize {
    final preview = _desk.preview!;
    return Size(preview.width.toDouble(), preview.height.toDouble());
  }

  // --- Leaving ---

  Future<void> _close() async {
    if (_busy != null) return;
    final navigator = Navigator.of(context);
    if (_changed && !await askToLeave(context)) return;
    if (mounted) navigator.pop();
  }

  Future<void> _done() async {
    if (_busy != null) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _selected = null;
      _busy = 'Finishing';
    });
    final finished = <StudioPhoto>[];
    try {
      for (final (index, desk) in _desks.indexed) {
        if (_desks.length > 1) {
          setState(() => _busy = 'Finishing ${index + 1} of ${_desks.length}');
        }
        // Lets the message show before the phone gets to work.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final photo = desk.photo, edit = desk.history.value;
        final keep = identical(edit, photo.edit);
        finished.add(
          keep
              ? photo
              : StudioPhoto(
                  name: photo.name,
                  original: photo.original,
                  edit: edit,
                  finished: edit.isUntouched ? null : await widget.finish(photo.original, edit),
                ),
        );
        if (!mounted) return;
      }
      navigator.pop(finished);
    } catch (e) {
      debugPrint('Could not finish a photo: $e');
      if (!mounted) return;
      setState(() => _busy = null);
      messenger.showSnackBar(
        const SnackBar(content: Text('Those edits could not be saved. Please try again.')),
      );
    }
  }

  // --- Tools ---

  void _choose(PhotoTool tool) {
    HapticFeedback.selectionClick();
    setState(() {
      _tool = _tool == tool ? null : tool;
      if (_tool != PhotoTool.text && _tool != PhotoTool.stickers) _selected = null;
      if (_tool == PhotoTool.text && _picked is! TextOverlay) _selected = null;
    });
    if (_tool == PhotoTool.text && !_edit.overlays.any((o) => o is TextOverlay)) _write();
  }

  Future<void> _write([TextOverlay? existing]) async {
    final text = await writeText(context, start: existing?.text ?? '');
    if (text == null || !mounted) return;
    if (existing != null) {
      if (text.isEmpty) return _remove();
      return _history.change(_edit.withOverlay(existing.copyWith(text: text)));
    }
    if (text.isEmpty) return;
    final overlay = TextOverlay(id: _nextId++, text: text);
    setState(() => _selected = overlay.id);
    _history.change(_edit.inFront(overlay));
  }

  void _stick({String? emoji, MarzIcons? icon}) {
    HapticFeedback.selectionClick();
    // Not all on top of each other.
    final spread = (_nextId % 5 - 2) * 0.07;
    final overlay = StickerOverlay(
      id: _nextId++,
      emoji: emoji,
      icon: icon,
      at: Offset(0.5 + spread, 0.42 + spread.abs()),
    );
    setState(() => _selected = overlay.id);
    _history.change(_edit.inFront(overlay));
  }

  void _remove() {
    final id = _selected;
    if (id == null) return;
    setState(() => _selected = null);
    _history.change(_edit.withoutOverlay(id));
  }

  void _look(PhotoLook look, {required bool finished}) {
    _history.preview(_edit.copyWith(look: look));
    if (finished) _history.commit();
  }

  void _crop(PhotoCrop crop, {bool finished = true}) {
    _history.preview(_edit.copyWith(crop: crop.settled(_photoSize)));
    if (finished) _history.commit();
  }

  // --- Touching the photo ---

  Offset _share(Offset point, Size frame) =>
      Offset(point.dx / frame.width, point.dy / frame.height);

  void _touch(ScaleStartDetails details, Size frame) {
    _touchAtStart = details.localFocalPoint;
    switch (_tool) {
      case PhotoTool.crop:
        _cropAtStart = _edit.crop;
      case PhotoTool.draw:
        break;
      default:
        // Pinching anywhere works on the one that is picked, as fingers are
        // often bigger than it is.
        final under =
            PhotoPainter.overlayAt(details.localFocalPoint, _edit.overlays, frame);
        _heldAtStart = details.pointerCount > 1 ? (_picked ?? under) : under;
        if (_heldAtStart?.id != _selected) setState(() => _selected = _heldAtStart?.id);
    }
  }

  void _move(ScaleUpdateDetails details, Size frame) {
    switch (_tool) {
      case PhotoTool.crop:
        final moved = details.localFocalPoint - _touchAtStart;
        _history.preview(
          _edit.copyWith(crop: _cropAtStart.moved(moved, details.scale, _photoSize, frame)),
        );
      case PhotoTool.draw:
        break;
      default:
        final held = _heldAtStart;
        if (held == null) return;
        final moved = _share(details.localFocalPoint - _touchAtStart, frame);
        _history.preview(
          _edit.withOverlay(
            held.placed(
              // Its middle stays on the photo, so it can always be found.
              at: Offset(
                (held.at.dx + moved.dx).clamp(0.0, 1.0),
                (held.at.dy + moved.dy).clamp(0.0, 1.0),
              ),
              scale: (held.scale * details.scale).clamp(0.3, 6.0),
              angle: held.angle + details.rotation,
            ),
          ),
        );
    }
  }

  void _letGo() {
    _heldAtStart = null;
    if (_pen == null) _history.commit();
  }

  // Drawing follows the finger itself, as gestures wait to see where a finger
  // is going and would miss dots and the start of each line.
  void _penDown(PointerDownEvent event, Size frame) {
    if (_pen != null) return;
    _pen = event.pointer;
    _history.preview(
      _edit.copyWith(
        strokes: [
          ..._edit.strokes,
          Stroke(
            brush: _brush,
            colour: _drawColour,
            width: _drawWidth,
            points: [_share(event.localPosition, frame)],
          ),
        ],
      ),
    );
  }

  void _penMove(PointerMoveEvent event, Size frame) {
    if (event.pointer != _pen) return;
    final strokes = _edit.strokes;
    _history.preview(
      _edit.copyWith(
        strokes: [
          ...strokes.take(strokes.length - 1),
          strokes.last.through(_share(event.localPosition, frame)),
        ],
      ),
    );
  }

  void _penUp(PointerEvent event) {
    if (event.pointer != _pen) return;
    _pen = null;
    _history.commit();
  }

  void _tap(TapUpDetails details, Size frame) {
    if (_tool == PhotoTool.crop || _tool == PhotoTool.draw) return;
    final under = PhotoPainter.overlayAt(details.localPosition, _edit.overlays, frame);
    // A second tap on words changes them.
    if (under is TextOverlay && under.id == _selected) {
      _write(under);
      return;
    }
    setState(() {
      _selected = under?.id;
      if (under is TextOverlay) _tool = PhotoTool.text;
      if (under is StickerOverlay) _tool = PhotoTool.stickers;
    });
  }

  // --- Building ---

  @override
  Widget build(BuildContext context) {
    final ready = _painter != null && _desk.preview != null;
    return StudioShell(
      busy: _busy,
      onClose: _close,
      onDone: ready ? _done : null,
      actions: [
        StudioAction(
          icon: MarzIcons.undo,
          label: 'Undo',
          onPressed: _history.canUndo ? _history.undo : null,
        ),
        StudioAction(
          icon: MarzIcons.redo,
          label: 'Redo',
          onPressed: _history.canRedo ? _history.redo : null,
        ),
        Semantics(
          button: true,
          label: 'Hold to see it before',
          child: Listener(
            onPointerDown: (_) => setState(() => _comparing = true),
            onPointerUp: (_) => setState(() => _comparing = false),
            onPointerCancel: (_) => setState(() => _comparing = false),
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: MarzIcon(MarzIcons.compare, on: _comparing, size: 23, color: Colors.white),
              ),
            ),
          ),
        ),
      ],
      menu: [
        ('Start again', _edit.isUntouched ? null : () => _history.change(const PhotoEdit())),
      ],
      preview: ready ? _photo() : _waiting(),
      strip: _desks.length > 1 ? _strip() : null,
      panel: ready ? _panel() : null,
      tray: StudioTray(
        children: [
          for (final tool in widget.purpose.tools)
            StudioTrayButton(
              icon: tool.icon,
              label: tool.label,
              selected: _tool == tool,
              onPressed: ready ? () => _choose(tool) : null,
            ),
        ],
      ),
    );
  }

  Widget _waiting() => Center(
        child: _desk.failed
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'This photo could not be opened here. You can still share it as it is.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              )
            : const OrbitLoader(size: 48, color: Colors.white),
      );

  Widget _photo() {
    final preview = _desk.preview!;
    final cropping = _tool == PhotoTool.crop;
    return LayoutBuilder(
      builder: (context, box) {
        final aspect = _edit.crop.aspect(_photoSize);
        final room = box.biggest;
        final frame = room.width / room.height > aspect
            ? Size(room.height * aspect, room.height)
            : Size(room.width, room.width / aspect);
        return Center(
          child: Semantics(
            image: true,
            label: 'Your photo. ${_tool == null ? 'Choose a tool below to change it.' : ''}',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) => _tap(details, frame),
              onScaleStart: (details) => _touch(details, frame),
              onScaleUpdate: (details) => _move(details, frame),
              onScaleEnd: (_) => _letGo(),
              child: Listener(
                onPointerDown:
                    _tool == PhotoTool.draw ? (event) => _penDown(event, frame) : null,
                onPointerMove:
                    _tool == PhotoTool.draw ? (event) => _penMove(event, frame) : null,
                onPointerUp: _penUp,
                onPointerCancel: _penUp,
                child: SizedBox.fromSize(
                  size: frame,
                  child: CustomPaint(
                    isComplex: true,
                    painter: _PreviewPainter(
                      painter: _painter!,
                      photo: preview,
                      edit: _edit,
                      plain: _comparing,
                      overlays: !cropping,
                    ),
                    foregroundPainter: _GuidePainter(
                      grid: cropping && !_comparing,
                      picked: _comparing ? null : _picked,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _strip() => SizedBox(
        height: 64,
        child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          itemCount: _desks.length,
          onReorderStart: (_) => HapticFeedback.mediumImpact(),
          onReorder: (from, to) => setState(() {
            _reordered = true;
            _desks.insert(to > from ? to - 1 : to, _desks.removeAt(from));
          }),
          itemBuilder: (context, index) {
            final desk = _desks[index];
            final open = desk == _desk;
            return Padding(
              key: ObjectKey(desk),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Semantics(
                button: true,
                selected: open,
                label: 'Photo ${index + 1} of ${_desks.length}. Hold to move it.',
                child: GestureDetector(
                  onTap: () => setState(() {
                    _desk = desk;
                    _selected = null;
                  }),
                  child: Container(
                    width: 52,
                    decoration: BoxDecoration(
                      color: const Color(0xFF25302D),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        width: 2,
                        color: open ? AppColors.coral : Colors.transparent,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: desk.preview == null || _painter == null
                        ? null
                        : CustomPaint(
                            painter: _PreviewPainter(
                              painter: _painter!,
                              photo: desk.preview!,
                              edit: desk.history.value,
                              cover: true,
                            ),
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      );

  Widget? _panel() => switch (_tool) {
        null => null,
        PhotoTool.crop => CropPanel(crop: _edit.crop, onChanged: _crop),
        PhotoTool.adjust => AdjustPanel(look: _edit.look, onChanged: _look),
        PhotoTool.filters => FilterPanel(
            look: _edit.look,
            onChanged: _look,
            sample: (filter) => CustomPaint(
              painter: _PreviewPainter(
                painter: _painter!,
                photo: _desk.preview!,
                edit: PhotoEdit(
                  crop: _edit.crop,
                  look: _edit.look.filtered(filter),
                ),
                cover: true,
              ),
            ),
          ),
        PhotoTool.text => TextPanel(
            text: switch (_picked) { final TextOverlay text => text, _ => null },
            onAdd: _write,
            onEdit: () => _write(_picked! as TextOverlay),
            onRemove: _remove,
            onChanged: (text) => _history.change(_edit.withOverlay(text)),
          ),
        PhotoTool.draw => DrawPanel(
            brush: _brush,
            colour: _drawColour,
            width: _drawWidth,
            onBrush: (brush) => setState(() => _brush = brush),
            onColour: (colour) => setState(() {
              _drawColour = colour;
              if (_brush == Brush.eraser) _brush = Brush.pen;
            }),
            onWidth: (width) => setState(() => _drawWidth = width),
          ),
        PhotoTool.stickers => StickerPanel(
            onEmoji: (emoji) => _stick(emoji: emoji),
            onIcon: (icon) => _stick(icon: icon),
            onRemove: _picked == null ? null : _remove,
          ),
      };
}

/// The photo as it will be shared.
class _PreviewPainter extends CustomPainter {
  const _PreviewPainter({
    required this.painter,
    required this.photo,
    required this.edit,
    this.plain = false,
    this.overlays = true,
    this.cover = false,
  });

  final PhotoPainter painter;
  final ui.Image photo;
  final PhotoEdit edit;
  final bool plain;
  final bool overlays;

  /// Fills the space, cutting off what does not fit. For small samples.
  final bool cover;

  @override
  void paint(Canvas canvas, Size size) {
    if (!cover) {
      painter.paint(canvas, size, photo, edit, plain: plain, overlays: overlays);
      return;
    }
    final aspect = edit.crop.aspect(Size(photo.width.toDouble(), photo.height.toDouble()));
    final frame = size.width / size.height > aspect
        ? Size(size.width, size.width / aspect)
        : Size(size.height * aspect, size.height);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..translate((size.width - frame.width) / 2, (size.height - frame.height) / 2);
    painter.paint(canvas, frame, photo, edit);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.photo != photo ||
      !identical(old.edit, edit) ||
      old.plain != plain ||
      old.overlays != overlays;
}

/// Lines that help with editing and are never shared.
class _GuidePainter extends CustomPainter {
  const _GuidePainter({required this.grid, required this.picked});

  final bool grid;
  final StudioOverlay? picked;

  @override
  void paint(Canvas canvas, Size size) {
    if (grid) {
      final line = Paint()..color = const Color(0x99FFFFFF);
      for (final share in const [1 / 3, 2 / 3]) {
        final x = size.width * share, y = size.height * share;
        canvas
          ..drawLine(Offset(x, 0), Offset(x, size.height), line)
          ..drawLine(Offset(0, y), Offset(size.width, y), line);
      }
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white,
      );
    }
    if (picked case final picked?) {
      final room = PhotoPainter.overlaySize(picked, size);
      final box = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: room.width + 12, height: room.height + 12),
        const Radius.circular(8),
      );
      canvas
        ..save()
        ..translate(picked.at.dx * size.width, picked.at.dy * size.height)
        ..rotate(picked.angle)
        ..drawRRect(
          box,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = const Color(0x66000000),
        )
        ..drawRRect(
          box,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = Colors.white,
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_GuidePainter old) => old.grid != grid || old.picked != picked;
}
