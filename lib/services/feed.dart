import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/price.dart';

/// A post as a feed holds it.
class FeedPost {
  const FeedPost({required this.id, required this.data, this.cursor});

  factory FeedPost.of(DocumentSnapshot<Map<String, dynamic>> doc) =>
      FeedPost(id: doc.id, data: doc.data() ?? const {}, cursor: doc);

  final String id;
  final Map<String, dynamic> data;

  /// Where the next page starts.
  final DocumentSnapshot<Map<String, dynamic>>? cursor;

  String get authorId => _text('authorId');
  String get type => _text('type');
  List<dynamic> get likes => data['likes'] is List ? data['likes'] as List : const [];
  int get comments => data['commentCount'] is num ? (data['commentCount'] as num).toInt() : 0;

  DateTime get postedAt {
    final time = data['timestamp'];
    // Still being saved, so it is new.
    return time is Timestamp ? time.toDate() : DateTime.now();
  }

  bool get isStory => type == 'story';
  bool get isMusic => type == 'music';
  bool get isVideo => type == 'video';
  /// It has a price, and has not been sold or paused.
  bool get isForSale => Price.of(data) != null && !isSold && !isPaused;
  bool get isSold => type == 'product' && data['status'] == 'sold';
  bool get isPaused => type == 'product' && data['status'] == 'paused';
  bool get isPhoto => type == 'main_post' && postImageUrl(data) != null;

  bool matches(String query) {
    final words = query.toLowerCase().trim();
    return words.isEmpty ||
        [for (final field in ['caption', 'title', 'artist', 'productName', 'description']) _text(field)]
            .any((text) => text.toLowerCase().contains(words));
  }

  String _text(String field) => data[field] is String ? data[field] as String : '';
}

/// Loads posts after [after], newest first. Fewer than [limit] means the end.
typedef PostSource = Future<List<FeedPost>> Function(FeedPost? after, int limit);

PostSource _query(Query<Map<String, dynamic>> query) => (after, limit) async {
      var page = query.orderBy('timestamp', descending: true).limit(limit);
      if (after?.cursor != null) page = page.startAfterDocument(after!.cursor!);
      return [for (final doc in (await page.get()).docs) FeedPost.of(doc)];
    };

Query<Map<String, dynamic>> get _posts => FirebaseFirestore.instance.collection('posts');

/// Posts that anyone may see. The security rules refuse a search that could
/// find the posts of a private account, so it has to say this itself.
Query<Map<String, dynamic>> _public(Query<Map<String, dynamic>> query) =>
    query.where('audience', isEqualTo: 'everyone');

/// Everyone's posts.
List<PostSource> everyone() => [_query(_public(_posts))];

/// Everyone's posts of one [type], such as "video".
List<PostSource> ofType(String type) =>
    [_query(_public(_posts.where('type', isEqualTo: type)))];

/// Posts that [uid] was tagged in. [all] is for themselves.
List<PostSource> tagging(String uid, {bool all = false}) {
  final tagged = _posts.where('taggedPeople', arrayContains: uid);
  return [_query(all ? tagged : _public(tagged))];
}

/// Posts that [uid] likes, the newest post first.
List<PostSource> likedBy(String uid) =>
    [_query(_public(_posts.where('likes', arrayContains: uid)))];

/// Everyone's posts with one sound from the library.
List<PostSource> withSound(String soundId) =>
    [_query(_public(_posts.where('sound.id', isEqualTo: soundId)))];

/// One person's posts of one [type], such as "video". [all] is for themselves
/// and their followers. Things for sale are for everyone.
List<PostSource> ofTypeBy(String author, String type, {bool all = false}) {
  final posts = _posts.where('authorId', isEqualTo: author).where('type', isEqualTo: type);
  return [_query(all || type == 'product' ? posts : _public(posts))];
}

/// Posts by [authors]. Firestore takes 30 people a query, so there may be
/// several.
///
/// Those in [whole] show everything, as this person follows them or is them.
/// Each has a query of their own, which the security rules ask for.
List<PostSource> postsBy(Iterable<String> authors, {Set<String> whole = const {}}) {
  final ids = [for (final uid in authors) if (!whole.contains(uid)) uid];
  return [
    for (final uid in authors)
      if (whole.contains(uid)) _query(_posts.where('authorId', isEqualTo: uid)),
    for (var i = 0; i < ids.length; i += 30)
      _query(
        _public(_posts.where('authorId', whereIn: ids.sublist(i, math.min(i + 30, ids.length)))),
      ),
  ];
}

/// Reads several sources as one list, newest first, a page at a time.
class MergedPager {
  MergedPager(List<PostSource> sources, {this.pageSize = 12, this.keep, this.showPaused = false})
      : _sources = [for (final source in sources) _Source(source)];

  final int pageSize;
  final bool Function(FeedPost post)? keep;

  /// Items their seller has paused, which only the seller sees.
  final bool showPaused;
  final List<_Source> _sources;

  bool get done => _sources.every((source) => source.done);

  Future<List<FeedPost>> next() async {
    final page = <FeedPost>[];
    // Stop after a while even if little matches; the caller can ask again.
    for (var looked = 0; page.length < pageSize && looked < 120; looked++) {
      await Future.wait([for (final source in _sources) source.fill(pageSize)]);
      _Source? newest;
      for (final source in _sources) {
        if (source.waiting.isEmpty) continue;
        if (newest == null ||
            source.waiting.first.postedAt.isAfter(newest.waiting.first.postedAt)) {
          newest = source;
        }
      }
      if (newest == null) break;
      final post = newest.waiting.removeAt(0);
      if (post.isPaused && !showPaused) continue;
      if (blockedPeople.value.contains(post.authorId)) continue;
      if (keep == null || keep!(post)) page.add(post);
    }
    return page;
  }
}

class _Source {
  _Source(this.load);

  final PostSource load;
  final List<FeedPost> waiting = [];
  FeedPost? _last;
  bool _ended = false;

  bool get done => _ended && waiting.isEmpty;

  Future<void> fill(int limit) async {
    if (waiting.isNotEmpty || _ended) return;
    final page = await load(_last, limit);
    _ended = page.length < limit;
    if (page.isNotEmpty) _last = page.last;
    waiting.addAll(page);
  }
}

/// Puts a page in the order most likely to interest someone: people they
/// follow, then what others respond to, with newer posts ahead of older ones.
List<FeedPost> rankForYou(
  List<FeedPost> page, {
  required Set<String> following,
  required DateTime now,
}) {
  double score(FeedPost post) {
    final age = math.max(0, now.difference(post.postedAt).inMinutes) / 60;
    return (following.contains(post.authorId) ? 2 : 0) +
        math.log(1 + post.likes.length + 2 * post.comments) -
        age / 24;
  }

  final scores = {for (final post in page) post.id: score(post)};
  final left = [...page]..sort((a, b) => scores[b.id]!.compareTo(scores[a.id]!));
  final ranked = <FeedPost>[];
  while (left.isNotEmpty) {
    // Avoid the same person twice running when there is someone else.
    final last = ranked.isEmpty ? null : ranked.last.authorId;
    final next = left.indexWhere((post) => post.authorId != last);
    ranked.add(left.removeAt(next < 0 ? 0 : next));
  }
  return ranked;
}

/// People worth following, from the posts in hand: most responded to first.
List<String> suggestCreators(
  Iterable<FeedPost> posts, {
  required Set<String> following,
  String? me,
  int limit = 10,
}) {
  final scores = <String, int>{};
  for (final post in posts) {
    if (post.authorId.isEmpty || post.authorId == me || following.contains(post.authorId)) continue;
    scores[post.authorId] =
        (scores[post.authorId] ?? 0) + 1 + post.likes.length + 2 * post.comments;
  }
  final people = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
  return people.take(limit).toList();
}

/// Tells feeds that the signed-in person added a post.
final ValueNotifier<int> postAdded = ValueNotifier(0);

/// The post that was deleted last, so every feed can drop it.
final ValueNotifier<String?> postRemoved = ValueNotifier(null);

/// People the signed-in person has blocked. BlockService keeps it current.
final ValueNotifier<Set<String>> blockedPeople = ValueNotifier(const {});

/// One feed's posts and how loading them is going.
class FeedController extends ChangeNotifier {
  FeedController(this._open, {this.arrange}) {
    postRemoved.addListener(_dropRemoved);
    blockedPeople.addListener(_dropBlocked);
  }

  /// Starts the feed from the top.
  final Future<MergedPager> Function() _open;
  final List<FeedPost> Function(List<FeedPost> page)? arrange;

  MergedPager? _pager;
  List<FeedPost> _posts = const [];
  bool _loading = false;
  bool _failed = false;
  bool _started = false;
  bool _disposed = false;
  int _run = 0;

  List<FeedPost> get posts => _posts;
  bool get loading => _loading;
  bool get failed => _failed;
  bool get done => _pager?.done ?? false;

  /// True until the first page arrives.
  bool get isFresh => !_started;

  Future<void> loadMore() async {
    if (_loading || done) return;
    await _load(_run);
  }

  /// Starts again, keeping the old posts on screen until new ones arrive.
  Future<void> refresh() => _load(++_run, restart: true);

  /// Loads until there are [count] posts, for sorting and searching.
  Future<void> loadUpTo(int count) async {
    final run = _run;
    while (!_disposed && run == _run && !done && !_failed && _posts.length < count) {
      if (_loading) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } else {
        await loadMore();
      }
    }
  }

  void _dropRemoved() {
    final postId = postRemoved.value;
    if (!_posts.any((post) => post.id == postId)) return;
    _posts = [for (final post in _posts) if (post.id != postId) post];
    _notify();
  }

  void _dropBlocked() {
    final blocked = blockedPeople.value;
    if (!_posts.any((post) => blocked.contains(post.authorId))) return;
    _posts = [for (final post in _posts) if (!blocked.contains(post.authorId)) post];
    _notify();
  }

  Future<void> _load(int run, {bool restart = false}) async {
    _loading = true;
    _failed = false;
    _notify();
    try {
      final pager = restart || _pager == null ? await _open() : _pager!;
      final page = await pager.next();
      if (run != _run || _disposed) return;
      _pager = pager;
      _started = true;
      final arranged = arrange?.call(page) ?? page;
      final known = restart ? const <String>{} : {for (final post in _posts) post.id};
      _posts = [
        if (!restart) ..._posts,
        for (final post in arranged) if (!known.contains(post.id)) post,
      ];
    } catch (e) {
      debugPrint('Could not load posts: $e');
      if (run != _run || _disposed) return;
      _started = true;
      _failed = true;
    }
    _loading = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    postRemoved.removeListener(_dropRemoved);
    blockedPeople.removeListener(_dropBlocked);
    super.dispose();
  }
}
