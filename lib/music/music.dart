import 'package:flutter/foundation.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/sounds/sound.dart' show SoundGenre;

/// Beats, sample packs and presets. They are bought and sold in the web app
/// only: see functions/src/digital.ts and digital-sales.ts.

/// Asks the server. Tests give their own answers.
typedef Ask = Future<Map<String, dynamic>> Function(
  String endpoint,
  Map<String, dynamic> input, {
  Duration wait,
});

String textIn(Object? of, String name) =>
    of is Map && of[name] is String ? of[name] as String : '';
int? wholeIn(Object? of, String name) =>
    of is Map && of[name] is num ? (of[name] as num).toInt() : null;
bool yesIn(Object? of, String name) => of is Map && of[name] == true;
List<Object?> listIn(Object? of, String name) =>
    of is Map && of[name] is List ? (of[name] as List).cast<Object?>() : const [];
List<String> wordsIn(Object? of, String name) => [...listIn(of, name).whereType<String>()];
DateTime? timeIn(Object? of, String name) => DateTime.tryParse(textIn(of, name))?.toLocal();

enum MusicKind {
  beat('Beat', 'Beats'),
  samples('Sample pack', 'Sample packs'),
  presets('Presets', 'Presets');

  const MusicKind(this.label, this.plural);

  final String label;
  final String plural;

  static MusicKind of(Object? id) => values.asNameMap()[id] ?? beat;
}

/// "Basic lease", or "Royalty-free licence".
String licenceName(String name) => name.endsWith('lease') ? name : '$name licence';

/// What someone may do with an item, and what it costs.
@immutable
class MusicLicence {
  const MusicLicence({
    required this.id,
    required this.name,
    required this.short,
    this.may = const [],
    this.mayNot = const [],
    this.pence = 0,
    this.feePence = 0,
    this.totalPence = 0,
  });

  MusicLicence.read(Object? of)
      : id = textIn(of, 'id'),
        name = textIn(of, 'name'),
        short = textIn(of, 'short'),
        may = wordsIn(of, 'may'),
        mayNot = wordsIn(of, 'mayNot'),
        pence = wholeIn(of, 'pricePence') ?? 0,
        feePence = wholeIn(of, 'feePence') ?? 0,
        totalPence = wholeIn(of, 'totalPence') ?? 0;

  final String id;
  final String name;
  final String short;
  final List<String> may;
  final List<String> mayNot;
  final int pence;
  final int feePence;

  /// With MarzNet's fee, as every price is shown.
  final int totalPence;
}

@immutable
class MusicItem {
  const MusicItem({
    required this.id,
    required this.title,
    required this.by,
    required this.kind,
    required this.licences,
    this.description = '',
    this.genre,
    this.bpm,
    this.key = '',
    this.software = '',
    this.coverUrl = '',
    this.previewUrl = '',
    this.waveform = const [],
    this.files,
    this.names = const [],
    this.rating,
    this.busy = false,
    this.mine = false,
  });

  /// Null when something that the app needs is missing.
  static MusicItem? read(Object? of) {
    final licences = [
      for (final one in listIn(of, 'licences')) MusicLicence.read(one),
    ].where((one) => one.id.isNotEmpty && one.totalPence > 0).toList();
    if (textIn(of, 'id').isEmpty || textIn(of, 'title').isEmpty || licences.isEmpty) return null;
    final contents = (of! as Map)['contents'], rating = (of as Map)['rating'];
    final count = wholeIn(rating, 'count') ?? 0;
    return MusicItem(
      id: textIn(of, 'id'),
      title: textIn(of, 'title'),
      by: textIn(of, 'by'),
      kind: MusicKind.of(of['kind']),
      licences: licences,
      description: textIn(of, 'description'),
      genre: SoundGenre.of(of['genre']),
      bpm: wholeIn(of, 'bpm'),
      key: textIn(of, 'key'),
      software: textIn(of, 'software'),
      coverUrl: textIn(of, 'coverUrl'),
      previewUrl: textIn(of, 'previewUrl'),
      waveform: [for (final bar in listIn(of, 'waveform')) if (bar is num) bar.toInt()],
      files: wholeIn(contents, 'files'),
      names: wordsIn(contents, 'names'),
      rating: count == 0 ? null : (stars: (wholeIn(rating, 'total') ?? 0) / count, count: count),
      busy: yesIn(of, 'busy'),
      mine: yesIn(of, 'mine'),
    );
  }

  final String id;
  final String title;

  /// Who made it, as it reads on the licence.
  final String by;
  final MusicKind kind;
  final List<MusicLicence> licences;
  final String description;
  final SoundGenre? genre;
  final int? bpm;
  final String key;
  final String software;
  final String coverUrl;
  final String previewUrl;
  final List<int> waveform;
  final int? files;
  final List<String> names;
  final ({double stars, int count})? rating;

  /// Someone is paying for the only licence there will be.
  final bool busy;
  final bool mine;

  /// "Drill, 140 BPM, F minor"
  String get facts => [
        if (kind == MusicKind.presets) 'For $software' else if (genre != null) genre!.label,
        if (bpm != null) '$bpm BPM',
        if (key.isNotEmpty) key,
        if (kind != MusicKind.beat && (files ?? 0) > 0) files == 1 ? '1 file' : '$files files',
      ].join(', ');

  int get leastPence =>
      licences.map((one) => one.totalPence).reduce((a, b) => a < b ? a : b);
  String get price => '${licences.length > 1 ? 'From ' : ''}${pounds(leastPence)}';
}

/// Some of what is for sale. [site] is where the web app is. It is null when
/// this phone may not send people there, and then there are no items either.
typedef MusicPage = ({Uri? site, List<MusicItem> items, String? next});

typedef MusicLoader = Future<MusicPage> Function({
  String search,
  MusicKind? kind,
  SoundGenre? genre,
  String? after,
  bool onlySite,
});

abstract final class MusicShop {
  static Future<MusicPage> load({
    String search = '',
    MusicKind? kind,
    SoundGenre? genre,
    String? after,
    bool onlySite = false,
  }) async {
    final found = await Server.ask('digitalShop', {
      // Phones only ask whether they may open the web app.
      if (!kIsWeb) 'phone': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      if (search.isNotEmpty) 'search': search,
      if (kind != null) 'kind': kind.name,
      if (genre != null) 'genre': genre.name,
      if (after != null) 'after': after,
      if (onlySite) 'count': 0,
    });
    final site = Uri.tryParse(textIn(found, 'site'));
    final open = site != null && site.isScheme('https');
    return (
      site: open ? site : null,
      items: [if (open) ...listIn(found, 'items').map(MusicItem.read).nonNulls],
      next: found['next'] is String ? found['next'] as String : null,
    );
  }

  /// A page of the web app, such as "/music/sell".
  static Uri inWebApp(Uri site, String page) => site.replace(path: '/app$page');
}
