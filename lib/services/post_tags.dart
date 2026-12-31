import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';

/// The limits in firestore.rules and functions/src/post-tags.ts.
const mostTaggedPeople = 10;
const mostTaggedItems = 5;
const mostSpots = 40;

List<String> _ids(Object? value) => value is List
    ? {for (final id in value) if (id is String && id.isNotEmpty) id}.toList()
    : const [];

/// The people a post is with.
List<String> taggedPeople(Map<String, dynamic> post) => _ids(post['taggedPeople']);

/// The items a post shows: the author's own first, which older posts have too.
List<String> taggedItems(Map<String, dynamic> post) => {
      if (post['productId'] case final String id when id.isNotEmpty) id,
      ..._ids(post['taggedItems']),
    }.toList();

/// Where a tag sits on a photo or video. [x] and [y] are shares of the picture
/// itself, so it stays put on any screen.
class TagSpot {
  const TagSpot({
    required this.id,
    required this.isPerson,
    this.media = 0,
    this.x = 0.5,
    this.y = 0.5,
    this.from,
    this.to,
  });

  final String id;
  final bool isPerson;

  /// Which photo, counted from 0.
  final int media;
  final double x;
  final double y;

  /// When it shows in a video. Null is from the start, or to the end.
  final Duration? from;
  final Duration? to;

  bool isShown(Duration? at) =>
      at == null || ((from == null || at >= from!) && (to == null || at <= to!));

  TagSpot moved({double? x, double? y, int? media}) => TagSpot(
        id: id,
        isPerson: isPerson,
        media: media ?? this.media,
        x: (x ?? this.x).clamp(0, 1).toDouble(),
        y: (y ?? this.y).clamp(0, 1).toDouble(),
        from: from,
        to: to,
      );

  TagSpot timed(Duration? from, Duration? to) =>
      TagSpot(id: id, isPerson: isPerson, media: media, x: x, y: y, from: from, to: to);

  Map<String, dynamic> toMap() => {
        'kind': isPerson ? 'person' : 'item',
        'id': id,
        'media': media,
        // Three places are finer than any screen.
        'x': (x * 1000).round() / 1000,
        'y': (y * 1000).round() / 1000,
        if (from != null) 'from': from!.inMilliseconds,
        if (to != null) 'to': to!.inMilliseconds,
      };

  static TagSpot? _of(Object? value) {
    if (value case {
      'kind': 'person' || 'item',
      'id': final String id,
      'media': final int media,
      'x': final num x,
      'y': final num y,
    } when x >= 0 && x <= 1 && y >= 0 && y <= 1) {
      Duration? time(Object? ms) => ms is num ? Duration(milliseconds: ms.round()) : null;
      return TagSpot(
        id: id,
        isPerson: value['kind'] == 'person',
        media: media,
        x: x.toDouble(),
        y: y.toDouble(),
        from: time(value['from']),
        to: time(value['to']),
      );
    }
    return null;
  }
}

/// Where the tags of a post sit. One whose tag was taken off is left out.
List<TagSpot> tagSpots(Map<String, dynamic> post) {
  final spots = post['spots'];
  if (spots is! List) return const [];
  final people = taggedPeople(post), items = taggedItems(post);
  return [
    for (final spot in spots.map(TagSpot._of).nonNulls)
      if ((spot.isPerson ? people : items).contains(spot.id)) spot,
  ];
}

/// Whether people can comment. Items for sale always take comments, so buyers
/// can ask and warn each other in the open.
bool commentsAreOff(Map<String, dynamic> post) =>
    post['type'] != 'product' && post['commentsOff'] == true;

/// Who and what a new post is about, and what others can do with it.
class PostTags {
  const PostTags({
    this.people = const {},
    this.items = const [],
    this.spots = const [],
    this.commentsOff = false,
    this.reuseOff = false,
  });

  final Map<String, Person> people;
  final List<FeedPost> items;

  /// Where some of them sit on the photos or the video.
  final List<TagSpot> spots;
  final bool commentsOff;

  /// Whether others are kept from using a video's own sound.
  final bool reuseOff;

  bool get isEmpty => people.isEmpty && items.isEmpty;

  PostTags copyWith({
    Map<String, Person>? people,
    List<FeedPost>? items,
    List<TagSpot>? spots,
    bool? commentsOff,
    bool? reuseOff,
  }) =>
      PostTags(
        people: people ?? this.people,
        items: items ?? this.items,
        spots: spots ?? this.spots,
        commentsOff: commentsOff ?? this.commentsOff,
        reuseOff: reuseOff ?? this.reuseOff,
      );

  bool _has(TagSpot spot) =>
      spot.isPerson ? people.containsKey(spot.id) : items.any((item) => item.id == spot.id);

  /// The places that still have a tag, on the first [count] photos.
  List<TagSpot> spotsOn(int count) =>
      [for (final spot in spots) if (spot.media < count && _has(spot)) spot];

  /// A photo was taken out, so the ones after it move up.
  PostTags withoutPhoto(int index) => copyWith(
        spots: [
          for (final spot in spots)
            if (spot.media != index)
              spot.media > index ? spot.moved(media: spot.media - 1) : spot,
        ],
      );

  /// What the post holds, for [uid]. One of their own items is the main one,
  /// which the post shows as a card.
  Map<String, dynamic> toMap(String uid) {
    final own = items.where((item) => item.authorId == uid).firstOrNull;
    final others = [for (final item in items) if (item.id != own?.id) item.id];
    return {
      if (own != null) 'productId': own.id,
      if (others.isNotEmpty) 'taggedItems': others,
      if (people.isNotEmpty) 'taggedPeople': people.keys.toList(),
      if (spots.where(_has) case final placed when placed.isNotEmpty)
        'spots': [for (final spot in placed.take(mostSpots)) spot.toMap()],
      if (commentsOff) 'commentsOff': true,
      if (reuseOff) 'reuseOff': true,
    };
  }
}
