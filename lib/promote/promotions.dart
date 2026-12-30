import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/server.dart';

/// What is switched on, and how often promoted things show. It is kept in
/// settings/promotions, and everything is off until that says otherwise.
class PromotionSettings {
  const PromotionSettings({
    this.boostsOn = false,
    this.adsOn = false,
    this.plusOn = false,
    this.every = 8,
    this.adEvery = 12,
  });

  factory PromotionSettings.of(Map<String, dynamic>? stored) {
    int count(String name, int least, int otherwise) => switch (stored?[name]) {
          final int value when value >= least && value <= 100 => value,
          _ => otherwise,
        };
    return PromotionSettings(
      boostsOn: stored?['boostsOn'] == true,
      adsOn: stored?['adsOn'] == true,
      plusOn: stored?['plusOn'] == true,
      every: count('every', 4, 8),
      adEvery: count('adEvery', 6, 12),
    );
  }

  final bool boostsOn;
  final bool adsOn;
  final bool plusOn;

  /// At most one promoted post in this many.
  final int every;

  /// At most one advert in this many.
  final int adEvery;
}

/// A boost that is running now.
typedef Boost = ({String id, String ownerId, String? postId, DateTime endsAt});

/// The mark on a copy of a post that shows because someone promoted it.
const _boostKey = '_boost';

extension Promoted on Map<String, dynamic> {
  /// The boost this shows for, or null for a post in its own right.
  String? get boostId => this[_boostKey] is String ? this[_boostKey] as String : null;
}

/// A promoted profile in a feed. It has no post behind it.
const promotedProfile = 'promoted_profile';

/// Puts [promoted] between the posts of a page: the first after the third one,
/// then at most one in every [every]. [before] is how many posts are above.
///
/// A promoted post never stands next to itself, and nothing is added to a page
/// that is too short to need it.
List<FeedPost> mixIn(
  List<FeedPost> page,
  List<FeedPost> promoted, {
  required int every,
  int before = 0,
}) {
  final waiting = [...promoted];
  final mixed = <FeedPost>[];
  for (final (index, post) in page.indexed) {
    // The same post further up or down would only be noise.
    if (promoted.any((one) => one.id == post.id)) {
      if (waiting.any((one) => one.id == post.id)) mixed.add(post);
      waiting.removeWhere((one) => one.id == post.id);
      continue;
    }
    mixed.add(post);
    if (waiting.isNotEmpty && (before + index) % every == 2) mixed.add(waiting.removeAt(0));
  }
  return mixed;
}

/// Boosts by other people, for the feeds.
class Promotions {
  Promotions._();

  static final Promotions instance = Promotions._();

  final ValueNotifier<PromotionSettings> settings = ValueNotifier(const PromotionSettings());

  Future<void> loadSettings() async {
    try {
      final stored = await FirebaseFirestore.instance.doc('settings/promotions').get();
      settings.value = PromotionSettings.of(stored.data());
    } catch (e) {
      debugPrint('Could not load what is promoted: $e');
    }
  }

  /// Things to show among the posts, those that end first ahead. An empty list
  /// when boosts are off or cannot be read: a feed never waits for them.
  Future<List<FeedPost>> forFeed({String? type, int limit = 10}) async {
    if (!settings.value.boostsOn) return const [];
    try {
      return await _load(type, limit).timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('Could not load boosts: $e');
      return const [];
    }
  }

  Future<List<FeedPost>> _load(String? type, int limit) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final found = await FirebaseFirestore.instance
        .collection('boosts')
        .where('status', isEqualTo: 'running')
        .where('endAt', isGreaterThan: Timestamp.now())
        .orderBy('endAt')
        .limit(40)
        .get();
    final boosts = [
      for (final doc in found.docs)
        if (doc.data()
            case {'ownerId': final String owner, 'endAt': final Timestamp endAt}
            when owner != me && !blockedPeople.value.contains(owner))
          if (type == null || doc.data()['postType'] == type)
            (
              id: doc.id,
              ownerId: owner,
              postId: doc.data()['postId'] as String?,
              endsAt: endAt.toDate(),
            ),
    ]
      // So that the same few do not always come first.
      ..shuffle();
    final shown = await Future.wait([for (final boost in boosts.take(limit)) _show(boost)]);
    return shown.nonNulls.toList();
  }

  static Future<FeedPost?> _show(Boost boost) async {
    final postId = boost.postId;
    if (postId == null) {
      return FeedPost(
        id: 'profile ${boost.ownerId}',
        data: {'type': promotedProfile, 'authorId': boost.ownerId, _boostKey: boost.id},
      );
    }
    try {
      final doc = await FirebaseFirestore.instance.collection('posts').doc(postId).get();
      if (!doc.exists) return null;
      final post = FeedPost(id: doc.id, data: {...doc.data()!, _boostKey: boost.id});
      return post.type == 'product' && !post.isForSale ? null : post;
    } catch (_) {
      // It may have been deleted, or be for followers now.
      return null;
    }
  }

  final Map<String, String> _waiting = {};
  final Set<String> _told = {};
  Timer? _sending;

  /// Notes that a boost was seen, or that someone did something with it. The
  /// server counts each person once.
  void seen(String? boostId, {bool opened = false}) {
    if (boostId == null || FirebaseAuth.instance.currentUser == null) return;
    final what = opened ? 'tap' : 'view';
    if (!_told.add('$boostId $what')) return;
    if (_waiting[boostId] != 'tap') _waiting[boostId] = what;
    // A few at a time, so scrolling does not wake the phone's radio again and again.
    _sending ??= Timer(const Duration(seconds: 5), _send);
  }

  Future<void> _send() async {
    _sending = null;
    final batch = _waiting.entries.take(20).toList();
    if (batch.isEmpty) return;
    for (final one in batch) {
      _waiting.remove(one.key);
    }
    try {
      await Server.promotionSeen([
        for (final MapEntry(:key, :value) in batch) {'id': key, 'what': value},
      ]);
    } catch (e) {
      // Losing a count is better than counting twice or asking for ever.
      debugPrint('Could not count a boost: $e');
    }
    if (_waiting.isNotEmpty) _sending ??= Timer(const Duration(seconds: 5), _send);
  }
}

/// The promoted posts of one feed, and where they go as its pages arrive.
class PromotedMix {
  PromotedMix({this.type, this.load});

  final String? type;
  final Future<List<FeedPost>> Function()? load;

  List<FeedPost> _waiting = const [];
  int _above = 0;

  /// Call this whenever the feed starts from the top.
  Future<void> start() async {
    _above = 0;
    _waiting = await (load?.call() ?? Promotions.instance.forFeed(type: type));
  }

  List<FeedPost> into(List<FeedPost> page) {
    final mixed = mixIn(
      page,
      _waiting,
      every: Promotions.instance.settings.value.every,
      before: _above,
    );
    _above += page.length;
    final used = {for (final post in mixed) post.id};
    _waiting = [for (final post in _waiting) if (!used.contains(post.id)) post];
    return mixed;
  }
}
