import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/studio/studio_shell.dart';
import 'package:myapp/studio/video_timeline.dart' show clockOf;
import 'package:myapp/widgets/linked_item.dart' show itemName;
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/people_finder.dart';
import 'package:myapp/widgets/tag_layer.dart';
import 'package:myapp/widgets/tag_pages.dart';
import 'package:video_player/video_player.dart';

/// A finished photo, or a video with a [still] of it.
class TagCanvas {
  const TagCanvas({required this.still, this.video, this.length = Duration.zero});

  final Uint8List still;

  /// The file of the video.
  final String? video;
  final Duration length;
}

/// Puts the tags of a post on its photos or video. Returns them, or null if
/// nothing changed.
Future<PostTags?> openTagStudio(
  BuildContext context,
  PostTags tags,
  List<TagCanvas> canvases, {
  String? me,
}) =>
    Navigator.of(context).push<PostTags>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => TagStudioPage(tags: tags, canvases: canvases, me: me),
      ),
    );

class TagStudioPage extends StatefulWidget {
  const TagStudioPage({
    super.key,
    required this.tags,
    required this.canvases,
    this.me,
    this.find = findPeople,
    this.findItems = findItemsToTag,
    this.canTag = Server.canTag,
  });

  final PostTags tags;
  final List<TagCanvas> canvases;
  final String? me;
  final Future<Map<String, Person>> Function(String query) find;
  final Future<List<FeedPost>> Function(String query) findItems;
  final Future<Set<String>> Function(List<String> people) canTag;

  @override
  State<TagStudioPage> createState() => _TagStudioPageState();
}

Future<List<FeedPost>> findItemsToTag(String query) => findItems(query);

class _TagStudioPageState extends State<TagStudioPage> {
  late PostTags _tags = widget.tags.copyWith(spots: widget.tags.spotsOn(widget.canvases.length));
  int _media = 0;
  String? _chosen;
  bool _preview = false;
  bool _changed = false;

  VideoPlayerController? _player;
  Duration _at = Duration.zero;

  TagCanvas get _canvas => widget.canvases[_media];
  bool get _isVideo => _canvas.video != null;
  List<TagSpot> get _here => [
        for (final spot in _tags.spots)
          if (spot.media == _media) spot,
      ];
  TagSpot? get _spot => _here.where((spot) => spot.id == _chosen).firstOrNull;

  @override
  void initState() {
    super.initState();
    if (_canvas.video case final path? when !kIsWeb) unawaited(_open(path));
  }

  /// The still does the job until the video is ready, or when it never is.
  Future<void> _open(String path) async {
    final player = VideoPlayerController.file(File(path));
    try {
      await player.initialize();
      await player.setVolume(0);
      await player.setLooping(true);
    } catch (e) {
      debugPrint('Could not open the video to tag: $e');
      unawaited(player.dispose());
      return;
    }
    if (!mounted) return unawaited(player.dispose());
    player.addListener(_follow);
    setState(() => _player = player);
  }

  void _follow() {
    if (mounted && _preview) setState(() => _at = _player!.value.position);
  }

  @override
  void dispose() {
    _player?.removeListener(_follow);
    unawaited(_player?.dispose());
    super.dispose();
  }

  void _goTo(Duration at) {
    setState(() => _at = at);
    unawaited(_player?.seekTo(at));
  }

  void _setPreview(bool on) {
    HapticFeedback.selectionClick();
    setState(() {
      _preview = on;
      _chosen = null;
    });
    unawaited(on ? _player?.play() : _player?.pause());
  }

  String _name(TagSpot spot) => spot.isPerson
      ? _tags.people[spot.id]?.name ?? 'Someone'
      : switch (_tags.items.where((item) => item.id == spot.id).firstOrNull) {
          final item? => itemName(item),
          null => 'Item',
        };

  void _put(TagSpot spot) => setState(() {
        _changed = true;
        _tags = _tags.copyWith(
          spots: [
            for (final other in _tags.spots)
              if (other.id == spot.id && other.media == spot.media) spot else other,
          ],
        );
      });

  /// Adds [id] here, a little below the last one so they can be told apart.
  TagSpot _added(String id, {required bool isPerson, int more = 0}) => TagSpot(
        id: id,
        isPerson: isPerson,
        media: _media,
        y: 0.3 + ((_here.length + more) % 6) * 0.1,
      );

  void _place(String id, {required bool isPerson}) => setState(() {
        _changed = true;
        _chosen = id;
        _tags = _tags.copyWith(spots: [..._tags.spots, _added(id, isPerson: isPerson)]);
      });

  void _takeOff(TagSpot spot) => setState(() {
        _changed = true;
        _chosen = null;
        _tags = _tags.copyWith(
          spots: [
            for (final other in _tags.spots)
              if (other.id != spot.id || other.media != spot.media) other,
          ],
        );
      });

  /// Keeps what is still tagged, and puts anything new on this photo.
  void _take(PostTags tags, Iterable<String> before, Iterable<String> after, bool isPerson) {
    final fresh = [for (final id in after) if (!before.contains(id)) id];
    setState(() {
      _changed = true;
      _tags = tags.copyWith(
        spots: [
          for (final spot in _tags.spots)
            if (spot.isPerson != isPerson || after.contains(spot.id)) spot,
          for (final (index, id) in fresh.indexed) _added(id, isPerson: isPerson, more: index),
        ],
      );
      _chosen = fresh.lastOrNull ?? _chosen;
    });
  }

  Future<void> _addPeople() async {
    final people = await Navigator.of(context).push<Map<String, Person>>(
      MaterialPageRoute(
        builder: (_) => TagPeoplePage(
          chosen: _tags.people,
          me: widget.me,
          find: widget.find,
          canTag: widget.canTag,
        ),
      ),
    );
    if (people == null || !mounted) return;
    _take(_tags.copyWith(people: people), _tags.people.keys, people.keys, true);
  }

  Future<void> _addItems() async {
    final items = await Navigator.of(context).push<List<FeedPost>>(
      MaterialPageRoute(
        builder: (_) => TagItemsPage(chosen: _tags.items, find: widget.findItems),
      ),
    );
    if (items == null || !mounted) return;
    List<String> ids(List<FeedPost> list) => [for (final item in list) item.id];
    _take(_tags.copyWith(items: items), ids(_tags.items), ids(items), false);
  }

  Future<void> _close() async {
    final navigator = Navigator.of(context);
    if (_changed && !await askToLeave(context)) return;
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) => StudioShell(
        onClose: _close,
        onDone: () => Navigator.of(context).pop(_tags),
        actions: [
          StudioAction(
            icon: _preview ? MarzIcons.tag : MarzIcons.eye,
            label: _preview ? 'Back to placing' : 'Preview',
            onPressed: () => _setPreview(!_preview),
          ),
        ],
        preview: _picture(),
        strip: widget.canvases.length > 1 ? _photos() : null,
        panel: _preview ? null : _panel(),
        tray: StudioTray(
          children: [
            StudioTrayButton(
              icon: MarzIcons.person,
              label: 'People',
              selected: false,
              onPressed: _preview ? null : _addPeople,
            ),
            StudioTrayButton(
              icon: MarzIcons.tag,
              label: 'Items',
              selected: false,
              onPressed: _preview ? null : _addItems,
            ),
          ],
        ),
      );

  Widget _picture() => _Shaped(
        key: ValueKey(_media),
        still: _canvas.still,
        player: _player,
        builder: (shape, picture) => LayoutBuilder(
          builder: (context, box) {
            final place = pictureIn(shape, box.biggest, BoxFit.contain);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _chosen = null),
              child: Stack(
                children: [
                  Positioned.fromRect(rect: place, child: picture),
                  for (final spot in _here)
                    if (!_preview || !_isVideo || spot.isShown(_at))
                      _mark(spot, place, box.biggest),
                ],
              ),
            );
          },
        ),
      );

  Widget _mark(TagSpot spot, Rect place, Size space) {
    final middle = spotIn(spot, place, space);
    if (_preview) {
      return Positioned(
        left: middle.dx - 22,
        top: middle.dy - 22,
        child: TagMark(isPerson: spot.isPerson),
      );
    }
    final chosen = spot.id == _chosen;
    void nudge(double x, double y) => _put(spot.moved(x: spot.x + x, y: spot.y + y));
    return Positioned(
      key: ValueKey(spot.id),
      left: middle.dx - 60,
      top: middle.dy - 22,
      width: 120,
      child: Semantics(
        button: true,
        selected: chosen,
        label: '${_name(spot)}, on the picture. Drag to move.',
        excludeSemantics: true,
        onTap: () => setState(() => _chosen = spot.id),
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Move left'): () => nudge(-0.05, 0),
          const CustomSemanticsAction(label: 'Move right'): () => nudge(0.05, 0),
          const CustomSemanticsAction(label: 'Move up'): () => nudge(0, -0.05),
          const CustomSemanticsAction(label: 'Move down'): () => nudge(0, 0.05),
          const CustomSemanticsAction(label: 'Take off the picture'): () => _takeOff(spot),
        },
        child: GestureDetector(
          onTap: () => setState(() => _chosen = spot.id),
          onPanStart: (_) => setState(() => _chosen = spot.id),
          onPanUpdate: (details) {
            // The newest place, as several moves can come before a redraw.
            final now = _here.where((one) => one.id == spot.id).firstOrNull;
            if (now == null) return;
            _put(
              now.moved(
                x: now.x + details.delta.dx / place.width,
                y: now.y + details.delta.dy / place.height,
              ),
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TagMark(isPerson: spot.isPerson, selected: chosen),
              Transform.translate(
                offset: const Offset(0, -6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xB30B1110),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _name(spot),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photos() => SizedBox(
        height: 64,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          itemCount: widget.canvases.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (context, index) => Semantics(
            button: true,
            selected: index == _media,
            label: 'Photo ${index + 1} of ${widget.canvases.length}',
            child: GestureDetector(
              onTap: () => setState(() {
                _media = index;
                _chosen = null;
              }),
              child: Container(
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: index == _media ? Border.all(color: AppColors.coral, width: 2) : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    widget.canvases[index].still,
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                    cacheWidth: 160,
                    excludeFromSemantics: true,
                    errorBuilder: (_, __, ___) => const SizedBox.square(dimension: 52),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _panel() {
    final spot = _spot;
    final on = {for (final one in _here) one.id};
    final left = [
      for (final MapEntry(key: uid, value: person) in _tags.people.entries)
        if (!on.contains(uid)) (uid, person.name, true),
      for (final item in _tags.items)
        if (!on.contains(item.id)) (item.id, itemName(item), false),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (spot != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _name(spot),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(onPressed: () => _takeOff(spot), child: const Text('Take off')),
              ],
            ),
          ),
          if (_isVideo && _canvas.length > const Duration(seconds: 1)) _times(spot),
        ] else if (left.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
            child: Text(
              on.isEmpty
                  ? 'Add people or items, then drag them to where they are.'
                  : 'Drag a tag to move it, or tap it to change it.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).brightness == Brightness.dark
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : const Color(0xFFB9C4C1),
              ),
            ),
          ),
        if (left.isNotEmpty && _tags.spots.length < mostSpots)
          SizedBox(
            height: 52,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: left.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final (id, name, isPerson) = left[index];
                return Center(
                  child: ActionChip(
                    avatar: MarzIcon(isPerson ? MarzIcons.person : MarzIcons.tag, size: 16),
                    label: Text('Place $name'),
                    onPressed: () => _place(id, isPerson: isPerson),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  /// When a tag comes and goes. Both ends mean the whole video.
  Widget _times(TagSpot spot) {
    final whole = _canvas.length.inMilliseconds.toDouble();
    final from = (spot.from?.inMilliseconds ?? 0).toDouble().clamp(0.0, whole);
    final to = (spot.to?.inMilliseconds ?? whole).toDouble().clamp(from, whole);
    final always = spot.from == null && spot.to == null;
    Duration time(double ms) => Duration(milliseconds: ms.round());
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RangeSlider(
          values: RangeValues(from, to),
          max: whole,
          activeColor: AppColors.coral,
          semanticFormatterCallback: (value) => clockOf(time(value)),
          onChanged: (range) {
            if (range.end - range.start < 500) return;
            _put(
              spot.timed(
                range.start < 50 ? null : time(range.start),
                range.end > whole - 50 ? null : time(range.end),
              ),
            );
            _goTo(time(range.start != from ? range.start : range.end));
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(
            always
                ? 'Shows for the whole video'
                : 'Shows from ${clockOf(time(from))} to ${clockOf(time(to))}',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
    );
  }
}

/// Finds the shape of [still], then shows it, or the video once that is ready.
class _Shaped extends StatefulWidget {
  const _Shaped({super.key, required this.still, required this.player, required this.builder});

  final Uint8List still;
  final VideoPlayerController? player;
  final Widget Function(double shape, Widget picture) builder;

  @override
  State<_Shaped> createState() => _ShapedState();
}

class _ShapedState extends State<_Shaped> {
  late final _image = ResizeImage(MemoryImage(widget.still), width: 1080);
  ImageStream? _stream;
  late final _listener = ImageStreamListener((info, _) {
    final shape = info.image.width / info.image.height;
    info.dispose();
    if (mounted && shape != _shape) setState(() => _shape = shape);
  }, onError: (_, __) {});
  double? _shape;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stream ??= _image.resolve(createLocalImageConfiguration(context))..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    if (player != null) return widget.builder(player.value.aspectRatio, VideoPlayer(player));
    return widget.builder(
      _shape ?? 1,
      Image(image: _image, fit: BoxFit.contain, excludeFromSemantics: true, gaplessPlayback: true),
    );
  }
}
