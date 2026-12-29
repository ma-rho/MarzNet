import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/pages/story_viewer_page.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/stories_row.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_player.dart';

final _now = DateTime(2026, 12, 23, 20);
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Story _story(
  String id,
  String author, {
  int hoursAgo = 1,
  StoryAudience audience = StoryAudience.everyone,
}) =>
    Story(
      id: id,
      authorId: author,
      postedAt: _now.subtract(Duration(hours: hoursAgo)),
      audience: audience,
    );

Map<String, dynamic> _record(Map<String, (int, String)> items) => {
      'items': {
        for (final MapEntry(:key, value: (hoursAgo, audience)) in items.entries)
          key: {
            'at': Timestamp.fromDate(_now.subtract(Duration(hours: hoursAgo))),
            'audience': audience,
          },
      },
    };

Future<Person> _person(String uid) async => (name: 'name-$uid', imageUrl: null);

/// Stands in for the database. Stories whose ID starts with "v" are videos.
class _Source {
  final seen = <String>[];
  final deleted = <String>[];
  final gone = <String>{};
  int viewers = 0;

  StorySource get source => StorySource(
        loadPerson: _person,
        load: (story) async {
          if (gone.contains(story.id)) throw Exception('refused');
          return (
            media: PostMedia(
              url: 'https://example.test/${story.id}',
              isVideo: story.id.startsWith('v'),
            ),
            caption: 'caption ${story.id}',
            sound: story.id.startsWith('s')
                ? const PostSound(
                    id: 'tune',
                    credit: 'Night drive by Lo Waves',
                    length: Duration(seconds: 10),
                    url: 'https://example.test/tune.m4a',
                  )
                : null,
          );
        },
        onSeen: (story) => seen.add(story.id),
        onDelete: (story) async => deleted.add(story.id),
        countViewers: (_) async => viewers,
        viewers: (_) async => [(uid: 'ben', seenAt: DateTime.now())],
      );
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: home));
  await tester.pump();
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Opens the viewer over another page, so closing it can be seen.
Future<void> _open(WidgetTester tester, _Source source, List<List<Story>> groups, {int start = 0}) async {
  await _pump(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => StoryViewerPage(
              groups: groups,
              start: start,
              currentUserId: 'me',
              source: source.source,
            ),
          ),
        ),
        child: const Text('open'),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
}

const _right = Offset(350, 500);
const _left = Offset(20, 500);

void main() {
  late _Source source;
  late FakePlayer player;

  setUp(() {
    source = _Source();
    Story.seen.value = const {};
    Playback.muted.value = true;
    VideoPlayerPlatform.instance = player = FakePlayer();
  });

  test('a record lists only what this person can see, for 24 hours', () {
    final record = _record({
      'old': (24, 'everyone'),
      'b': (1, 'everyone'),
      'a': (23, 'everyone'),
      'close': (2, 'followers'),
      'odd': (2, 'nobody'),
    });
    List<String> ids({required bool isFollower}) => [
          for (final s in Story.fromRecord('ann', record, now: _now, isFollower: isFollower)) s.id,
        ];
    expect(ids(isFollower: false), ['a', 'b']);
    expect(ids(isFollower: true), ['a', 'close', 'b']);
    expect(Story.fromRecord('ann', {'items': 'broken'}, now: _now, isFollower: true), isEmpty);
  });

  test('people followed come first, then the newest', () {
    final groups = Story.arrange(
      {
        'zed': _record({'z': (1, 'everyone')}),
        'hidden': _record({'h': (1, 'followers')}),
        'ann': _record({'a': (5, 'followers')}),
        'me': _record({'m': (3, 'followers')}),
      },
      now: _now,
      following: {'ann'},
      me: 'me',
    );
    expect([for (final g in groups) g.first.id], ['a', 'z', 'm']);
  });

  testWidgets('your circle adds a story, then shows it once there is one', (tester) async {
    var added = 0;
    final opened = <(String, int)>[];
    Widget row(List<List<Story>> groups) => Scaffold(
          body: StoriesRow(
            groups: groups,
            currentUserId: 'me',
            loadPerson: _person,
            onAdd: () => added++,
            onOpen: (groups, start) => opened.add((groups[start].first.id, groups.length)),
          ),
        );

    await _pump(tester, row(const []));
    await tester.tap(find.text('Your story'));
    expect(added, 1);

    await _pump(tester, row([[_story('b', 'ben')], [_story('mine', 'me')]]));
    await tester.tap(find.text('Your story'));
    await tester.tap(find.text('name-ben'));
    expect(opened, [('mine', 1), ('b', 1)]);
    await tester.tap(find.byIcon(Icons.add));
    expect(added, 2);
  });

  testWidgets('the viewer moves on, goes back and closes', (tester) async {
    await _open(tester, source, [[_story('a1', 'ann'), _story('a2', 'ann')], [_story('b', 'ben')]]);
    expect(find.text('caption a1'), findsOneWidget);
    expect(find.byTooltip('Delete story'), findsNothing);
    expect(find.textContaining('Seen by'), findsNothing);
    await tester.tapAt(_right);
    await _settle(tester);
    expect(find.text('caption a2'), findsOneWidget);
    await tester.tapAt(_left);
    await _settle(tester);
    expect(find.text('caption a1'), findsOneWidget);
    await tester.tapAt(_right);
    await _settle(tester);
    await tester.tapAt(_right);
    await _settle(tester);
    expect(find.text('name-ben'), findsOneWidget);
    await tester.tapAt(_right);
    await _settle(tester);
    expect(find.byType(StoryViewerPage), findsNothing);
    // These addresses do not exist, so their pictures fail to load.
    tester.takeException();
  });

  testWidgets('swiping sideways changes person, and each opens at what is new', (tester) async {
    Story.seen.value = {'b1'};
    await _open(tester, source, [[_story('a1', 'ann')], [_story('b1', 'ben'), _story('b2', 'ben')]]);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await _settle(tester);
    expect(find.text('name-ben'), findsOneWidget);
    expect(find.text('caption b2'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(300, 0), 1200);
    await _settle(tester);
    expect(find.text('caption a1'), findsOneWidget);
    tester.takeException();
  });

  testWidgets('a video story plays with sound, pauses when held, then moves on', (tester) async {
    await _open(tester, source, [[_story('v1', 'ann'), _story('v2', 'ann')]]);
    const first = 'https://example.test/v1';
    const second = 'https://example.test/v2';
    expect(player.isPlaying(first), isTrue);
    expect(player.volume[player.idOf(first)], 1);
    expect(source.seen, ['v1']);

    final hold = await tester.startGesture(_right);
    await tester.pump(const Duration(milliseconds: 700));
    expect(player.isPlaying(first), isFalse);
    await hold.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.isPlaying(first), isTrue);

    player.finish(first);
    await _settle(tester);
    expect(find.text('caption v2'), findsOneWidget);
    expect(player.isPlaying(first), isFalse);
    expect(player.isPlaying(second), isTrue);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(player.playing, isEmpty);
    expect(Playback.muted.value, isTrue);
  });

  testWidgets('a story waits while someone pinches to look closer', (tester) async {
    await _open(tester, source, [[_story('v1', 'ann'), _story('v2', 'ann')]]);
    const url = 'https://example.test/v1';
    final one = await tester.startGesture(const Offset(195, 380), pointer: 7);
    final two = await tester.startGesture(const Offset(195, 460), pointer: 8);
    await tester.pump();
    await one.moveBy(const Offset(0, -60));
    await two.moveBy(const Offset(0, 60));
    await _settle(tester);
    expect(player.isPlaying(url), isFalse);
    await one.up();
    await two.up();
    await _settle(tester);
    expect(find.text('caption v1'), findsOneWidget);
    expect(player.isPlaying(url), isTrue);
  });

  testWidgets('a story that has gone says so and is not counted as seen', (tester) async {
    source.gone.add('a1');
    await _open(tester, source, [[_story('a1', 'ann')]]);
    expect(find.text('This story could not be loaded.'), findsOneWidget);
    expect(source.seen, isEmpty);
    // It still moves on by itself.
    await tester.pump(const Duration(seconds: 6));
    await _settle(tester);
    expect(find.byType(StoryViewerPage), findsNothing);
  });

  testWidgets('a photo with a sound plays it, and stays for as long', (tester) async {
    await _open(tester, source, [[_story('s1', 'ann')]]);
    const tune = 'https://example.test/tune.m4a';
    expect(player.isPlaying(tune), isTrue);
    expect(find.text('Night drive by Lo Waves'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await _settle(tester);
    expect(find.byType(StoryViewerPage), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await _settle(tester);
    expect(find.byType(StoryViewerPage), findsNothing);
    expect(player.isPlaying(tune), isFalse);
    tester.takeException();
  });

  testWidgets('you can see who saw your story', (tester) async {
    source.viewers = 1;
    await _open(tester, source, [[_story('v1', 'me', audience: StoryAudience.followers)]]);
    expect(find.byWidgetPredicate((w) => w is MarzIcon && w.icon == MarzIcons.people), findsOneWidget);
    await tester.tap(find.text('Seen by 1'));
    await _settle(tester);
    expect(find.text('name-ben'), findsOneWidget);
    expect(player.playing, isEmpty);
    await tester.tapAt(const Offset(200, 60));
    await _settle(tester);
    expect(player.playing, isNotEmpty);
  });

  testWidgets('only your own story can be deleted, after asking', (tester) async {
    await _open(tester, source, [[_story('mine', 'me')]]);
    expect(find.text('Not seen yet'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete story'));
    await _settle(tester);
    expect(source.deleted, isEmpty);
    await tester.tap(find.text('Delete'));
    await _settle(tester);
    expect(source.deleted, ['mine']);
    tester.takeException();
  });

  testWidgets('sharing sends the words and audience, and a failure keeps the page', (tester) async {
    final shared = <(String, StoryAudience)>[];
    await _pump(
      tester,
      CreateStoryPage(
        image: _pixel,
        videoLength: const Duration(seconds: 12),
        onShare: (caption, audience, sound, onProgress) async {
          shared.add((caption, audience));
          onProgress('Uploading', 0.5);
          await Future<void>.delayed(const Duration(milliseconds: 200));
          throw Exception('offline');
        },
      ),
    );
    expect(find.text('12 sec'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' hello ');
    await tester.tap(find.text('Followers'));
    await tester.pump();
    await tester.tap(find.text('Share story'));
    await tester.pump();
    expect(find.text('Uploading'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(shared, [('hello', StoryAudience.followers)]);
    expect(find.text('Your story could not be shared. Please try again.'), findsOneWidget);
    expect(find.text('Share story'), findsOneWidget);
  });
}
