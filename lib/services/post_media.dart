/// One photo or video in a post.
class PostMedia {
  const PostMedia({
    required this.url,
    this.thumb,
    this.width,
    this.height,
    this.seconds,
    this.isVideo = false,
    this.poster,
  });

  /// The photo, or the video file.
  final String url;

  /// A small copy for grids.
  final String? thumb;
  final int? width;
  final int? height;

  /// How long a video is.
  final int? seconds;
  final bool isVideo;

  /// The picture shown before a video plays.
  final String? poster;

  /// Width over height, when it was recorded.
  double? get shape =>
      width == null || height == null || width! <= 0 || height! <= 0 ? null : width! / height!;

  Map<String, dynamic> toMap() => {
        'kind': isVideo ? 'video' : 'photo',
        'url': url,
        if (thumb != null) 'thumb': thumb,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (seconds != null) 'seconds': seconds,
        if (poster != null) 'poster': poster,
      };

  static PostMedia? _fromMap(Object? value) {
    if (value is! Map || value['url'] is! String || (value['url'] as String).isEmpty) return null;
    int? number(String key) => value[key] is num ? (value[key] as num).toInt() : null;
    String? text(String key) => value[key] is String ? value[key] as String : null;
    return PostMedia(
      url: value['url'] as String,
      thumb: text('thumb'),
      width: number('width'),
      height: number('height'),
      seconds: number('seconds'),
      isVideo: value['kind'] == 'video',
      poster: text('poster'),
    );
  }

  /// Everything [post] shows. Older posts hold one photo outside the list.
  static List<PostMedia> of(Map<String, dynamic> post) {
    final list = post['media'];
    if (list is List) {
      final media = [
        for (final item in list)
          if (_fromMap(item) case final media?) media,
      ];
      if (media.isNotEmpty) return media;
    }
    final url = post['type'] == 'product' ? post['productImageUrl'] : post['mediaUrl'];
    return url is String && url.isNotEmpty ? [PostMedia(url: url)] : const [];
  }

  /// The smallest picture that stands for [post] in a grid.
  static String? thumbOf(Map<String, dynamic> post) {
    final media = of(post).firstOrNull;
    if (media == null) return null;
    return media.thumb ?? (media.isVideo ? media.poster : media.url);
  }

  /// Every file [post] keeps in storage, for deleting it.
  static Set<String> filesOf(Map<String, dynamic> post) => {
        for (final field in ['mediaUrl', 'musicUrl', 'productImageUrl'])
          if (post[field] case final String url when url.isNotEmpty) url,
        for (final media in of(post)) ...[
          media.url,
          if (media.thumb != null) media.thumb!,
          if (media.poster != null) media.poster!,
        ],
      };
}
