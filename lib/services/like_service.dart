import 'package:cloud_firestore/cloud_firestore.dart';

/// Adds or takes away [uid]'s like, and returns everyone who likes the post.
Future<List<Object?>> changeLike(String postId, String uid, {required bool like}) {
  final ref = FirebaseFirestore.instance.collection('posts').doc(postId);
  return FirebaseFirestore.instance.runTransaction((transaction) async {
    final stored = await transaction.get(ref);
    if (!stored.exists) throw StateError('This post was deleted.');
    final before = {...?(stored.data()?['likes'] as List?)};
    final after = {...before};
    like ? after.add(uid) : after.remove(uid);
    if (after.length != before.length) {
      transaction.update(ref, {'likes': after.toList(), 'likeCount': after.length});
    }
    return after.toList();
  });
}
