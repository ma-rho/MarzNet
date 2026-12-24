import 'package:flutter/material.dart';

/// Tells its child whether someone can really see it: enough of it is on
/// screen, its tab is open, no page covers it and the app is in front.
class WhenWatched extends StatefulWidget {
  const WhenWatched({super.key, required this.onChanged, required this.child});

  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<WhenWatched> createState() => _WhenWatchedState();
}

class _WhenWatchedState extends State<WhenWatched> with WidgetsBindingObserver {
  ScrollPosition? _scroll;
  bool _pageShown = true;
  bool _appShown = true;
  bool _watched = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appShown = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Flutter turns this off for covered pages, and AppShell for other tabs.
    _pageShown = TickerMode.valuesOf(context).enabled;
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_checkSoon);
      _scroll = scroll?..addListener(_checkSoon);
    }
    if (!_pageShown) {
      _set(false);
    } else {
      _checkSoon();
    }
  }

  /// Scrolling is announced before anything has moved, so look once it has.
  void _checkSoon() {
    if (_checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      _check();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appShown = state == AppLifecycleState.resumed;
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_checkSoon);
    super.dispose();
  }

  void _check() {
    if (!mounted) return;
    _set(_pageShown && _appShown && _onScreen());
  }

  bool _onScreen() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return false;
    final screen = MediaQuery.sizeOf(context).height;
    final top = box.localToGlobal(Offset.zero).dy;
    final shown = (top + box.size.height).clamp(0, screen) - top.clamp(0, screen);
    // Most of it, or most of the screen when it is taller than that.
    return shown >= 0.6 * (box.size.height < screen ? box.size.height : screen);
  }

  void _set(bool watched) {
    if (_watched == watched) return;
    _watched = watched;
    widget.onChanged(watched);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
