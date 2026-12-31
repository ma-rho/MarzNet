import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/promote/promoted.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/services/comment_service.dart' show mentionsOf;
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/feed_video.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/pinch_zoom.dart';
import 'package:myapp/widgets/post_actions.dart';
import 'package:myapp/widgets/post_widget.dart' show LikeBurst;
import 'package:myapp/widgets/swipe_away.dart';
import 'package:myapp/widgets/tag_layer.dart';
import 'package:myapp/widgets/tag_pages.dart';
import 'package:myapp/widgets/user_avatar.dart';
import 'package:myapp/widgets/when_watched.dart';

/// Opens the full-screen videos, starting with [post]. The rest come from
/// [more], or from everyone.
Future<void> openVideos(BuildContext context, FeedPost post, {FeedController? more}) async {
  final wasMuted = Playback.muted.value;
  // Opening a video is asking to watch it, so it has sound.
  Playback.muted.value = false;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => VideoFeedPage(first: post, more: more),
    ),
  );
  Playback.muted.value = wasMuted;
}

/// Orbit: videos one at a time, full screen. Swipe up for the next.
class VideoFeedPage extends StatefulWidget {
  const VideoFeedPage({super.key, required FeedPost this.first, this.more}) : following = null;

  /// The Orbit tab: everyone's, newest first, with no way to close it.
  const VideoFeedPage.tab({super.key, this.more, this.following}) : first = null;

  /// The video that was tapped. Null in the Orbit tab.
  final FeedPost? first;

  /// Where the videos after the first come from. Everyone's, newest first,
  /// unless given.
  final FeedController? more;

  /// Videos by people someone follows, for the Orbit tab.
  final FeedController? following;

  @override
  State<VideoFeedPage> createState() => _VideoFeedPageState();
}

class _VideoFeedPageState extends State<VideoFeedPage> {
  final String? _me = _signedIn();
  final _promoted = PromotedMix(type: 'video');
  late final _forYou = widget.more ??
      FeedController(
        () async {
          await _promoted.start();
          return MergedPager(ofType('video'), pageSize: 8);
        },
        arrange: (page) => _promoted.into(
          rankForYou(
            page,
            following: FollowService.instance.ids,
            now: DateTime.now(),
          ),
        ),
      );
  Set<String> _followedInFeed = const {};
  late final _theirs = widget.following ??
      FeedController(() async {
        _followedInFeed = await FollowService.instance.load();
        return MergedPager(
          postsBy(_followedInFeed, whole: await FollowService.privateAmong(_followedInFeed)),
          keep: (post) => post.isVideo,
          pageSize: 8,
        );
      });

  /// Which of the two feeds is open. Each keeps its place.
  bool _following = false;
  final _pages = {false: PageController(), true: PageController()};
  final _places = {false: 0, true: 0};
  FeedController get _more => _following ? _theirs : _forYou;
  int get _index => _places[_following]!;
  set _index(int index) => _places[_following] = index;

  static String? _signedIn() {
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      // Without Firebase, as when a test draws this.
      return null;
    }
  }

  /// The video on screen and the ones either side of it. Nothing else is
  /// downloaded or kept in memory.
  final Map<String, ClipController> _clips = {};
  bool _watched = false;

  // The tab has sound, but the feeds it leaves behind stay as they were.
  bool _mutedHere = false;
  bool _mutedElsewhere = true;

  bool get _isTab => widget.first == null;

  List<FeedPost> get _posts => [
        if (widget.first case final first? when postRemoved.value != first.id) first,
        for (final post in _more.posts)
          if (post.id != widget.first?.id && _video(post) != null) post,
      ];

  static PostMedia? _video(FeedPost post) {
    final media = PostMedia.of(post.data).firstOrNull;
    return media != null && media.isVideo ? media : null;
  }

  @override
  void initState() {
    super.initState();
    _forYou
      ..addListener(_changed)
      ..loadMore();
    if (_isTab) {
      _theirs.addListener(_changed);
      postAdded.addListener(_forYou.refresh);
    }
    _tend();
  }

  void _setWatched(bool watched) {
    _watched = watched;
    if (_isTab) {
      // Later, as this can run while the screen is being built.
      scheduleMicrotask(() {
        if (watched) {
          _mutedElsewhere = Playback.muted.value;
          Playback.muted.value = _mutedHere;
        } else {
          _mutedHere = Playback.muted.value;
          Playback.muted.value = _mutedElsewhere;
        }
      });
    }
    _tend();
  }

  @override
  void dispose() {
    _forYou.removeListener(_changed);
    if (_isTab) {
      _theirs.removeListener(_changed);
      if (widget.following == null) _theirs.dispose();
      postAdded.removeListener(_forYou.refresh);
      final muted = _mutedElsewhere;
      if (_watched) scheduleMicrotask(() => Playback.muted.value = muted);
    }
    if (widget.more == null) _forYou.dispose();
    for (final pages in _pages.values) {
      pages.dispose();
    }
    for (final clip in _clips.values) {
      clip.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (_posts.isEmpty && !_isTab) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(_tend);
    // A page can hold nothing that plays, so keep looking.
    if (_posts.isEmpty && !_more.done && !_more.loading && !_more.failed) _more.loadMore();
  }

  ClipController _clip(FeedPost post) => _clips.putIfAbsent(
        post.id,
        () => ClipController(_video(post)!.url)..onEnded = _next,
      );

  /// Goes on once a video has played three times, unless something is open
  /// above it or a finger is already moving the page.
  void _next() {
    final pages = _pages[_following]!;
    if (!mounted ||
        !_watched ||
        !pages.hasClients ||
        pages.position.isScrollingNotifier.value ||
        _index + 1 >= _posts.length ||
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        // A screen reader would lose its place.
        MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) return pages.jumpToPage(_index + 1);
    pages.nextPage(duration: const Duration(milliseconds: 380), curve: Curves.easeInOut);
  }

  /// Any touch counts as watching on purpose, so the three plays start again.
  void _touched() {
    final posts = _posts;
    if (posts.isNotEmpty) _clips[posts[_index.clamp(0, posts.length - 1)].id]?.keepGoing();
  }

  void _show({required bool following}) {
    if (_following == following) return;
    HapticFeedback.selectionClick();
    for (final clip in _clips.values) {
      clip.active = false;
    }
    setState(() {
      _following = following;
      _tend();
    });
    if (!following) return;
    final changed =
        widget.following == null && !setEquals(_followedInFeed, FollowService.instance.ids);
    if (_theirs.isFresh || changed) _theirs.refresh();
  }

  /// Plays the video on screen, readies the next and lets go of the rest.
  void _tend() {
    final posts = _posts;
    if (posts.isEmpty) return;
    _index = _index.clamp(0, posts.length - 1);
    final near = {
      for (var i = _index - 1; i <= _index + 1; i++)
        if (i >= 0 && i < posts.length) posts[i].id,
    };
    for (final id in _clips.keys.toList()) {
      if (!near.contains(id)) _clips.remove(id)!.dispose();
    }
    for (final (i, post) in posts.indexed) {
      if (near.contains(post.id)) _clip(post).active = _watched && i == _index;
    }
    final current = _clip(posts[_index]);
    // The next one waits its turn, so it does not slow this one down.
    void ready() {
      if (!current.ready) return;
      current.removeListener(ready);
      final now = _posts;
      if (mounted && _index + 1 < now.length && now[_index].id == posts[_index].id) {
        _clip(now[_index + 1]).load();
      }
    }

    if (_index + 1 < posts.length) {
      current.ready ? _clip(posts[_index + 1]).load() : current.addListener(ready);
    }
    if (_index >= posts.length - 3) _more.loadMore();
  }

  void _turned(int index) {
    HapticFeedback.selectionClick();
    // Coming back to a paused video should play it.
    final post = _posts.elementAtOrNull(index);
    if (post != null) _clip(post).play();
    setState(() {
      _index = index;
      _tend();
    });
  }

  @override
  Widget build(BuildContext context) {
    final posts = _posts;
    // Always dark: the video is the screen.
    return Theme(
      data: buildAppTheme(Brightness.dark),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: WhenWatched(
            onChanged: _setWatched,
            child: Listener(
              onPointerDown: (_) => _touched(),
              child: _closable(Stack(
              // Full size while still loading, or it would not count as seen.
              fit: StackFit.expand,
              children: [
                if (posts.isEmpty)
                  Positioned.fill(child: _nothing())
                else
                  PageView.builder(
                    key: PageStorageKey<bool>(_following),
                    controller: _pages[_following],
                    scrollDirection: Axis.vertical,
                    itemCount: posts.length,
                    onPageChanged: _turned,
                    itemBuilder: (context, index) => VideoScreen(
                      key: ValueKey(posts[index].id),
                      post: posts[index],
                      media: _video(posts[index])!,
                      clip: _clip(posts[index]),
                    ),
                  ),
                SafeArea(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Row(
                      children: [
                        if (!_isTab)
                          IconButton(
                            tooltip: 'Close Orbit',
                            color: Colors.white,
                            icon: const MarzIcon(MarzIcons.close, size: 22, shadow: true),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        Expanded(child: _whilePaused(posts)),
                        if (_isTab) const CreateButton(overVideo: true),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ],
              )),
            ),
          ),
        ),
      ),
    );
  }

  /// A video that was opened from somewhere else closes with a swipe.
  Widget _closable(Widget child) => _isTab
      ? child
      : SwipeAway(onClose: () => Navigator.of(context).maybePop(), child: child);

  /// The two feeds and the sound, which make way while a video plays. Someone
  /// who uses a screen reader always has them.
  Widget _whilePaused(List<FeedPost> posts) {
    final clip = posts.isEmpty ? null : _clip(posts[_index.clamp(0, posts.length - 1)]);
    final controls = Row(
      children: [
        if (_isTab && (_me != null || widget.following != null))
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 8),
              child: Row(
                children: [
                  for (final (following, label) in [(false, 'For you'), (true, 'Following')])
                    _FeedChoice(
                      label: label,
                      chosen: _following == following,
                      onTap: () => _show(following: following),
                    ),
                ],
              ),
            ),
          )
        else
          const Spacer(),
        if (clip != null) const MuteButton(size: 22),
      ],
    );
    if (clip == null) return controls;
    return ListenableBuilder(
      listenable: clip,
      builder: (context, _) {
        final shown = !clip.wanted || clip.ended || MediaQuery.accessibleNavigationOf(context);
        return IgnorePointer(
          ignoring: !shown,
          child: ExcludeSemantics(
            excluding: !shown,
            child: AnimatedOpacity(
              opacity: shown ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              child: controls,
            ),
          ),
        );
      },
    );
  }

  Widget _nothing() {
    if (_more.failed) {
      return EmptyState(
        title: 'Orbit could not be loaded',
        message: 'Check your connection, then try again.',
        actionLabel: 'Try again',
        onAction: _more.refresh,
      );
    }
    if (!_more.done) return const Center(child: OrbitLoader(size: 48, color: Colors.white));
    if (_following) {
      return EmptyState(
        title: 'Nothing from people you follow',
        message: 'Videos by people you follow show up here.',
        actionLabel: 'Go to For you',
        onAction: () => _show(following: false),
      );
    }
    return const EmptyState(
      title: 'Nothing in Orbit yet',
      message: 'Tap + to share the first video.',
    );
  }
}

/// One of Orbit's two feeds.
class _FeedChoice extends StatelessWidget {
  const _FeedChoice({required this.label, required this.chosen, required this.onTap});

  final String label;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: chosen,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            // No taller than it has to be, or it would cover the video.
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  color: chosen ? Colors.white : const Color(0xCCFFFFFF),
                  fontSize: 17,
                  fontWeight: chosen ? FontWeight.w700 : FontWeight.w500,
                  shadows: _shadow,
                ),
              ),
            ),
          ),
        ),
      );
}

const _shadow = [Shadow(blurRadius: 8, color: Color(0x99000000))];

/// How a video of [shape], its width over its height, sits in [space].
///
/// Every shape is welcome. It fills the space when that hides less than a
/// fifth of it, and is shown whole when more would be lost.
BoxFit videoFit(double? shape, Size space) {
  if (shape == null || space.isEmpty) return BoxFit.contain;
  final room = space.width / space.height;
  final kept = shape < room ? shape / room : room / shape;
  return kept >= 0.8 ? BoxFit.cover : BoxFit.contain;
}

/// One full-screen video with its author, words and actions.
class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key, required this.post, required this.media, required this.clip});

  final FeedPost post;
  final PostMedia media;
  final ClipController clip;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> with PostActions {
  @override
  String get postId => widget.post.id;
  @override
  Map<String, dynamic> get givenPost => widget.post.data;

  bool _zooming = false;

  /// The words and buttons make way while someone looks closer.
  Widget _unlessZooming(Widget child) => IgnorePointer(
        ignoring: _zooming,
        child: AnimatedOpacity(
          opacity: _zooming ? 0 : 1,
          duration: const Duration(milliseconds: 120),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final caption = postText('caption');
    final comments = post['commentCount'] is num ? (post['commentCount'] as num).toInt() : 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          button: true,
          label: 'Video${caption.isEmpty ? '' : ', $caption'}. Tap to play or pause.',
          onTap: widget.clip.toggle,
          customSemanticsActions: {
            const CustomSemanticsAction(label: 'Turn sound on or off'): () =>
                Playback.muted.value = !Playback.muted.value,
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.clip.toggle,
            onDoubleTap: doubleTapLike,
            child: PinchZoom(
              onZooming: (zooming) => setState(() => _zooming = zooming),
              child: LayoutBuilder(
                builder: (context, box) => ClipView(
                  clip: widget.clip,
                  media: widget.media,
                  fit: videoFit(widget.media.shape, box.biggest),
                ),
              ),
            ),
          ),
        ),
        if (hearts > 0) Center(child: LikeBurst(key: ValueKey(hearts))),
        // Darkens the bottom, so white words can be read over any video.
        _unlessZooming(
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.center,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xB3000000)],
                ),
              ),
            ),
          ),
        ),
        if (tagSpots(post) case final spots when spots.isNotEmpty)
          _unlessZooming(
            TagLayer(
              spots: spots,
              clip: widget.clip,
              place: (space) => pictureIn(
                widget.media.shape,
                space,
                videoFit(widget.media.shape, space),
              ),
            ),
          ),
        _unlessZooming(
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              // Clear of the bar that can be dragged while it is paused.
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 4, 34),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: _words(caption)),
                    const SizedBox(width: 8),
                    _actions(comments),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(left: 0, right: 0, bottom: 0, child: _Progress(clip: widget.clip)),
      ],
    );
  }

  Widget _words(String caption) => SeenBoost(
        boostId: boostId,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (boostId != null) const PromotedLabel(overVideo: true),
            _about(caption),
          ],
        ),
      );

  Widget _about(String caption) => FutureBuilder(
        future: authorId.isEmpty ? null : People.instance.load(authorId),
        builder: (context, snapshot) {
          final author = snapshot.data;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (taggedItems(post) case final items when items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TaggedItems(ids: items, overVideo: true),
                ),
              Row(
                children: [
                  Flexible(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: authorId.isEmpty ? null : () => openProfile(context, authorId),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          UserAvatar(name: author?.name ?? '', imageUrl: author?.imageUrl),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              author?.name ?? '',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                shadows: _shadow,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FollowButton(uid: authorId, compact: true),
                ],
              ),
              if (taggedPeople(post) case final people when people.isNotEmpty)
                TaggedPeopleLine(uids: people, overVideo: true),
              PostSoundInfo(
                postId: postId,
                post: post,
                me: me,
                author: author?.name ?? '',
                overPicture: true,
              ),
              if (caption.isNotEmpty) ...[
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.35),
                  child: SingleChildScrollView(
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(color: Colors.white, shadows: _shadow),
                      child: Caption(
                        author: '',
                        text: caption,
                        mentions: mentionsOf(post),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      );

  static Widget _icon(MarzIcons icon, {bool on = true}) =>
      MarzIcon(icon, on: on, size: 30, color: Colors.white, shadow: true);

  Widget _actions(int comments) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Action(
            icon: _icon(MarzIcons.heart, on: isLiked),
            tooltip: isLiked ? 'Unlike' : 'Like',
            count: likeCount,
            onPressed: toggleLike,
          ),
          if (!commentsAreOff(post))
            _Action(
              icon: _icon(MarzIcons.comment),
              tooltip: 'Comments',
              count: comments,
              onPressed: openComments,
            ),
          ListenableBuilder(
            listenable: PostList.saved,
            builder: (context, _) {
              final saved = PostList.saved.contains(postId);
              return _Action(
                icon: _icon(MarzIcons.bookmark, on: saved),
                tooltip: saved ? 'Remove from saved' : 'Save',
                onPressed: () => changeList(
                  () => PostList.saved.toggle(postId),
                  signIn: 'Sign in to save posts.',
                ),
              );
            },
          ),
          Builder(
            builder: (button) => _Action(
              icon: _icon(MarzIcons.share),
              tooltip: 'Share',
              onPressed: sharing ? null : () => share(button),
            ),
          ),
          _Action(
            icon: const Icon(
              CupertinoIcons.ellipsis,
              size: 29,
              color: Colors.white,
              shadows: _shadow,
            ),
            tooltip: 'More options',
            onPressed: openPostMenu,
          ),
        ],
      );
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.count = 0,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          children: [
            IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              icon: icon,
            ),
            if (count > 0)
              Text(
                '$count',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  shadows: _shadow,
                ),
              ),
          ],
        ),
      );
}

/// How far the video is: a thin line while it plays, and something to drag
/// while it is paused.
class _Progress extends StatelessWidget {
  const _Progress({required this.clip});

  final ClipController clip;

  static String _time(Duration time) =>
      '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: clip,
        builder: (context, _) {
          final length = clip.length.inMilliseconds;
          final done = length == 0 ? 0.0 : (clip.position.inMilliseconds / length).clamp(0.0, 1.0);
          if (length == 0 || (clip.wanted && !clip.ended)) {
            return ExcludeSemantics(
              child: LinearProgressIndicator(
                minHeight: 2,
                value: done,
                color: Colors.white,
                backgroundColor: const Color(0x40FFFFFF),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: SliderTheme(
                    data: const SliderThemeData(
                      trackHeight: 3,
                      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
                      overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Color(0x59FFFFFF),
                      thumbColor: Colors.white,
                      overlayColor: Color(0x33FFFFFF),
                    ),
                    child: Slider(
                      value: done,
                      semanticFormatterCallback: (value) =>
                          '${_time(clip.length * value)} of ${_time(clip.length)}',
                      onChanged: (value) => clip.seek(clip.length * value),
                    ),
                  ),
                ),
                ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text(
                      '${_time(clip.position)} / ${_time(clip.length)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        shadows: _shadow,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
}
