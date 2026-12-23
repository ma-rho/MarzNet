import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/pages/story_viewer_page.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/stories_row.dart';

final _now = DateTime(2026, 12, 23, 20);
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Story _story(String id, String author, {int hoursAgo = 1}) => Story(
      id: id,
      authorId: author,
      imageUrl: 'https://example.test/$id.png',
      postedAt: _now.subtract(Duration(hours: hoursAgo)),
      caption: 'caption $id',
    );

Future<Person> _person(String uid) async => (name: 'name-$uid', imageUrl: null);

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: home));
  await tester.pump();
  await tester.pump();
}

void main() {
  test('stories disappear after 24 hours', () {
    Story? at(int hoursAgo) => Story.fromPost(
          'a',
          {
            'type': 'story',
            'mediaUrl': 'https://example.test/a.png',
            'authorId': 'ann',
            'timestamp': Timestamp.fromDate(_now.subtract(Duration(hours: hoursAgo))),
          },
          now: _now,
        );
    expect(at(23), isNotNull);
    expect(at(24), isNull);
    expect(Story.fromPost('a', {'type': 'main_post', 'mediaUrl': 'x', 'authorId': 'ann'}, now: _now), isNull);
  });

  test('stories are grouped by person, oldest first', () {
    final groups = Story.byAuthor([
      _story('a2', 'ann', hoursAgo: 2),
      _story('b1', 'ben', hoursAgo: 1),
      _story('a1', 'ann', hoursAgo: 5),
    ]);
    expect([for (final g in groups) [for (final s in g) s.id]], [['b1'], ['a1', 'a2']]);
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
            onOpen: (groups, start, _) => opened.add((groups[start].first.id, groups.length)),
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
    final seen = <String>[];
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => StoryViewerPage(
                groups: [[_story('a1', 'ann'), _story('a2', 'ann')], [_story('b', 'ben')]],
                start: 0,
                currentUserId: 'me',
                loadPerson: _person,
                onSeen: seen.add,
                onDelete: (_) async {},
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('open'));
    await settle();
    expect(find.text('caption a1'), findsOneWidget);
    expect(find.byTooltip('Delete story'), findsNothing);
    await tester.tapAt(const Offset(350, 500));
    await settle();
    expect(find.text('caption a2'), findsOneWidget);
    await tester.tapAt(const Offset(20, 500));
    await settle();
    expect(find.text('caption a1'), findsOneWidget);
    await tester.tapAt(const Offset(350, 500));
    await settle();
    await tester.tapAt(const Offset(350, 500));
    await settle();
    expect(find.text('name-ben'), findsOneWidget);
    await tester.tapAt(const Offset(350, 500));
    await settle();
    expect(find.text('open'), findsOneWidget);
    expect(find.byType(StoryViewerPage), findsNothing);
    expect(seen.toSet(), {'a1', 'a2', 'b'});
    // These addresses do not exist, so their pictures fail to load.
    tester.takeException();
  });

  testWidgets('only your own story can be deleted, after asking', (tester) async {
    final deleted = <String>[];
    await _pump(
      tester,
      StoryViewerPage(
        groups: [[_story('mine', 'me')]],
        start: 0,
        currentUserId: 'me',
        loadPerson: _person,
        onSeen: (_) {},
        onDelete: (story) async => deleted.add(story.id),
      ),
    );
    await tester.tap(find.byTooltip('Delete story'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(deleted, isEmpty);
    await tester.tap(find.text('Delete'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(deleted, ['mine']);
    tester.takeException();
  });

  testWidgets('sharing sends the caption, and a failure keeps the page open', (tester) async {
    var fail = true;
    final captions = <String>[];
    await _pump(
      tester,
      CreateStoryPage(
        image: _pixel,
        onShare: (caption) async {
          captions.add(caption);
          if (fail) throw Exception('offline');
        },
      ),
    );
    await tester.enterText(find.byType(TextField), ' hello ');
    await tester.tap(find.text('Share story'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(captions, ['hello']);
    expect(find.text('Your story could not be shared. Please try again.'), findsOneWidget);
    expect(find.text('Share story'), findsOneWidget);
    fail = false;
  });
}
