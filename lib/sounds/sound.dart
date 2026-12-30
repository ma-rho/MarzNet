import 'package:myapp/services/feed.dart';
import 'package:myapp/shop/shop_filters.dart' show ShopFilters;

// The server has the same lists in functions/src/sound.ts, and refuses
// anything else.

enum SoundKind {
  music('Music', 'A song or instrumental'),
  beat('Beat', 'Made for someone to perform over'),
  effect('Sound effect', 'A short noise, like a whoosh'),
  original('Voice or moment', 'Talking, a joke or real life');

  const SoundKind(this.label, this.note);

  final String label;
  final String note;

  /// Music has a genre; other sounds do not.
  bool get hasGenre => this == music || this == beat;

  static SoundKind? of(Object? id) => values.asNameMap()[id];
}

enum SoundGenre {
  afrobeats('Afrobeats'),
  ambient('Ambient'),
  classical('Classical'),
  country('Country'),
  dance('Dance'),
  drill('Drill'),
  folk('Folk'),
  hiphop('Hip-hop'),
  house('House'),
  jazz('Jazz'),
  lofi('Lo-fi'),
  pop('Pop'),
  rnb('R&B'),
  reggae('Reggae'),
  rock('Rock'),
  soul('Soul'),
  other('Other');

  const SoundGenre(this.label);

  final String label;

  static SoundGenre? of(Object? id) => values.asNameMap()[id];
}

enum SoundMood {
  happy('Happy'),
  calm('Calm'),
  romantic('Romantic'),
  energetic('Energetic'),
  dark('Dark'),
  sad('Sad'),
  funny('Funny'),
  epic('Epic'),
  dreamy('Dreamy');

  const SoundMood(this.label);

  final String label;

  static SoundMood? of(Object? id) => values.asNameMap()[id];
}

enum SoundLicence {
  creator('creator', 'Shared by its creator'),
  cc0('cc0', 'Free to use (CC0)'),
  publicDomain('public_domain', 'Public domain'),
  ccBy('cc_by', 'Free to use with credit (CC BY)');

  const SoundLicence(this.id, this.label);

  final String id;
  final String label;

  static SoundLicence of(Object? id) =>
      values.where((value) => value.id == id).firstOrNull ?? creator;
}

/// One sound in the library.
class Sound {
  const Sound(this.record);

  /// Sounds load a page at a time, just as posts do.
  final FeedPost record;

  String get id => record.id;

  String _text(String field) =>
      record.data[field] is String ? (record.data[field] as String).trim() : '';
  num _number(String field) => record.data[field] is num ? record.data[field] as num : 0;

  String get title => _text('title').isEmpty ? 'Untitled sound' : _text('title');
  String get artist => _text('artist');
  String get creatorId => _text('creatorId');
  SoundKind get kind => SoundKind.of(record.data['kind']) ?? SoundKind.music;
  SoundGenre? get genre => SoundGenre.of(record.data['genre']);
  List<SoundMood> get moods => record.data['moods'] is List
      ? [
          for (final mood in record.data['moods'] as List)
            if (SoundMood.of(mood) case final known?) known,
        ]
      : const [];
  String? get artwork => _text('artworkUrl').isEmpty ? null : _text('artworkUrl');
  String get previewUrl => _text('previewUrl');
  Duration get length => Duration(milliseconds: (_number('seconds') * 1000).round());

  /// How loud each part is, from 0 to 100.
  List<int> get waveform => record.data['waveform'] is List
      ? [for (final bar in record.data['waveform'] as List) if (bar is num) bar.toInt()]
      : const [];

  /// The part of the whole sound that the preview plays, from 0 to 1.
  (double, double) get previewPart {
    final seconds = _number('seconds').toDouble();
    if (seconds <= 0) return (0, 1);
    final start = _number('previewStart') / seconds;
    return (start.clamp(0, 1).toDouble(), (start + 30 / seconds).clamp(0, 1).toDouble());
  }

  SoundLicence get licence => SoundLicence.of(record.data['licence']);
  String get credit => _text('credit');
  String get sourceUrl => _text('sourceUrl');
  bool get isFromLibrary => _text('source') == 'library';
  /// A short one for everyone's posts, never for posts that sell something.
  bool get isShort => _text('lane') == 'casual';
  bool get allowReuse => record.data['allowReuse'] == true;
  bool get allowCommercial => record.data['allowCommercial'] == true;
  int get maxClipSeconds => _number('maxClipSeconds').toInt();
  bool get isLive => _text('status') == 'live';
  /// Reported, and hidden until staff decide.
  bool get isHidden => _text('status') == 'disputed';
  bool get isWithdrawn => _text('status') == 'withdrawn';
}

/// For example 0:07 or 3:42.
String clock(Duration time) =>
    '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';

/// What someone is looking for in the library.
class SoundFilters {
  const SoundFilters({this.kind, this.genre, this.mood, this.query = ''});

  final SoundKind? kind;
  final SoundGenre? genre;
  final SoundMood? mood;
  final String query;

  bool get isEmpty => kind == null && genre == null && mood == null && query.trim().isEmpty;

  /// The longest word is the rarest, so it leaves the least to read.
  String? get searchWord {
    final words = ShopFilters.words(query)..sort((a, b) => b.length.compareTo(a.length));
    final word = words.where((word) => word.length > 1).firstOrNull;
    return word == null ? null : String.fromCharCodes(word.runes.take(15));
  }

  bool matches(Sound sound) {
    if (kind != null && sound.kind != kind) return false;
    if (genre != null && sound.genre != genre) return false;
    if (mood != null && !sound.moods.contains(mood)) return false;
    final typed = ShopFilters.words(query);
    if (typed.isEmpty) return true;
    final said = ShopFilters.words(
      [sound.title, sound.artist, sound.kind.label, sound.kind.name, sound.genre?.label ?? '', sound.genre?.name ?? ''].join(' '),
    );
    return typed.every((word) => said.any((other) => other.startsWith(word)));
  }
}
