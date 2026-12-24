import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_service.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_studio_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/marz_icon.dart';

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
  const PostPage({super.key});

  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  static const _maxPhotos = 10;
  static const _maxMusicBytes = 20 * 1024 * 1024;
  static const _maxWavBytes = 100 * 1024 * 1024;

  final _picker = ImagePicker();
  final _posts = PostService();
  final _caption = TextEditingController();
  final _title = TextEditingController();
  final _artist = TextEditingController();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();

  PostKind _kind = PostKind.photos;
  List<StudioPhoto> _photos = const [];
  XFile? _video;
  VideoDetails? _videoDetails;
  ChosenFile? _music;
  FeedPost? _item;
  String _currency = 'GBP';
  String? _nameError;
  String? _priceError;
  String? _error;
  bool _picking = false;
  String? _step;
  double? _done;

  bool get _sharing => _step != null;

  @override
  void dispose() {
    for (final field in [_caption, _title, _artist, _name, _description, _price]) {
      field.dispose();
    }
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
        final video = await _picker.pickVideo(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          maxDuration: VideoLimits.length,
        );
        if (video == null) return;
        final details = await VideoPrep().check(video);
        if (!mounted) return;
        setState(() {
          _video = video;
          _videoDetails = details;
        });
      });

  Future<void> _chooseMusic() => _pick(() async {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['mp3', 'm4a', 'wav'],
          withData: true,
        );
        final file = result?.files.first;
        final bytes = file?.bytes;
        if (file == null || bytes == null) return;
        final wav = file.name.toLowerCase().endsWith('.wav') && !kIsWeb;
        if (bytes.length >= (wav ? _maxWavBytes : _maxMusicBytes)) {
          throw const VideoException('That track is too large. Music can be up to 20 MB.');
        }
        if (!mounted) return;
        setState(() {
          _music = (name: file.name, bytes: bytes);
          if (_title.text.isEmpty) {
            _title.text = file.name.replaceFirst(RegExp(r'\.\w+$'), '');
          }
        });
      });

  /// The draft, or null after showing what is missing.
  PostDraft? _draft() {
    final caption = _caption.text.trim();
    String? error;
    PostDraft? draft;
    setState(() {
      _nameError = null;
      _priceError = null;
    });
    switch (_kind) {
      case PostKind.photos:
        if (_photos.isEmpty) {
          error = 'Choose at least one photo.';
        } else {
          draft = PhotoDraft(photos: [for (final photo in _photos) photo.file], caption: caption, itemId: _item?.id);
        }
      case PostKind.video:
        if (_video == null) {
          error = 'Choose a video.';
        } else {
          draft = VideoDraft(video: _video!, caption: caption, itemId: _item?.id);
        }
      case PostKind.music:
        if (_music == null) {
          error = 'Choose a song, beat or sound.';
        } else if (_title.text.trim().isEmpty) {
          error = 'Give the track a title.';
        } else {
          draft = MusicDraft(
            file: _music!,
            title: _title.text.trim(),
            artist: _artist.text.trim(),
            caption: caption,
            itemId: _item?.id,
          );
        }
      case PostKind.product:
        final price = readPrice(_price.text, _currency);
        final name = _name.text.trim();
        if (name.isEmpty) _nameError = 'Say what you are selling.';
        if (price == null) _priceError = 'Enter a price above zero, like 12.50.';
        if (_photos.isEmpty) error = 'Add at least one photo of the item.';
        if (error == null && name.isNotEmpty && price != null) {
          draft = ProductDraft(
            photos: [for (final photo in _photos) photo.file],
            name: name,
            description: _description.text.trim(),
            price: price,
          );
        }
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
    String? error;
    try {
      await _posts.share(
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
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Shared.')));
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  /// Whether leaving would lose something.
  bool get _hasDraft =>
      _photos.isNotEmpty ||
      _video != null ||
      _music != null ||
      [_caption, _title, _artist, _name, _description, _price]
          .any((field) => field.text.trim().isNotEmpty);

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
    for (final field in [_caption, _title, _artist, _name, _description, _price]) {
      field.clear();
    }
    _photos = const [];
    _video = null;
    _videoDetails = null;
    _music = null;
    _item = null;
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
                              _kind = kind;
                              _error = null;
                            }),
                          ),
                          const SizedBox(height: 16),
                          ...switch (_kind) {
                            PostKind.photos => [_photoStrip(), ..._captionField()],
                            PostKind.video => [_videoBox(scheme), ..._captionField()],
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
        onRemove: (index) => setState(() => _photos = [..._photos]..removeAt(index)),
        onEdit: (index) => _photos[index].canEdit ? _openStudio(index) : null,
      );

  Widget _videoBox(ColorScheme scheme) {
    final details = _videoDetails;
    if (_video == null || details == null) {
      return _Choice(
        note: 'Up to 60 seconds. Tall videos look best.',
        actions: [
          ('Record', MarzIcons.record, () => _chooseVideo(camera: true)),
          ('Choose a video', MarzIcons.videos, () => _chooseVideo(camera: false)),
        ],
      );
    }
    final seconds = details.length.inSeconds;
    return _Chosen(
      icon: MarzIcons.videos,
      title: 'Video ready',
      note: '${seconds < 1 ? 1 : seconds} seconds',
      onRemove: () => setState(() {
        _video = null;
        _videoDetails = null;
      }),
    );
  }

  Widget _musicBox() => _music == null
      ? _Choice(
          note: 'A song, beat or sound, as MP3, M4A or WAV. '
              'Only share what you have the right to use.',
          actions: [('Choose a file', MarzIcons.music, _chooseMusic)],
        )
      : _Chosen(
          icon: MarzIcons.music,
          title: _music!.name,
          note: '${(_music!.bytes.length / 1024 / 1024).toStringAsFixed(1)} MB',
          onRemove: () => setState(() => _music = null),
        );

  List<Widget> _captionField() => [
        const SizedBox(height: 16),
        _Words(label: 'Caption', controller: _caption, limit: 2200, lines: 3),
        const SizedBox(height: 14),
        if (_item case final item?)
          ItemCard(
            item: item,
            onTap: _linkItem,
            trailing: IconButton(
              tooltip: 'Remove the linked item',
              icon: const MarzIcon(MarzIcons.close, size: 20),
              onPressed: () => setState(() => _item = null),
            ),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _linkItem,
              icon: const MarzIcon(MarzIcons.tag, size: 22),
              label: const Text('Link an item you sell'),
            ),
          ),
      ];

  Future<void> _linkItem() async {
    FocusScope.of(context).unfocus();
    final item = await chooseItem(context);
    if (item != null && mounted) setState(() => _item = item);
  }

  List<Widget> _musicFields() => [
        const SizedBox(height: 16),
        _Words(label: 'Title', controller: _title, limit: 120),
        const SizedBox(height: 14),
        _Words(label: 'Artist', controller: _artist, limit: 120),
        const SizedBox(height: 14),
        const _SellingSoon(),
      ];

  List<Widget> _productFields() => [
        const SizedBox(height: 16),
        _Words(label: 'What are you selling?', controller: _name, limit: 120, error: _nameError),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Words(
                label: 'Price',
                controller: _price,
                limit: 10,
                error: _priceError,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 116,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Label('Currency'),
                  DropdownButtonFormField<String>(
                    initialValue: _currency,
                    items: [
                      for (final currency in ['GBP', 'EUR', 'USD', 'CAD', 'AUD', 'JPY'])
                        DropdownMenuItem(value: currency, child: Text(currency)),
                    ],
                    onChanged: (currency) => setState(() => _currency = currency ?? _currency),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Words(label: 'Description', controller: _description, limit: 5000, lines: 4),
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
      return _Choice(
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
                    const Positioned(
                      left: 8,
                      bottom: 8,
                      child: IgnorePointer(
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
                      ),
                    ),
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

/// An empty space with the ways to fill it.
class _Choice extends StatelessWidget {
  const _Choice({required this.note, required this.actions});

  final String note;
  final List<(String, MarzIcons, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (label, icon, onPressed) in actions)
                OutlinedButton.icon(
                  onPressed: onPressed,
                  style: OutlinedButton.styleFrom(backgroundColor: scheme.surface),
                  icon: MarzIcon(icon, size: 22),
                  label: Text(label),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            note,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Selling files is planned. Until buyers can pay and the full file can be
/// kept from people who have not, this only says that it is coming.
class _SellingSoon extends StatelessWidget {
  const _SellingSoon();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Row(
        children: [
          MarzIcon(MarzIcons.tag, on: false, size: 22, color: scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Sell this song, beat or sound',
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              'Coming soon',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// A video or track that has been chosen.
class _Chosen extends StatelessWidget {
  const _Chosen({
    required this.icon,
    required this.title,
    required this.note,
    required this.onRemove,
  });

  final MarzIcons icon;
  final String title;
  final String note;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        leading: MarzIcon(icon, color: scheme.onSurface, size: 30),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(note),
        trailing: IconButton(
          tooltip: 'Remove',
          icon: const MarzIcon(MarzIcons.close, size: 20),
          onPressed: onRemove,
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
}

class _Words extends StatelessWidget {
  const _Words({
    required this.label,
    required this.controller,
    required this.limit,
    this.lines = 1,
    this.error,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final int limit;
  final int lines;
  final String? error;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(child: _Label(label)),
          Semantics(
            label: label,
            child: TextField(
              controller: controller,
              minLines: lines,
              maxLines: lines == 1 ? 1 : lines + 4,
              keyboardType: keyboardType,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [LengthLimitingTextInputFormatter(limit)],
              decoration: InputDecoration(errorText: error),
            ),
          ),
        ],
      );
}
