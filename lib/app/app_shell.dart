import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/activity_page.dart';
import 'package:myapp/pages/discover_page.dart';
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/pages/profile_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// The five main tabs. Each keeps its place while another is open.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.signedIn,
    required this.onSignIn,
    this.newActivity,
    this.pages = const [
      HomePage(),
      DiscoverPage(),
      VideoFeedPage.tab(),
      ActivityPage(),
      ProfilePage(),
    ],
  });

  final bool signedIn;

  /// Called when a guest chooses to sign in.
  final VoidCallback onSignIn;

  /// Puts a dot on the Activity tab.
  final ValueListenable<bool>? newActivity;

  final List<Widget> pages;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _videos = 2;
  static const _tabsNeedingAccount = {3, 4};

  int _index = 0;

  // Tabs are built when first opened, so start-up only loads the home feed.
  final Set<int> _opened = {0};

  Widget _page(int index) {
    if (!_opened.contains(index)) return const SizedBox.shrink();
    if (!widget.signedIn && _tabsNeedingAccount.contains(index)) {
      return _SignInPrompt(onSignIn: widget.onSignIn);
    }
    return widget.pages[index];
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Android's back button returns to Home before it closes the app.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _index = 0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < widget.pages.length; i++)
              // Tells video and music in the other tabs to stop.
              TickerMode(enabled: i == _index, child: _page(i)),
          ],
        ),
        // Dark under the videos, so they are the whole screen.
        bottomNavigationBar: Theme(
          data: _index == _videos ? buildAppTheme(Brightness.dark) : Theme.of(context),
          child: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (index) {
              HapticFeedback.selectionClick();
              setState(() {
                _index = index;
                _opened.add(index);
              });
            },
            destinations: [
              const NavigationDestination(
                icon: MarzIcon(MarzIcons.home, on: false),
                selectedIcon: MarzIcon(MarzIcons.home),
                label: 'Home',
              ),
              const NavigationDestination(
                icon: MarzIcon(MarzIcons.search, on: false),
                selectedIcon: MarzIcon(MarzIcons.search),
                label: 'Discover',
              ),
              const NavigationDestination(
                icon: MarzIcon(MarzIcons.videos, on: false),
                selectedIcon: MarzIcon(MarzIcons.videos),
                label: 'Videos',
              ),
              NavigationDestination(
                icon: _ActivityIcon(widget.newActivity, on: false),
                selectedIcon: _ActivityIcon(widget.newActivity, on: true),
                label: 'Activity',
              ),
              const NavigationDestination(
                icon: MarzIcon(MarzIcons.person, on: false),
                selectedIcon: MarzIcon(MarzIcons.person),
                label: 'Profile',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivityIcon extends StatelessWidget {
  const _ActivityIcon(this.isNew, {required this.on});

  final ValueListenable<bool>? isNew;
  final bool on;

  @override
  Widget build(BuildContext context) => isNew == null
      ? MarzIcon(MarzIcons.bell, on: on)
      : ValueListenableBuilder(
          valueListenable: isNew!,
          builder: (context, isNew, _) => Badge(
            isLabelVisible: isNew,
            smallSize: 8,
            backgroundColor: Theme.of(context).colorScheme.tertiary,
            child: MarzIcon(
              MarzIcons.bell,
              on: on,
              semanticLabel: isNew ? 'New activity' : null,
            ),
          ),
        );
}

class _SignInPrompt extends StatelessWidget {
  const _SignInPrompt({required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Sign in to see your activity and open your profile.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: onSignIn,
                child: const Text('Sign in or create an account'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
