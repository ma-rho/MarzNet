import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/studio_canvas.dart';
import 'package:myapp/studio/studio_history.dart';
import 'package:myapp/studio/studio_shell.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';

/// What the photos are for, which decides the tools on offer.
enum PhotoPurpose {
  post(_every),
  story(_every),

  /// Buyers should see the item as it is, so there are no filters or stickers.
  listing([StudioTool.crop, StudioTool.adjust, StudioTool.text, StudioTool.draw]);

  const PhotoPurpose(this.tools);

  static const _every = [
    StudioTool.crop,
    StudioTool.adjust,
    StudioTool.filters,
    StudioTool.text,
    StudioTool.draw,
    StudioTool.stickers,
  ];

  final List<StudioTool> tools;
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

class _PhotoStudioPageState extends State<PhotoStudioPage>
    with StudioCanvas<PhotoStudioPage> {
  static const _previewSide = 1600;

  late final List<_Desk> _desks = [for (final photo in widget.photos) _Desk(photo)];
  late _Desk _desk = _desks[widget.start.clamp(0, _desks.length - 1)];
  PhotoPainter? _painter;

  bool _comparing = false;
  bool _reordered = false;
  String? _busy;

  StudioHistory<PhotoEdit> get _history => _desk.history;

  @override
  PhotoEdit get edit => _history.value;
  @override
  void previewEdit(PhotoEdit edit) => _history.preview(edit);
  @override
  void commitEdit() => _history.commit();

  bool get _changed =>
      _reordered || _desks.any((desk) => !identical(desk.history.value, desk.photo.edit));

  @override
  void initState() {
    super.initState();
    for (final desk in _desks) {
      desk.history.addListener(_refresh);
      countOverlays(desk.photo.edit);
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

  @override
  Size get pictureSize {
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
      unpick();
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

  // --- Building ---

  @override
  Widget build(BuildContext context) {
    final ready = _painter != null && _desk.preview != null;
    return StudioShell(
      busy: _busy,
      onClose: _close,
      onDone: ready ? _done : null,
      actions: historyActions(
        _history,
        comparing: _comparing,
        onCompare: (comparing) => setState(() => _comparing = comparing),
      ),
      menu: [
        ('Start again', edit.isUntouched ? null : () => _history.change(const PhotoEdit())),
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
              selected: this.tool == tool,
              onPressed: ready ? () => chooseTool(tool) : null,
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

  Widget _photo() => canvas(
        label: 'Your photo',
        builder: (_) => CustomPaint(
          isComplex: true,
          painter: _PreviewPainter(
            painter: _painter!,
            photo: _desk.preview!,
            edit: edit,
            plain: _comparing,
            overlays: tool != StudioTool.crop,
          ),
          foregroundPainter: guides(comparing: _comparing),
        ),
      );

  Widget _strip() => SizedBox(
        height: 64,
        child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          itemCount: _desks.length,
          onReorderStart: (_) => HapticFeedback.mediumImpact(),
          onReorderItem: (from, to) => setState(() {
            _reordered = true;
            _desks.insert(to, _desks.removeAt(from));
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
                    unpick();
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

  Widget? _panel() => canvasPanel(
        sample: (filter) => CustomPaint(
          painter: _PreviewPainter(
            painter: _painter!,
            photo: _desk.preview!,
            edit: PhotoEdit(crop: edit.crop, look: edit.look.filtered(filter)),
            cover: true,
          ),
        ),
      );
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
