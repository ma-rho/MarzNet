import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/settings/held_sounds_page.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/sounds/sound_part_page.dart';
import 'package:myapp/sounds/sound_library_page.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_preview.dart';
import 'package:myapp/sounds/sound_row.dart';
import 'package:myapp/sounds/sound_trim_page.dart';
import 'package:myapp/sounds/sound_upload_page.dart';
import 'package:myapp/sounds/waveform.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_player.dart';

FeedPost _record(String id, [Map<String, dynamic> more = const {}]) => FeedPost(
      id: id,
      data: {
        'title': 'Night drive',
        'artist': 'Lo Waves',
        'creatorId': 'ann',
        'kind': 'beat',
        'genre': 'lofi',
        'moods': ['calm', 'dreamy', 'unknown'],
        'seconds': 125.4,
        'previewStart': 60,
        'previewUrl': 'https://x.test/$id.m4a',
        'waveform': [for (var i = 0; i < 100; i++) i],
        'licence': 'creator',
        'credit': 'Night drive by Lo Waves',
        'allowReuse': true,
        'allowCommercial': false,
        'maxClipSeconds': 30,
        'status': 'live',
        ...more,
      },
    );
Sound _sound(String id, [Map<String, dynamic> more = const {}]) => Sound(_record(id, more));

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double textScale = 1,
  Size size = const Size(320, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: page!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

/// Stands in for the phone's audio tools, with a ten-second file.
class _Cutter extends SoundCutter {
  final cuts = <SoundPart?>[];
  bool broken = false;

  @override
  Future<({Duration length, List<int> bars})> open(String path) async =>
      (length: const Duration(seconds: 10), bars: [for (var i = 0; i < 100; i++) i]);

  @override
  Future<Uint8List> cut(String path, SoundPart? part) async {
    cuts.add(part);
    if (broken) throw Exception('no room');
    return Uint8List(3);
  }
}

void main() {
  test('sounds read safely, whatever is stored', () {
    final sound = _sound('a');
    expect(clock(sound.length), '2:05');
    expect(sound.moods, [SoundMood.calm, SoundMood.dreamy]);
    final (start, end) = sound.previewPart;
    expect(start, closeTo(0.478, 0.01));
    expect(end, closeTo(0.718, 0.01));
    const empty = Sound(FeedPost(id: 'x', data: {}));
    expect(empty.title, 'Untitled sound');
    expect(empty.previewPart, (0.0, 1.0));
    expect(empty.allowReuse, isFalse);
    expect(empty.waveform, isEmpty);
  });

  test('the library filters by kind, genre, mood and words', () {
    final sound = _sound('a');
    for (final (filters, fits) in [
      (const SoundFilters(), true),
      (const SoundFilters(kind: SoundKind.beat), true),
      (const SoundFilters(kind: SoundKind.effect), false),
      (const SoundFilters(genre: SoundGenre.lofi), true),
      (const SoundFilters(genre: SoundGenre.jazz), false),
      (const SoundFilters(mood: SoundMood.calm), true),
      (const SoundFilters(mood: SoundMood.epic), false),
      (const SoundFilters(query: 'night WAVES'), true),
      (const SoundFilters(query: 'lofi'), true),
      (const SoundFilters(query: 'ight'), false),
    ]) {
      expect(filters.matches(sound), fits, reason: filters.query);
    }
    expect(const SoundFilters(query: 'a night').searchWord, 'night');
    expect(const SoundFilters(query: 'a').searchWord, isNull);
  });

  testWidgets('one preview plays at a time, and leaving stops it', (tester) async {
    final player = FakePlayer();
    VideoPlayerPlatform.instance = player;
    final played = <String>[];
    final preview = SoundPreview(onPlayed: played.add);
    final (a, b) = (_sound('a'), _sound('b', {'title': 'Second'}));
    await _pump(
      tester,
      Column(
        children: [
          for (final sound in [a, b]) SoundRow(sound: sound, onOpen: () {}, preview: preview),
        ],
      ),
    );
    await tester.tap(find.byTooltip('Play Night drive'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(player.isPlaying('https://x.test/a.m4a'), isTrue);
    expect(find.byTooltip('Pause Night drive'), findsOneWidget);
    await tester.tap(find.byTooltip('Play Second'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(player.isPlaying('https://x.test/a.m4a'), isFalse);
    expect(player.isPlaying('https://x.test/b.m4a'), isTrue);
    expect(played, ['a', 'b']);
    preview.stop();
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.isPlaying('https://x.test/b.m4a'), isFalse);
    expect(find.byTooltip('Play Second'), findsOneWidget);
  });

  testWidgets('browsing asks for what was chosen, and hides blocked people', (tester) async {
    final asked = <SoundFilters>[];
    blockedPeople.value = {'eve'};
    addTearDown(() => blockedPeople.value = const {});
    await _pump(
      tester,
      SoundBrowser(
        preview: SoundPreview(),
        open: (filters) {
          asked.add(filters);
          return (after, limit) async => after != null
              ? const []
              : [
                  _record('a'),
                  _record('b', {'title': 'Pop', 'kind': 'effect', 'genre': ''}),
                  _record('c', {'title': 'Hidden', 'creatorId': 'eve'}),
                ];
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SoundRow), findsNWidgets(2));
    expect(find.text('Hidden'), findsNothing);
    await tester.tap(find.text('Kind'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sound effect'));
    await tester.pumpAndSettle();
    expect(asked.last.kind, SoundKind.effect);
    expect(find.byType(SoundRow), findsOneWidget);
    // Effects have no genre to choose.
    expect(find.text('Genre'), findsNothing);
    await tester.enterText(find.byType(TextField), 'zebra');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(asked.last.query, 'zebra');
    expect(find.text('No sounds match'), findsOneWidget);
    await tester.ensureVisible(find.text('Clear'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.byType(SoundRow), findsNWidgets(2));
  });

  testWidgets('a sound shows its licence and fits large text on a small phone', (tester) async {
    await _pump(
      tester,
      textScale: 1.8,
      SingleChildScrollView(
        child: SoundDetails(sound: _sound('a'), preview: SoundPreview(), showCreator: false),
      ),
    );
    expect(tester.takeException(), isNull);
    for (final text in ['Night drive', 'Lo Waves', 'Shared by its creator', 'Plays a 30-second preview']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('tapping the waveform seeks inside the preview', (tester) async {
    final sought = <double>[];
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 200,
          child: Waveform(bars: const [10, 50, 90, 20], part: const (0.5, 1), onSeek: sought.add),
        ),
      ),
    );
    await tester.tapAt(const Offset(150, 30));
    await tester.tapAt(const Offset(20, 30));
    expect(sought.first, closeTo(0.5, 0.01));
    expect(sought.last, 0);
  });

  testWidgets('creators control reuse, and shops only with it', (tester) async {
    final changes = <Map<String, dynamic>>[];
    Widget controls(Sound sound) =>
        SoundControls(sound: sound, onChange: changes.add, onDelete: () {});
    await _pump(tester, controls(_sound('a')));
    await tester.tap(find.text('Including posts that sell something'));
    await tester.tap(find.text('Withdraw'));
    expect(changes, [
      {'allowCommercial': true},
      {'status': 'withdrawn'},
    ]);
    changes.clear();
    await _pump(tester, controls(_sound('a', {'allowReuse': false, 'status': 'withdrawn'})));
    await tester.tap(find.text('Including posts that sell something'));
    await tester.tap(find.text('Put it back'));
    expect(changes, [
      {'status': 'live'},
    ]);
  });

  testWidgets('the form asks about rights before anything can be shared', (tester) async {
    final form = SoundForm();
    addTearDown(form.dispose);
    await _pump(
      tester,
      size: const Size(320, 2400),
      SingleChildScrollView(
        child: StatefulBuilder(
          builder: (context, setState) =>
              SoundFields(form: form, onChanged: () => setState(() {})),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pump();
    }

    expect(form.problem, contains('title'));
    await tester.enterText(find.byType(TextField).at(0), 'Night drive');
    await tester.enterText(find.byType(TextField).at(1), 'Lo Waves');
    expect(form.problem, contains('kind'));
    await tap('Beat');
    expect(form.problem, contains('genre'));
    await tap('Lo-fi');
    for (final mood in ['Happy', 'Calm', 'Epic', 'Sad']) {
      await tap(mood);
    }
    expect(form.moods, hasLength(3));
    await tester.enterText(find.byType(TextField).at(2), 'Ann Adeyemi');
    expect(form.problem, contains('PRS'));
    await tap('Not sure');
    expect(find.text('Others may use it in their posts'), findsNothing);
    await tap('No');
    await tap('Others may use it in their posts');
    await tap('15 seconds');
    expect(form.problem, contains('Confirm'));
    form.confirmed = true;
    expect(form.problem, isNull);
    expect(form.toMap(), containsPair('allowReuse', true));
    expect(form.toMap(), containsPair('maxClipSeconds', 15));
    // Changing the answer takes the permission away again.
    form.collecting = 'yes';
    expect(form.toMap(), containsPair('allowReuse', false));
    expect(find.textContaining('free library'), findsNothing);
  });

  testWidgets('a short sound needs only a title', (tester) async {
    final form = SoundForm(isShort: true);
    addTearDown(form.dispose);
    await _pump(
      tester,
      textScale: 1.4,
      SingleChildScrollView(
        child: StatefulBuilder(
          builder: (context, setState) =>
              SoundFields(form: form, onChanged: () => setState(() {})),
        ),
      ),
    );
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('Beat'), findsNothing);
    expect(form.problem, contains('title'));
    await tester.enterText(find.byType(TextField), 'Kettle');
    expect(form.problem, isNull);
    expect(form.toMap(), {'lane': 'casual', 'title': 'Kettle', 'kind': 'original'});
    await tester.tap(find.text('Sound effect'));
    await tester.pump();
    expect(form.toMap(), containsPair('kind', 'effect'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long file is trimmed to what a short sound allows', (tester) async {
    VideoPlayerPlatform.instance = FakePlayer();
    await _pump(
      tester,
      SoundTrimPage(path: '/tmp/a.mp3', cutter: _Cutter(), longest: const Duration(seconds: 4)),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('0:04.0 chosen, up to 0:04.0'), findsOneWidget);
    expect(find.text('Use it all'), findsNothing);
    // Moving one end takes the other along.
    await tester.tap(find.byTooltip('End half a second later'));
    await tester.pump();
    expect(find.text('0:00.5'), findsOneWidget);
    expect(find.text('0:04.5'), findsOneWidget);
    expect(find.text('Use this part'), findsOneWidget);
  });

  testWidgets('a sound can be trimmed, heard and put back', (tester) async {
    final player = FakePlayer();
    VideoPlayerPlatform.instance = player;
    final cutter = _Cutter();
    TrimmedSound? result;
    await _pump(
      tester,
      size: const Size(320, 640),
      textScale: 1.3,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.push<TrimmedSound>(
            context,
            MaterialPageRoute(
              builder: (_) => SoundTrimPage(path: '/tmp/a.mp3', cutter: cutter),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap(String tooltip) async {
      await tester.ensureVisible(find.byTooltip(tooltip));
      await tester.tap(find.byTooltip(tooltip));
      await settle();
    }

    await tester.tap(find.text('Open'));
    await settle();
    expect(find.text('Use the whole sound'), findsOneWidget);
    expect(find.text('0:10.0'), findsOneWidget);
    await tap('Start half a second later');
    await tap('Start half a second later');
    await tap('End half a second earlier');
    expect(find.text('0:01.0'), findsOneWidget);
    expect(find.text('0:09.5'), findsOneWidget);
    expect(find.text('0:08.5 chosen'), findsOneWidget);

    const file = 'file:///tmp/a.mp3';
    await tap('Play this part');
    expect(player.isPlaying(file), isTrue);
    // It stops at the end of the part, not the end of the file.
    player.positions[player.idOf(file)] = const Duration(milliseconds: 9600);
    await settle();
    expect(player.isPlaying(file), isFalse);

    // The ends cannot cross.
    final slider = tester.widget<RangeSlider>(find.byType(RangeSlider));
    slider.onChanged!(const RangeValues(9400, 9500));
    await tester.pump();
    expect(find.text('0:01.0 chosen'), findsOneWidget);

    cutter.broken = true;
    await tester.tap(find.text('Use this part'));
    await settle();
    expect(find.textContaining('could not be cut out'), findsOneWidget);
    cutter.broken = false;
    await tester.tap(find.text('Use this part'));
    await settle();
    expect(find.text('Open'), findsOneWidget);
    expect(result!.part, (
      start: const Duration(milliseconds: 8500),
      end: const Duration(milliseconds: 9500),
    ));
    expect(trimmedName('My song.v2.mp3'), 'My song.v2.m4a');

    await tester.tap(find.text('Open'));
    await settle();
    await tap('End half a second earlier');
    await tester.tap(find.text('Use it all'));
    await tester.pump();
    await tester.tap(find.text('Use the whole sound'));
    await settle();
    expect(cutter.cuts.last, isNull);
  });

  test('a post says which sound it has, whatever is stored', () {
    expect(PostSound.of(const {}), isNull);
    expect(PostSound.of(const {'sound': 'x'}), isNull);
    final sound = PostSound.of(const {
      'sound': {'id': 'a', 'title': 'Night drive', 'credit': '', 'seconds': 7.5, 'url': 'https://x.test/a'},
    })!;
    expect((sound.credit, sound.length.inMilliseconds, sound.isSilent), ('Night drive', 7500, false));
    expect(PostSound.of(const {'sound': {'id': 'a', 'silent': true}})!.isSilent, isTrue);
  });

  test('only sounds that may be used are offered, and only as much as allowed', () {
    final free = _sound('a');
    const photos = SoundUse(me: 'ben');
    expect(photos.allows(free), isTrue);
    expect(const SoundUse(me: 'ben', sells: true).allows(free), isFalse);
    expect(const SoundUse(me: 'ben', sells: true).allows(_sound('a', {'allowCommercial': true})), isTrue);
    final closed = _sound('a', {'allowReuse': false});
    expect(photos.allows(closed), isFalse);
    expect(const SoundUse(me: 'ann', sells: true).allows(closed), isTrue);
    expect(const SoundUse(me: 'ann').allows(_sound('a', {'status': 'withdrawn'})), isFalse);
    expect(const SoundUse().allows(closed), isFalse);
    expect(photos.longest(free), 30000);
    expect(const SoundUse(me: 'ann').longest(free), 60000);
    expect(const SoundUse(video: Duration(seconds: 12)).longest(free), 12000);
    expect(photos.longest(_sound('a', {'seconds': 8})), 8000);
  });

  testWidgets('part of a sound is chosen, heard and used', (tester) async {
    final player = FakePlayer();
    VideoPlayerPlatform.instance = player;
    SoundChoice? choice;
    var tries = 0;
    Future<void> open(SoundUse use) async {
      await _pump(
        tester,
        textScale: 1.3,
        size: const Size(320, 1400),
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => choice = await Navigator.push<SoundChoice>(
              context,
              MaterialPageRoute(
                builder: (_) => SoundPartPage(
                  sound: _sound('a'),
                  use: use,
                  fetch: (_) async => tries++ == 0
                      ? throw Exception('offline')
                      : Uri.parse('https://x.test/whole.m4a'),
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    await open(const SoundUse(me: 'ben'));
    await tester.tap(find.textContaining('could not be played'));
    await tester.pumpAndSettle();
    // Photos can have a shorter part, and it starts where the preview does.
    expect(find.text('1:00.0 to 1:15.0'), findsOneWidget);
    expect(find.text('60 sec'), findsNothing);
    await tester.tap(find.text('5 sec'));
    await tester.tap(find.byTooltip('Half a second later'));
    await tester.pump();
    await tester.tap(find.byTooltip('Play this part'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.isPlaying('https://x.test/whole.m4a'), isTrue);
    await tester.tap(find.text('Use this part'));
    await tester.pumpAndSettle();
    expect(player.playing, isEmpty);
    expect(choice!.toMap(), containsPair('startMs', 60500));
    expect(choice!.toMap(), containsPair('lengthMs', 5000));

    await open(const SoundUse(me: 'ben', video: Duration(seconds: 45)));
    expect(find.textContaining('Your video is 45 seconds long'), findsOneWidget);
    await tester.tap(find.text('Only the sound'));
    await tester.pump();
    await tester.tap(find.text('Use this part'));
    await tester.pumpAndSettle();
    expect(choice!.toMap(), containsPair('lengthMs', 30000));
    expect(choice!.toMap(), containsPair('ownVolume', 0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the picker hides what a post cannot use', (tester) async {
    final opened = <String>[];
    await _pump(
      tester,
      SoundBrowser(
        preview: SoundPreview(),
        use: const SoundUse(me: 'ben'),
        onOpen: (sound) => opened.add(sound.id),
        open: (_) => (after, limit) async => after != null
            ? const []
            : [
                _record('a'),
                _record('b', {'title': 'Closed', 'allowReuse': false}),
              ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Closed'), findsNothing);
    await tester.tap(find.text('Night drive'));
    expect(opened, ['a']);
  });

  testWidgets('a photo post is silent, and downloads nothing, until sound is on', (tester) async {
    final player = FakePlayer();
    VideoPlayerPlatform.instance = player;
    addTearDown(() => Playback.muted.value = true);
    const url = 'https://x.test/clip.m4a';
    await _pump(
      tester,
      ListView(
        children: const [
          SoundWithPhotos(url: url, child: SizedBox(height: 400, width: 300)),
          SizedBox(height: 3000),
        ],
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(player.urls, isEmpty);
    Playback.muted.value = false;
    await settle();
    expect(player.isPlaying(url), isTrue);
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await settle();
    expect(player.isPlaying(url), isFalse);
    await tester.drag(find.byType(ListView), const Offset(0, 700));
    await settle();
    expect(player.isPlaying(url), isTrue);
    Playback.muted.value = true;
    await settle();
    expect(player.isPlaying(url), isFalse);
  });

  testWidgets('a sound that was taken down says so', (tester) async {
    var opened = 0;
    await _pump(
      tester,
      Column(
        children: [
          PostSoundLine(
            sound: const PostSound(id: 'a', credit: 'Night drive by Lo Waves'),
            onOpen: () => opened++,
          ),
          PostSoundLine(
            sound: const PostSound(id: 'a', credit: 'Gone', isSilent: true),
            onOpen: () => opened++,
          ),
        ],
      ),
    );
    await tester.tap(find.text('Night drive by Lo Waves'));
    await tester.tap(find.text('Sound removed'));
    expect(opened, 1);
  });

  testWidgets('staff see why a sound was held back', (tester) async {
    final opened = <String>[];
    var loads = 0;
    await _pump(
      tester,
      textScale: 1.4,
      HeldSoundsPage(
        load: () async {
          loads++;
          return [
            HeldSound.read(const {
              'id': 'a',
              'title': 'All mine',
              'artist': 'Ben',
              'status': 'disputed',
              'like': {'title': 'Big Hit', 'artist': 'Famous', 'by': 'audd'},
              'reports': [],
            }),
            HeldSound.read(const {
              'id': 'b',
              'title': 'Harbour',
              'artist': 'Ann',
              'status': 'live',
              'like': null,
              'reports': [{'reason': 'copyright', 'details': 'I wrote this'}],
            }),
          ];
        },
        open: (sound) async => opened.add(sound.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sounds like Big Hit by Famous, a released song'), findsOneWidget);
    expect(find.text('Uses my work without permission: I wrote this'), findsOneWidget);
    await tester.tap(find.text('All mine by Ben'));
    await tester.pumpAndSettle();
    expect(opened, ['a']);
    expect(loads, 2, reason: 'it looks again after each one');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a video offers its own sound, or says why it has none', (tester) async {
    final opened = <String>[];
    Widget info(Map<String, dynamic> post, {String? me = 'ben'}) => PostSoundInfo(
          postId: 'v',
          post: {'type': 'video', 'authorId': 'ann', ...post},
          me: me,
          author: 'Ann',
          find: (postId) async => 'sound-of-$postId',
          open: (id) async => opened.add(id),
        );
    const clear = {'audio': {'state': 'clear'}};
    await _pump(tester, info(clear));
    await tester.tap(find.text('Original sound by Ann'));
    await tester.pumpAndSettle();
    expect(opened, ['sound-of-v']);

    await _pump(tester, info(const {'audio': {'state': 'muted'}}));
    expect(find.text('Sound off: it needs permission'), findsOneWidget);
    // Not checked, turned off by its author, or nobody signed in.
    for (final hidden in [
      info(const {}),
      info(const {'audio': {'state': 'allowed'}}),
      info(const {...clear, 'reuseOff': true}),
      info(clear, me: null),
    ]) {
      await _pump(tester, hidden);
      expect(find.byType(SoundLine), findsNothing);
    }
    await _pump(tester, info(const {...clear, 'reuseOff': true}, me: 'ann'));
    expect(find.text('Original sound by Ann'), findsOneWidget);
  });

  testWidgets('staff give a silenced post its sound back', (tester) async {
    final judged = <(String, bool)>[];
    await _pump(
      tester,
      textScale: 1.4,
      HeldSoundsPage(
        load: () async => [
          HeldSound.read(
            const {'id': 'v', 'like': 'Big Hit by Famous', 'words': 'I wrote it'},
            isPost: true,
          ),
        ],
        judge: (id, {required allow}) async => judged.add((id, allow)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sounds like Big Hit by Famous\nThey say: I wrote it'), findsOneWidget);
    await tester.tap(find.text('Sound in a post'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Give it back'));
    await tester.pumpAndSettle();
    expect(judged, [('v', true)]);
    expect(tester.takeException(), isNull);
  });
}
