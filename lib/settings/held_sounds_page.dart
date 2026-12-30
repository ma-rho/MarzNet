import 'package:flutter/material.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_service.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/report_sheet.dart' show ReportReason;

/// A sound that staff should listen to, and why.
class HeldSound {
  const HeldSound({
    required this.id,
    required this.title,
    required this.artist,
    required this.isHidden,
    this.like,
    this.fromDatabase = false,
    this.reports = const [],
  });

  factory HeldSound.read(Map<Object?, Object?> data) {
    final like = data['like'];
    return HeldSound(
      id: '${data['id']}',
      title: '${data['title']}',
      artist: '${data['artist']}',
      isHidden: data['status'] == 'disputed',
      like: like is Map
          ? [
              for (final part in [like['title'], like['artist']])
                if (part is String && part.isNotEmpty) part,
            ].join(' by ')
          : null,
      fromDatabase: like is Map && like['by'] == 'audd',
      reports: [
        if (data['reports'] case final List<Object?> reports)
          for (final one in reports.whereType<Map<Object?, Object?>>())
            [
              ReportReason.values.where((reason) => reason.id == one['reason']).firstOrNull?.label ??
                  'Reported',
              if (one['details'] case final String details when details.isNotEmpty) details,
            ].join(': '),
      ],
    );
  }

  final String id;
  final String title;
  final String artist;

  /// Whether people can hear it for now.
  final bool isHidden;

  /// The recording it sounds like.
  final String? like;

  /// Whether that is a released song, rather than another sound on MarzNet.
  final bool fromDatabase;
  final List<String> reports;

  String get why => [
        if (like != null) 'Sounds like $like, ${fromDatabase ? 'a released song' : 'also on MarzNet'}',
        ...reports,
        if (like == null && reports.isEmpty) 'Hidden by staff',
      ].join('\n');
}

/// Sounds that the copyright check held back, or that people reported. Staff
/// listen, then choose what happens in the menu on the sound's own page.
class HeldSoundsPage extends StatefulWidget {
  const HeldSoundsPage({super.key, this.load = Server.staffSounds, this.open});

  final Future<List<HeldSound>> Function() load;

  /// Instead of opening the sound's own page.
  final Future<void> Function(HeldSound sound)? open;

  @override
  State<HeldSoundsPage> createState() => _HeldSoundsPageState();
}

class _HeldSoundsPageState extends State<HeldSoundsPage> {
  late Future<List<HeldSound>> _sounds = widget.load();

  Future<void> _again() async {
    setState(() {
      _sounds = widget.load();
    });
    await _sounds.then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _open(HeldSound held) async {
    if (widget.open case final open?) {
      await open(held);
    } else {
      final sound = await SoundService.load(held.id);
      if (sound == null || !mounted) return;
      await openSound(context, sound);
    }
    if (mounted) await _again();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sounds to check')),
        body: FutureBuilder(
          future: _sounds,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: OrbitLoader(size: 48));
            }
            final sounds = snapshot.data;
            if (sounds == null) {
              return EmptyState(
                title: 'The sounds could not be loaded',
                message: 'Check your connection, then try again.',
                actionLabel: 'Try again',
                onAction: _again,
              );
            }
            if (sounds.isEmpty) {
              return const EmptyState(
                title: 'Nothing to check',
                message: 'Sounds that may belong to someone else will be here.',
              );
            }
            return RefreshIndicator(
              onRefresh: _again,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  for (final sound in sounds)
                    ListTile(
                      key: ValueKey(sound.id),
                      title: Text('${sound.title} by ${sound.artist}'),
                      subtitle: Text(sound.why, maxLines: 4, overflow: TextOverflow.ellipsis),
                      trailing: Text(sound.isHidden ? 'Hidden' : 'Live'),
                      onTap: () => _open(sound),
                    ),
                ],
              ),
            );
          },
        ),
      );
}
