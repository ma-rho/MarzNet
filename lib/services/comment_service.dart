import 'package:cloud_firestore/cloud_firestore.dart';

/// One comment, or a reply to one.
class Comment {
  const Comment({
    required this.id,
    required this.authorId,
    required this.text,
    required this.postedAt,
    this.parentId,
    this.mentions = const {},
  });

  factory Comment.of(String id, Map<String, dynamic> data) {
    String text(String field) => data[field] is String ? data[field] as String : '';
    final time = data['timestamp'];
    return Comment(
      id: id,
      authorId: text('authorId'),
      text: text('text'),
      // Still being saved, so it is new.
      postedAt: time is Timestamp ? time.toDate() : DateTime.now(),
      parentId: text('parentId').isEmpty ? null : text('parentId'),
      mentions: mentionsOf(data),
    );
  }

  final String id;
  final String authorId;
  final String text;
  final DateTime postedAt;

  /// The comment this answers. Replies are one level deep.
  final String? parentId;

  /// Who it mentions, by username in lower case.
  final Map<String, String> mentions;
}

/// The people that a post or a comment mentions, who let its author do so.
/// The server finds them, by username in lower case.
Map<String, String> mentionsOf(Map<String, dynamic> data) => {
      if (data['mentions'] case final Map<Object?, Object?> mentions)
        for (final MapEntry(:key, :value) in mentions.entries)
          if (key is String && value is String) key: value,
    };

/// A comment with its replies, oldest reply first. [comment] is null when it
/// was deleted but people had already replied.
typedef CommentThread = ({String id, Comment? comment, List<Comment> replies});

/// Puts replies under what they answer, newest conversation first.
List<CommentThread> threadComments(Iterable<Comment> comments) {
  final sorted = [...comments]..sort((a, b) => b.postedAt.compareTo(a.postedAt));
  final tops = {
    for (final comment in sorted)
      if (comment.parentId == null) comment.id: comment,
  };
  final replies = <String, List<Comment>>{};
  for (final comment in sorted.reversed) {
    if (comment.parentId case final parent?) replies.putIfAbsent(parent, () => []).add(comment);
  }
  return [
    for (final top in tops.values)
      (id: top.id, comment: top, replies: replies.remove(top.id) ?? const []),
    // Whatever is left has lost its comment.
    for (final MapEntry(:key, :value) in replies.entries) (id: key, comment: null, replies: value),
  ];
}

/// Reads and writes the comments on one post.
class CommentService {
  CommentService(String postId)
      : _post = FirebaseFirestore.instance.collection('posts').doc(postId);

  final DocumentReference<Map<String, dynamic>> _post;

  /// The latest comments. The limit keeps a very busy post from costing one
  /// read per comment for everyone who opens it.
  Stream<List<Comment>> latest() => _post
      .collection('comments')
      .orderBy('timestamp', descending: true)
      .limit(200)
      .snapshots()
      .map((found) => [for (final doc in found.docs) Comment.of(doc.id, doc.data())]);

  // The comment and the count must be written together: the security rules
  // reject a count change that has no matching comment.
  Future<void> add(String text, {required String uid, String? parentId}) {
    final comment = _post.collection('comments').doc();
    final batch = FirebaseFirestore.instance.batch()
      ..set(comment, {
        'text': text,
        'authorId': uid,
        'timestamp': FieldValue.serverTimestamp(),
        if (parentId != null) 'parentId': parentId,
      })
      ..update(_post, {'commentCount': FieldValue.increment(1), 'lastCommentId': comment.id});
    return batch.commit();
  }

  Future<void> delete(String commentId) {
    final batch = FirebaseFirestore.instance.batch()
      ..delete(_post.collection('comments').doc(commentId))
      ..update(_post, {'commentCount': FieldValue.increment(-1), 'lastCommentId': commentId});
    return batch.commit();
  }
}
