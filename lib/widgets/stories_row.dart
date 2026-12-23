import 'package:flutter/material.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/user_avatar.dart';

typedef Person = ({String name, String? imageUrl});

/// The row of stories at the top of Home, starting with the viewer's own.
class StoriesRow extends StatefulWidget {
  const StoriesRow({
    super.key,
    required this.groups,
    required this.currentUserId,
    required this.loadPerson,
    required this.onAdd,
    required this.onOpen,
  });

  /// One list of stories per person.
  final List<List<Story>> groups;

  /// Null for guests.
  final String? currentUserId;
  final Future<Person> Function(String uid) loadPerson;
  final VoidCallback onAdd;

  /// Called with the people to show and the one to start from. [onSeen] marks
  /// a story as seen.
  final void Function(List<List<Story>> groups, int start, ValueChanged<String> onSeen) onOpen;

  @override
  State<StoriesRow> createState() => _StoriesRowState();
}

class _StoriesRowState extends State<StoriesRow> {
  final Map<String, Future<Person>> _people = {};
  final Set<String> _seen = {};

  Future<Person> _person(String uid) =>
      _people.putIfAbsent(uid, () => widget.loadPerson(uid));

  void _markSeen(String storyId) {
    if (_seen.contains(storyId)) return;
    // The viewer reports this while it is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _seen.add(storyId));
    });
  }

  @override
  Widget build(BuildContext context) {
    final uid = widget.currentUserId;
    final own = [for (final g in widget.groups) if (g.first.authorId == uid) g];
    final others = [for (final g in widget.groups) if (g.first.authorId != uid) g];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _YourStory(
            person: uid == null ? null : _person(uid),
            hasStory: own.isNotEmpty,
            seen: own.isNotEmpty && own.first.every((s) => _seen.contains(s.id)),
            onAdd: widget.onAdd,
            onView: () => widget.onOpen(own, 0, _markSeen),
          ),
          for (final (index, group) in others.indexed)
            FutureBuilder(
              key: ValueKey(group.first.authorId),
              future: _person(group.first.authorId),
              builder: (context, snapshot) {
                final name = snapshot.data?.name ?? '';
                final seen = group.every((s) => _seen.contains(s.id));
                return _StoryCircle(
                  label: name,
                  semanticLabel: 'Story by ${name.isEmpty ? 'a MarzNet user' : name}',
                  seen: seen,
                  onTap: () => widget.onOpen(others, index, _markSeen),
                  child: UserAvatar(name: name, imageUrl: snapshot.data?.imageUrl, radius: 29),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _YourStory extends StatelessWidget {
  const _YourStory({
    required this.person,
    required this.hasStory,
    required this.seen,
    required this.onAdd,
    required this.onView,
  });

  final Future<Person>? person;
  final bool hasStory;
  final bool seen;
  final VoidCallback onAdd;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        FutureBuilder(
          future: person,
          builder: (context, snapshot) => _StoryCircle(
            label: 'Your story',
            semanticLabel: hasStory ? 'View your story' : 'Add to your story',
            ring: hasStory,
            seen: seen,
            onTap: hasStory ? onView : onAdd,
            child: UserAvatar(
              name: snapshot.data?.name ?? '',
              imageUrl: snapshot.data?.imageUrl,
              radius: 29,
            ),
          ),
        ),
        // Bigger than it looks, so it is easy to hit.
        Positioned(
          right: 0,
          top: 34,
          child: Semantics(
            button: true,
            label: 'Add to your story',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAdd,
              child: SizedBox.square(
                dimension: 40,
                child: Center(
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.surface, width: 2),
                    ),
                    child: Icon(Icons.add, size: 16, color: scheme.onPrimary),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StoryCircle extends StatelessWidget {
  const _StoryCircle({
    required this.label,
    required this.semanticLabel,
    required this.seen,
    required this.onTap,
    required this.child,
    this.ring = true,
  });

  final String label;
  final String semanticLabel;
  final bool ring;
  final bool seen;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 80,
          child: Column(
            children: [
              CustomPaint(
                painter: !ring
                    ? null
                    : OrbitPainter(
                        ring: seen ? scheme.outline : scheme.secondary,
                        moon: seen ? scheme.outline : scheme.secondary,
                        moonRadius: seen ? 1 : 4,
                        gap: seen ? 0 : 0.33,
                      ),
                child: SizedBox.square(dimension: 72, child: Center(child: child)),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: seen ? scheme.onSurfaceVariant : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
