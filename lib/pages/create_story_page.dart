import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_service.dart' show ShareProgress;
import 'package:myapp/services/server.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/sounds/sound_library_page.dart';
import 'package:myapp/sounds/sound_part_page.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_studio_page.dart';
import 'package:myapp/studio/video_edit.dart';
import 'package:myapp/studio/video_maker.dart';
import 'package:myapp/studio/video_studio_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';

enum _From {
  takePhoto('Take a photo', MarzIcons.camera),
  recordVideo('Record a video', MarzIcons.record),
  photos('Choose a photo', MarzIcons.photo),
  videos('Choose a video', MarzIcons.videos);

  const _From(this.label, this.icon);

  final String label;
  final MarzIcons icon;

  bool get isVideo => this == recordVideo || this == videos;
  ImageSource get source =>
      this == takePhoto || this == recordVideo ? ImageSource.camera : ImageSource.gallery;
}

/// Asks for a photo or video, then opens the page that shares it as a story.
Future<void> createStory(BuildContext context, {required String uid}) async {
  final from = await showModalBottomSheet<_From>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final from in _From.values)
            // Browsers cannot shrink a video first.
            if (!kIsWeb || !from.isVideo)
              ListTile(
                leading: MarzIcon(from.icon),
                title: Text(from.label),
                onTap: () => Navigator.pop(context, from),
              ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (from == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  void say(String message) => messenger.showSnackBar(SnackBar(content: Text(message)));
  XFile? made;
  try {
    final picker = ImagePicker();
    final StoryDraft draft;
    final Uint8List picture;
    Duration? length;
    if (from.isVideo) {
      final chosen = await picker.pickVideo(
        source: from.source,
        // Longer ones from the library are trimmed in the editor.
        maxDuration: from == _From.recordVideo ? VideoLimits.length : null,
      );
      if (chosen == null) return;
      final details = await VideoPrep().check(chosen, canTrim: true);
      if (!context.mounted) return;
      final video = await openVideoStudio(
        context,
        StudioVideo(original: chosen, details: details, edit: VideoEdit.of(details)),
      );
      if (video == null) return;
      made = video.finished;
      final cover = video.edit.coverInClip;
      final preview = await VideoPrep().preview(video.file, cover: cover);
      draft = VideoStory(video.file, cover: cover);
      picture = preview.still;
      length = preview.details.length;
    } else {
      // Uploading shrinks it, once, so do not lose quality here as well.
      final photo = await picker.pickImage(source: from.source);
      if (photo == null) return;
      var chosen = StudioPhoto(name: photo.name, original: await photo.readAsBytes());
      if (chosen.canEdit && context.mounted) {
        final edited = await openPhotoStudio(context, [chosen], purpose: PhotoPurpose.story);
        if (edited == null) return;
        chosen = edited.single;
      }
      picture = chosen.file.bytes;
      draft = PhotoStory(chosen.file);
    }
    final stories = StoryService();
    final shared = await navigator.push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CreateStoryPage(
          image: picture,
          videoLength: length,
          onCancel: stories.cancelVideo,
          me: uid,
          onShare: (caption, audience, sound, onProgress) => stories.create(
            draft,
            uid: uid,
            caption: caption,
            audience: audience,
            sound: sound,
            onProgress: onProgress,
          ),
        ),
      ),
    );
    if (shared == true) say('Your story is up for 24 hours.');
  } on VideoException catch (e) {
    say(e.message);
  } on PlatformException catch (e) {
    debugPrint('Could not open the picker: ${e.code}');
    say(
      e.code.contains('denied')
          ? 'Allow MarzNet to use your camera and photos in the phone\u2019s Settings.'
          : 'That could not be opened. Please try again.',
    );
  } finally {
    unawaited(VideoMaker.discard(made));
  }
}

/// Shows what was chosen, with room for a few words, before it is shared.
class CreateStoryPage extends StatefulWidget {
  const CreateStoryPage({
    super.key,
    required this.image,
    required this.onShare,
    this.videoLength,
    this.me,
    this.onCancel,
  });

  /// The photo, or a still from the video.
  final Uint8List image;

  /// Given for a video.
  final Duration? videoLength;

  /// Whose story it is. They can always use their own sounds.
  final String? me;
  final Future<void> Function(
    String caption,
    StoryAudience audience,
    SoundChoice? sound,
    ShareProgress onProgress,
  ) onShare;

  /// Stops a video being prepared.
  final VoidCallback? onCancel;

  @override
  State<CreateStoryPage> createState() => _CreateStoryPageState();
}

class _CreateStoryPageState extends State<CreateStoryPage> {
  // Whatever was chosen last, until the app closes.
  static StoryAudience _audience = StoryAudience.everyone;

  final _caption = TextEditingController();
  SoundChoice? _sound;
  String? _step;
  double? _done;
  String? _error;

  bool get _sharing => _step != null;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _addSound() async {
    FocusScope.of(context).unfocus();
    final use = SoundUse(me: widget.me, video: widget.videoLength);
    final choice = _sound == null
        ? await chooseSound(context, use)
        : await SoundPartPage.open(context, _sound!.sound, use);
    if (choice != null && mounted) setState(() => _sound = choice);
  }

  Future<void> _share() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = 'Getting ready';
      _done = null;
      _error = null;
    });
    String error;
    try {
      await widget.onShare(_caption.text.trim(), _audience, _sound, (step, done) {
        if (!mounted) return;
        setState(() {
          _step = step;
          _done = done;
        });
      });
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on VideoException catch (e) {
      error = e.message;
    } on PhotoException catch (e) {
      error = '$e';
    } on ServerException catch (e) {
      error = e.message;
    } catch (e) {
      debugPrint('Could not share the story: $e');
      error = 'Your story could not be shared. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _step = null;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      // Leaving half way through would hide whether it was shared.
      canPop: !_sharing,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const MarzIcon(MarzIcons.close),
            onPressed: _sharing ? null : () => Navigator.of(context).pop(false),
          ),
          title: const Text('Your story'),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _preview(scheme)),
                const SizedBox(height: 12),
                TextField(
                  controller: _caption,
                  enabled: !_sharing,
                  minLines: 1,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  inputFormatters: [LengthLimitingTextInputFormatter(200)],
                  decoration: const InputDecoration(hintText: 'Add a caption'),
                ),
                const SizedBox(height: 12),
                if (_sharing) ..._progress(scheme) else ..._choices(scheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(ColorScheme scheme) => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: scheme.surfaceContainer,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                widget.image,
                fit: BoxFit.contain,
                // Camera photos are far larger than the screen.
                cacheWidth: 1440,
                semanticLabel: 'What you chose',
                errorBuilder: (_, __, ___) =>
                    const Center(child: Text('This photo cannot be previewed.')),
              ),
              if (widget.videoLength case final length?)
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    margin: const EdgeInsets.all(12),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xB3000000),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const MarzIcon(MarzIcons.record, size: 18, color: Colors.white),
                        const SizedBox(width: 6),
                        Text(
                          '${length.inSeconds < 1 ? 1 : length.inSeconds} sec',
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  List<Widget> _choices(ColorScheme scheme) => [
        AddSoundTile(
          choice: _sound,
          onChoose: _addSound,
          onRemove: () => setState(() => _sound = null),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Who can see it',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            SegmentedButton<StoryAudience>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: scheme.primaryContainer,
                selectedForegroundColor: scheme.onPrimaryContainer,
              ),
              segments: [
                for (final audience in StoryAudience.values)
                  ButtonSegment(value: audience, label: Text(audience.label)),
              ],
              selected: {_audience},
              onSelectionChanged: (chosen) => setState(() => _audience = chosen.single),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(_error!, style: TextStyle(fontSize: 15, color: scheme.error)),
            ),
          ),
        const SizedBox(height: 12),
        PrimaryButton(label: 'Share story', onPressed: _share),
      ];

  List<Widget> _progress(ColorScheme scheme) => [
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(_step!, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
            if (_step == 'Preparing your video' && widget.onCancel != null)
              TextButton(onPressed: widget.onCancel, child: const Text('Cancel')),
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
      ];
}
