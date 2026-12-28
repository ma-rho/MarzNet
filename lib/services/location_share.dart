import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:myapp/services/server.dart';

/// Where this phone is, near enough to put on a map.
typedef Spot = ({double latitude, double longitude, double accuracy, DateTime at});

/// Shares a seller's own position while they deliver one order. It starts only
/// when they press the button, and the server ends it when the delivery does.
class LocationShare extends ChangeNotifier {
  LocationShare({
    this.allow = _allow,
    this.follow = _follow,
    this.find = _find,
    this.send = Server.shareLocation,
    this.hide = Server.stopLocation,
    this.clock = DateTime.now,
  });

  static final LocationShare instance = LocationShare();

  /// Asks for permission. Returns why not, or null when it is fine.
  final Future<String?> Function() allow;
  final Stream<Spot> Function() follow;
  final Future<Spot> Function() find;

  /// Whether to go on sharing.
  final Future<bool> Function(String orderId, Spot spot) send;
  final Future<void> Function(String orderId) hide;
  final DateTime Function() clock;

  String? _orderId;
  StreamSubscription<Spot>? _spots;
  Timer? _beat;
  Spot? _latest;
  Spot? _sent;
  DateTime? _sentAt;
  String? _problem;
  bool _sending = false;

  /// The order being delivered, while its position is shared.
  String? get orderId => _orderId;

  /// When the buyer's map last moved.
  DateTime? get sentAt => _sentAt;
  String? get problem => _problem;

  Future<void> start(String orderId) async {
    if (_orderId == orderId) return;
    await stop();
    _problem = null;
    try {
      _problem = await allow();
    } catch (e) {
      debugPrint('Could not ask about location: $e');
      _problem = 'Your location could not be found. You can deliver without it.';
    }
    if (_problem == null) {
      _orderId = orderId;
      _spots = follow().listen(_seen, onError: (Object e) {
        debugPrint('No position: $e');
        _problem = 'Looking for a GPS signal...';
        notifyListeners();
      });
      // Someone who is standing still is told of no new position.
      _beat = Timer.periodic(const Duration(seconds: 10), (_) => _again());
    }
    notifyListeners();
  }

  /// Stops, and takes the position off the buyer's map.
  Future<void> stop() async {
    final order = _orderId;
    if (order == null) return;
    _end();
    try {
      await hide(order);
    } catch (e) {
      // The server deletes it by itself soon after.
      debugPrint('Could not take the position away: $e');
    }
  }

  void _end() {
    _spots?.cancel();
    _beat?.cancel();
    _orderId = _spots = _beat = _latest = _sent = _sentAt = _problem = null;
    notifyListeners();
  }

  void _seen(Spot spot) {
    _latest = spot;
    unawaited(_tell());
  }

  Future<void> _again() async {
    final last = _latest;
    if (last != null && clock().difference(last.at) > const Duration(seconds: 45)) {
      try {
        final spot = await find();
        if (_orderId != null) _latest = spot;
      } catch (e) {
        debugPrint('No newer position: $e');
        return;
      }
    }
    await _tell();
  }

  /// About every 10 seconds on the move, and once a minute when still.
  Future<void> _tell() async {
    final order = _orderId;
    final spot = _latest;
    if (order == null || spot == null || _sending) return;
    final now = clock();
    final before = _sent;
    if (before != null && _sentAt != null) {
      final moved = Geolocator.distanceBetween(
        before.latitude, before.longitude, spot.latitude, spot.longitude,
      );
      if (now.difference(_sentAt!) < Duration(seconds: moved > 15 ? 9 : 55)) return;
    }
    _sending = true;
    try {
      final goOn = await send(order, spot);
      if (_orderId != order) {
        // Stopped while that was on its way.
        await hide(order);
      } else if (!goOn) {
        _end();
      } else {
        _sent = spot;
        _sentAt = now;
        _problem = null;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Could not share the position: $e');
      if (_orderId == order) {
        _problem = 'No signal. It carries on when you are back online.';
        notifyListeners();
      }
    } finally {
      _sending = false;
    }
  }

  static Future<String?> _allow() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return 'Location is off on this phone. Turn it on in Settings, or deliver without it.';
    }
    var may = await Geolocator.checkPermission();
    if (may == LocationPermission.denied) may = await Geolocator.requestPermission();
    return switch (may) {
      LocationPermission.always || LocationPermission.whileInUse => null,
      _ => 'MarzNet may not see your location. Allow it in your phone\u2019s settings, or deliver '
          'without it.',
    };
  }

  static Spot _read(Position at) => (
        latitude: at.latitude,
        longitude: at.longitude,
        accuracy: at.accuracy,
        at: at.timestamp,
      );

  static Future<Spot> _find() async => _read(
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(timeLimit: Duration(seconds: 20)),
        ),
      );

  static Stream<Spot> _follow() => Geolocator.getPositionStream(
        locationSettings: switch (defaultTargetPlatform) {
          // Goes on while they use a maps app, and says so all the time.
          TargetPlatform.android => AndroidSettings(
              distanceFilter: 10,
              intervalDuration: const Duration(seconds: 10),
              foregroundNotificationConfig: const ForegroundNotificationConfig(
                notificationTitle: 'Sharing your location',
                notificationText: 'The buyer can follow this delivery. Open MarzNet to stop.',
                notificationIcon: AndroidResource(name: 'ic_notification', defType: 'drawable'),
                enableWakeLock: true,
                setOngoing: true,
              ),
            ),
          TargetPlatform.iOS => AppleSettings(
              distanceFilter: 10,
              activityType: ActivityType.automotiveNavigation,
              showBackgroundLocationIndicator: true,
            ),
          _ => const LocationSettings(distanceFilter: 10),
        },
      ).map(_read);
}
