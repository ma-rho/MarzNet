import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// What a buyer pays MarzNet on each order. It is part of every price shown,
/// as UK rules expect. The server works out the amount that counts.
@immutable
class Fees {
  const Fees({required this.percent, required this.fixedPence});

  /// Used until settings/fees says otherwise. The same as functions/src/fees.ts.
  static const launch = Fees(percent: 5, fixedPence: 49);

  static Fees current = launch;

  final num percent;
  final int fixedPence;

  static Fees read(Map<String, dynamic>? stored) {
    final percent = stored?['percent'];
    final fixed = stored?['fixedPence'];
    if (percent is! num || percent < 0 || percent > 50) return launch;
    if (fixed is! int || fixed < 0 || fixed > 1000) return launch;
    return Fees(percent: percent, fixedPence: fixed);
  }

  static Future<void> load() async {
    try {
      final stored = await FirebaseFirestore.instance.doc('settings/fees').get();
      current = read(stored.data());
    } catch (e) {
      debugPrint('Could not load the fees: $e');
    }
  }

  int on(int itemsPence) => (itemsPence * percent / 100).round() + fixedPence;

  /// A seller's price as a buyer sees it.
  int shown(int itemsPence) => itemsPence + on(itemsPence);

  /// Roughly the seller's price behind a shown one, for searching.
  double behind(int shownPence) => (shownPence - fixedPence) / (1 + percent / 100);
}

/// 2149 as "£21.49".
String pounds(int pence) =>
    NumberFormat.simpleCurrency(locale: 'en_GB', name: 'GBP').format(pence / 100);
