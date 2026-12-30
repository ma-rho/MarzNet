import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/people_finder.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Chooses the people a post is with. Returns them, or null if nothing changed.
class TagPeoplePage extends StatefulWidget {
  const TagPeoplePage({
    super.key,
    required this.chosen,
    this.me,
    this.find = findPeople,
    this.canTag = Server.canTag,
  });

  final Map<String, Person> chosen;
  final String? me;
  final Future<Map<String, Person>> Function(String query) find;

  /// Which of some people let this person tag them.
  final Future<Set<String>> Function(List<String> people) canTag;

  @override
  State<TagPeoplePage> createState() => _TagPeoplePageState();
}

class _TagPeoplePageState extends State<TagPeoplePage> {
  late final _chosen = {...widget.chosen};
  bool _checking = false;

  /// Takes out anyone who does not allow it, and says so. The server checks
  /// again, so without an answer everyone stays.
  Future<void> _finish() async {
    final fresh = [for (final uid in _chosen.keys) if (!widget.chosen.containsKey(uid)) uid];
    if (fresh.isNotEmpty) {
      setState(() => _checking = true);
      Set<String>? welcome;
      try {
        welcome = await widget.canTag(fresh);
      } catch (e) {
        debugPrint('Could not check who can be tagged: $e');
      }
      if (!mounted) return;
      final refused = [
        for (final uid in fresh)
          if (welcome != null && !welcome.contains(uid)) uid,
      ];
      setState(() => _checking = false);
      if (refused.isNotEmpty) {
        final names = [for (final uid in refused) _chosen[uid]!.name].join(', ');
        setState(() => refused.forEach(_chosen.remove));
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('You cannot tag $names.')));
        return;
      }
    }
    Navigator.pop(context, _chosen);
  }

  void _toggle(String uid, Person person) {
    if (!_chosen.containsKey(uid) && _chosen.length >= mostTaggedPeople) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('You can tag up to $mostTaggedPeople people.')),
        );
      return;
    }
    setState(() => _chosen.containsKey(uid) ? _chosen.remove(uid) : _chosen[uid] = person);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Tag people')),
        body: Column(
          children: [
            Expanded(
              child: PeopleFinder(
                hint: 'Search by username or name',
                me: widget.me,
                find: widget.find,
                autofocus: _chosen.isEmpty,
                chosen: _chosen.keys.toSet(),
                onChosen: _toggle,
                child: _chosen.isEmpty
                    ? const EmptyState(
                        title: 'Who is in this?',
                        message: 'They are told, and can take themselves off again.',
                      )
                    : ListView(
                        children: [
                          for (final MapEntry(key: uid, value: person) in _chosen.entries)
                            ListTile(
                              key: ValueKey(uid),
                              leading: UserAvatar(
                                name: person.name,
                                imageUrl: person.imageUrl,
                                radius: 22,
                              ),
                              title: Text(person.name),
                              trailing: IconButton(
                                tooltip: 'Remove ${person.name}',
                                icon: const MarzIcon(MarzIcons.close, size: 20),
                                onPressed: () => _toggle(uid, person),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            _Done(
              label: _chosen.isEmpty ? 'Done' : 'Tag ${_chosen.length}',
              onPressed: _checking ? null : _finish,
            ),
          ],
        ),
      );
}

class _Done extends StatelessWidget {
  const _Done({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: PrimaryButton(label: label, onPressed: onPressed),
        ),
      );
}

/// Items for sale that match [query], or this person's own when it is empty.
Future<List<FeedPost>> findItems(String query) {
  final me = FirebaseAuth.instance.currentUser?.uid;
  if (query.trim().isEmpty) {
    return me == null
        ? Future.value(const [])
        : MergedPager(ofTypeBy(me, 'product'), pageSize: 30, keep: (item) => item.isForSale).next();
  }
  const filters = ShopFilters();
  return MergedPager(
    [filters.source(query: query)],
    pageSize: 30,
    keep: (item) => filters.matches(item, query: query),
  ).next();
}

/// Chooses the items a post shows, the author's own or anyone's. Returns them,
/// or null if nothing changed.
class TagItemsPage extends StatefulWidget {
  const TagItemsPage({super.key, required this.chosen, this.find = findItems});

  final List<FeedPost> chosen;
  final Future<List<FeedPost>> Function(String query) find;

  @override
  State<TagItemsPage> createState() => _TagItemsPageState();
}

class _TagItemsPageState extends State<TagItemsPage> {
  final _search = TextEditingController();
  late final _chosen = [...widget.chosen];
  late Future<List<FeedPost>> _found = widget.find('');
  Timer? _typing;

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _look() => setState(() {
        _found = widget.find(_search.text);
      });

  void _typed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), _look);
  }

  bool _has(FeedPost item) => _chosen.any((one) => one.id == item.id);

  void _toggle(FeedPost item) {
    if (!_has(item) && _chosen.length >= mostTaggedItems) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('You can tag up to $mostTaggedItems items.')));
      return;
    }
    setState(() => _has(item) ? _chosen.removeWhere((one) => one.id == item.id) : _chosen.add(item));
  }

  Widget _card(FeedPost item) => Padding(
        key: ValueKey(item.id),
        padding: const EdgeInsets.only(bottom: 8),
        child: ItemCard(
          item: item,
          onTap: () => _toggle(item),
          trailing: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(
              _has(item) ? Icons.check_circle : Icons.add_circle_outline,
              semanticLabel: _has(item) ? 'Tagged' : 'Tag it',
              color: _has(item) ? Theme.of(context).colorScheme.primary : null,
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Tag items')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                controller: _search,
                onChanged: _typed,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search everything for sale',
                  prefixIcon: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: MarzIcon(MarzIcons.search, size: 22),
                    ),
                  ),
                  contentPadding: EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder(
                future: _found,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: OrbitLoader(size: 44));
                  }
                  if (snapshot.hasError) {
                    debugPrint('Could not find items: ${snapshot.error}');
                    return EmptyState(
                      title: 'Items could not be loaded',
                      message: 'Check your connection, then try again.',
                      actionLabel: 'Try again',
                      onAction: _look,
                    );
                  }
                  final found = [
                    for (final item in snapshot.data!) if (!_has(item)) item,
                  ];
                  final searching = _search.text.trim().isNotEmpty;
                  if (found.isEmpty && _chosen.isEmpty) {
                    return EmptyState(
                      title: searching ? 'No items match' : 'Nothing of yours is for sale',
                      message: searching
                          ? 'Try another word from its name.'
                          : 'Search to tag something that someone else sells.',
                    );
                  }
                  return ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    children: [
                      for (final item in _chosen) _card(item),
                      if (_chosen.isNotEmpty && found.isNotEmpty) const Divider(height: 20),
                      for (final item in found) _card(item),
                    ],
                  );
                },
              ),
            ),
            _Done(
              label: _chosen.isEmpty ? 'Done' : 'Tag ${_chosen.length}',
              onPressed: () => Navigator.pop(context, _chosen),
            ),
          ],
        ),
      );
}

/// Who and what a new post is about, and whether people can comment.
class TagTiles extends StatelessWidget {
  const TagTiles({
    super.key,
    required this.tags,
    required this.onChanged,
    required this.onPeople,
    required this.onItems,
    this.onPlace,
    this.hasOwnSound = false,
  });

  final PostTags tags;
  final ValueChanged<PostTags> onChanged;
  final VoidCallback onPeople;
  final VoidCallback onItems;

  /// Puts them on the photos or the video, once there are some.
  final VoidCallback? onPlace;

  /// Whether this is a video with only its own sound, which others could use.
  final bool hasOwnSound;

  @override
  Widget build(BuildContext context) {
    final names = [for (final person in tags.people.values) person.name].join(', ');
    final items = [for (final item in tags.items) itemName(item)].join(', ');
    Widget tile(IconData icon, String title, String chosen, VoidCallback onTap) => ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 52,
          leading: Icon(icon),
          title: Text(title),
          subtitle: chosen.isEmpty
              ? null
              : Text(chosen, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );
    return Column(
      children: [
        tile(Icons.person_add_alt, 'Tag people', names, onPeople),
        tile(Icons.sell_outlined, 'Tag items', items, onItems),
        if (onPlace != null)
          tile(
            Icons.control_camera,
            'Place tags on it',
            tags.spotsOn(10).isEmpty ? '' : '${tags.spotsOn(10).length} placed',
            onPlace!,
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.chat_bubble_outline),
          title: const Text('Allow comments'),
          value: !tags.commentsOff,
          onChanged: (on) => onChanged(tags.copyWith(commentsOff: !on)),
        ),
        if (hasOwnSound)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const MarzIcon(MarzIcons.music),
            title: const Text('Let others use its sound'),
            subtitle: const Text('In posts that do not sell anything.'),
            value: !tags.reuseOff,
            onChanged: (on) => onChanged(tags.copyWith(reuseOff: !on)),
          ),
      ],
    );
  }
}

/// Opens the one person who is tagged, or a list of all of them.
void showTaggedPeople(BuildContext context, List<String> uids) {
  if (uids.length == 1) {
    openProfile(context, uids.single);
    return;
  }
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          children: [for (final uid in uids) CreatorRow(key: ValueKey(uid), uid: uid)],
        ),
      ),
    ),
  );
}

/// "With ann, ben and 2 others", under a post.
class TaggedPeopleLine extends StatelessWidget {
  const TaggedPeopleLine({
    super.key,
    required this.uids,
    this.overVideo = false,
    this.load,
  });

  final List<String> uids;
  final bool overVideo;
  final Future<Person> Function(String uid)? load;

  static String words(List<String> names, int others) {
    final shown = names.join(', ');
    return switch (others) {
      0 when names.length == 2 => 'With ${names.join(' and ')}',
      0 => 'With $shown',
      1 => 'With $shown and 1 other',
      _ => 'With $shown and $others others',
    };
  }

  @override
  Widget build(BuildContext context) {
    final shown = uids.take(2).toList();
    return FutureBuilder(
      future: Future.wait([for (final uid in shown) (load ?? People.instance.load)(uid)]),
      builder: (context, snapshot) {
        final people = snapshot.data;
        if (people == null) return const SizedBox.shrink();
        final color =
            overVideo ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant;
        return Semantics(
          button: true,
          child: InkWell(
            onTap: () => showTaggedPeople(context, uids),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.people_outline, size: 18, color: color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      words([for (final person in people) person.name], uids.length - shown.length),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: color,
                        shadows: overVideo
                            ? const [Shadow(blurRadius: 8, color: Color(0x99000000))]
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Every item in a post, each a tap away.
void showTaggedItems(BuildContext context, List<String> ids) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(0, 4, 0, 12),
                child: Text(
                  'Items in this post',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
              for (final id in ids)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: LinkedItem(key: ValueKey(id), itemId: id),
                ),
            ],
          ),
        ),
      ),
    );

/// The items a post shows. The first has a card; the rest are one tap away.
class TaggedItems extends StatelessWidget {
  const TaggedItems({super.key, required this.ids, this.overVideo = false});

  final List<String> ids;
  final bool overVideo;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          LinkedItem(key: ValueKey('item ${ids.first}'), itemId: ids.first, overVideo: overVideo),
          if (ids.length > 1)
            TextButton(
              style: overVideo ? TextButton.styleFrom(foregroundColor: Colors.white) : null,
              onPressed: () => showTaggedItems(context, ids),
              child: Text('See all ${ids.length} items'),
            ),
        ],
      );
}
