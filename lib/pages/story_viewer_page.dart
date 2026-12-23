import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/stories_row.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Stories, full screen. Tap the right side for the next, the left side for
/// the one before, hold to pause and swipe down to close.
class StoryViewerPage extends StatefulWidget {
  const StoryViewerPage({
    super.key,
    required this.groups,
    required this.start,
    required this.currentUserId,
    required this.loadPerson,
    required this.onSeen,
    required this.onDelete,
  });

  final List<List<Story>> groups;
  final int start;
  final String? currentUserId;
  final Future<Person> Function(String uid) loadPerson;
  final ValueChanged<String> onSeen;
  final Future<void> Function(String storyId) onDelete;

  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> with SingleTickerProviderStateMixin {
  late final _timer = AnimationController(vsync: this, duration: const Duration(seconds: 5))
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _next();
    });
  final Map<String, Future<Person>> _people = {};
  late int _group = widget.start;
  int _index = 0;
  bool _loading = true;
  bool _askingToDelete = false;

  Story get _story => widget.groups[_group][_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _timer.isDismissed) _show();
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  /// Loads the picture, then starts its time, so slow connections lose none.
  Future<void> _show() async {
    final story = _story;
    _timer.reset();
    widget.onSeen(story.id);
    await precacheImage(NetworkImage(story.imageUrl), context, onError: (_, __) {});
    if (!mounted || story != _story) return;
    setState(() => _loading = false);
    _resume();
  }

  void _resume() {
    // Screen reader users move on in their own time.
    if (_loading || _askingToDelete || MediaQuery.accessibleNavigationOf(context)) return;
    _timer.forward();
  }

  void _goTo(int group, int index) {
    setState(() {
      _group = group;
      _index = index;
      _loading = true;
    });
    _show();
  }

  void _next() {
    if (_index + 1 < widget.groups[_group].length) {
      _goTo(_group, _index + 1);
    } else if (_group + 1 < widget.groups.length) {
      _goTo(_group + 1, 0);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _previous() {
    if (_index > 0) {
      _goTo(_group, _index - 1);
    } else if (_group > 0) {
      _goTo(_group - 1, widget.groups[_group - 1].length - 1);
    } else {
      _goTo(_group, _index);
    }
  }

  Future<void> _delete() async {
    _askingToDelete = true;
    _timer.stop();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final storyId = _story.id;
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
        await widget.onDelete(storyId);
        if (mounted) navigator.pop();
        return;
      } catch (e) {
        debugPrint('Could not delete the story: $e');
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not delete that. Please try again.')),
        );
      }
    }
    _askingToDelete = false;
    if (mounted) _resume();
  }

  static String _age(DateTime time) {
    final age = DateTime.now().difference(time);
    if (age.inMinutes < 1) return 'now';
    if (age.inHours < 1) return '${age.inMinutes}m';
    return '${age.inHours}h';
  }

  @override
  Widget build(BuildContext context) {
    final story = _story;
    // Always dark: the picture is the screen.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              label: 'Story. Tap for the next one.',
              onTap: _next,
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) =>
                    details.localPosition.dx < MediaQuery.sizeOf(context).width / 3
                        ? _previous()
                        : _next(),
                onLongPressStart: (_) => _timer.stop(),
                onLongPressEnd: (_) => _resume(),
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
                },
                child: _loading
                    ? const Center(child: OrbitLoader(size: 48, color: Colors.white))
                    : Image.network(
                        story.imageUrl,
                        key: ValueKey(story.id),
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Text(
                            'This story could not be loaded.',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  _progress(),
                  _header(story),
                  const Spacer(),
                  if (story.caption.isNotEmpty)
                    IgnorePointer(
                      child: Container(
                        margin: const EdgeInsets.all(16),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xB3000000),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          story.caption,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.35),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progress() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Row(
          children: [
            for (var i = 0; i < widget.groups[_group].length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: AnimatedBuilder(
                    animation: _timer,
                    builder: (context, _) => LinearProgressIndicator(
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(2),
                      backgroundColor: const Color(0x66FFFFFF),
                      color: Colors.white,
                      value: i < _index ? 1 : (i > _index ? 0 : _timer.value),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _header(Story story) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
        child: Row(
          children: [
            Expanded(
              child: FutureBuilder(
                future: _people.putIfAbsent(story.authorId, () => widget.loadPerson(story.authorId)),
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
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _age(story.postedAt),
                      style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
            if (story.authorId == widget.currentUserId)
              IconButton(
                tooltip: 'Delete story',
                color: Colors.white,
                icon: const Icon(Icons.delete_outline),
                onPressed: _delete,
              ),
            IconButton(
              tooltip: 'Close',
              color: Colors.white,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      );
}
