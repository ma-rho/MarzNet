import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/studio_panels.dart';
import 'package:myapp/widgets/marz_icon.dart';

enum StudioTool {
  crop('Crop', MarzIcons.crop),
  adjust('Adjust', MarzIcons.adjust),
  filters('Filters', MarzIcons.filter),
  text('Text', MarzIcons.text),
  draw('Draw', MarzIcons.draw),
  stickers('Stickers', MarzIcons.sticker),

  // Only for videos.
  sound('Sound', MarzIcons.sound),
  cover('Cover', MarzIcons.photo);

  const StudioTool(this.label, this.icon);

  final String label;
  final MarzIcons icon;
}

/// Cropping, colour, drawing, text and stickers. They work the same way in
/// every editor, whether what is underneath is a photo or a video.
mixin StudioCanvas<T extends StatefulWidget> on State<T> {
  StudioTool? tool;
  int? _selected;
  int _nextId = 1;

  Brush _brush = Brush.pen;
  Color _drawColour = AppColors.coral;
  double _drawWidth = 0.014;

  // Where a pinch started.
  PhotoCrop _cropAtStart = const PhotoCrop();
  StudioOverlay? _heldAtStart;
  Offset _touchAtStart = Offset.zero;
  int? _pen;

  /// What has been done so far.
  PhotoEdit get edit;

  /// The size of the photo or video before it is cropped.
  Size get pictureSize;

  /// Shows [edit] while a finger is still moving.
  void previewEdit(PhotoEdit edit);

  /// Makes what is shown one step.
  void commitEdit();

  void changeEdit(PhotoEdit edit) {
    previewEdit(edit);
    commitEdit();
  }

  StudioOverlay? get picked => edit.overlay(_selected);

  void unpick() => _selected = null;

  /// Keeps new text and stickers apart from those in [edit].
  void countOverlays(PhotoEdit edit) {
    for (final overlay in edit.overlays) {
      _nextId = math.max(_nextId, overlay.id + 1);
    }
  }

  // --- Tools ---

  void chooseTool(StudioTool chosen) {
    HapticFeedback.selectionClick();
    setState(() {
      tool = tool == chosen ? null : chosen;
      if (tool != StudioTool.text && tool != StudioTool.stickers) _selected = null;
      if (tool == StudioTool.text && picked is! TextOverlay) _selected = null;
    });
    if (tool == StudioTool.text && !edit.overlays.any((o) => o is TextOverlay)) _write();
  }

  Future<void> _write([TextOverlay? existing]) async {
    final text = await writeText(context, start: existing?.text ?? '');
    if (text == null || !mounted) return;
    if (existing != null) {
      if (text.isEmpty) return _remove();
      return changeEdit(edit.withOverlay(existing.copyWith(text: text)));
    }
    if (text.isEmpty) return;
    final overlay = TextOverlay(id: _nextId++, text: text);
    setState(() => _selected = overlay.id);
    changeEdit(edit.inFront(overlay));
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
    changeEdit(edit.inFront(overlay));
  }

  void _remove() {
    final id = _selected;
    if (id == null) return;
    setState(() => _selected = null);
    changeEdit(edit.withoutOverlay(id));
  }

  void _look(PhotoLook look, {required bool finished}) {
    previewEdit(edit.copyWith(look: look));
    if (finished) commitEdit();
  }

  void _crop(PhotoCrop crop, {bool finished = true}) {
    previewEdit(edit.copyWith(crop: crop.settled(pictureSize)));
    if (finished) commitEdit();
  }

  // --- Touching the picture ---

  Offset _share(Offset point, Size frame) =>
      Offset(point.dx / frame.width, point.dy / frame.height);

  void _touch(ScaleStartDetails details, Size frame) {
    _touchAtStart = details.localFocalPoint;
    switch (tool) {
      case StudioTool.crop:
        _cropAtStart = edit.crop;
      case StudioTool.draw:
        break;
      default:
        // Pinching anywhere works on the one that is picked, as fingers are
        // often bigger than it is.
        final under = PhotoPainter.overlayAt(details.localFocalPoint, edit.overlays, frame);
        _heldAtStart = details.pointerCount > 1 ? (picked ?? under) : under;
        if (_heldAtStart?.id != _selected) setState(() => _selected = _heldAtStart?.id);
    }
  }

  void _move(ScaleUpdateDetails details, Size frame) {
    switch (tool) {
      case StudioTool.crop:
        final moved = details.localFocalPoint - _touchAtStart;
        previewEdit(
          edit.copyWith(crop: _cropAtStart.moved(moved, details.scale, pictureSize, frame)),
        );
      case StudioTool.draw:
        break;
      default:
        final held = _heldAtStart;
        if (held == null) return;
        final moved = _share(details.localFocalPoint - _touchAtStart, frame);
        previewEdit(
          edit.withOverlay(
            held.placed(
              // Its middle stays on the picture, so it can always be found.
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
    if (_pen == null) commitEdit();
  }

  // Drawing follows the finger itself, as gestures wait to see where a finger
  // is going and would miss dots and the start of each line.
  void _penDown(PointerDownEvent event, Size frame) {
    if (_pen != null) return;
    _pen = event.pointer;
    previewEdit(
      edit.copyWith(
        strokes: [
          ...edit.strokes,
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
    final strokes = edit.strokes;
    previewEdit(
      edit.copyWith(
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
    commitEdit();
  }

  void _tap(TapUpDetails details, Size frame, VoidCallback? onEmpty) {
    if (tool == StudioTool.crop || tool == StudioTool.draw) return;
    final under = PhotoPainter.overlayAt(details.localPosition, edit.overlays, frame);
    // A second tap on words changes them.
    if (under is TextOverlay && under.id == _selected) {
      _write(under);
      return;
    }
    if (under == null && _selected == null) onEmpty?.call();
    setState(() {
      _selected = under?.id;
      if (under is TextOverlay) tool = StudioTool.text;
      if (under is StickerOverlay) tool = StudioTool.stickers;
    });
  }

  // --- Building ---

  /// Fits the picture into the space there is, and lets fingers work on it.
  Widget canvas({
    required String label,
    required Widget Function(Size frame) builder,
    VoidCallback? onEmptyTap,
  }) =>
      LayoutBuilder(
        builder: (context, box) {
          final aspect = edit.crop.aspect(pictureSize);
          final room = box.biggest;
          final frame = room.width / room.height > aspect
              ? Size(room.height * aspect, room.height)
              : Size(room.width, room.width / aspect);
          final drawing = tool == StudioTool.draw;
          return Center(
            child: Semantics(
              image: true,
              label: '$label. ${tool == null ? 'Choose a tool below to change it.' : ''}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _tap(details, frame, onEmptyTap),
                onScaleStart: (details) => _touch(details, frame),
                onScaleUpdate: (details) => _move(details, frame),
                onScaleEnd: (_) => _letGo(),
                child: Listener(
                  onPointerDown: drawing ? (event) => _penDown(event, frame) : null,
                  onPointerMove: drawing ? (event) => _penMove(event, frame) : null,
                  onPointerUp: _penUp,
                  onPointerCancel: _penUp,
                  child: SizedBox.fromSize(size: frame, child: builder(frame)),
                ),
              ),
            ),
          );
        },
      );

  /// The lines that show what is being worked on.
  CustomPainter guides({required bool comparing}) => _GuidePainter(
        grid: tool == StudioTool.crop && !comparing,
        picked: comparing ? null : picked,
      );

  /// The options of the open tool, or null when it has none here.
  Widget? canvasPanel({
    required Widget Function(PhotoFilter filter) sample,
    bool canStraighten = true,
    List<Adjustment> adjustments = Adjustment.values,
  }) =>
      switch (tool) {
        StudioTool.crop =>
          CropPanel(crop: edit.crop, onChanged: _crop, canStraighten: canStraighten),
        StudioTool.adjust => AdjustPanel(look: edit.look, onChanged: _look, kinds: adjustments),
        StudioTool.filters => FilterPanel(look: edit.look, onChanged: _look, sample: sample),
        StudioTool.text => TextPanel(
            text: switch (picked) { final TextOverlay text => text, _ => null },
            onAdd: _write,
            onEdit: () => _write(picked! as TextOverlay),
            onRemove: _remove,
            onChanged: (text) => changeEdit(edit.withOverlay(text)),
          ),
        StudioTool.draw => DrawPanel(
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
        StudioTool.stickers => StickerPanel(
            onEmoji: (emoji) => _stick(emoji: emoji),
            onIcon: (icon) => _stick(icon: icon),
            onRemove: picked == null ? null : _remove,
          ),
        _ => null,
      };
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
