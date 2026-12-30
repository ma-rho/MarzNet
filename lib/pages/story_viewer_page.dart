import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/feed_video.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/pinch_zoom.dart';
import 'package:myapp/widgets/user_avatar.dart';
import 'package:myapp/widgets/when_watched.dart';

/// What the viewer needs from the database.
class StorySource {
  const StorySource({
    required this.loadPerson,
    required this.load,
    required this.onSeen,
    required this.onDelete,
    required this.countViewers,
    required this.viewers,
  });

  /// The real one, for [me]. Null for guests.
  factory StorySource.live(String? me) {
    final stories = StoryService();
    return StorySource(
      loadPerson: People.instance.load,
      load: stories.load,
      onSeen: (story) {
        if (me != null && me != story.authorId) stories.markSeen(story, viewer: me);
      },
      onDelete: stories.delete,
      countViewers: stories.countViewers,
      viewers: stories.viewers,
    );
  }

  final Future<Person> Function(String uid) loadPerson;
  final Future<StoryContent?> Function(Story story) load;

  /// Called the first time each story is seen.
  final ValueChanged<Story> onSeen;
  final Future<void> Function(Story story) onDelete;
  final Future<int> Function(Story story) countViewers;
  final Future<List<StoryViewer>> Function(Story story) viewers;
}

/// Stories, full screen. Tap the right side for the next and the left side for
/// the one before, hold to pause, pinch to look closer, swipe sideways to change person and swipe
/// down to close.
class StoryViewerPage extends StatefulWidget {
  const StoryViewerPage({
    super.key,
    required this.groups,
    required this.start,
    required this.currentUserId,
    required this.source,
  });

  /// One list of stories per person.
  final List<List<Story>> groups;
  final int start;
  final String? currentUserId;
  final StorySource source;

  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> {
  static const _turn = Duration(milliseconds: 280);

  late final _pages = PageController(initialPage: widget.start);
  final _wasMuted = Playback.muted.value;
  late int _person = widget.start;
  bool _watched = false;

  @override
  void initState() {
    super.initState();
    // Opening a story is asking to watch it, so it has sound.
    Playback.muted.value = false;
  }

  @override
  void dispose() {
    final wasMuted = _wasMuted;
    // Not while the page is being taken down, as others listen to this.
    scheduleMicrotask(() => Playback.muted.value = wasMuted);
    _pages.dispose();
    super.dispose();
  }

  void _turnTo(int person) {
    if (person >= widget.groups.length) {
      Navigator.of(context).maybePop();
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(person);
    } else {
      _pages.animateToPage(person, duration: _turn, curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Always dark: the story is the screen.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: WhenWatched(
          onChanged: (watched) => setState(() => _watched = watched),
          child: PageView.builder(
            controller: _pages,
            itemCount: widget.groups.length,
            onPageChanged: (person) => setState(() => _person = person),
            itemBuilder: (context, person) => _PersonStories(
              key: ValueKey(widget.groups[person].first.authorId),
              stories: widget.groups[person],
              active: _watched && person == _person,
              isOwn: widget.groups[person].first.authorId == widget.currentUserId,
              source: widget.source,
              onNext: () => _turnTo(person + 1),
              onPrevious: person == 0 ? null : () => _turnTo(person - 1),
            ),
          ),
        ),
      ),
    );
  }
}

/// One person's stories, one after another.
class _PersonStories extends StatefulWidget {
  const _PersonStories({
    super.key,
    required this.stories,
    required this.active,
    required this.isOwn,
    required this.source,
    required this.onNext,
    required this.onPrevious,
  });

  final List<Story> stories;

  /// Whether this person is the one on screen.
  final bool active;
  final bool isOwn;
  final StorySource source;
  final VoidCallback onNext;
  final VoidCallback? onPrevious;

  @override
  State<_PersonStories> createState() => _PersonStoriesState();
}

class _PersonStoriesState extends State<_PersonStories> with SingleTickerProviderStateMixin {
  /// How long a photo stays. A video lasts as long as it is.
  static const _photoTime = Duration(seconds: 5);

  /// A photo stays longer with a sound, but not forever.
  static Duration _soundTime(Duration length) =>
      Duration(milliseconds: length.inMilliseconds.clamp(5000, 15000));

  late final _timer = AnimationController(vsync: this, duration: _photoTime)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _next();
    });
  late final Future<Person> _author = widget.source.loadPerson(widget.stories.first.authorId);
  final Map<String, Future<StoryContent?>> _contents = {};
  final Map<String, Future<int>> _counts = {};

  late int _index = firstUnseen(widget.stories, Story.seen.value);
  StoryContent? _content;
  ClipController? _clip;

  /// Plays beside a photo. A video has its sound inside.
  ClipController? _sound;
  bool _started = false;
  bool _ready = false;
  bool _failed = false;

  /// Held down, or busy with a question or a list.
  bool _held = false;
  bool _zooming = false;

  Story get _story => widget.stories[_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _show();
  }

  @override
  void didUpdateWidget(_PersonStories old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _apply();
  }

  @override
  void dispose() {
    _timer.dispose();
    _clip?.dispose();
    _sound?.dispose();
    super.dispose();
  }

  Future<StoryContent?> _load(Story story) => _contents.putIfAbsent(story.id, () async {
        try {
          return await widget.source.load(story);
        } catch (e) {
          // It may have ended, or be for followers only.
          debugPrint('Could not load a story: $e');
          _contents.remove(story.id);
          return null;
        }
      });

  /// Loads the story, then starts its time, so slow connections lose none.
  Future<void> _show() async {
    final story = _story;
    _timer.reset();
    _clip?.dispose();
    _clip = null;
    _sound?.dispose();
    _sound = null;
    _content = null;
    _ready = false;
    _failed = false;
    final content = await _load(story);
    if (!mounted || story.id != _story.id) return;
    if (content == null) {
      _failed = true;
    } else {
      final media = content.media;
      final picture = media.isVideo ? media.poster : media.url;
      if (picture != null) {
        await precacheImage(
          networkPhoto(picture),
          context,
          onError: (_, __) => _failed = !media.isVideo,
        );
        if (!mounted || story.id != _story.id) return;
      }
      if (content.sound?.url case final url? when !media.isVideo) {
        _sound = ClipController(url, maxPlays: 1);
      }
      _timer.duration = _sound == null ? _photoTime : _soundTime(content.sound!.length);
      if (media.isVideo) _clip = ClipController(media.url, maxPlays: 1)..addListener(_followClip);
    }
    setState(() {
      _content = content;
      _ready = true;
    });
    _apply();
    // The next one is fetched while this one is watched.
    if (_index + 1 < widget.stories.length) {
      final next = await _load(widget.stories[_index + 1]);
      final picture = next == null || next.media.isVideo ? next?.media.poster : next.media.url;
      if (mounted && picture != null) {
        await precacheImage(networkPhoto(picture), context, onError: (_, __) {});
      }
    }
  }

  /// Plays or pauses to match what is happening on screen.
  void _apply() {
    if (!_ready) return;
    final running = widget.active && !_held;
    if (running) _noteSeen();
    _clip?.active = running && !_failed;
    _sound?.active = running && !_failed;
    // Screen reader users move on in their own time.
    final timed = _clip == null || _failed;
    if (running && timed && !MediaQuery.accessibleNavigationOf(context)) {
      _timer.forward();
    } else {
      _timer.stop();
    }
  }

  void _noteSeen() {
    final story = _story;
    if (_failed || Story.seen.value.contains(story.id)) return;
    widget.source.onSeen(story);
    // This can run while the screen is being built, and Home listens to it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Story.seen.value = {...Story.seen.value, story.id};
    });
  }

  void _followClip() {
    final clip = _clip;
    if (clip == null) return;
    if (clip.failed && !_failed) {
      setState(() => _failed = true);
      _apply();
    } else if (clip.ended && !MediaQuery.accessibleNavigationOf(context)) {
      // After the player has finished telling everyone.
      scheduleMicrotask(() {
        if (mounted && identical(clip, _clip)) _next();
      });
    }
  }

  void _goTo(int index) {
    setState(() => _index = index);
    _show();
  }

  void _next() {
    if (!widget.active) return;
    if (_index + 1 < widget.stories.length) {
      _goTo(_index + 1);
    } else {
      _timer.stop();
      _clip?.pause();
      widget.onNext();
    }
  }

  void _previous() {
    if (_index > 0) {
      _goTo(_index - 1);
    } else if (widget.onPrevious case final previous?) {
      previous();
    } else {
      _goTo(0);
    }
  }

  void _hold(bool held) {
    if (_held == held) return;
    setState(() => _held = held);
    _apply();
  }

  Future<void> _delete() async {
    _hold(true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final story = _story;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this story?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure == true) {
      try {
        await widget.source.onDelete(story);
        if (mounted) navigator.pop();
        return;
      } catch (e) {
        debugPrint('Could not delete the story: $e');
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not delete that. Please try again.')),
        );
      }
    }
    if (mounted) _hold(false);
  }

  Future<void> _showViewers() async {
    _hold(true);
    final viewers = widget.source.viewers(_story);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => StoryViewersSheet(viewers: viewers, loadPerson: widget.source.loadPerson),
    );
    if (mounted) _hold(false);
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            label: 'Story ${_index + 1} of ${widget.stories.length}. Tap for the next one.',
            onTap: _next,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) =>
                  details.localPosition.dx < MediaQuery.sizeOf(context).width / 3
                      ? _previous()
                      : _next(),
              onLongPressStart: (_) => _hold(true),
              onLongPressEnd: (_) => _hold(false),
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
              },
              child: PinchZoom(
                // The story waits while someone looks closer.
                onZooming: (zooming) {
                  _zooming = zooming;
                  _hold(zooming);
                },
                child: _picture(),
              ),
            ),
          ),
          IgnorePointer(
            ignoring: _zooming,
            child: AnimatedOpacity(
              opacity: _zooming ? 0 : 1,
              duration: const Duration(milliseconds: 120),
              child: SafeArea(
                child: Column(
                  children: [
                    _progress(),
                    _header(),
                    const Spacer(),
                    if (_content?.sound case final sound?)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: PostSoundLine(sound: sound, overPicture: true),
                        ),
                      ),
                    if (_content?.caption case final caption? when caption.isNotEmpty)
                      _caption(caption),
                    if (widget.isOwn) _seenBy(),
                  ],
                ),
              ),
            ),
          ),
        ],
      );

  Widget _picture() {
    if (!_ready) return const Center(child: OrbitLoader(size: 48, color: Colors.white));
    if (_failed) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'This story could not be loaded.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
      );
    }
    final media = _content!.media;
    // Tall ones fill the screen; the rest are shown whole.
    final fit = (media.shape ?? 1) < 0.62 ? BoxFit.cover : BoxFit.contain;
    if (_clip case final clip?) {
      return ClipView(key: ValueKey(_story.id), clip: clip, media: media, fit: fit);
    }
    return Image(
      image: networkPhoto(media.url),
      key: ValueKey(_story.id),
      fit: fit,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  double _doneSoFar() {
    final clip = _clip;
    if (clip == null || _failed) return _timer.value;
    final length = clip.length.inMilliseconds;
    return length == 0 ? 0 : (clip.position.inMilliseconds / length).clamp(0, 1).toDouble();
  }

  Widget _progress() => ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              for (var i = 0; i < widget.stories.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: ListenableBuilder(
                      listenable: Listenable.merge([_timer, _clip]),
                      builder: (context, _) => LinearProgressIndicator(
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(2),
                        backgroundColor: const Color(0x66FFFFFF),
                        color: Colors.white,
                        value: i < _index ? 1 : (i > _index ? 0 : _doneSoFar()),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  static const _shadow = [Shadow(blurRadius: 8, color: Color(0x99000000))];

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
        child: Row(
          children: [
            Expanded(
              child: FutureBuilder(
                future: _author,
                builder: (context, snapshot) => Row(
                  children: [
                    UserAvatar(
                      name: snapshot.data?.name ?? '',
                      imageUrl: snapshot.data?.imageUrl,
                      radius: 17,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        snapshot.data?.name ?? '',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          shadows: _shadow,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      shortAge(_story.postedAt),
                      style: const TextStyle(color: Colors.white, fontSize: 13, shadows: _shadow),
                    ),
                    if (_story.audience == StoryAudience.followers) ...[
                      const SizedBox(width: 8),
                      const MarzIcon(
                        MarzIcons.people,
                        size: 19,
                        color: Colors.white,
                        shadow: true,
                        semanticLabel: 'Followers only',
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_clip != null) const MuteButton(),
            if (widget.isOwn)
              IconButton(
                tooltip: 'Delete story',
                color: Colors.white,
                icon: const MarzIcon(MarzIcons.bin, shadow: true),
                onPressed: _delete,
              ),
            IconButton(
              tooltip: 'Close',
              color: Colors.white,
              icon: const MarzIcon(MarzIcons.close, size: 22, shadow: true),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      );

  Widget _caption(String caption) => IgnorePointer(
        child: Container(
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xB3000000),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            caption,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.35),
          ),
        ),
      );

  Widget _seenBy() => FutureBuilder(
        future: _counts.putIfAbsent(_story.id, () => widget.source.countViewers(_story)),
        builder: (context, snapshot) {
          final count = snapshot.data;
          return Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: const Color(0x80000000),
                  disabledForegroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0x80000000),
                ),
                onPressed: count == null || count == 0 ? null : _showViewers,
                icon: const MarzIcon(MarzIcons.eye, size: 22),
                label: Text(
                  switch (count) {
                    null => 'Seen by',
                    0 => 'Not seen yet',
                    _ => 'Seen by $count',
                  },
                ),
              ),
            ),
          );
        },
      );
}

/// Who has seen your story, latest first.
class StoryViewersSheet extends StatelessWidget {
  const StoryViewersSheet({super.key, required this.viewers, required this.loadPerson});

  final Future<List<StoryViewer>> viewers;
  final Future<Person> Function(String uid) loadPerson;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
          child: FutureBuilder(
            future: viewers,
            builder: (context, snapshot) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    'Seen by',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
                if (snapshot.data case final found?)
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: found.length,
                      itemBuilder: (context, index) => FutureBuilder(
                        key: ValueKey(found[index].uid),
                        future: loadPerson(found[index].uid),
                        builder: (context, person) => ListTile(
                          onTap: () => openProfile(context, found[index].uid),
                          leading: UserAvatar(
                            name: person.data?.name ?? '',
                            imageUrl: person.data?.imageUrl,
                          ),
                          title: Text(
                            person.data?.name ?? '',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                          trailing: Text(shortAge(found[index].seenAt)),
                        ),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                    child: Center(
                      heightFactor: 1,
                      child: snapshot.hasError
                          ? const Text('That list could not be loaded. Please try again.')
                          : const OrbitLoader(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}
