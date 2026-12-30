import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/settings/privacy_page.dart';
import 'package:myapp/widgets/storefront.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

bool _isOn(WidgetTester tester) => tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value;

void main() {
  testWidgets('items come off sale only after a yes', (tester) async {
    final asked = <(bool, bool)>[];
    await _pump(
      tester,
      PrivacyPage(
        load: () async => false,
        change: (on, {unlist = false}) async {
          asked.add((on, unlist));
          return (isPrivate: on && unlist, forSale: on && !unlist ? 3 : 0);
        },
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Take your 3 items off sale?'), findsOneWidget);
    await tester.tap(find.text('Stay public'));
    await tester.pumpAndSettle();
    expect(asked, [(true, false)]);
    expect(_isOn(tester), isFalse);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take off sale'));
    await tester.pumpAndSettle();
    expect(asked.last, (true, true));
    expect(_isOn(tester), isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(_isOn(tester), isFalse);
  });

  testWidgets('a seller with an order going on hears why not', (tester) async {
    await _pump(
      tester,
      PrivacyPage(
        load: () async => false,
        change: (on, {unlist = false}) async =>
            throw const ServerException('You are still selling an order.'),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('You are still selling an order.'), findsOneWidget);
    expect(_isOn(tester), isFalse);
  });

  testWidgets('follow requests are answered once', (tester) async {
    final answers = <(String, bool)>[];
    await _pump(
      tester,
      FollowRequestsPage(
        watch: () => Stream.value(['ann', 'ben']),
        answer: (uid, {required accept}) async => answers.add((uid, accept)),
      ),
    );
    await tester.tap(find.byTooltip('Accept').first);
    await tester.pumpAndSettle();
    final again = find.descendant(
      of: find.byTooltip('Accept').first,
      matching: find.byType(InkResponse),
    );
    expect(tester.widgetList<InkResponse>(again).every((one) => one.onTap == null), isTrue);
    await tester.tap(find.byTooltip('Decline').last);
    await tester.pumpAndSettle();
    expect(answers, [('ann', true), ('ben', false)]);
  });

  testWidgets('a private profile says so, and shows nothing else', (tester) async {
    expect(Profile.of(const {'username': 'ann', 'private': true}).isPrivate, isTrue);
    expect(Profile.of(const {'username': 'ann', 'private': 'yes'}).isPrivate, isFalse);
    await _pump(
      tester,
      Scaffold(
        body: PrivateProfile(
          header: ProfileHeader(
            profile: const Profile(username: 'ann', isPrivate: true),
            stats: null,
            actions: const [],
            onFollowers: () {},
            onFollowing: () {},
          ),
        ),
      ),
    );
    expect(find.text('This account is private'), findsOneWidget);
    expect(find.bySemanticsLabel('Private account'), findsOneWidget);
    expect(find.byType(StorefrontTabs), findsNothing);
  });
}
