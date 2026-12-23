import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/form_controls.dart';

/// Asks for a photo, then opens the page that shares it as a story.
Future<void> createStory(BuildContext context, {required String uid}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from your photos'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  try {
    // Uploading shrinks it, once, so do not lose quality here as well.
    final photo = await ImagePicker().pickImage(source: source);
    if (photo == null) return;
    final bytes = await photo.readAsBytes();
    final shared = await navigator.push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CreateStoryPage(
          image: bytes,
          onShare: (caption) => StoryService().create(
            uid: uid,
            fileName: photo.name,
            bytes: bytes,
            caption: caption,
          ),
        ),
      ),
    );
    if (shared == true) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Your story is up for 24 hours.')),
      );
    }
  } on PlatformException catch (e) {
    debugPrint('Could not get a photo: ${e.code}');
    final what = source == ImageSource.camera ? 'camera' : 'photos';
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e.code.contains('denied')
              ? 'Allow MarzNet to use your $what in the phone\u2019s Settings.'
              : 'Your $what could not be opened.',
        ),
      ),
    );
  }
}

/// Shows the chosen photo, with room for a few words, before it is shared.
class CreateStoryPage extends StatefulWidget {
  const CreateStoryPage({super.key, required this.image, required this.onShare});

  final Uint8List image;
  final Future<void> Function(String caption) onShare;

  @override
  State<CreateStoryPage> createState() => _CreateStoryPageState();
}

class _CreateStoryPageState extends State<CreateStoryPage> {
  final _caption = TextEditingController();
  bool _sharing = false;
  String? _error;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _sharing = true;
      _error = null;
    });
    try {
      await widget.onShare(_caption.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Could not share the story: $e');
      if (!mounted) return;
      setState(() {
        _sharing = false;
        _error = 'Your story could not be shared. Please try again.';
      });
    }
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
            icon: const Icon(Icons.close),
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
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: scheme.surfaceContainer,
                      child: Image.memory(
                        widget.image,
                        fit: BoxFit.contain,
                        // Camera photos are far larger than the screen.
                        cacheWidth: 1440,
                        semanticLabel: 'The photo you chose',
                        errorBuilder: (_, __, ___) =>
                            const Center(child: Text('This photo cannot be previewed.')),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _caption,
                  enabled: !_sharing,
                  minLines: 1,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  inputFormatters: [LengthLimitingTextInputFormatter(200)],
                  decoration: InputDecoration(hintText: 'Add a caption', errorText: _error),
                ),
                const SizedBox(height: 12),
                PrimaryButton(label: 'Share story', busy: _sharing, onPressed: _share),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
