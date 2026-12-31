import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/swipe_away.dart';
import 'package:myapp/widgets/tag_layer.dart';

/// Opens [photos] full screen at [start]. Gives back the one last looked at.
Future<int> openPhotos(
  BuildContext context,
  List<PostMedia> photos, {
  int start = 0,
  List<TagSpot> spots = const [],
}) async {
  final last = await Navigator.of(context).push(
    PageRouteBuilder<int>(
      fullscreenDialog: true,
      transitionDuration: const Duration(milliseconds: 180),
      reverseTransitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (_, __, ___) => PhotoViewerPage(photos: photos, start: start, spots: spots),
      transitionsBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
  return last ?? start;
}

/// Photos on their own. Pinch or double-tap to zoom, drag to look around,
/// swipe sideways for the next and down to close. One photo on its own also
/// closes with a swipe to the left.
class PhotoViewerPage extends StatefulWidget {
  const PhotoViewerPage({
    super.key,
    required this.photos,
    this.start = 0,
    this.spots = const [],
  });

  final List<PostMedia> photos;
  final int start;

  /// Tags that sit on them.
  final List<TagSpot> spots;

  @override
  State<PhotoViewerPage> createState() => _PhotoViewerPageState();
}

class _PhotoViewerPageState extends State<PhotoViewerPage> {
  late final _pages = PageController(initialPage: widget.start);
  late int _index = widget.start;
  bool _zoomed = false;
  int _fingers = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop(_index);

  void _count(int change) {
    final before = _fingers;
    _fingers = (_fingers + change).clamp(0, 10);
    // Two fingers are zooming, so the page must not turn under them.
    if ((before > 1) != (_fingers > 1)) setState(() {});
  }

  Widget _photo(int index) {
    final spots = [for (final spot in widget.spots) if (spot.media == index) spot];
    final photo = _zoomable(index);
    if (spots.isEmpty) return photo;
    return Stack(
      fit: StackFit.expand,
      children: [
        photo,
        // They make way while someone looks closer.
        if (!_zoomed && _fingers < 2)
          TagLayer(
            spots: spots,
            place: (space) => pictureIn(widget.photos[index].shape, space, BoxFit.contain),
          ),
      ],
    );
  }

  Widget _zoomable(int index) => _ZoomablePhoto(
        key: ValueKey(index),
        photo: widget.photos[index],
        label: widget.photos.length > 1 ? 'Photo ${index + 1} of ${widget.photos.length}' : 'Photo',
        onZoomed: (zoomed) {
          if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
        },
      );

  @override
  Widget build(BuildContext context) {
    final several = widget.photos.length > 1;
    // Always dark: the photo is the screen.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Around the pages, so it works while one is still sliding.
              GestureDetector(
                onVerticalDragEnd: _zoomed
                    ? null
                    : (details) {
                        if ((details.primaryVelocity ?? 0) > 300) _close();
                      },
                child: Listener(
                  onPointerDown: (_) => _count(1),
                  onPointerUp: (_) => _count(-1),
                  onPointerCancel: (_) => _count(-1),
                  child: !several
                      ? SwipeAway(
                          enabled: !_zoomed && _fingers < 2,
                          onClose: _close,
                          child: _photo(0),
                        )
                      : PageView.builder(
                    controller: _pages,
                    physics: _zoomed || _fingers > 1 ? const NeverScrollableScrollPhysics() : null,
                    itemCount: widget.photos.length,
                    onPageChanged: (index) => setState(() => _index = index),
                    itemBuilder: (context, index) => _photo(index),
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Row(
                    children: [
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Close photo',
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0x80000000),
                          foregroundColor: Colors.white,
                        ),
                        icon: const MarzIcon(MarzIcons.close, size: 20),
                        onPressed: _close,
                      ),
                      const Spacer(),
                      if (several)
                        ExcludeSemantics(
                          child: Container(
                            margin: const EdgeInsets.only(right: 12),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0x80000000),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${_index + 1}/${widget.photos.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto({
    super.key,
    required this.photo,
    required this.label,
    required this.onZoomed,
  });

  final PostMedia photo;
  final String label;
  final ValueChanged<bool> onZoomed;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> with SingleTickerProviderStateMixin {
  static const _doubleTapZoom = 2.5;

  late final _place = TransformationController()..addListener(_noteZoom);
  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(() => _place.value = _path.transform(Curves.easeOut.transform(_glide.value)));
  Matrix4Tween _path = Matrix4Tween();
  Offset _tappedAt = Offset.zero;
  bool _zoomed = false;

  @override
  void dispose() {
    _glide.dispose();
    _place.dispose();
    super.dispose();
  }

  void _noteZoom() {
    final zoomed = _place.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
    widget.onZoomed(zoomed);
  }

  void _toggleZoom() {
    final end = Matrix4.identity();
    if (!_zoomed) {
      // The place that was tapped stays under the finger.
      final move = _tappedAt * (1 - _doubleTapZoom);
      end
        ..translateByDouble(move.dx, move.dy, 0, 1)
        ..scaleByDouble(_doubleTapZoom, _doubleTapZoom, 1, 1);
    }
    _path = Matrix4Tween(begin: _place.value, end: end);
    _glide.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onDoubleTapDown: (details) => _tappedAt = details.localPosition,
        onDoubleTap: _toggleZoom,
        child: InteractiveViewer(
          transformationController: _place,
          minScale: 1,
          maxScale: 5,
          panEnabled: _zoomed,
          onInteractionStart: (_) => _glide.stop(),
          child: SizedBox.expand(
            child: Image(
              // Full size, so it is sharp up close. It is already on the
              // phone, so this downloads nothing.
              image: networkPhoto(widget.photo.url),
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              semanticLabel: widget.label,
              frameBuilder: (_, child, frame, immediate) => frame == null && !immediate
                  ? const Center(child: OrbitLoader(size: 44, color: Colors.white))
                  : child,
              errorBuilder: (_, __, ___) => const Center(
                child: Text(
                  'This picture could not be loaded',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      );
}
