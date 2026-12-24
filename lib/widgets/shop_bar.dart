import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// The price under a post that is for sale, with the ways to buy it.
class ShopBar extends StatelessWidget {
  const ShopBar({
    super.key,
    required this.title,
    required this.price,
    required this.inCart,
    required this.isOwn,
    required this.onCart,
    required this.onBuy,
  });

  final String title;
  final Price price;
  final bool inCart;

  /// People see the price of their own item, but cannot buy it.
  final bool isOwn;
  final VoidCallback onCart;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                price.label,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (isOwn)
            Text(
              'Your item',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onCart,
                    icon: inCart
                        ? const Icon(CupertinoIcons.checkmark_alt, size: 20)
                        : const MarzIcon(MarzIcons.bag, size: 20),
                    label: FittedBox(child: Text(inCart ? 'In cart' : 'Add to cart')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: onBuy,
                    child: const FittedBox(child: Text('Buy now')),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A price laid over a picture, for grids.
class PriceTag extends StatelessWidget {
  const PriceTag(this.price, {super.key});

  final Price price;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xD90B1110),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          price.label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
        ),
      );
}

/// The cart icon, with how many items are in the cart.
class CartIcon extends StatelessWidget {
  const CartIcon({super.key, required this.count, required this.onPressed});

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: count == 0 ? 'Cart' : 'Cart, $count ${count == 1 ? 'item' : 'items'}',
      onPressed: onPressed,
      icon: Badge(
        isLabelVisible: count > 0,
        backgroundColor: scheme.primary,
        textColor: scheme.onPrimary,
        // Clear of the icon's coral detail.
        offset: const Offset(9, -7),
        label: ExcludeSemantics(child: Text(count > 99 ? '99+' : '$count')),
        child: const MarzIcon(MarzIcons.bag, size: 26),
      ),
    );
  }
}
