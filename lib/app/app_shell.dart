import 'package:flutter/material.dart';
import 'package:myapp/pages/conversations_page.dart';
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/pages/profile_page.dart';
import 'package:myapp/pages/search_page.dart';

/// The five main tabs. Each keeps its place while another is open.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.signedIn,
    required this.onSignIn,
    this.pages = const [
      HomePage(),
      SearchPage(),
      PostPage(),
      ConversationsPage(),
      ProfilePage(),
    ],
  });

  final bool signedIn;

  /// Called when a guest chooses to sign in.
  final VoidCallback onSignIn;

  final List<Widget> pages;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _tabsNeedingAccount = {2, 3, 4};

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
          children: [for (var i = 0; i < widget.pages.length; i++) _page(i)],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (index) => setState(() {
            _index = index;
            _opened.add(index);
          }),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home',
            ),
            NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
            NavigationDestination(
              icon: Icon(Icons.add_box_outlined),
              selectedIcon: Icon(Icons.add_box),
              label: 'Create',
            ),
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline),
              selectedIcon: Icon(Icons.chat_bubble),
              label: 'Inbox',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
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
                'Sign in to post, message and see your profile.',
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
