import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// What a buyer pays MarzNet on each order. It is part of every price shown,
/// as UK rules expect. The server works out the amount that counts.
@immutable
class Fees {
  const Fees({
    required this.percent,
    required this.fixedPence,
    this.processingPence = 49,
    this.smallPence = 30,
    this.smallUnderPence = 500,
    this.payoutPence = 125,
  });

  /// Used until settings/fees says otherwise. The same as functions/src/fees.ts.
  static const launch = Fees(percent: 5, fixedPence: 49);

  static Fees current = launch;

  final num percent;
  final int fixedPence;

  /// For processing the order, however it is delivered.
  final int processingPence;

  /// Added when one seller's items come to less than [smallUnderPence].
  final int smallPence;
  final int smallUnderPence;

  /// The seller's one charge, in any month they are paid.
  final int payoutPence;

  static Fees read(Map<String, dynamic>? stored) {
    final percent = stored?['percent'];
    final fixed = stored?['fixedPence'];
    if (percent is! num || percent < 0 || percent > 50) return launch;
    if (fixed is! int || fixed < 0 || fixed > 1000) return launch;
    // Settings from before a fee existed do not have it.
    int or(String name, int usual, {int most = 1000}) => switch (stored?[name]) {
          final int pence when pence >= 0 && pence <= most => pence,
          _ => usual,
        };
    return Fees(
      percent: percent,
      fixedPence: fixed,
      processingPence: or('processingPence', launch.processingPence),
      smallPence: or('smallPence', launch.smallPence),
      smallUnderPence: or('smallUnderPence', launch.smallUnderPence, most: 5000),
      payoutPence: or('payoutPence', launch.payoutPence),
    );
  }

  static Future<void> load() async {
    try {
      final stored = await FirebaseFirestore.instance.doc('settings/fees').get();
      current = read(stored.data());
    } catch (e) {
      debugPrint('Could not load the fees: $e');
    }
  }

  int on(int itemsPence) =>
      (itemsPence * percent / 100).round() + fixedPence + processingPence + small(itemsPence);

  int small(int itemsPence) => itemsPence < smallUnderPence ? smallPence : 0;

  /// A seller's price as a buyer sees it.
  int shown(int itemsPence) => itemsPence + on(itemsPence);

  /// Roughly the seller's price behind a shown one, for searching. Just above
  /// and below the small order limit, two prices can show as the same.
  double behind(int shownPence, {bool small = false}) =>
      (shownPence - fixedPence - processingPence - (small ? smallPence : 0)) / (1 + percent / 100);
}

/// 2149 as "£21.49".
String pounds(int pence) =>
    NumberFormat.simpleCurrency(locale: 'en_GB', name: 'GBP').format(pence / 100);
