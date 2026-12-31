import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:myapp/music/music_shop.dart' show SellMusicTile;
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_service.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/shop/listing_form.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/sounds/sound_library_page.dart';
import 'package:myapp/sounds/sound_part_page.dart';
import 'package:myapp/sounds/sound_trim_page.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_studio_page.dart';
import 'package:myapp/studio/tag_studio_page.dart';
import 'package:myapp/studio/video_edit.dart';
import 'package:myapp/studio/video_maker.dart';
import 'package:myapp/studio/video_studio_page.dart';
import 'package:myapp/studio/video_timeline.dart' show clockOf;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/tag_pages.dart';

enum PostKind {
  photos('Photos', MarzIcons.photo),
  video('Video', MarzIcons.record),
  music('Music', MarzIcons.music),
  product('Sell', MarzIcons.tag);

  const PostKind(this.label, this.icon);

  final String label;
  final MarzIcons icon;
}

/// Creates a post.
class PostPage extends StatefulWidget {
  const PostPage({super.key, this.sound});

  /// A sound to start with, for photos or a video.
  final SoundChoice? sound;

  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  static const _maxPhotos = 10;
  static const _maxMusicBytes = 20 * 1024 * 1024;
  static const _maxWavBytes = (kIsWeb ? 49 : 100) * 1024 * 1024;

  final _picker = ImagePicker();
  final _posts = PostService();
  final _caption = TextEditingController();
  final _title = TextEditingController();
  final _artist = TextEditingController();
  bool _toLibrary = false;
  String? _collecting;
  bool _ownsTrack = false;
  final _listing = ListingForm();

  PostKind _kind = PostKind.photos;
  List<StudioPhoto> _photos = const [];
  StudioVideo? _video;
  ({VideoDetails details, Uint8List still})? _videoLook;
  ChosenFile? _music;

  /// The track as it was chosen, so it can be trimmed again.
  ({String name, String path})? _wholeMusic;
  SoundPart? _musicPart;
  PostTags _tags = const PostTags();
  late SoundChoice? _sound = widget.sound;
  String? _error;
  bool _picking = false;
  String? _step;
  double? _done;

  bool get _sharing => _step != null;

  @override
  void dispose() {
    _dropVideo();
    for (final field in [_caption, _title, _artist]) {
      field.dispose();
    }
    _listing.dispose();
    super.dispose();
  }

  /// Opens a picker once at a time, and explains what went wrong if it fails.
  Future<void> _pick(Future<void> Function() pick) async {
    if (_picking || _sharing) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _error = null;
    });
    String? error;
    try {
      await pick();
    } on VideoException catch (e) {
      error = e.message;
    } on PlatformException catch (e) {
      debugPrint('Could not open the picker: ${e.code}');
      error = e.code.contains('denied')
          ? 'Allow MarzNet to use your camera and photos in the phone\u2019s Settings.'
          : 'That could not be opened. Please try again.';
    } catch (e) {
      debugPrint('Could not read a file: $e');
      error = 'That file could not be opened. Please try another one.';
    }
    if (!mounted) return;
    setState(() {
      _picking = false;
      _error = error;
    });
  }

  Future<void> _addPhotos({required bool camera}) => _pick(() async {
        final room = _maxPhotos - _photos.length;
        if (room <= 0) return;
        final chosen = camera
            ? [await _picker.pickImage(source: ImageSource.camera)].nonNulls.toList()
            // The phone's picker only takes a limit of two or more.
            : room == 1
                ? [await _picker.pickImage(source: ImageSource.gallery)].nonNulls.toList()
                : await _picker.pickMultiImage(limit: room);
        final added = [
          for (final photo in chosen.take(room))
            StudioPhoto(name: photo.name, original: await photo.readAsBytes()),
        ];
        if (!mounted || added.isEmpty) return;
        final first = _photos.length;
        setState(() => _photos = [..._photos, ...added]);
        // Straight into the editor. Closing it keeps them as they came.
        if (added.first.canEdit) await _openStudio(first);
      });

  Future<void> _openStudio(int index) async {
    FocusScope.of(context).unfocus();
    // GIFs stay where they are, and out of the editor.
    final photos = [for (final photo in _photos) if (photo.canEdit) photo];
    final start = photos.indexOf(_photos[index]);
    if (start < 0) return;
    final edited = await openPhotoStudio(
      context,
      photos,
      start: start,
      purpose: _kind == PostKind.product ? PhotoPurpose.listing : PhotoPurpose.post,
    );
    if (edited == null || !mounted) return;
    final next = edited.iterator;
    setState(() {
      _photos = [
        for (final photo in _photos)
          if (photo.canEdit && next.moveNext()) next.current else photo,
      ];
    });
  }

  Future<void> _chooseVideo({required bool camera}) => _pick(() async {
        final chosen = await _picker.pickVideo(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          // Longer ones from the library are trimmed in the editor.
          maxDuration: camera ? VideoLimits.length : null,
        );
        if (chosen == null) return;
        final details = await VideoPrep().check(chosen, canTrim: true);
        if (!mounted) return;
        // Straight into the editor. Closing it keeps the video as it came.
        await _openVideoStudio(
          StudioVideo(original: chosen, details: details, edit: VideoEdit.of(details)),
        );
      });

  Future<void> _openVideoStudio(StudioVideo video) async {
    final edited = await openVideoStudio(context, video);
    if (!mounted) return;
    final chosen = edited ?? video;
    if (!chosen.canShare) {
      throw const VideoException('Videos can be up to 60 seconds long. Please trim this one.');
    }
    final look = await VideoPrep().preview(chosen.file, cover: chosen.edit.coverInClip);
    if (!mounted) return;
    final old = _video?.finished;
    if (old?.path != chosen.finished?.path) unawaited(VideoMaker.discard(old));
    setState(() {
      _video = chosen;
      _videoLook = look;
    });
  }

  void _dropVideo() {
    unawaited(VideoMaker.discard(_video?.finished));
    _video = null;
    _videoLook = null;
    if (_kind == PostKind.video) _tags = _tags.copyWith(spots: const []);
  }

  Future<void> _chooseMusic() => _pick(() async {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['mp3', 'm4a', 'wav'],
          withData: true,
        );
        final file = result?.files.first;
        final bytes = file?.bytes;
        if (file == null || bytes == null) return;
        final wav = file.name.toLowerCase().endsWith('.wav');
        if (bytes.length >= (wav ? _maxWavBytes : _maxMusicBytes)) {
          throw const VideoException('That track is too large. Music can be up to 20 MB.');
        }
        if (!mounted) return;
        setState(() {
          _music = (name: file.name, bytes: bytes);
          _musicPart = null;
          final path = pathOfChosen(file);
          _wholeMusic = path == null ? null : (name: file.name, path: path);
          if (_title.text.isEmpty) {
            _title.text = file.name.replaceFirst(RegExp(r'\.\w+$'), '');
          }
        });
      });

  Future<void> _trimMusic() => _pick(() async {
        final (:name, :path) = _wholeMusic!;
        final trimmed = await SoundTrimPage.open(context, path, part: _musicPart);
        if (trimmed == null || !mounted) return;
        final (:bytes, :part) = trimmed;
        // A browser cuts to WAV, which the server makes smaller.
        if (part != null && bytes.length >= (kIsWeb ? _maxWavBytes : _maxMusicBytes)) {
          throw const VideoException('That part is too large. Please choose a shorter one.');
        }
        setState(() {
          _music = (name: part == null ? name : trimmedName(name), bytes: bytes);
          _musicPart = part;
        });
      });

  SoundUse get _soundUse => SoundUse(
        me: FirebaseAuth.instance.currentUser?.uid,
        video: _kind == PostKind.video ? _videoLook?.details.length : null,
        sells: _tags.items.isNotEmpty,
      );

  /// Finds a sound, or changes the part of the one that is chosen.
  Future<void> _addSound() async {
    FocusScope.of(context).unfocus();
    final now = _sound;
    final choice = now == null
        ? await chooseSound(context, _soundUse)
        : await SoundPartPage.open(context, now.sound, _soundUse);
    if (choice != null && mounted) setState(() => _sound = choice);
  }

  /// The draft, or null after showing what is missing.
  PostDraft? _draft() {
    final caption = _caption.text.trim();
    String? error;
    PostDraft? draft;
    switch (_kind) {
      case PostKind.photos:
        if (_photos.isEmpty) {
          error = 'Choose at least one photo.';
        } else {
          draft = PhotoDraft(
            photos: [for (final photo in _photos) photo.file],
            caption: caption,
            sound: _sound,
            tags: _tags.copyWith(reuseOff: false, spots: _tags.spotsOn(_photos.length)),
          );
        }
      case PostKind.video:
        if (_video == null) {
          error = 'Choose a video.';
        } else {
          draft = VideoDraft(
            video: _video!.file,
            cover: _video!.edit.coverInClip,
            caption: caption,
            sound: _sound,
            // The switch is only there for a video's own sound.
            tags: _tags.copyWith(
              reuseOff: _sound == null && _tags.reuseOff,
              spots: _tags.spotsOn(1),
            ),
          );
        }
      case PostKind.music:
        if (_music == null) {
          error = 'Choose a song, beat or sound.';
        } else if (_title.text.trim().isEmpty) {
          error = 'Give the track a title.';
        } else if (_toLibrary && _collecting == null) {
          error = 'Answer the question about PRS for Music.';
        } else if (_toLibrary && !_ownsTrack) {
          error = 'Confirm that you made it, or have permission.';
        } else {
          draft = MusicDraft(
            file: _music!,
            title: _title.text.trim(),
            artist: _artist.text.trim(),
            caption: caption,
            library: _toLibrary ? _collecting : null,
            tags: _tags.copyWith(reuseOff: false, spots: const []),
          );
        }
      case PostKind.product:
        final details = _listing.read();
        if (_photos.isEmpty) {
          error = 'Add at least one photo of the item.';
        } else if (details == null) {
          error = 'Some details are missing. They are marked above.';
        } else {
          draft = ProductDraft(
            photos: [for (final photo in _photos) photo.file],
            details: details,
          );
        }
    }
    if (_sound case final chosen?
        when error == null &&
            (_kind == PostKind.photos || _kind == PostKind.video) &&
            !_soundUse.allows(chosen.sound)) {
      error = 'This sound cannot be used in posts that sell something. Remove the sound or the items.';
      draft = null;
    }
    setState(() => _error = error);
    return draft;
  }

  Future<void> _share() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || _sharing) return;
    FocusScope.of(context).unfocus();
    final draft = _draft();
    if (draft == null) return;
    setState(() => _step = 'Getting ready');
    String? error, note;
    try {
      note = await _posts.share(
        draft,
        uid: uid,
        onProgress: (step, done) {
          if (mounted) {
            setState(() {
              _step = step;
              _done = done;
            });
          }
        },
      );
    } on VideoException catch (e) {
      error = e.message;
    } on PhotoException catch (e) {
      error = '$e';
    } on ServerException catch (e) {
      error = e.message;
    } catch (e) {
      debugPrint('Could not share a post: $e');
      error = 'Your post could not be shared. Nothing was lost, so please try again.';
    }
    if (!mounted) return;
    setState(() {
      _step = null;
      _done = null;
      _error = error;
      if (error == null) _clear();
    });
    if (error == null) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note ?? 'Shared.')));
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  /// Whether leaving would lose something.
  bool get _hasDraft =>
      _photos.isNotEmpty ||
      _video != null ||
      _music != null ||
      _sound != null ||
      !_tags.isEmpty ||
      [_caption, _title, _artist]
          .any((field) => field.text.trim().isNotEmpty) ||
      _listing.started;

  Future<void> _close() async {
    if (_sharing) return;
    final navigator = Navigator.of(context);
    if (_hasDraft) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Leave without sharing?'),
          content: const Text('What you have added here will be lost.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay')),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    navigator.pop();
  }

  void _clear() {
    for (final field in [_caption, _title, _artist]) {
      field.clear();
    }
    _listing.clear();
    _photos = const [];
    _dropVideo();
    _music = null;
    _wholeMusic = null;
    _musicPart = null;
    _toLibrary = false;
    _collecting = null;
    _ownsTrack = false;
    _tags = const PostTags();
    _sound = null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Create'),
          centerTitle: false,
          leading: IconButton(
            tooltip: 'Close',
            icon: const MarzIcon(MarzIcons.close),
            onPressed: _sharing ? null : _close,
          ),
          actions: [
            TextButton.icon(
              onPressed: _sharing
                  ? null
                  : () {
                      final uid = FirebaseAuth.instance.currentUser?.uid;
                      if (uid != null) createStory(context, uid: uid);
                    },
              icon: const MarzIcon(MarzIcons.story, size: 22),
              label: const Text('Story'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: AbsorbPointer(
                absorbing: _sharing,
                child: SingleChildScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PostKindPicker(
                            selected: _kind,
                            onSelected: (kind) => setState(() {
                              // A place on a photo means nothing on a video.
                              if (kind != _kind) _tags = _tags.copyWith(spots: const []);
                              _kind = kind;
                              _error = null;
                            }),
                          ),
                          const SizedBox(height: 16),
                          ...switch (_kind) {
                            PostKind.photos => [_photoStrip(), _soundTile(), ..._captionField()],
                            PostKind.video => [_videoBox(), _soundTile(), ..._captionField()],
                            PostKind.music => [_musicBox(), ..._musicFields(), ..._captionField()],
                            PostKind.product => [_photoStrip(), ..._productFields()],
                          },
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _footer(scheme),
          ],
        ),
      ),
    );
  }

  Widget _footer(ColorScheme scheme) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_error!, style: TextStyle(fontSize: 15, color: scheme.error)),
                  ),
                ),
              if (_sharing) ...[
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(_step!, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                    if (_step == 'Preparing your video')
                      TextButton(onPressed: _posts.cancelVideo, child: const Text('Cancel')),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: _done?.clamp(0, 1),
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(2),
                  color: scheme.secondary,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
                const SizedBox(height: 8),
                Text(
                  'Keep MarzNet open until this finishes.',
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
              ] else
                PrimaryButton(
                  label: _kind == PostKind.product ? 'List item' : 'Share',
                  onPressed: _picking ? null : _share,
                ),
            ],
          ),
        ),
      );

  Widget _photoStrip() => PhotoStrip(
        photos: [for (final photo in _photos) photo.file.bytes],
        limit: _maxPhotos,
        onCamera: () => _addPhotos(camera: true),
        onGallery: () => _addPhotos(camera: false),
        onRemove: (index) => setState(() {
          _photos = [..._photos]..removeAt(index);
          _tags = _tags.withoutPhoto(index);
        }),
        onEdit: (index) => _photos[index].canEdit ? _openStudio(index) : null,
      );

  Widget _soundTile() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: AddSoundTile(
          choice: _sound,
          onChoose: _addSound,
          onRemove: () => setState(() => _sound = null),
        ),
      );

  Widget _videoBox() {
    final video = _video, look = _videoLook;
    if (video == null || look == null) {
      return FileChoice(
        note: 'Up to 60 seconds. You can trim a longer one. Tall videos look best.',
        actions: [
          ('Record', MarzIcons.record, () => _chooseVideo(camera: true)),
          ('Choose a video', MarzIcons.videos, () => _chooseVideo(camera: false)),
        ],
      );
    }
    return VideoCard(
      still: look.still,
      shape: look.details.width / look.details.height,
      length: look.details.length,
      onEdit: () => _pick(() => _openVideoStudio(video)),
      onRemove: () => setState(_dropVideo),
    );
  }

  Widget _musicBox() => _music == null
      ? FileChoice(
          note: 'A song, beat or sound, as MP3, M4A or WAV. '
              'Only share what you have the right to use.',
          actions: [('Choose a file', MarzIcons.music, _chooseMusic)],
        )
      : Column(
          children: [
            ChosenFileTile(
              icon: MarzIcons.music,
              title: _music!.name,
              note: '${(_music!.bytes.length / 1024 / 1024).toStringAsFixed(1)} MB',
              onRemove: () => setState(() => _music = null),
            ),
            if (SoundCutter.canCut(_wholeMusic?.path))
              TrimButton(part: _musicPart, onPressed: _trimMusic),
          ],
        );

  List<Widget> _captionField() => [
        const SizedBox(height: 16),
        WordsField(label: 'Caption', controller: _caption, limit: 2200, lines: 3),
        const SizedBox(height: 14),
        TagTiles(
          tags: _tags,
          onChanged: (tags) => setState(() => _tags = tags),
          onPeople: _tagPeople,
          onItems: _tagItems,
          onPlace: _canPlace ? _placeTags : null,
          hasOwnSound: _kind == PostKind.video && _sound == null,
        ),
      ];

  bool get _canPlace => switch (_kind) {
        PostKind.photos => _photos.isNotEmpty,
        PostKind.video => _videoLook != null,
        _ => false,
      };

  /// Puts the tags on the photos or the video.
  Future<void> _placeTags() async {
    FocusScope.of(context).unfocus();
    final look = _videoLook, video = _video;
    final tags = await openTagStudio(
      context,
      _tags,
      _kind == PostKind.video
          ? [
              TagCanvas(
                still: look!.still,
                video: video!.file.path,
                length: look.details.length,
              ),
            ]
          : [for (final photo in _photos) TagCanvas(still: photo.file.bytes)],
      me: FirebaseAuth.instance.currentUser?.uid,
    );
    if (tags != null && mounted) setState(() => _tags = tags);
  }

  Future<void> _tagPeople() async {
    FocusScope.of(context).unfocus();
    final people = await Navigator.of(context).push<Map<String, Person>>(
      MaterialPageRoute(
        builder: (_) => TagPeoplePage(
          chosen: _tags.people,
          me: FirebaseAuth.instance.currentUser?.uid,
        ),
      ),
    );
    if (people != null && mounted) setState(() => _tags = _tags.copyWith(people: people));
  }

  Future<void> _tagItems() async {
    FocusScope.of(context).unfocus();
    final items = await Navigator.of(context).push<List<FeedPost>>(
      MaterialPageRoute(builder: (_) => TagItemsPage(chosen: _tags.items)),
    );
    if (items != null && mounted) setState(() => _tags = _tags.copyWith(items: items));
  }

  List<Widget> _musicFields() => [
        const SizedBox(height: 16),
        WordsField(label: 'Title', controller: _title, limit: 120),
        const SizedBox(height: 14),
        WordsField(label: 'Artist', controller: _artist, limit: 120),
        const SizedBox(height: 14),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const MarzIcon(MarzIcons.sound, size: 26),
          title: const Text('Add it to Sounds too'),
          subtitle: const Text(
            'Others can use up to 60 seconds of it in posts that do not sell anything.',
          ),
          value: _toLibrary,
          onChanged: _sharing ? null : (on) => setState(() => _toLibrary = on),
        ),
        if (_toLibrary) ...[
          const SizedBox(height: 6),
          const Text(
            'Does anyone who wrote or performed it belong to PRS for Music, PPL or a similar group?',
            style: TextStyle(fontSize: 15, height: 1.4),
          ),
          const SizedBox(height: 8),
          ChoiceChips<String>(
            options: const ['no', 'yes', 'unsure'],
            label: (answer) => switch (answer) { 'no' => 'No', 'yes' => 'Yes', _ => 'Not sure' },
            selected: {if (_collecting case final answer?) answer},
            onTap: (answer) => setState(() => _collecting = answer),
          ),
          if (_collecting == 'yes' || _collecting == 'unsure')
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'People can listen to it in Sounds, but nobody else can use it in posts for now. '
                'The group may control some of the rights.',
                style: TextStyle(fontSize: 14, height: 1.4),
              ),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('I made it, or I have permission from everyone who did.'),
            value: _ownsTrack,
            onChanged: _sharing ? null : (on) => setState(() => _ownsTrack = on ?? false),
          ),
        ],
        const SellMusicTile(),
      ];

  List<Widget> _productFields() => [
        const SizedBox(height: 16),
        ListingFields(form: _listing),
      ];
}

/// Photos, Video, Music or Sell.
class PostKindPicker extends StatelessWidget {
  const PostKindPicker({super.key, required this.selected, required this.onSelected});

  final PostKind selected;
  final ValueChanged<PostKind> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final kind in PostKind.values)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: kind == PostKind.values.last ? 0 : 8),
              child: Semantics(
                button: true,
                selected: kind == selected,
                child: Material(
                  color: kind == selected ? scheme.primaryContainer : scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onSelected(kind),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                      child: Column(
                        children: [
                          MarzIcon(
                            kind.icon,
                            on: kind == selected,
                            color: kind == selected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            child: Text(
                              kind.label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: kind == selected
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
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

/// The chosen photos in order, with ways to add more. The first is the cover.
class PhotoStrip extends StatelessWidget {
  const PhotoStrip({
    super.key,
    required this.photos,
    required this.limit,
    required this.onCamera,
    required this.onGallery,
    required this.onRemove,
    this.onEdit,
  });

  final List<Uint8List> photos;
  final int limit;
  final VoidCallback onCamera;
  final VoidCallback onGallery;
  final ValueChanged<int> onRemove;

  /// Opens a photo in the editor.
  final ValueChanged<int>? onEdit;

  @override
  Widget build(BuildContext context) {
    if (photos.isEmpty) {
      return FileChoice(
        note: 'Up to $limit photos. The first one is the cover.',
        actions: [
          ('Camera', MarzIcons.camera, onCamera),
          ('Choose photos', MarzIcons.photo, onGallery),
        ],
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) => ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  GestureDetector(
                    onTap: onEdit == null ? null : () => onEdit!(index),
                    child: Image.memory(
                      photos[index],
                      width: 116,
                      height: 150,
                      fit: BoxFit.cover,
                      // Camera photos are far larger than this.
                      cacheWidth: 400,
                      semanticLabel: 'Photo ${index + 1}. Tap to edit.',
                      errorBuilder: (_, __, ___) => Container(
                        width: 116,
                        color: scheme.surfaceContainer,
                        child: const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                  if (onEdit != null)
                    const Positioned(left: 8, bottom: 8, child: _EditBadge()),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: IconButton(
                      tooltip: 'Remove photo ${index + 1}',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0x99000000),
                        foregroundColor: Colors.white,
                        minimumSize: const Size.square(28),
                        padding: EdgeInsets.zero,
                      ),
                      icon: const MarzIcon(MarzIcons.close, size: 14),
                      onPressed: () => onRemove(index),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (photos.length < limit)
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: onGallery,
                icon: const MarzIcon(MarzIcons.photo, size: 22),
                label: const Text('Add photos'),
              ),
              TextButton.icon(
                onPressed: onCamera,
                icon: const MarzIcon(MarzIcons.camera, size: 22),
                label: const Text('Camera'),
              ),
            ],
          ),
      ],
    );
  }
}

/// Says that tapping what is behind it opens the editor.
class _EditBadge extends StatelessWidget {
  const _EditBadge();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
        child: ExcludeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color(0x99000000),
              borderRadius: BorderRadius.all(Radius.circular(8)),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(7, 4, 9, 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MarzIcon(MarzIcons.draw, size: 15, color: Colors.white),
                  SizedBox(width: 5),
                  Text(
                    'Edit',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// The chosen video, as its cover. Tapping it opens the editor.
class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.still,
    required this.shape,
    required this.length,
    required this.onEdit,
    required this.onRemove,
  });

  final Uint8List still;

  /// Width over height.
  final double shape;
  final Duration length;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300),
          child: AspectRatio(
            aspectRatio: shape.clamp(9 / 16, 16 / 9),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: onEdit,
                    child: Image.memory(
                      still,
                      fit: BoxFit.cover,
                      cacheWidth: 1000,
                      gaplessPlayback: true,
                      semanticLabel: 'Your video, ${length.inSeconds} seconds. Tap to edit.',
                      errorBuilder: (context, _, __) => ColoredBox(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        child: const Center(child: MarzIcon(MarzIcons.videos, size: 34)),
                      ),
                    ),
                  ),
                  const Positioned(left: 10, bottom: 10, child: _EditBadge()),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: ExcludeSemantics(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          clockOf(length),
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: IconButton(
                      tooltip: 'Remove the video',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0x99000000),
                        foregroundColor: Colors.white,
                        minimumSize: const Size.square(32),
                        padding: EdgeInsets.zero,
                      ),
                      icon: const MarzIcon(MarzIcons.close, size: 15),
                      onPressed: onRemove,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
