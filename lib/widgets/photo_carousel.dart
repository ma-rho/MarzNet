import 'package:flutter/material.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/widgets/network_photo.dart';

/// A post's photos. Swipe sideways when there are several.
class PhotoCarousel extends StatefulWidget {
  const PhotoCarousel({super.key, required this.photos, this.semanticLabel});

  final List<PostMedia> photos;
  final String? semanticLabel;

  @override
  State<PhotoCarousel> createState() => _PhotoCarouselState();
}

class _PhotoCarouselState extends State<PhotoCarousel> {
  int _index = 0;

  Widget _photo(int index) => NetworkPhoto(
        url: widget.photos[index].url,
        shape: widget.photos[index].shape,
        semanticLabel: widget.semanticLabel ?? 'Photo',
      );

  @override
  Widget build(BuildContext context) {
    final count = widget.photos.length;
    if (count == 1) return _photo(0);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Stack(
          children: [
            // Every photo takes the first one's shape, so the post keeps still.
            AspectRatio(
              aspectRatio: NetworkPhoto.limit(widget.photos.first.shape ?? 1),
              child: PageView.builder(
                itemCount: count,
                onPageChanged: (index) => setState(() => _index = index),
                itemBuilder: (context, index) => FittedBox(
                  fit: BoxFit.cover,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width: MediaQuery.sizeOf(context).width,
                    child: _photo(index),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xB3000000),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  child: Text(
                    '${_index + 1}/$count',
                    semanticsLabel: 'Photo ${_index + 1} of $count',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < count; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.symmetric(horizontal: 2.5),
                  width: i == _index ? 7 : 5,
                  height: i == _index ? 7 : 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == _index ? scheme.secondary : scheme.outline,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
