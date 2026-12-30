import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/reads_service.dart';

/// Something MarzNet's server told this person, such as a new sign-in.
class AccountMessage {
  const AccountMessage({
    required this.title,
    required this.body,
    required this.sentAt,
    this.orderId,
    this.postId,
    this.asksToFollow = false,
    this.isReview = false,
    this.isBoost = false,
  });

  factory AccountMessage.read(Map<String, dynamic> data) => AccountMessage(
        title: data['title'] is String ? data['title'] as String : 'MarzNet',
        body: data['body'] is String ? data['body'] as String : '',
        sentAt: switch (data['createdAt']) {
          final Timestamp time => time.toDate(),
          _ => DateTime.now(),
        },
        orderId: data['orderId'] is String ? data['orderId'] as String : null,
        postId: data['postId'] is String ? data['postId'] as String : null,
        asksToFollow: data['kind'] == 'follow',
        isReview: data['kind'] == 'review',
        isBoost: data['kind'] == 'boost',
      );

  final String title;
  final String body;
  final DateTime sentAt;

  /// What it is about, if that is an order.
  final String? orderId;
  final String? postId;

  /// Someone would like to follow this private account.
  final bool asksToFollow;

  /// Someone left them a review.
  final bool isReview;

  /// One of their boosts has finished.
  final bool isBoost;
}

typedef ActivityComment = ({FeedPost post, String authorId, String text, DateTime postedAt});

/// Comments, likes and followers, read from what is already stored.
///
/// Likes and follows carry no date, so only comments and MarzNet's own messages
/// can be marked as new.
class ActivityService extends ChangeNotifier {
  ActivityService._() {
    ReadsService.instance.addListener(_checkForNew);
  }

  static final ActivityService instance = ActivityService._();

  String? _uid;
  List<ActivityComment> comments = const [];

  /// The person's posts that others like, newest first.
  List<FeedPost> liked = const [];
  List<AccountMessage> messages = const [];
  List<String> followers = const [];
  bool loading = false;
  bool failed = false;
  bool loaded = false;

  /// Shows the dot on the Activity tab.
  final ValueNotifier<bool> hasNew = ValueNotifier(false);

  Future<void> load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || loading) return;
    if (uid != _uid) {
      comments = const [];
      liked = const [];
      messages = const [];
      followers = const [];
      loaded = false;
    }
    _uid = uid;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      final (posts, people, told) = await (
        MergedPager(postsBy([uid], whole: {uid}), pageSize: 30, keep: (post) => !post.isStory).next(),
        FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('followers')
            .limit(50)
            .get(),
        FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('notifications')
            .orderBy('createdAt', descending: true)
            .limit(20)
            .get(),
      ).wait;
      final discussed = [for (final post in posts) if (post.comments > 0) post].take(12);
      final found = await Future.wait([for (final post in discussed) _commentsOn(post, uid)]);
      if (FirebaseAuth.instance.currentUser?.uid != uid) {
        loading = false;
        return;
      }
      comments = [for (final list in found) ...list]
        ..sort((a, b) => b.postedAt.compareTo(a.postedAt));
      liked = [for (final post in posts) if (post.likes.any((liker) => liker != uid)) post];
      followers = [for (final person in people.docs) person.id];
      messages = [for (final message in told.docs) AccountMessage.read(message.data())];
      loaded = true;
    } catch (e) {
      debugPrint('Could not load activity: $e');
      failed = true;
    }
    loading = false;
    _checkForNew();
    notifyListeners();
  }

  Future<List<ActivityComment>> _commentsOn(FeedPost post, String uid) async {
    final found = await FirebaseFirestore.instance
        .collection('posts')
        .doc(post.id)
        .collection('comments')
        .orderBy('timestamp', descending: true)
        .limit(5)
        .get();
    return [
      for (final doc in found.docs)
        if (doc.data() case {'authorId': final String author, 'text': final String text}
            when author != uid)
          (
            post: post,
            authorId: author,
            text: text,
            postedAt: (doc.data()['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now(),
          ),
    ];
  }

  bool isNew(ActivityComment comment) => _since(comment.postedAt);
  bool isNewMessage(AccountMessage message) => _since(message.sentAt);

  bool _since(DateTime time) {
    final seen = ReadsService.instance.activitySeenAt;
    return seen == null || time.isAfter(seen);
  }

  void _checkForNew() {
    hasNew.value = ReadsService.instance.loaded &&
        loaded &&
        (comments.any(isNew) || messages.any(isNewMessage));
  }
}
