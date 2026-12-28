import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/server.dart';

enum AlertState {
  /// Not known yet.
  checking,
  off,
  on,

  /// The person said no, so only the phone's settings can change it.
  refused,

  /// A browser, or an iPhone app made without Apple's paid membership.
  unavailable,
}

/// The parts of the phone that alerts need. Tests use their own.
class AlertPhone {
  const AlertPhone();

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  bool get isIPhone => defaultTargetPlatform == TargetPlatform.iOS;

  bool get canTry =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || isIPhone);

  Future<AuthorizationStatus> permission({required bool ask}) async => ask
      ? (await _messaging.requestPermission()).authorizationStatus
      : (await _messaging.getNotificationSettings()).authorizationStatus;

  /// This phone's address for alerts, or null when it cannot have one.
  Future<String?> address() async {
    await _messaging.setAutoInitEnabled(true);
    if (isIPhone) {
      // Apple's answer can take a moment. Without the paid membership it never comes.
      for (var tries = 0; await _messaging.getAPNSToken() == null; tries++) {
        if (tries == 6) return null;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      await _messaging.setForegroundNotificationPresentationOptions(alert: true, sound: true);
    }
    return _messaging.getToken();
  }

  bool get isOn => _messaging.isAutoInitEnabled;

  Future<void> turnOff() async {
    await _messaging.setAutoInitEnabled(false);
    await _messaging.deleteToken();
  }

  Stream<String> get newAddresses => _messaging.onTokenRefresh;

  /// The order in an alert that someone tapped.
  Stream<String> get opened async* {
    final first = await _messaging.getInitialMessage();
    if (first?.data['orderId'] case final String id) yield id;
    yield* FirebaseMessaging.onMessageOpenedApp
        .map((message) => message.data['orderId'])
        .where((id) => id is String)
        .cast<String>();
  }

  /// Arrived while MarzNet was open.
  Stream<RemoteMessage> get arrived => FirebaseMessaging.onMessage;
}

/// Whether this phone shows alerts for the signed-in person. Off until they
/// turn it on.
class PhoneAlerts extends ChangeNotifier {
  PhoneAlerts({
    this.phone = const AlertPhone(),
    this.save = Server.savePhone,
    this.forget = Server.forgetPhone,
  });

  static final PhoneAlerts instance = PhoneAlerts();

  final AlertPhone phone;
  final Future<void> Function(String token, String platform) save;
  final Future<void> Function(String token) forget;

  AlertState _state = AlertState.checking;
  String? _address;
  String? _problem;
  StreamSubscription<String>? _changes;

  AlertState get state => _state;
  String? get problem => _problem;

  /// When the app opens with someone signed in. It never asks for anything.
  Future<void> check() async {
    if (!phone.canTry) return _set(AlertState.unavailable);
    try {
      final may = await phone.permission(ask: false);
      if (may == AuthorizationStatus.denied) return _set(AlertState.refused);
      if (!_allowed(may) || !phone.isOn) return _set(AlertState.off);
      await _register();
    } catch (e) {
      debugPrint('Could not check phone alerts: $e');
      _set(AlertState.off);
    }
  }

  /// Asks for permission, so only after someone presses a button.
  Future<void> turnOn() async {
    _problem = null;
    if (!phone.canTry) return _set(AlertState.unavailable);
    try {
      final may = await phone.permission(ask: true);
      if (!_allowed(may)) return _set(AlertState.refused);
      await _register();
    } catch (e) {
      debugPrint('Could not turn on phone alerts: $e');
      _problem = 'Alerts could not be turned on. Check your connection, then try again.';
      _set(AlertState.off);
    }
  }

  Future<void> turnOff() async {
    await _leave();
    _set(AlertState.off);
  }

  /// Before signing out, so the next person on this phone gets none of these.
  Future<void> signingOut() async {
    if (_address != null) await _leave();
    _set(AlertState.checking);
  }

  static bool _allowed(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized || status == AuthorizationStatus.provisional;

  Future<void> _register() async {
    final address = await phone.address();
    if (address == null) return _set(AlertState.unavailable);
    await _keep(address);
    _changes ??= phone.newAddresses.listen(
      (address) => _keep(address).catchError(
        (Object e) => debugPrint('Could not save a new address for alerts: $e'),
      ),
    );
    _set(AlertState.on);
  }

  Future<void> _keep(String address) async {
    await save(address, phone.isIPhone ? 'ios' : 'android');
    _address = address;
  }

  Future<void> _leave() async {
    unawaited(_changes?.cancel());
    _changes = null;
    final address = _address;
    _address = null;
    try {
      if (address != null) await forget(address);
    } catch (e) {
      debugPrint('Could not tell the server to stop alerts: $e');
    }
    try {
      // The address stops working, even if the server was not told.
      await phone.turnOff();
    } catch (e) {
      debugPrint('Could not turn off phone alerts: $e');
    }
  }

  void _set(AlertState state) {
    _state = state;
    notifyListeners();
  }
}
