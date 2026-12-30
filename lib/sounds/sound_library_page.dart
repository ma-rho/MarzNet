import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/pages/home_page.dart' show FeedTabs;
import 'package:myapp/pages/post_detail_page.dart' show SliverFeedEnd;
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_part_page.dart';
import 'package:myapp/sounds/sound_preview.dart';
import 'package:myapp/sounds/sound_row.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/sounds/sound_upload_page.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/when_watched.dart';

Future<void> openSounds(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SoundLibraryPage()),
    );

/// Finds a sound and a part of it for something being made.
Future<SoundChoice?> chooseSound(BuildContext context, SoundUse use) =>
    Navigator.of(context).push<SoundChoice>(
      MaterialPageRoute(builder: (_) => SoundLibraryPage(use: use)),
    );

/// Every sound people can listen to, and this person's own lists.
class SoundLibraryPage extends StatefulWidget {
  const SoundLibraryPage({super.key, this.use});

  /// Given while choosing one. Only sounds that may be used are listed.
  final SoundUse? use;

  @override
  State<SoundLibraryPage> createState() => _SoundLibraryPageState();
}

class _SoundLibraryPageState extends State<SoundLibraryPage> {
  final String? _me = FirebaseAuth.instance.currentUser?.uid;
  int _tab = 0;

  Future<void> _add() async {
    if (_me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to add sounds.')),
      );
      return;
    }
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SoundUploadPage()),
    );
    if (added == true && mounted) setState(() => _tab = 3);
  }

  Future<void> _open(Sound sound) async {
    final use = widget.use;
    if (use == null) return openSound(context, sound);
    final choice = await SoundPartPage.open(context, sound, use);
    if (choice != null && mounted) Navigator.of(context).pop(choice);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.use == null ? 'Sounds' : 'Choose a sound'),
          actions: [
            TextButton.icon(
              onPressed: _add,
              icon: const MarzIcon(MarzIcons.add, size: 22),
              label: const Text('Add'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: WhenWatched(
          onChanged: (watched) {
            if (!watched) SoundPreview.instance.stop();
          },
          child: Column(
            children: [
              if (_me != null)
                FeedTabs(
                  labels: const ['Browse', 'Saved', 'Recent', 'Yours'],
                  selected: _tab,
                  onSelected: (tab) {
                    SoundPreview.instance.stop();
                    setState(() => _tab = tab);
                  },
                ),
              Expanded(
                child: switch (_tab) {
                  0 => SoundBrowser(use: widget.use, onOpen: _open),
                  1 => ListenableBuilder(
                      listenable: PostList.sounds,
                      builder: (context, _) => _SoundIds(
                        // Loads again whenever something is saved or removed.
                        key: ValueKey(PostList.sounds.postIds.join(',')),
                        load: () => SoundService.loadAll(PostList.sounds.postIds),
                        emptyTitle: 'No saved sounds yet',
                        emptyMessage: 'Open a sound and tap the bookmark to keep it here.',
                        use: widget.use,
                        onOpen: _open,
                      ),
                    ),
                  2 => _SoundIds(
                      key: const ValueKey('recent'),
                      load: SoundService.recent,
                      emptyTitle: 'Nothing played yet',
                      emptyMessage: 'Sounds you play show up here. Only you can see them.',
                      use: widget.use,
                      onOpen: _open,
                    ),
                  _ => SoundBrowser(
                      key: const ValueKey('yours'),
                      open: (_) => SoundService.by(_me!),
                      isOwn: true,
                      use: widget.use,
                      onOpen: _open,
                    ),
                },
              ),
            ],
          ),
        ),
      );
}

/// Sounds to look through, with a search and filters unless they are your own.
class SoundBrowser extends StatefulWidget {
  const SoundBrowser({
    super.key,
    this.open = SoundService.library,
    this.isOwn = false,
    this.use,
    this.onOpen,
    this.preview,
  });

  final PostSource Function(SoundFilters filters) open;
  final bool isOwn;
  final SoundUse? use;

  /// Opens the sound's own page unless given.
  final ValueChanged<Sound>? onOpen;
  final SoundPreview? preview;

  @override
  State<SoundBrowser> createState() => _SoundBrowserState();
}

class _SoundBrowserState extends State<SoundBrowser> {
  final _search = TextEditingController();
  Timer? _typing;
  SoundFilters _filters = const SoundFilters();
  late FeedController _feed = _open();

  FeedController _open() {
    final filters = _filters;
    return FeedController(
      () async => MergedPager(
        [widget.open(filters)],
        pageSize: 24,
        keep: (record) {
          final sound = Sound(record);
          return !blockedPeople.value.contains(sound.creatorId) &&
              (widget.use?.allows(sound) ?? true) &&
              filters.matches(sound);
        },
      ),
    )..loadMore();
  }

  void _use(SoundFilters filters) {
    _filters = filters;
    final old = _feed;
    setState(() => _feed = _open());
    // Its listeners are still attached until this frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _refresh() => _feed.refresh();

  @override
  void initState() {
    super.initState();
    soundsChanged.addListener(_refresh);
  }

  @override
  void dispose() {
    soundsChanged.removeListener(_refresh);
    _typing?.cancel();
    _search.dispose();
    _feed.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _typing?.cancel();
    _typing = Timer(
      const Duration(milliseconds: 300),
      () => _use(SoundFilters(
        kind: _filters.kind,
        genre: _filters.genre,
        mood: _filters.mood,
        query: text,
      )),
    );
  }

  Future<void> _choose<T>(
    String title,
    List<T> options,
    String Function(T) label,
    T? chosen,
    ValueChanged<T?> onChosen,
  ) async {
    final picked = await showModalBottomSheet<(T?,)>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              ChoiceChips<T?>(
                options: [null, ...options],
                label: (option) => option == null ? 'Any' : label(option),
                selected: {chosen},
                onTap: (option) => Navigator.pop(context, (option,)),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) onChosen(picked.$1);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _feed,
        builder: (context, _) => RefreshIndicator(
          onRefresh: _feed.refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              if (!widget.isOwn) SliverToBoxAdapter(child: _finder(context)),
              ..._list(context),
            ],
          ),
        ),
      );

  Widget _finder(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _search,
              onChanged: _typed,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'Search titles, artists and genres',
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
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
            child: Row(
              children: [
                _FilterButton(
                  label: _filters.kind?.label ?? 'Kind',
                  on: _filters.kind != null,
                  onPressed: () => _choose(
                    'Kind of sound',
                    SoundKind.values,
                    (kind) => kind.label,
                    _filters.kind,
                    (kind) => _use(SoundFilters(
                      kind: kind,
                      // Only music has a genre.
                      genre: kind?.hasGenre ?? true ? _filters.genre : null,
                      mood: _filters.mood,
                      query: _search.text,
                    )),
                  ),
                ),
                if (_filters.kind?.hasGenre ?? true)
                  _FilterButton(
                    label: _filters.genre?.label ?? 'Genre',
                    on: _filters.genre != null,
                    onPressed: () => _choose(
                      'Genre',
                      SoundGenre.values,
                      (genre) => genre.label,
                      _filters.genre,
                      (genre) => _use(SoundFilters(
                        kind: _filters.kind,
                        genre: genre,
                        mood: _filters.mood,
                        query: _search.text,
                      )),
                    ),
                  ),
                _FilterButton(
                  label: _filters.mood?.label ?? 'Mood',
                  on: _filters.mood != null,
                  onPressed: () => _choose(
                    'Mood',
                    SoundMood.values,
                    (mood) => mood.label,
                    _filters.mood,
                    (mood) => _use(SoundFilters(
                      kind: _filters.kind,
                      genre: _filters.genre,
                      mood: mood,
                      query: _search.text,
                    )),
                  ),
                ),
                if (!_filters.isEmpty)
                  TextButton(
                    onPressed: () {
                      _typing?.cancel();
                      _search.clear();
                      _use(const SoundFilters());
                    },
                    child: const Text('Clear'),
                  ),
              ],
            ),
          ),
        ],
      );

  List<Widget> _list(BuildContext context) {
    if (_feed.isFresh) {
      return const [
        SliverFillRemaining(hasScrollBody: false, child: Center(child: OrbitLoader(size: 48))),
      ];
    }
    final sounds = [for (final record in _feed.posts) Sound(record)];
    if (sounds.isEmpty && (_feed.failed || _feed.done)) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _feed.failed
              ? EmptyState(
                  title: 'Sounds could not be loaded',
                  message: 'Check your connection, then try again.',
                  actionLabel: 'Try again',
                  onAction: _feed.refresh,
                )
              : EmptyState(
                  title: _filters.isEmpty ? 'No sounds yet' : 'No sounds match',
                  message: widget.use != null && _filters.isEmpty
                      ? 'There is nothing here that this post can use.'
                      : widget.isOwn
                      ? 'Tap Add to share a song, beat or sound of your own.'
                      : _filters.isEmpty
                          ? 'Be the first to add one.'
                          : 'Try another word or fewer filters.',
                ),
        ),
      ];
    }
    return [
      SliverList.builder(
        itemCount: sounds.length,
        itemBuilder: (context, index) => SoundRow(
          key: ValueKey(sounds[index].id),
          sound: sounds[index],
          preview: widget.preview,
          onOpen: () => widget.onOpen == null
              ? openSound(context, sounds[index])
              : widget.onOpen!(sounds[index]),
        ),
      ),
      SliverFeedEnd(feed: _feed),
    ];
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({required this.label, required this.on, required this.onPressed});

  final String label;
  final bool on;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: on ? scheme.primary : scheme.surfaceContainer,
          foregroundColor: on ? scheme.onPrimary : scheme.onSurface,
          minimumSize: const Size(44, 40),
          padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: onPressed,
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.expand_more, size: 20),
        label: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Sounds loaded all together, from one of the person's own lists.
class _SoundIds extends StatefulWidget {
  const _SoundIds({
    super.key,
    required this.load,
    required this.emptyTitle,
    required this.emptyMessage,
    required this.use,
    required this.onOpen,
  });

  final Future<List<Sound>> Function() load;
  final String emptyTitle;
  final String emptyMessage;
  final SoundUse? use;
  final ValueChanged<Sound> onOpen;

  @override
  State<_SoundIds> createState() => _SoundIdsState();
}

class _SoundIdsState extends State<_SoundIds> {
  late Future<List<Sound>> _sounds = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _sounds,
        builder: (context, snapshot) {
          final all = snapshot.data;
          final sounds = [
            for (final sound in all ?? const <Sound>[])
              if (widget.use?.allows(sound) ?? true) sound,
          ];
          if (snapshot.hasError) {
            return EmptyState(
              title: 'Sounds could not be loaded',
              message: 'Check your connection, then try again.',
              actionLabel: 'Try again',
              onAction: () => setState(() {
                _sounds = widget.load();
              }),
            );
          }
          if (all == null) return const Center(child: OrbitLoader(size: 48));
          if (sounds.isEmpty) {
            return all.isEmpty
                ? EmptyState(title: widget.emptyTitle, message: widget.emptyMessage)
                : const EmptyState(
                    title: 'None of these fit',
                    message: 'Their creators do not allow them in this kind of post.',
                  );
          }
          return ListView.builder(
            itemCount: sounds.length,
            itemBuilder: (context, index) => SoundRow(
              sound: sounds[index],
              onOpen: () => widget.onOpen(sounds[index]),
            ),
          );
        },
      );
}
