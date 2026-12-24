import 'package:intl/intl.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/shop/fees.dart';

/// What a post costs the buyer, with the buyer fee included. Null when it is
/// not for sale.
class Price {
  const Price(this.amount, this.currency);

  final double amount;
  final String currency;

  static Price? of(Map<String, dynamic> post) {
    final amount = post['price'];
    if (amount is! num || !amount.isFinite || amount <= 0) return null;
    final said = post['currency'];
    final currency = said is String && said.isNotEmpty ? said : 'GBP';
    // Only pounds can be sold. Older items in other currencies just show.
    if (currency != 'GBP') return Price(amount.toDouble(), currency);
    return Price(Fees.current.shown(penceOf(post)!) / 100, currency);
  }

  /// What the seller asks for, in pence, before the buyer fee.
  static int? penceOf(Map<String, dynamic> post) {
    if (post['pricePence'] case final int pence) return pence;
    // Older items kept their price in pounds only.
    final amount = post['price'];
    return amount is num && amount.isFinite && amount > 0 ? (amount * 100).round() : null;
  }

  /// For example £12.50, or ¥1,200 for a currency without pence.
  String get label =>
      NumberFormat.simpleCurrency(locale: 'en_GB', name: currency).format(amount);

  /// Adds prices up, keeping each currency apart.
  static List<Price> totals(Iterable<Price> prices) {
    final sums = <String, double>{};
    for (final price in prices) {
      sums[price.currency] = (sums[price.currency] ?? 0) + price.amount;
    }
    return [for (final MapEntry(:key, :value) in sums.entries) Price(value, key)];
  }
}

/// The picture that stands for a post of any type, if it has one.
String? postImageUrl(Map<String, dynamic> post) {
  final media = PostMedia.of(post).firstOrNull;
  return media == null ? null : (media.isVideo ? media.poster : media.url);
}
