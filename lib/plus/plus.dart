import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// What the server knows about someone's MarzNet Plus.
class PlusState {
  const PlusState({
    this.open = false,
    this.active = false,
    this.until,
    this.autoRenew = true,
    this.paymentFailed = false,
    this.pricePence = 499,
    this.included = 5,
    this.monthly = 0,
    this.bought = 0,
    this.token = '',
    this.plusProduct = '',
    this.boostProducts = const {},
  });

  factory PlusState.read(Map<String, dynamic> data) {
    int number(String name, [int otherwise = 0]) => (data[name] as num?)?.toInt() ?? otherwise;
    return PlusState(
      open: data['open'] == true,
      active: data['active'] == true,
      until: data['until'] is num && (data['until'] as num) > 0
          ? DateTime.fromMillisecondsSinceEpoch((data['until'] as num).toInt())
          : null,
      autoRenew: data['autoRenew'] != false,
      paymentFailed: data['paymentFailed'] == true,
      pricePence: number('pricePence', 499),
      included: number('included', 5),
      monthly: number('monthly'),
      bought: number('bought'),
      token: '${data['token'] ?? ''}',
      plusProduct: '${data['plusProduct'] ?? ''}',
      boostProducts: {
        if (data['boostProducts'] case final Map<Object?, Object?> products)
          for (final MapEntry(:key, :value) in products.entries)
            if (value is num) '$key': value.toInt(),
      },
    );
  }

  final bool open;
  final bool active;
  final DateTime? until;

  /// Whether it carries on after [until].
  final bool autoRenew;

  /// The store could not take the payment, and is trying again.
  final bool paymentFailed;

  /// For planning only, until the store tells its own price.
  final int pricePence;

  /// Boosts that come with each month.
  final int included;
  final int monthly;
  final int bought;

  /// The name the store knows this account by.
  final String token;
  final String plusProduct;

  /// Boosts sold one at a time, and how many each product holds.
  final Map<String, int> boostProducts;
}

/// Whether the signed-in person has Plus, on every phone at once. This only
/// decides what the app shows: the server checks for itself.
class Plus extends ChangeNotifier {
  Plus._();

  static final Plus instance = Plus._();

  StreamSubscription<User?>? _account;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _mine;
  Timer? _ending;
  bool _active = false;

  bool get active => _active;

  /// Follows the account from now on. Safe to call again.
  void start() => _account ??= FirebaseAuth.instance.authStateChanges().listen((user) {
        _mine?.cancel();
        _set(null);
        if (user == null) return;
        _mine = FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('private')
            .doc('plus')
            .snapshots()
            .listen(
              (doc) => _set(endOf(doc.data())),
              onError: (Object e) => debugPrint('Could not follow MarzNet Plus: $e'),
            );
      });

  /// When it ends, from what the server keeps. The same sum is in
  /// functions/src/plus.ts.
  static DateTime? endOf(Map<String, dynamic>? stored) {
    if (stored == null || stored['revoked'] == true) return null;
    final ends = [
      for (final name in ['until', 'graceUntil'])
        if (stored[name] is num) (stored[name] as num).toInt(),
    ];
    if (ends.isEmpty) return null;
    return DateTime.fromMillisecondsSinceEpoch(ends.reduce((a, b) => a > b ? a : b));
  }

  void _set(DateTime? until) {
    _ending?.cancel();
    final left = until?.difference(DateTime.now()) ?? Duration.zero;
    final active = left > Duration.zero;
    // Timers do not reach further than some weeks, and nobody waits that long.
    if (active && left < const Duration(days: 20)) _ending = Timer(left, () => _set(null));
    if (active == _active) return;
    _active = active;
    notifyListeners();
  }
}

/// A link under someone's bio.
typedef BioLink = ({String label, Uri url});

/// The links on a profile, while its owner has Plus. Anything but an ordinary
/// web address is left out, whatever the database says.
List<BioLink> bioLinks(Map<String, dynamic> user, {DateTime? now}) {
  final until = user['linksUntil'], links = user['links'];
  if (until is! Timestamp || links is! List) return const [];
  if (!until.toDate().isAfter(now ?? DateTime.now())) return const [];
  return [
    for (final link in links.whereType<Map<Object?, Object?>>().take(3))
      if (Uri.tryParse('${link['url']}') case final url? when url.isScheme('https') && url.host.isNotEmpty)
        (label: link['label'] is String ? (link['label'] as String).trim() : '', url: url),
  ];
}
