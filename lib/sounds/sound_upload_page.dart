import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/sounds/sound_trim_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// The longest short sound. The server has the same limit in sound.ts.
const longestShortSound = Duration(seconds: 60);

/// What someone says about a sound they are adding.
class SoundForm {
  SoundForm({this.isShort = false});

  /// A short one for everyone's posts, which needs no questions about rights:
  /// the terms cover it. Beats and full tracks do.
  bool isShort;

  static const shortKinds = [SoundKind.original, SoundKind.effect, SoundKind.music];
  final title = TextEditingController();
  final artist = TextEditingController();
  final rightsHolder = TextEditingController();
  final sourceUrl = TextEditingController();
  final credit = TextEditingController();
  SoundKind? kind;
  SoundGenre? genre;
  Set<SoundMood> moods = {};

  /// Whether a rights group, such as PRS for Music, may be involved.
  String? collecting;
  bool allowReuse = false;
  bool allowCommercial = false;
  int maxClipSeconds = 30;
  bool confirmed = false;

  /// Only for MarzNet's staff, adding a free sound that someone else made.
  bool forLibrary = false;
  SoundLicence? licence;

  /// The first thing that is missing, in words, or null.
  String? get problem => title.text.trim().isEmpty
      ? 'Give the sound a title.'
      : isShort
          ? null
          : artist.text.trim().isEmpty
          ? 'Say who made it.'
          : kind == null
              ? 'Choose what kind of sound it is.'
              : kind!.hasGenre && genre == null
                  ? 'Choose a genre.'
                  : rightsHolder.text.trim().isEmpty
                      ? 'Say who owns the rights.'
                      : forLibrary && licence == null
                          ? 'Choose the licence.'
                          : !forLibrary && collecting == null
                              ? 'Answer the question about PRS for Music.'
                              : !confirmed
                                  ? 'Confirm that you may share this sound.'
                                  : null;

  Map<String, dynamic> toMap() => isShort
      ? {
          'lane': 'casual',
          'title': title.text.trim(),
          'kind': (shortKinds.contains(kind) ? kind! : SoundKind.original).name,
        }
      : {
        'title': title.text.trim(),
        'artist': artist.text.trim(),
        'kind': kind!.name,
        if (kind!.hasGenre) 'genre': genre!.name,
        'moods': [for (final mood in moods) mood.name],
        'rightsHolder': rightsHolder.text.trim(),
        if (!forLibrary) 'collecting': collecting,
        'confirmed': confirmed,
        'allowReuse': forLibrary || (allowReuse && collecting == 'no'),
        'allowCommercial': forLibrary || (allowReuse && allowCommercial && collecting == 'no'),
        'maxClipSeconds': maxClipSeconds,
        if (forLibrary)
          'library': {
            'licence': licence!.id,
            'sourceUrl': sourceUrl.text.trim(),
            'credit': credit.text.trim(),
          },
      };

  void dispose() {
    for (final field in [title, artist, rightsHolder, sourceUrl, credit]) {
      field.dispose();
    }
  }
}

/// Adds a sound to the library. Returns true once it is there.
class SoundUploadPage extends StatefulWidget {
  const SoundUploadPage({super.key});

  @override
  State<SoundUploadPage> createState() => _SoundUploadPageState();
}

class _SoundUploadPageState extends State<SoundUploadPage> {
  static const _mostBytes = 50 * 1024 * 1024;

  final _form = SoundForm(isShort: true);
  final _uploads = MediaUploadService();
  PlatformFile? _file;

  /// The part to use instead of all of [_file].
  TrimmedSound? _trimmed;
  XFile? _picture;
  Uint8List? _pictureBytes;
  bool _isStaff = false;
  String? _step;
  double? _done;
  String? _error;

  /// Kept after a problem on the server, so nothing uploads twice.
  String? _sentFile;

  @override
  void initState() {
    super.initState();
    SoundService.isStaff().then((staff) {
      if (mounted && staff) setState(() => _isStaff = true);
    });
  }

  Future<void> _explainCheck(String like) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('We are checking this one'),
          content: Text(
            'It sounds like \u201c$like\u201d. If that is yours, there is nothing to do. MarzNet '
            'looks at it, and only you can see it until then.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
          ],
        ),
      );

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  Future<void> _chooseFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp3', 'm4a', 'wav'],
        withData: true,
      );
      final file = result?.files.first;
      if (file == null || !mounted) return;
      if (file.bytes == null || file.bytes!.length >= _mostBytes) {
        setState(() => _error = 'That file is too large. Sounds can be up to 50 MB.');
        return;
      }
      setState(() {
        _file = file;
        _trimmed = null;
        _sentFile = null;
        _error = null;
        if (_form.title.text.isEmpty) {
          _form.title.text = file.name.replaceFirst(RegExp(r'\.\w+$'), '');
        }
      });
    } catch (e) {
      debugPrint('Could not open a sound: $e');
      if (mounted) setState(() => _error = 'That file could not be opened. Please try another one.');
    }
  }

  Future<void> _trim() async {
    FocusScope.of(context).unfocus();
    final trimmed = await SoundTrimPage.open(
      context,
      _file!.path!,
      part: _trimmed?.part,
      longest: _form.isShort ? longestShortSound : null,
    );
    if (trimmed == null || !mounted) return;
    setState(() {
      _trimmed = trimmed.part == null ? null : trimmed;
      _sentFile = null;
      _error = null;
    });
  }

  Future<void> _choosePicture() async {
    try {
      final picture = await ImagePicker().pickImage(source: ImageSource.gallery);
      final bytes = await picture?.readAsBytes();
      if (picture == null || !mounted) return;
      setState(() {
        _picture = picture;
        _pictureBytes = bytes;
      });
    } catch (e) {
      debugPrint('Could not open a picture: $e');
      if (mounted) setState(() => _error = 'That picture could not be opened.');
    }
  }

  /// Whether this has to be trimmed before it can be a short sound.
  Future<bool> _isTooLong() async {
    if (!_form.isShort) return false;
    if (_trimmed?.part case final part?) return part.end - part.start > longestShortSound;
    if (!SoundCutter.canCut(_file!.path)) return false;
    try {
      return await const SoundCutter().lengthOf(_file!.path!) >
          longestShortSound + const Duration(seconds: 1);
    } catch (e) {
      // The server measures it too.
      debugPrint('Could not measure a sound: $e');
      return false;
    }
  }

  Future<void> _add() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final file = _file;
    if (uid == null || _step != null) return;
    FocusScope.of(context).unfocus();
    final problem = file == null ? 'Choose an audio file.' : _form.problem;
    setState(() => _error = problem);
    if (problem != null) return;
    if (await _isTooLong()) {
      if (mounted) setState(() => _error = 'Short sounds can be up to 60 seconds. Trim this one first.');
      return;
    }
    if (!mounted || _step != null) return;
    String? artwork;
    String? error;
    setState(() => _step = 'Uploading');
    try {
      _sentFile ??= await _uploads.uploadRecording(
        uid: uid,
        fileName: _trimmed == null ? file!.name : trimmedName(file!.name),
        bytes: _trimmed?.bytes ?? file.bytes!,
        onProgress: (done) {
          if (mounted) setState(() => _done = done);
        },
      );
      if (_picture case final picture?) {
        artwork = await _uploads.uploadPhoto(
          uid: uid,
          fileName: picture.name,
          bytes: _pictureBytes!,
          size: PhotoSize.profile,
        );
      }
      if (mounted) {
        setState(() {
          _step = 'Preparing your sound';
          _done = null;
        });
      }
      final like = await Server.createSound({
        ..._form.toMap(),
        'upload': _sentFile,
        if (artwork != null) 'artworkUrl': artwork,
      });
      soundsChanged.value++;
      if (like != null && mounted) await _explainCheck(like);
      if (mounted) Navigator.pop(context, true);
      return;
    } on ServerException catch (e) {
      error = e.message;
    } on PhotoException catch (e) {
      error = '$e';
    } catch (e) {
      debugPrint('Could not add a sound: $e');
      error = 'Your sound could not be added. Nothing was lost, so please try again.';
    }
    await _uploads.deleteFiles([artwork]);
    if (!mounted) return;
    setState(() {
      _step = null;
      _done = null;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _step != null;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Add a sound')),
        body: Column(
          children: [
            Expanded(
              child: AbsorbPointer(
                absorbing: busy,
                child: SingleChildScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ChoiceChips<bool>(
                            options: const [true, false],
                            label: (short) => short ? 'Short sound' : 'Beat or full track',
                            selected: {_form.isShort},
                            onTap: (short) => setState(() {
                              _form.isShort = short;
                              _error = null;
                            }),
                          ),
                          const SizedBox(height: 12),
                          _file == null
                              ? FileChoice(
                                  note: _form.isShort
                                      ? 'Up to 60 seconds, as MP3, M4A or WAV. You can trim a longer one.'
                                      : 'MP3, M4A or WAV, up to 10 minutes.',
                                  actions: [('Choose a file', MarzIcons.music, _chooseFile)],
                                )
                              : ChosenFileTile(
                                  icon: MarzIcons.music,
                                  title: _file!.name,
                                  note: '${((_trimmed?.bytes.length ?? _file!.size) / 1024 / 1024).toStringAsFixed(1)} MB',
                                  onRemove: () => setState(() {
                                    _file = null;
                                    _trimmed = null;
                                    _sentFile = null;
                                  }),
                                ),
                          if (_file != null && !kIsWeb && SoundCutter.canCut(_file!.path))
                            TrimButton(part: _trimmed?.part, onPressed: _trim),
                          const SizedBox(height: 16),
                          SoundFields(
                            form: _form,
                            isStaff: _isStaff,
                            onChanged: () => setState(() {}),
                            picture: _pictureBytes,
                            onPicture: _choosePicture,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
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
                    if (busy) ...[
                      Semantics(
                        liveRegion: true,
                        child: Text(_step!, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: _done?.clamp(0, 1),
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                        color: scheme.secondary,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ] else
                      PrimaryButton(label: 'Add sound', onPressed: _add),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The questions about a sound, apart from its file.
class SoundFields extends StatelessWidget {
  const SoundFields({
    super.key,
    required this.form,
    required this.onChanged,
    this.isStaff = false,
    this.picture,
    this.onPicture,
  });

  final SoundForm form;
  final VoidCallback onChanged;
  final bool isStaff;
  final Uint8List? picture;
  final VoidCallback? onPicture;

  void _set(VoidCallback change) {
    change();
    onChanged();
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(top: 26, bottom: 12),
        child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.4, color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              label: picture == null ? 'Add a picture' : 'Change the picture',
              child: InkWell(
                onTap: onPicture,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 88,
                  height: 88,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: picture == null
                      ? Center(child: MarzIcon(MarzIcons.photo, color: scheme.onSurfaceVariant))
                      : Image.memory(picture!, fit: BoxFit.cover, cacheWidth: 300),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(child: WordsField(label: 'Title', controller: form.title, limit: 120)),
          ],
        ),
        if (form.isShort) ...[
          const SizedBox(height: 16),
          const FieldLabel('Kind of sound'),
          ChoiceChips<SoundKind>(
            options: SoundForm.shortKinds,
            label: (kind) => kind.label,
            selected: {SoundForm.shortKinds.contains(form.kind) ? form.kind! : SoundKind.original},
            onTap: (kind) => _set(() => form.kind = kind),
          ),
          const SizedBox(height: 16),
          Text(
            'Only add what you made. Anyone can use it in posts that do not sell anything, and you '
            'can stop that at any time.',
            style: quiet,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => openLegal(context, LegalDocument.terms),
              child: const Text('Read the terms'),
            ),
          ),
        ] else
          ..._everything(quiet),
      ],
    );
  }

  /// What a beat or full track needs, as people can use it in more ways.
  List<Widget> _everything(TextStyle quiet) => [
        const SizedBox(height: 14),
        WordsField(label: 'Artist or creator', controller: form.artist, limit: 120),
        const SizedBox(height: 16),
        const FieldLabel('Kind of sound'),
        ChoiceChips<SoundKind>(
          options: SoundKind.values,
          label: (kind) => kind.label,
          selected: {if (form.kind case final kind?) kind},
          onTap: (kind) => _set(() => form.kind = kind),
        ),
        if (form.kind case final kind?) Text(kind.note, style: quiet),
        if (form.kind?.hasGenre ?? false) ...[
          const SizedBox(height: 14),
          const FieldLabel('Genre'),
          ChoiceChips<SoundGenre>(
            options: SoundGenre.values,
            label: (genre) => genre.label,
            selected: {if (form.genre case final genre?) genre},
            onTap: (genre) => _set(() => form.genre = genre),
          ),
        ],
        const SizedBox(height: 14),
        const FieldLabel('Mood, up to three'),
        ChoiceChips<SoundMood>(
          options: SoundMood.values,
          label: (mood) => mood.label,
          selected: form.moods,
          onTap: (mood) => _set(() {
            if (form.moods.contains(mood)) {
              form.moods = form.moods.difference({mood});
            } else if (form.moods.length < 3) {
              form.moods = {...form.moods, mood};
            }
          }),
        ),
        _title('Rights'),
        if (isStaff)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Add to MarzNet\u2019s free library'),
            subtitle: const Text('For staff. Someone else made it and gave it a free licence.'),
            value: form.forLibrary,
            onChanged: (on) => _set(() => form.forLibrary = on),
          ),
        WordsField(
          label: 'Who owns the rights?',
          controller: form.rightsHolder,
          limit: 200,
        ),
        const SizedBox(height: 14),
        if (form.forLibrary) ...[
          const FieldLabel('Licence'),
          ChoiceChips<SoundLicence>(
            options: const [SoundLicence.cc0, SoundLicence.publicDomain, SoundLicence.ccBy],
            label: (licence) => licence.label,
            selected: {if (form.licence case final licence?) licence},
            onTap: (licence) => _set(() => form.licence = licence),
          ),
          const SizedBox(height: 14),
          WordsField(
            label: 'Web page that shows the licence',
            controller: form.sourceUrl,
            limit: 500,
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 14),
          WordsField(label: 'Credit', controller: form.credit, limit: 200),
        ] else ...[
          Text(
            'Does anyone who wrote or performed it belong to PRS for Music, PPL or a similar group?',
            style: const TextStyle(fontSize: 15, height: 1.4),
          ),
          const SizedBox(height: 8),
          ChoiceChips<String>(
            options: const ['no', 'yes', 'unsure'],
            label: (answer) => switch (answer) { 'no' => 'No', 'yes' => 'Yes', _ => 'Not sure' },
            selected: {if (form.collecting case final answer?) answer},
            onTap: (answer) => _set(() => form.collecting = answer),
          ),
          if (form.collecting == 'yes' || form.collecting == 'unsure')
            Text(
              'People can listen to it here, but nobody else can use it in posts for now. '
              'The group may control some of the rights.',
              style: quiet,
            ),
          if (form.collecting == 'no') ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Others may use it in their posts'),
              subtitle: const Text('You can turn this off at any time. Posts that already use it keep it.'),
              value: form.allowReuse,
              onChanged: (on) => _set(() => form.allowReuse = on),
            ),
            if (form.allowReuse)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Including posts that sell something'),
                value: form.allowCommercial,
                onChanged: (on) => _set(() => form.allowCommercial = on),
              ),
          ],
        ],
        if (form.forLibrary || (form.allowReuse && form.collecting == 'no')) ...[
          const SizedBox(height: 10),
          const FieldLabel('Longest part they may use'),
          ChoiceChips<int>(
            options: const [15, 30, 60],
            label: (seconds) => '$seconds seconds',
            selected: {form.maxClipSeconds},
            onTap: (seconds) => _set(() => form.maxClipSeconds = seconds),
          ),
        ],
        const SizedBox(height: 14),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            form.forLibrary
                ? 'I checked the licence on that page, and it allows commercial use, editing and '
                    'sharing.'
                : 'I made every part of this, including any samples, or I have permission from '
                    'everyone who did.',
            style: const TextStyle(fontSize: 15, height: 1.4),
          ),
          value: form.confirmed,
          onChanged: (on) => _set(() => form.confirmed = on ?? false),
        ),
      ];
}
