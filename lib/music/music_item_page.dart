import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/app/web_address.dart';
import 'package:myapp/music/music.dart';
import 'package:myapp/music/music_shop.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/sounds/waveform.dart';
import 'package:myapp/web/browser.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/report_sheet.dart';

/// One beat, sample pack or set of presets, with its licences.
class MusicItemPage extends StatefulWidget {
  const MusicItemPage({
    super.key,
    required this.id,
    this.stopped,
    this.ask = Server.ask,
    this.goTo = Browser.goTo,
    this.signedIn = _isSignedIn,
  });

  final String id;

  /// The checkout they came back from Stripe without paying for.
  final String? stopped;
  final Ask ask;
  final void Function(Uri page) goTo;
  final bool Function() signedIn;

  static bool _isSignedIn() => FirebaseAuth.instance.currentUser != null;

  @override
  State<MusicItemPage> createState() => _MusicItemPageState();
}

class _MusicItemPageState extends State<MusicItemPage> {
  final _name = TextEditingController();
  MusicItem? _item;
  String? _chosen;
  String? _error, _payError;
  bool _paying = false;

  MusicLicence get _licence => _item!.licences.firstWhere(
        (one) => one.id == _chosen,
        orElse: () => _item!.licences.first,
      );

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final item = MusicItem.read(await widget.ask('digitalItem', {'id': widget.id}));
      if (!mounted) return;
      setState(() {
        _item = item;
        if (item == null) _error = 'This is not for sale any more.';
      });
    } catch (e) {
      debugPrint('Could not open an item: $e');
      if (!mounted) return;
      setState(
        () => _error = e is ServerException ? e.message : 'Check your connection, then try again.',
      );
    }
  }

  Future<void> _letGo(String checkoutId) async {
    try {
      await widget.ask('cancelCheckout', {'checkoutId': checkoutId});
    } catch (e) {
      // The server lets go by itself after a while.
      debugPrint('Could not cancel a checkout: $e');
    }
    if (mounted) await _load();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (widget.stopped case final checkoutId? when widget.signedIn()) unawaited(_letGo(checkoutId));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    final licence = _licence, name = _name.text.trim();
    if (name.length < 3) {
      setState(() => _payError = 'Enter your full name. It goes on the licence.');
      return;
    }
    setState(() {
      _paying = true;
      _payError = null;
    });
    try {
      final answer = await widget.ask('buyDigital', {
        'id': widget.id,
        'licence': licence.id,
        'name': name,
        'totalPence': licence.totalPence,
      });
      // Stays busy while Stripe's page opens.
      widget.goTo(Uri.parse(textIn(answer, 'url')));
    } catch (e) {
      debugPrint('Could not start a payment: $e');
      if (!mounted) return;
      setState(() {
        _paying = false;
        _payError = e is ServerException
            ? e.message
            : 'The payment could not be started. Nothing was taken.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return Scaffold(
      appBar: AppBar(
        title: Text(item?.kind.label ?? 'Music and sounds'),
        actions: [
          if (item != null && !item.mine)
            IconButton(
              tooltip: 'Report this',
              icon: const Icon(Icons.flag_outlined),
              onPressed: () => reportThing(context, kind: 'digital', id: item.id),
            ),
        ],
      ),
      body: item == null
          ? _error == null
              ? const Center(child: OrbitLoader(size: 48))
              : EmptyState(
                  title: 'It is not here',
                  message: _error!,
                  actionLabel: 'Try again',
                  onAction: _load,
                )
          : _body(context, item),
    );
  }

  Widget _body(BuildContext context, MusicItem item) => LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 860;
          final left = _listen(context, item), right = _details(context, item);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 1040 : 560),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: left),
                          const SizedBox(width: 40),
                          Expanded(child: right),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [left, const SizedBox(height: 24), right],
                      ),
              ),
            ),
          );
        },
      );

  Widget _listen(BuildContext context, MusicItem item) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(aspectRatio: 1, child: MusicCover(url: item.coverUrl, radius: 16)),
          const SizedBox(height: 16),
          MusicPlayer(url: item.previewUrl, bars: item.waveform, title: item.title),
          const SizedBox(height: 6),
          Text('The voice that says MarzNet is only in the preview.', style: _quiet(context)),
        ],
      );

  TextStyle _quiet(BuildContext context) => TextStyle(
        fontSize: 14,
        height: 1.45,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );

  Widget _details(BuildContext context, MusicItem item) {
    final quiet = _quiet(context), licence = _licence;
    const plain = TextStyle(fontSize: 16, height: 1.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            item.title,
            style: const TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 4),
        Text(item.by, style: plain),
        if (item.rating case final rating?)
          Text(
            '${rating.stars.toStringAsFixed(1)} out of 5 from '
            '${rating.count == 1 ? '1 review' : '${rating.count} reviews'}',
            style: quiet,
          ),
        const SizedBox(height: 4),
        Text(item.facts, style: quiet),
        if (item.description.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(item.description, style: plain),
        ],
        if (item.names.isNotEmpty) _More(title: 'What is inside', lines: item.names),
        const SizedBox(height: 20),
        Text(
          item.licences.length > 1 ? 'Choose a licence' : 'The licence',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        RadioGroup<String>(
          groupValue: licence.id,
          onChanged: (id) {
            if (!_paying) setState(() => _chosen = id);
          },
          child: Column(
            children: [
              for (final one in item.licences)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: one.id,
                  title: Text(one.name),
                  subtitle: Text(one.short),
                  secondary: Text(
                    pounds(one.pence),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
        LicenceWords(name: licence.name, may: licence.may, mayNot: licence.mayNot),
        const SizedBox(height: 12),
        for (final (label, pence, strong) in [
          (licence.name, licence.pence, false),
          ('MarzNet buyer fee', licence.feePence, false),
          ('Total', licence.totalPence, true),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: MergeSemantics(
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: strong ? 17 : 15,
                  fontWeight: strong ? FontWeight.w700 : null,
                ),
                child: Row(
                  children: [Expanded(child: Text(label)), Text(pounds(pence))],
                ),
              ),
            ),
          ),
        const SizedBox(height: 16),
        if (item.mine)
          Text('This is your own item. This is how other people see it.', style: quiet)
        else if (!widget.signedIn())
          PrimaryButton(
            label: 'Sign in to buy it',
            onPressed: () {
              // Back here once they are in.
              WebAddress.want(Uri(path: '/music/item', queryParameters: {'id': item.id}));
              AppSession.instance.guest = false;
              Navigator.of(context).popUntil((route) => route.isFirst);
            },
          )
        else ...[
          WordsField(label: 'Your full name, for the licence', controller: _name, limit: 80),
          const SizedBox(height: 14),
          if (_payError case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          PrimaryButton(
            label: 'Pay ${pounds(licence.totalPence)}',
            busy: _paying,
            onPressed: item.busy ? null : _pay,
          ),
          const SizedBox(height: 10),
          Text(
            item.busy
                ? 'Someone is buying the exclusive licence right now. Try again in half an hour.'
                : 'You pay on Stripe\u2019s page, with card, Apple Pay or Google Pay. You can '
                    'change your mind for 14 days, until you get the files.',
            style: quiet,
          ),
        ],
      ],
    );
  }
}

/// Something longer that opens when it is wanted.
class _More extends StatelessWidget {
  const _More({required this.title, required this.lines});

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        title: Text(title, style: const TextStyle(fontSize: 16)),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        expandedAlignment: Alignment.topLeft,
        childrenPadding: const EdgeInsets.only(bottom: 12),
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(line, style: const TextStyle(fontSize: 15, height: 1.4)),
            ),
        ],
      );
}

/// What a licence allows, in plain words.
class LicenceWords extends StatelessWidget {
  const LicenceWords({super.key, required this.name, required this.may, required this.mayNot});

  final String name;
  final List<String> may;
  final List<String> mayNot;

  @override
  Widget build(BuildContext context) {
    Widget part(String title, List<String> lines) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(line, style: const TextStyle(fontSize: 15, height: 1.4)),
              ),
            const SizedBox(height: 10),
          ],
        );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      title: Text(
        'What the ${licenceName(name).toLowerCase()} allows',
        style: const TextStyle(fontSize: 16),
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      expandedAlignment: Alignment.topLeft,
      children: [part('You may', may), part('You may not', mayNot)],
    );
  }
}

/// Plays a preview, and shows the shape of it.
class MusicPlayer extends StatefulWidget {
  const MusicPlayer({super.key, required this.url, required this.bars, required this.title});

  final String url;
  final List<int> bars;
  final String title;

  @override
  State<MusicPlayer> createState() => _MusicPlayerState();
}

class _MusicPlayerState extends State<MusicPlayer> {
  late final _clip = ClipController(
    widget.url,
    maxPlays: 1,
    isMusic: true,
    playWhenReady: false,
  );

  bool get _playing => _clip.wanted && !_clip.ended && !_clip.failed;

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _clip
      ..active = true
      ..addListener(_changed);
  }

  @override
  void dispose() {
    _clip
      ..removeListener(_changed)
      ..pause()
      ..dispose();
    super.dispose();
  }

  Future<void> _seek(double to) async {
    await _clip.load();
    if (!mounted || _clip.failed) return;
    await _clip.seek(_clip.length * to);
    if (mounted) _clip.play();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final length = _clip.length.inMilliseconds;
    return Row(
      children: [
        IconButton.filled(
          tooltip: '${_playing ? 'Pause' : 'Play'} ${widget.title}',
          style: IconButton.styleFrom(
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            fixedSize: const Size.square(52),
          ),
          onPressed: _clip.toggle,
          icon: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 28),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Waveform(
            bars: widget.bars,
            height: 56,
            progress:
                length == 0 ? 0 : (_clip.position.inMilliseconds / length).clamp(0, 1).toDouble(),
            semanticLabel: 'The shape of the preview',
            onSeek: _seek,
          ),
        ),
      ],
    );
  }
}
