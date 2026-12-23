import 'package:intl/intl.dart';
import 'package:myapp/services/post_media.dart';

/// What a post costs, or null when it is not for sale.
class Price {
  const Price(this.amount, this.currency);

  final double amount;
  final String currency;

  static Price? of(Map<String, dynamic> post) {
    final amount = post['price'];
    if (amount is! num || !amount.isFinite || amount <= 0) return null;
    final currency = post['currency'];
    return Price(amount.toDouble(), currency is String && currency.isNotEmpty ? currency : 'GBP');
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
