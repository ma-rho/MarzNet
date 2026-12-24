import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';

/// A photo at its own shape, across the full width.
///
/// Very tall or wide photos are cropped a little, so one post never takes more
/// than the screen. Photos are decoded at the size shown, to save memory.
class NetworkPhoto extends StatefulWidget {
  const NetworkPhoto({super.key, required this.url, this.semanticLabel, this.shape});

  final String url;
  final String? semanticLabel;

  /// Width over height, when it is known before the photo arrives.
  final double? shape;

  /// The tallest and widest a post gets.
  static double limit(double shape) => shape.clamp(0.8, 1.91).toDouble();

  @override
  State<NetworkPhoto> createState() => _NetworkPhotoState();
}

class _NetworkPhotoState extends State<NetworkPhoto> {
  // Remembered, so scrolling back does not make the feed jump.
  static final Map<String, double> _shapes = {};

  ImageProvider? _photo;
  ImageStream? _stream;
  late final _listener = ImageStreamListener((info, _) {
    final shape = NetworkPhoto.limit(info.image.width / info.image.height);
    info.dispose();
    if (widget.shape != null || _shapes[widget.url] == shape) return;
    _shapes[widget.url] = shape;
    if (mounted) setState(() {});
  }, onError: (_, __) {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(NetworkPhoto old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _load();
  }

  void _load() {
    final width = MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);
    _photo = networkPhoto(widget.url, width: width.round().clamp(1, 1600));
    _stream?.removeListener(_listener);
    _stream = _photo!.resolve(createLocalImageConfiguration(context))..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: widget.shape != null
          ? NetworkPhoto.limit(widget.shape!)
          : _shapes[widget.url] ?? 1,
      child: ColoredBox(
        color: scheme.surfaceContainer,
        child: Image(
          image: _photo!,
          fit: BoxFit.cover,
          semanticLabel: widget.semanticLabel,
          frameBuilder: (context, child, frame, immediate) => immediate
              ? child
              : AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 180),
                  child: child,
                ),
          errorBuilder: (_, __, ___) => Center(
            child: Text(
              'This picture could not be loaded',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}
