import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/services/message_service.dart';
import 'package:myapp/widgets/share_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_part_page.dart';
import 'package:myapp/sounds/sound_preview.dart';
import 'package:myapp/sounds/sound_row.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/sounds/waveform.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/widgets/when_watched.dart';

Future<void> openSound(BuildContext context, Sound sound) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SoundPage(sound: sound)),
    );

/// Everything about one sound.
class SoundPage extends StatefulWidget {
  const SoundPage({super.key, required this.sound});

  final Sound sound;

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  final String? _me = FirebaseAuth.instance.currentUser?.uid;
  late Sound _sound = widget.sound;
  bool _busy = false;
  bool _isStaff = false;
  late final _posts = FeedController(() async => MergedPager(withSound(_sound.id)))..loadMore();

  @override
  void initState() {
    super.initState();
    SoundService.isStaff().then((staff) {
      if (mounted && staff) setState(() => _isStaff = true);
    });
  }

  @override
  void dispose() {
    _posts.dispose();
    super.dispose();
  }

  bool get _isOwn => _me != null && _me == _sound.creatorId;

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _save() async {
    if (_me == null) return _say('Sign in to save sounds.');
    HapticFeedback.selectionClick();
    try {
      await PostList.sounds.toggle(_sound.id);
    } catch (e) {
      debugPrint('Could not save a sound: $e');
      if (mounted) _say('That did not work. Please try again.');
    }
  }

  Future<void> _use() async {
    final navigator = Navigator.of(context);
    final choice = await SoundPartPage.open(context, _sound, SoundUse(me: _me));
    if (choice == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => PostPage(sound: choice),
      ),
    );
  }

  /// For staff, after a report. Every post with the sound follows.
  Future<void> _judge(String status, String said) async {
    setState(() => _busy = true);
    try {
      await Server.judgeSound(_sound.id, status);
      final latest = await SoundService.load(_sound.id);
      soundsChanged.value++;
      if (!mounted) return;
      if (latest != null) setState(() => _sound = latest);
      _say(said);
    } on ServerException catch (e) {
      if (mounted) _say(e.message);
    } catch (e) {
      debugPrint('Could not refresh a sound: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _change(Map<String, dynamic> change) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Server.changeSound(_sound.id, change);
      final latest = await SoundService.load(_sound.id);
      soundsChanged.value++;
      if (mounted && latest != null) setState(() => _sound = latest);
    } on ServerException catch (e) {
      if (mounted) _say(e.message);
    } catch (e) {
      debugPrint('Could not refresh a sound: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this sound?'),
        content: const Text('It is removed from MarzNet for good, and posts that use it go quiet. '
          'This cannot be undone.'),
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
    if (sure != true || !mounted) return;
    SoundPreview.instance.stop();
    setState(() => _busy = true);
    try {
      await Server.deleteSound(_sound.id);
      soundsChanged.value++;
      if (!mounted) return;
      _say('Deleted.');
      Navigator.of(context).pop();
    } on ServerException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          actions: [
            if (_sound.isLive && FirebaseAuth.instance.currentUser != null)
              IconButton(
                tooltip: 'Share',
                icon: const MarzIcon(MarzIcons.share, size: 24),
                onPressed: () => showShareSheet(
                  context,
                  thing: SharedThing.sound(_sound.id),
                  me: FirebaseAuth.instance.currentUser!.uid,
                ),
              ),
            ListenableBuilder(
              listenable: PostList.sounds,
              builder: (context, _) {
                final saved = PostList.sounds.contains(_sound.id);
                return IconButton(
                  tooltip: saved ? 'Remove from saved' : 'Save',
                  icon: MarzIcon(MarzIcons.bookmark, on: saved, size: 24),
                  onPressed: _save,
                );
              },
            ),
            if (!_isOwn)
              PopupMenuButton<void>(
                tooltip: 'More options',
                itemBuilder: (_) => [
                  PopupMenuItem(
                    onTap: () => reportThing(context, kind: 'sound', id: _sound.id),
                    child: const Text('Report'),
                  ),
                  if (_isStaff && !_busy) ...[
                    if (_sound.isLive) ...[
                      PopupMenuItem(
                        onTap: () => _judge('live', 'Its reports are settled.'),
                        child: const Text('Staff: nothing is wrong'),
                      ),
                      PopupMenuItem(
                        onTap: () => _judge('disputed', 'Hidden everywhere until you decide.'),
                        child: const Text('Staff: hide while checking'),
                      ),
                    ],
                    if (_sound.isHidden)
                      PopupMenuItem(
                        onTap: () => _judge('live', 'It is back.'),
                        child: const Text('Staff: bring it back'),
                      ),
                    if (_sound.isLive || _sound.isHidden)
                      PopupMenuItem(
                        onTap: () => _judge('removed', 'Removed for good.'),
                        child: const Text('Staff: remove for good'),
                      ),
                  ],
                ],
              ),
          ],
        ),
        body: WhenWatched(
          onChanged: (watched) {
            if (!watched) SoundPreview.instance.stop();
          },
          child: CustomScrollView(
            slivers: [
              SliverList.list(
                children: [
                  const SizedBox(height: 8),
                  SoundDetails(sound: _sound),
                  if (_me != null && SoundUse(me: _me).allows(_sound))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                      child: PrimaryButton(label: 'Use this sound', onPressed: _use),
                    ),
                  if (_isOwn && !_sound.isHidden)
                    SoundControls(
                      sound: _sound,
                      busy: _busy,
                      onChange: _change,
                      onDelete: _delete,
                    ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 24, 16, 10),
                    child: Text(
                      'Posts with this sound',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              PostGrid(
                feed: _posts,
                layout: PostLayout.squares,
                emptyTitle: 'No posts yet',
                emptyMessage: 'Posts that use this sound show up here.',
              ),
            ],
          ),
        ),
      );
}

/// A sound's picture, player and permissions.
class SoundDetails extends StatelessWidget {
  const SoundDetails({super.key, required this.sound, this.preview, this.showCreator = true});

  final Sound sound;
  final SoundPreview? preview;
  final bool showCreator;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final player = preview ?? SoundPreview.instance;
    final facts = [
      ('Kind', sound.kind.label),
      if (sound.genre case final genre?) ('Genre', genre.label),
      if (sound.moods.isNotEmpty) ('Mood', sound.moods.map((mood) => mood.label).join(', ')),
      ('Length', clock(sound.length)),
      ('Licence', sound.licence.label),
      if (sound.credit.isNotEmpty) ('Credit', sound.credit),
      if (sound.sourceUrl.isNotEmpty) ('Source', sound.sourceUrl),
      (
        'In your posts',
        sound.allowReuse
            ? 'Allowed, up to ${sound.maxClipSeconds} seconds'
            : 'Not allowed',
      ),
      if (sound.allowReuse)
        ('In posts that sell', sound.allowCommercial ? 'Allowed' : 'Not allowed'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: SoundArt(sound: sound, size: 200)),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              Semantics(
                header: true,
                child: Text(
                  sound.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
              ),
              if (sound.artist.isNotEmpty)
                Text(
                  sound.artist,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, color: scheme.onSurfaceVariant),
                ),
              if (sound.isHidden)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'MarzNet is checking who owns this. Nobody else can hear it until then.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: scheme.error),
                  ),
                ),
              if (sound.isWithdrawn)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Withdrawn. Only you can see it. Posts that already use it keep it.',
                    style: TextStyle(fontSize: 14, color: scheme.error),
                  ),
                ),
              const SizedBox(height: 18),
              ListenableBuilder(
                listenable: player,
                builder: (context, _) => Column(
                  children: [
                    Row(
                      children: [
                        PreviewButton(sound: sound, size: 56, preview: player),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Waveform(
                            bars: sound.waveform,
                            part: sound.previewPart,
                            progress: player.progress(sound.id),
                            onSeek: player.seek,
                            semanticLabel: 'The shape of the sound',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      player.hasFailed(sound.id)
                          ? 'That could not be played. Please try again.'
                          : sound.length > const Duration(seconds: 30)
                              ? 'Plays a 30-second preview'
                              : 'Plays the whole sound',
                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              for (final (name, value) in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: Text(
                            name,
                            style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            value,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (showCreator && !sound.isFromLibrary) ...[
          const SizedBox(height: 10),
          CreatorRow(uid: sound.creatorId, subtitle: 'Added this sound'),
        ],
      ],
    );
  }
}

/// What a creator can change about their own sound.
class SoundControls extends StatelessWidget {
  const SoundControls({
    super.key,
    required this.sound,
    required this.onChange,
    required this.onDelete,
    this.busy = false,
  });

  final Sound sound;
  final bool busy;
  final ValueChanged<Map<String, dynamic>> onChange;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Who may use it',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
            SwitchListTile(
              title: const Text('Others may use it in their posts'),
              subtitle: const Text('You can turn this off at any time. Posts that already use it keep it.'),
              value: sound.allowReuse,
              onChanged: busy ? null : (on) => onChange({'allowReuse': on}),
            ),
            if (!sound.isShort)
              SwitchListTile(
                title: const Text('Including posts that sell something'),
                value: sound.allowCommercial,
                onChanged: busy || !sound.allowReuse
                    ? null
                    : (on) => onChange({'allowCommercial': on}),
              ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => onChange({'status': sound.isWithdrawn ? 'live' : 'withdrawn'}),
                    child: Text(sound.isWithdrawn ? 'Put it back' : 'Withdraw'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: busy ? null : onDelete,
                    child: const Text('Delete'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}
