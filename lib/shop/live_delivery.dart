import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/location_share.dart';
import 'package:myapp/shop/delivery_map.dart';

/// Where a local delivery is, while whoever carries it shares that.
class LivePosition {
  const LivePosition({
    required this.latitude,
    required this.longitude,
    required this.toLatitude,
    required this.toLongitude,
    required this.metres,
    required this.arrivesAt,
    required this.at,
  });

  static LivePosition? read(Map<String, dynamic>? data) {
    if (data
        case {
          'latitude': final num latitude,
          'longitude': final num longitude,
          'to': {'latitude': final num toLatitude, 'longitude': final num toLongitude},
          'metres': final num metres,
          'arrivesAt': final Timestamp arrivesAt,
          'at': final Timestamp at,
        }) {
      return LivePosition(
        latitude: latitude.toDouble(),
        longitude: longitude.toDouble(),
        toLatitude: toLatitude.toDouble(),
        toLongitude: toLongitude.toDouble(),
        metres: metres.toInt(),
        arrivesAt: arrivesAt.toDate(),
        at: at.toDate(),
      );
    }
    return null;
  }

  static Stream<LivePosition?> watch(String orderId) => FirebaseFirestore.instance
      .doc('liveLocations/$orderId')
      .snapshots()
      .map((doc) => read(doc.data()));

  final double latitude;
  final double longitude;
  final double toLatitude;
  final double toLongitude;

  /// By road, as far as MarzNet knows.
  final int metres;
  final DateTime arrivesAt;
  final DateTime at;

  /// A phone that stands still sends its place once a minute.
  bool isLive(DateTime now) => now.difference(at) < const Duration(seconds: 100);

  String get distance {
    final miles = metres / 1609.34;
    return miles < 0.2 ? 'Very close' : '${miles.toStringAsFixed(1)} miles away';
  }

  String arriving(DateTime now) => arrivesAt.difference(now) < const Duration(minutes: 2)
      ? 'Arriving any minute'
      : 'Arriving around ${DateFormat.Hm().format(arrivesAt)}';

  String updated(DateTime now) {
    final age = now.difference(at);
    if (age < const Duration(seconds: 20)) return 'Updated just now';
    if (age < const Duration(minutes: 1)) return 'Updated ${age.inSeconds} seconds ago';
    if (isLive(now)) return 'Updated a minute ago';
    return 'Last seen at ${DateFormat.Hm().format(at)}. There may be no signal.';
  }
}

typedef MapBuilder = Widget Function(LivePosition position, {required bool live, required bool open});

/// The buyer's view of a delivery on its way. An old position is never shown
/// as a live one.
class LiveDelivery extends StatefulWidget {
  const LiveDelivery({
    super.key,
    required this.orderId,
    required this.who,
    this.watch = LivePosition.watch,
    this.map = canShowMap ? DeliveryMap.build : null,
    this.clock = DateTime.now,
  });

  final String orderId;

  /// Who is on the way, such as "Dan" or "The seller".
  final String who;
  final Stream<LivePosition?> Function(String orderId) watch;

  /// Null where this copy of the app has no Google Maps key.
  final MapBuilder? map;
  final DateTime Function() clock;

  @override
  State<LiveDelivery> createState() => _LiveDeliveryState();
}

class _LiveDeliveryState extends State<LiveDelivery> {
  late final StreamSubscription<LivePosition?> _changes;
  Timer? _tick;
  final _now = ValueNotifier<LivePosition?>(null);

  @override
  void initState() {
    super.initState();
    _changes = widget.watch(widget.orderId).listen(
          (position) => setState(() {
            _now.value = position;
            // Only while there is something that grows old.
            _tick ??= position == null
                ? null
                : Timer.periodic(const Duration(seconds: 10), (_) => setState(() {}));
            if (position == null) {
              _tick?.cancel();
              _tick = null;
            }
          }),
          onError: (Object e) => debugPrint('Could not follow a delivery: $e'),
        );
  }

  @override
  void dispose() {
    _changes.cancel();
    _tick?.cancel();
    _now.dispose();
    super.dispose();
  }

  void _open() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _MapPage(who: widget.who, position: _now, map: widget.map!, clock: widget.clock),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final position = _now.value;
    final scheme = Theme.of(context).colorScheme;
    if (position == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Text(
          '${widget.who} is not sharing a live location. You will be told when your order arrives.',
          style: TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant),
        ),
      );
    }
    final map = widget.map;
    final live = position.isLive(widget.clock());
    return Container(
      margin: const EdgeInsets.only(top: 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (map != null)
            SizedBox(height: 240, child: map(position, live: live, open: false)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: _Words(who: widget.who, position: position, now: widget.clock()),
          ),
          if (map != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: OutlinedButton(onPressed: _open, child: const Text('Open the map')),
            ),
        ],
      ),
    );
  }
}

class _Words extends StatelessWidget {
  const _Words({required this.who, required this.position, required this.now});

  final String who;
  final LivePosition position;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final live = position.isLive(now);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ExcludeSemantics(
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: live ? AppColors.coral : scheme.outline,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                live ? position.arriving(now) : 'Live location has paused',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          live ? '$who is ${position.distance.toLowerCase()}' : '$who was ${position.distance.toLowerCase()}',
          style: const TextStyle(fontSize: 16),
        ),
        const SizedBox(height: 2),
        Text(
          position.updated(now),
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// The map on a page of its own, where it can be moved about.
class _MapPage extends StatefulWidget {
  const _MapPage({required this.who, required this.position, required this.map, required this.clock});

  final String who;
  final ValueListenable<LivePosition?> position;
  final MapBuilder map;
  final DateTime Function() clock;

  @override
  State<_MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<_MapPage> {
  late final Timer _tick;
  LivePosition? _last;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 10), (_) => setState(() {}));
    widget.position.addListener(_moved);
    _last = widget.position.value;
  }

  void _moved() {
    final now = widget.position.value;
    // They arrived, or stopped sharing.
    if (now == null) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _last = now);
  }

  @override
  void dispose() {
    _tick.cancel();
    widget.position.removeListener(_moved);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final position = _last;
    if (position == null) return Scaffold(appBar: AppBar());
    return Scaffold(
      appBar: AppBar(title: const Text('Live map')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: widget.map(position, live: position.isLive(widget.clock()), open: true)),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _Words(who: widget.who, position: position, now: widget.clock()),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lets a seller who delivers by themselves share where they are.
class ShareMyLocation extends StatelessWidget {
  ShareMyLocation({super.key, required this.orderId, LocationShare? share})
      : share = share ?? LocationShare.instance;

  final String orderId;
  final LocationShare share;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    return ListenableBuilder(
      listenable: share,
      builder: (context, _) {
        final on = share.orderId == orderId;
        final note = share.problem ??
            switch (share.sentAt) {
              final at? when on => 'Last sent at ${DateFormat.Hm().format(at)}.',
              _ when on => 'Finding where you are...',
              _ => null,
            };
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                on ? 'Sharing your location' : 'Let the buyer follow you',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                on
                    ? 'The buyer can see where you are until you arrive. It carries on while you use '
                        'a maps app. Closing MarzNet stops it.'
                    : 'They see where you are on a map until you arrive. It is up to you, and you '
                        'can stop at any time.',
                style: quiet,
              ),
              if (note != null) ...[
                const SizedBox(height: 6),
                Semantics(liveRegion: share.problem != null, child: Text(note, style: quiet)),
              ],
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () => on ? share.stop() : share.start(orderId),
                child: Text(on ? 'Stop sharing' : 'Share my location'),
              ),
            ],
          ),
        );
      },
    );
  }
}
