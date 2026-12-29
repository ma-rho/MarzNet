import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/shop/edit_listing_page.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/selling_page.dart';
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/photo_carousel.dart';
import 'package:myapp/widgets/post_actions.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/widgets/post_widget.dart';
import 'package:myapp/widgets/shop_bar.dart';

/// Everything about one item, and the ways to buy or manage it.
class ItemPage extends StatefulWidget {
  const ItemPage({super.key, required this.post});

  final FeedPost post;

  @override
  State<ItemPage> createState() => _ItemPageState();
}

class _ItemPageState extends State<ItemPage> with PostActions {
  @override
  String get postId => widget.post.id;
  @override
  Map<String, dynamic> get givenPost => widget.post.data;
  @override
  VoidCallback get onPostDeleted => () {
        if (mounted) Navigator.of(context).pop();
      };

  bool _changing = false;

  FeedPost get _item => FeedPost(id: postId, data: post);

  late Future<DeliverySummary> _delivery = DeliverySummary.load(authorId);

  late final _bySeller = MergedPager(
    ofTypeBy(authorId, 'product'),
    pageSize: 8,
    keep: _another,
  ).next();
  late final _similar = _item.category == null
      ? null
      : MergedPager(
          [ShopFilters(category: _item.category).source()],
          pageSize: 8,
          keep: (post) => _another(post) && post.authorId != authorId,
        ).next();

  bool _another(FeedPost other) => other.isForSale && other.id != postId;

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => EditListingPage(post: _item)),
    );
    if (saved == true && mounted) await _changed('Saved.');
  }

  Future<void> _setStatus(ItemStatus status) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      await Server.setListingStatus(postId, status.name);
      if (mounted) {
        await _changed(switch (status) {
          ItemStatus.active => 'Back on sale.',
          ItemStatus.paused => 'Paused. Only you can see it.',
          ItemStatus.sold => 'Marked as sold.',
        });
      }
    } on ServerException catch (e) {
      if (mounted) say(e.message);
    }
    if (mounted) setState(() => _changing = false);
  }

  /// Shows the item as it now is, here and in every list.
  Future<void> _changed(String message) async {
    say(message);
    LinkedItems.instance.forget(postId);
    postAdded.value++;
    try {
      final latest = (await postRef.get()).data();
      if (mounted && latest != null) setState(() => post = latest);
    } catch (e) {
      debugPrint('Could not refresh the item: $e');
    }
  }

  /// Opens a page about selling, then shows what changed there.
  Future<void> _setUp(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (!mounted) return;
    setState(() {
      _delivery = DeliverySummary.load(authorId);
    });
  }

  void _ask() {
    if (me == null) return say('Sign in to message the seller.');
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(otherUserId: authorId, aboutItem: postId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          actions: [
            const CreateButton(),
            Builder(
              builder: (button) => IconButton(
                tooltip: 'Share',
                icon: const MarzIcon(MarzIcons.share, size: 24),
                onPressed: sharing ? null : () => share(button),
              ),
            ),
            ListenableBuilder(
              listenable: PostList.saved,
              builder: (context, _) {
                final saved = PostList.saved.contains(postId);
                return IconButton(
                  tooltip: saved ? 'Remove from saved' : 'Save',
                  icon: MarzIcon(MarzIcons.bookmark, on: saved, size: 24),
                  onPressed: () => changeList(
                    () => PostList.saved.toggle(postId),
                    signIn: 'Sign in to save items.',
                  ),
                );
              },
            ),
            IconButton(
              tooltip: 'More options',
              icon: const Icon(CupertinoIcons.ellipsis, size: 20),
              onPressed: openPostMenu,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            ItemDetailsView(
              post: _item,
              hearts: hearts,
              onDoubleTap: doubleTapLike,
              isOwn: isOwn,
              isLiked: isLiked,
              likeCount: likeCount,
              onLike: toggleLike,
              onComments: openComments,
            ),
            FutureBuilder(
              future: _delivery,
              builder: (context, snapshot) => snapshot.data == null
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (isOwn && !snapshot.data!.canSell)
                          SignUpToSellNote(onOpen: () => _setUp(const SellingPage())),
                        DeliveryLines(
                          lines: snapshot.data!.lines(_item.parcel),
                          onSetUp: isOwn ? () => _setUp(const DeliverySettingsPage()) : null,
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 8),
            CreatorRow(uid: authorId),
            if (!isOwn)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: OutlinedButton.icon(
                  onPressed: _ask,
                  icon: const MarzIcon(MarzIcons.chat, size: 22),
                  label: const Text('Message the seller'),
                ),
              ),
            ItemRow(title: isOwn ? 'Your other items' : 'More from this seller', items: _bySeller),
            if (_similar != null) ItemRow(title: 'Similar items', items: _similar),
          ],
        ),
        bottomNavigationBar: _bar(context),
      );

  Widget _bar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = ItemStatus.of(post['status']);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: isOwn
              ? SellerButtons(
                  status: status,
                  busy: _changing,
                  onEdit: _edit,
                  onStatus: _setStatus,
                )
              : ListenableBuilder(
                  listenable: PostList.cart,
                  builder: (context, _) => _item.isForSale && _item.stock > 0
                      ? FutureBuilder(
                          future: _delivery,
                          builder: (context, seller) => BuyButtons(
                            inCart: PostList.cart.contains(postId),
                            canBuy: seller.data?.canSell ?? true,
                            onCart: tapCart,
                            onBuy: buy,
                          ),
                        )
                      : Text(
                          switch (status) {
                            ItemStatus.sold => 'This has been sold',
                            ItemStatus.active => 'Someone is buying this right now',
                            ItemStatus.paused => 'This is not for sale now',
                          },
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                ),
        ),
      ),
    );
  }
}

/// An item's photos, price and description.
class ItemDetailsView extends StatelessWidget {
  const ItemDetailsView({
    super.key,
    required this.post,
    required this.isLiked,
    required this.likeCount,
    required this.onLike,
    required this.onComments,
    this.onDoubleTap,
    this.hearts = 0,
    this.isOwn = false,
  });

  final FeedPost post;
  final bool isLiked;
  final int likeCount;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback? onDoubleTap;
  final int hearts;
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final photos = PostMedia.of(post.data);
    final facts = [
      if (post.category case final category?) ('Category', category.label),
      if (post.itemSize.isNotEmpty)
        (post.category == ItemCategory.shoes ? 'UK size' : 'Size', post.itemSize),
      if (post.condition case final condition?) ('Condition', condition.label),
      if (post.brand.isNotEmpty) ('Brand', post.brand),
      if (post.colour.isNotEmpty) ('Colour', post.colour),
      if (post.stock > 1) ('Available', '${post.stock}'),
      if (post.parcel case final parcel?) ('Sent as', parcel.label),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (photos.isNotEmpty)
          GestureDetector(
            onDoubleTap: onDoubleTap,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PhotoCarousel(photos: photos, semanticLabel: itemName(post)),
                if (hearts > 0) LikeBurst(key: ValueKey(hearts)),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  Price.of(post.data)?.label ?? '',
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: isLiked ? 'Unlike' : 'Like',
                icon: MarzIcon(MarzIcons.heart, on: isLiked, size: 26),
                onPressed: onLike,
              ),
              if (likeCount > 0)
                Text('$likeCount', style: const TextStyle(fontWeight: FontWeight.w600)),
              IconButton(
                tooltip: 'Comments',
                icon: const MarzIcon(MarzIcons.comment, size: 25),
                onPressed: onComments,
              ),
              if (post.comments > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '${post.comments}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  itemName(post),
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, height: 1.3),
                ),
              ),
              if (post.pence case final pence? when isOwn)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'You get ${pounds(pence)}',
                    style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                  ),
                ),
              if (post.isSold || post.isPaused)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: StatusTag(ItemStatus.of(post.data['status'])),
                  ),
                ),
              if (post.itemDescription.isNotEmpty) ...[
                const SizedBox(height: 12),
                SelectableText(
                  post.itemDescription,
                  style: const TextStyle(fontSize: 16, height: 1.45),
                ),
              ],
              const SizedBox(height: 14),
              for (final (name, value) in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: Text(
                            name,
                            style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            value,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The ways an item can be delivered. Its seller can change them.
class DeliveryLines extends StatelessWidget {
  const DeliveryLines({super.key, required this.lines, this.onSetUp});

  final List<({DeliveryMethod method, String label, String price})> lines;
  final VoidCallback? onSetUp;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Delivery', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          if (lines.isEmpty)
            Text(
              onSetUp == null
                  ? 'The seller has not set up delivery for this yet.'
                  : 'Nobody can buy this until you set up delivery for its parcel size.',
              style: TextStyle(fontSize: 15, height: 1.4, color: scheme.onSurfaceVariant),
            ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(line.method.icon, size: 20, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(child: Text(line.label, style: const TextStyle(fontSize: 15))),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        line.price,
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (onSetUp != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onSetUp,
                child: Text(lines.isEmpty ? 'Set up delivery' : 'Change delivery options'),
              ),
            ),
        ],
      ),
    );
  }
}

/// What a seller can do with their own item.
class SellerButtons extends StatelessWidget {
  const SellerButtons({
    super.key,
    required this.status,
    required this.onEdit,
    required this.onStatus,
    this.busy = false,
  });

  final ItemStatus status;
  final bool busy;
  final VoidCallback onEdit;
  final ValueChanged<ItemStatus> onStatus;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: busy ? null : onEdit,
              child: const FittedBox(child: Text('Edit')),
            ),
          ),
          const SizedBox(width: 10),
          if (status == ItemStatus.active) ...[
            Expanded(
              child: OutlinedButton(
                onPressed: busy ? null : () => onStatus(ItemStatus.paused),
                child: const FittedBox(child: Text('Pause')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: busy ? null : () => onStatus(ItemStatus.sold),
                child: const FittedBox(child: Text('Mark sold')),
              ),
            ),
          ] else
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: busy ? null : () => onStatus(ItemStatus.active),
                child: const FittedBox(child: Text('Put back on sale')),
              ),
            ),
        ],
      );
}

/// A few items in a row that scrolls sideways. Empty when there are none.
class ItemRow extends StatelessWidget {
  const ItemRow({super.key, required this.title, required this.items});

  final String title;
  final Future<List<FeedPost>>? items;

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: items,
        builder: (context, snapshot) {
          final found = snapshot.data ?? const <FeedPost>[];
          if (found.isEmpty) return const SizedBox.shrink();
          final words = MediaQuery.textScalerOf(context).scale(16) * 1.5 * 2 + 14;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 26, 16, 12),
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              SizedBox(
                height: 140 + words,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: found.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, index) => SizedBox(
                    width: 140,
                    child: ItemTile(
                      post: found[index],
                      onTap: () => openPost(context, found[index]),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
}
