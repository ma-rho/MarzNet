import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';

/// The limits in firestore.rules and functions/src/post-tags.ts.
const mostTaggedPeople = 10;
const mostTaggedItems = 5;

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

/// Whether people can comment. Items for sale always take comments, so buyers
/// can ask and warn each other in the open.
bool commentsAreOff(Map<String, dynamic> post) =>
    post['type'] != 'product' && post['commentsOff'] == true;

/// Who and what a new post is about, and what others can do with it.
class PostTags {
  const PostTags({this.people = const {}, this.items = const [], this.commentsOff = false, this.reuseOff = false});

  final Map<String, Person> people;
  final List<FeedPost> items;
  final bool commentsOff;

  /// Whether others are kept from using a video's own sound.
  final bool reuseOff;

  bool get isEmpty => people.isEmpty && items.isEmpty;

  PostTags copyWith({
    Map<String, Person>? people,
    List<FeedPost>? items,
    bool? commentsOff,
    bool? reuseOff,
  }) =>
      PostTags(
        people: people ?? this.people,
        items: items ?? this.items,
        commentsOff: commentsOff ?? this.commentsOff,
        reuseOff: reuseOff ?? this.reuseOff,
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
      if (commentsOff) 'commentsOff': true,
      if (reuseOff) 'reuseOff': true,
    };
  }
}
