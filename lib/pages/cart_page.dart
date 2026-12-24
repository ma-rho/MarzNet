import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/shop_bar.dart';

/// Opens the cart from anywhere.
Future<void> openCart(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const CartPage()),
    );

/// The cart icon for a page header. It follows the person's cart by itself.
class CartButton extends StatelessWidget {
  const CartButton({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: PostList.cart,
        builder: (context, _) => CartIcon(
          count: PostList.cart.postIds.length,
          onPressed: () => openCart(context),
        ),
      );
}

/// One line in the cart. [price] is null once the item is no longer for sale.
class CartLine {
  const CartLine({required this.postId, required this.title, this.price, this.imageUrl});

  factory CartLine.fromPost(String postId, Map<String, dynamic>? post) {
    final name = post?['productName'];
    return CartLine(
      postId: postId,
      title: post == null
          ? 'This item was removed'
          : (name is String && name.isNotEmpty ? name : 'Item'),
      price: post == null ? null : Price.of(post),
      imageUrl: post == null ? null : postImageUrl(post),
    );
  }

  final String postId;
  final String title;
  final Price? price;
  final String? imageUrl;
}

class CartPage extends StatefulWidget {
  const CartPage({super.key});

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  // One listener per item, so prices stay current while the page is open.
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>> _posts = {};
  final Map<String, CartLine> _lines = {};
  final Map<String, FeedPost> _items = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> _post(String id) => _posts.putIfAbsent(
        id,
        () => FirebaseFirestore.instance.collection('posts').doc(id).snapshots(),
      );

  Future<void> _remove(String postId) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await PostList.cart.remove(postId);
    } catch (e) {
      debugPrint('Could not remove from the cart: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not remove that. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cart')),
      body: ListenableBuilder(
        listenable: PostList.cart,
        builder: (context, _) => _load(PostList.cart.postIds, 0),
      ),
    );
  }

  /// Nests one builder per item, then shows them together.
  Widget _load(List<String> ids, int index) {
    if (index == ids.length) {
      return CartView(
        lines: [for (final id in ids) if (_lines[id] != null) _lines[id]!],
        loading: ids.any((id) => _lines[id] == null),
        onRemove: _remove,
        onOpen: (id) {
          if (_items[id] case final item?) openPost(context, item);
        },
      );
    }
    final id = ids[index];
    return StreamBuilder(
      key: ValueKey(id),
      stream: _post(id),
      builder: (context, snapshot) {
        final post = snapshot.data;
        if (post != null) {
          _lines[id] = CartLine.fromPost(id, post.data());
          post.exists ? _items[id] = FeedPost.of(post) : _items.remove(id);
        } else if (snapshot.hasError) {
          _lines[id] = CartLine(postId: id, title: 'Could not load this item');
        }
        return _load(ids, index + 1);
      },
    );
  }
}

/// The cart's layout, apart from where its items come from.
class CartView extends StatelessWidget {
  const CartView({
    super.key,
    required this.lines,
    required this.onRemove,
    this.onOpen,
    this.loading = false,
  });

  final List<CartLine> lines;
  final ValueChanged<String> onRemove;

  /// Opens an item, to look at it again.
  final ValueChanged<String>? onOpen;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) {
      return loading
          ? const Center(child: OrbitLoader(size: 48))
          : const EmptyState(
              title: 'Your cart is empty',
              message: 'Tap Add to cart on anything with a price.',
            );
    }
    final scheme = Theme.of(context).colorScheme;
    final totals = Price.totals([for (final line in lines) if (line.price != null) line.price!]);
    return Column(
      children: [
        Expanded(
          child: ListView.separated(
            itemCount: lines.length,
            separatorBuilder: (_, __) => const Divider(indent: 100),
            itemBuilder: (context, index) => _CartRow(
              key: ValueKey(lines[index].postId),
              line: lines[index],
              onRemove: () => onRemove(lines[index].postId),
              onOpen: onOpen == null || lines[index].price == null
                  ? null
                  : () => onOpen!(lines[index].postId),
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Expanded(
                        child: Text('Items total', style: TextStyle(fontSize: 16)),
                      ),
                      Text(
                        totals.isEmpty ? '–' : totals.map((t) => t.label).join('\n'),
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Payments are not built yet, so this must not look ready.
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
                    onPressed: null,
                    child: const Text('Checkout'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Payments are not open yet. Your cart is saved to your account.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CartRow extends StatelessWidget {
  const _CartRow({super.key, required this.line, required this.onRemove, this.onOpen});

  final CartLine line;
  final VoidCallback onRemove;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainer,
      child: Center(child: MarzIcon(MarzIcons.bag, on: false, color: scheme.onSurfaceVariant)),
    );
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: SizedBox.square(
                dimension: 72,
                child: line.imageUrl == null
                    ? placeholder
                    : Image(
                        image: networkPhoto(line.imageUrl!, width: 216),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => placeholder,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    line.price?.label ?? 'No longer for sale',
                    style: TextStyle(
                      fontSize: 15,
                      color: line.price == null ? scheme.onSurfaceVariant : scheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove ${line.title}',
              onPressed: onRemove,
              icon: Icon(CupertinoIcons.trash, size: 21, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
