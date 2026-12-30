import 'package:flutter/material.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/shop/listing.dart';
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
    this.isSold = false,
    this.onOpen,
  });

  final String title;
  final Price price;
  final bool inCart;

  /// People see the price of their own item, but cannot buy it.
  final bool isOwn;
  final bool isSold;

  /// Opens everything about the item.
  final VoidCallback? onOpen;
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
          InkWell(
            onTap: onOpen,
            child: Row(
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
                if (onOpen != null)
                  Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (isSold)
            const Align(alignment: Alignment.centerLeft, child: StatusTag(ItemStatus.sold))
          else if (isOwn)
            Text(
              'Your item',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            )
          else
            BuyButtons(inCart: inCart, onCart: onCart, onBuy: onBuy),
        ],
      ),
    );
  }
}

/// The two ways to buy.
class BuyButtons extends StatelessWidget {
  const BuyButtons({
    super.key,
    required this.inCart,
    required this.onCart,
    required this.onBuy,
    this.canBuy = true,
  });

  final bool inCart;

  /// Whether the seller finished signing up to sell.
  final bool canBuy;
  final VoidCallback onCart;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) {
    if (!canBuy) {
      return const Text(
        'Not available to buy yet',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      );
    }
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: onCart,
            icon: MarzIcon(inCart ? MarzIcons.bagged : MarzIcons.bag, size: 22),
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
    );
  }
}

/// Says that an item is sold or paused.
class StatusTag extends StatelessWidget {
  const StatusTag(this.status, {super.key});

  final ItemStatus status;

  @override
  Widget build(BuildContext context) => _Tag(status.label);
}

/// A price laid over a picture, for grids.
class PriceTag extends StatelessWidget {
  const PriceTag(this.price, {super.key});

  final Price price;

  @override
  Widget build(BuildContext context) => _Tag(price.label);
}

/// White on dark, so it reads over any picture and in both themes.
class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xD90B1110),
          // Keeps its shape on the dark theme's own background.
          border: Border.all(color: const Color(0x40FFFFFF)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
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
