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

/// The five main pages, opened with the bar at the bottom or by swiping
/// sideways. Each keeps its place while another is open.
///
/// Anything on a page that moves sideways itself, such as photos or a row of
/// filters, has the swipe first.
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
  static const _orbit = 2;
  static const _tabsNeedingAccount = {3, 4};

  final _pages = PageController();
  int _index = 0;

  /// Where the bar was told to go, while the pages in between slide past.
  int? _goingTo;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _open(int index) async {
    if (index == _index) return;
    _goingTo = index;
    // Pages further away are not built only to slide past.
    if ((index - _index).abs() > 1 || MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(index);
      _goingTo = null;
      return;
    }
    _show(index);
    await _pages.animateToPage(
      index,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    _goingTo = null;
    // Someone may have caught the page on its way.
    if (mounted && _pages.hasClients) _show(_pages.page!.round());
  }

  void _show(int index) {
    if (_index != index) setState(() => _index = index);
  }

  /// Halfway across, the new page is the open one, and the old one goes quiet.
  void _turned(int index) {
    if (_goingTo != null && _goingTo != index) return;
    // The bar gives its own tick when it is tapped.
    if (_goingTo == null && _index != index) HapticFeedback.selectionClick();
    _show(index);
  }

  Widget _page(int index) {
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
        if (!didPop) _open(0);
      },
      child: Scaffold(
        // Pages are built when first opened, so start-up only loads the home feed.
        body: PageView.builder(
          controller: _pages,
          onPageChanged: _turned,
          itemCount: widget.pages.length,
          itemBuilder: (context, i) => _Kept(
            // Tells video and music on the other pages to stop.
            child: TickerMode(enabled: i == _index, child: _page(i)),
          ),
        ),
        // Dark under the videos, so they are the whole screen.
        bottomNavigationBar: Theme(
          data: _index == _orbit ? buildAppTheme(Brightness.dark) : Theme.of(context),
          child: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (index) {
              HapticFeedback.selectionClick();
              _open(index);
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
                icon: MarzIcon(MarzIcons.orbit, on: false),
                selectedIcon: MarzIcon(MarzIcons.orbit),
                label: 'Orbit',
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

/// Keeps a page as it was, with its scrolling, while others are open.
class _Kept extends StatefulWidget {
  const _Kept({required this.child});

  final Widget child;

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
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
