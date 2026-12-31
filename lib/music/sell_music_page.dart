import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/music/music.dart';
import 'package:myapp/music/music_shop.dart';
import 'package:myapp/music/purchases_page.dart' show dayOf, saveLicence;
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/sounds/sound.dart' show SoundGenre;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';

const _mb = 1024 * 1024;

/// "£20.00" as 2000. Null for anything that is not a price.
int? penceIn(String words) {
  final amount = double.tryParse(words.replaceAll(RegExp(r'[£,\s]'), ''));
  final pence = amount == null || !amount.isFinite ? 0 : (amount * 100).round();
  return pence > 0 ? pence : null;
}

/// Something that this person sells.
@immutable
class OwnMusic {
  OwnMusic.read(Object? of)
      : id = textIn(of, 'id'),
        title = textIn(of, 'title'),
        kind = MusicKind.of((of as Map?)?['kind']),
        status = textIn(of, 'status'),
        prices = {
          if (of?['prices'] case final Map<Object?, Object?> prices)
            for (final MapEntry(:key, :value) in prices.entries)
              if (key is String && value is num) key: value.toInt(),
        },
        sold = wholeIn(of, 'sold') ?? 0,
        coverUrl = textIn(of, 'coverUrl'),
        matched = yesIn(of, 'matched'),
        reason = textIn(of, 'reason'),
        proof = textIn(of, 'proof'),
        like = textIn(of, 'like');

  final String id;
  final String title;
  final MusicKind kind;
  final String status;
  final Map<String, int> prices;
  final int sold;
  final String coverUrl;

  /// It sounds like something else that MarzNet knows.
  final bool matched;
  final String reason;
  final String proof;
  final String like;

  bool get isSelling => status == 'live' || status == 'paused';
  String get state => switch (status) {
        'live' => 'For sale',
        'paused' => 'Paused',
        'waiting' => 'Being checked',
        'sold' => 'Sold exclusively',
        'refused' => 'Turned down',
        'removed' => 'Removed',
        _ => status,
      };
}

/// What the seller's page needs to know.
@immutable
class SellDesk {
  SellDesk.read(Object? of)
      : open = yesIn(of, 'open'),
        problem = textIn(of, 'problem'),
        plus = yesIn(of, 'plus'),
        added = wholeIn(of, 'added') ?? 0,
        eachMonth = wholeIn(of, 'eachMonth') ?? 0,
        strikes = [
          for (final one in listIn(of, 'strikes')) (textIn(one, 'title'), timeIn(one, 'at')),
        ],
        strikesAllowed = wholeIn(of, 'strikesAllowed') ?? 3,
        licences = {
          for (final kind in MusicKind.values)
            kind: [
              for (final one in listIn((of as Map?)?['licences'], kind.name))
                MusicLicence.read(one),
            ],
        },
        items = [...listIn(of, 'items').map(OwnMusic.read)];

  final bool open;

  /// Why they cannot sell yet, in words for them.
  final String problem;
  final bool plus;
  final int added;
  final int eachMonth;
  final List<(String, DateTime?)> strikes;
  final int strikesAllowed;
  final Map<MusicKind, List<MusicLicence>> licences;
  final List<OwnMusic> items;

  String? get stopped => !plus
      ? 'Selling music is part of MarzNet Plus. Join in the MarzNet iPhone app, under Settings.'
      : problem.isEmpty
          ? null
          : problem;
}

/// Where someone sells beats, sample packs and presets, in the web app.
class SellMusicPage extends StatefulWidget {
  const SellMusicPage({super.key, this.ask = Server.ask});

  final Ask ask;

  @override
  State<SellMusicPage> createState() => _SellMusicPageState();
}

class _SellMusicPageState extends State<SellMusicPage> {
  SellDesk? _desk;
  String? _error;

  Future<void> _load() async {
    try {
      final desk = SellDesk.read(await widget.ask('myDigital', const {}));
      if (mounted) {
        setState(() {
          _desk = desk;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('Could not open the selling page: $e');
      if (!mounted) return;
      setState(
        () => _error = e is ServerException ? e.message : 'Check your connection, then try again.',
      );
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _add(SellDesk desk) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => AddMusicPage(desk: desk, ask: widget.ask)),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final desk = _desk;
    return Scaffold(
      appBar: AppBar(title: const Text('Sell music')),
      body: desk == null
          ? _error == null
              ? const Center(child: OrbitLoader(size: 48))
              : EmptyState(
                  title: 'This could not be opened',
                  message: _error!,
                  actionLabel: 'Try again',
                  onAction: _load,
                )
          : !desk.open
              ? const EmptyState(
                  title: 'Not open yet',
                  message: 'You cannot sell beats, sample packs and presets yet.',
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _parts(context, desk),
                      ),
                    ),
                  ),
                ),
    );
  }

  List<Widget> _parts(BuildContext context, SellDesk desk) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    Widget notice(String words) => Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(words, style: const TextStyle(fontSize: 15, height: 1.45)),
        );
    return [
      if (desk.strikes.isNotEmpty)
        notice(
          'You have ${desk.strikes.length} of ${desk.strikesAllowed} strikes: '
          '${desk.strikes.map((one) => '\u201c${one.$1}\u201d on ${dayOf(one.$2)}').join(', ')}. '
          'Each one goes away after 12 months.',
        ),
      Text(
        'You keep your whole price, as the buyer pays the MarzNet fee on top. Your money is held '
        'for 14 days, then joins your next Friday payment. We listen for songs that belong to '
        'someone else before anything goes on sale.',
        style: quiet,
      ),
      const SizedBox(height: 16),
      if (desk.stopped case final why?)
        notice(why)
      else
        PrimaryButton(label: 'Add something new', onPressed: () => _add(desk)),
      const SizedBox(height: 8),
      Text('${desk.added} of ${desk.eachMonth} added this month.', style: quiet),
      const SizedBox(height: 28),
      const Text('Your items', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      if (desk.items.isEmpty) Text('Nothing here yet.', style: quiet),
      for (final one in desk.items)
        OwnMusicCard(
          key: ValueKey(one.id),
          item: one,
          licences: desk.licences[one.kind]!,
          ask: widget.ask,
          onChanged: _load,
        ),
    ];
  }
}

/// One of the seller's items, with what they can do to it.
class OwnMusicCard extends StatefulWidget {
  const OwnMusicCard({
    super.key,
    required this.item,
    required this.licences,
    required this.ask,
    required this.onChanged,
  });

  final OwnMusic item;
  final List<MusicLicence> licences;
  final Ask ask;
  final Future<void> Function() onChanged;

  @override
  State<OwnMusicCard> createState() => _OwnMusicCardState();
}

class _OwnMusicCardState extends State<OwnMusicCard> {
  bool _busy = false;
  String? _error;

  OwnMusic get one => widget.item;

  Future<void> _do(String endpoint, Map<String, dynamic> input) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await widget.ask(endpoint, {'id': one.id, ...input});
      await widget.onChanged();
    } catch (e) {
      debugPrint('$endpoint did not work: $e');
      error = e is ServerException ? e.message : 'That did not work. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _prices() async {
    final prices = await showDialog<Map<String, int>>(
      context: context,
      builder: (_) => _PricesDialog(licences: widget.licences, was: one.prices),
    );
    if (prices != null && mounted) await _do('changeDigital', {'prices': prices});
  }

  Future<void> _prove() async {
    final words = await showDialog<String>(context: context, builder: (_) => const _ProofDialog());
    if (words != null && mounted) await _do('proveDigital', {'words': words});
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete \u201c${one.title}\u201d?'),
        content: Text(
          one.sold > 0
              ? 'It leaves the shop for good. People who bought it keep their files.'
              : 'It goes for good, with its files.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure == true && mounted) await _do('deleteDigital', const {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.45, color: scheme.onSurfaceVariant);
    final explain = one.matched || one.status == 'refused' || one.status == 'removed';
    Widget button(String label, VoidCallback onPressed) =>
        OutlinedButton(onPressed: _busy ? null : onPressed, child: Text(label));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(dimension: 72, child: MusicCover(url: one.coverUrl)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(one.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(
                  '${one.state}. ${one.kind.label}, '
                  '${switch (one.sold) { 0 => 'no sales yet', 1 => '1 sale', _ => '${one.sold} sales' }}',
                  style: quiet,
                ),
                if (one.like.isNotEmpty && one.status == 'waiting')
                  Text('It sounds like \u201c${one.like}\u201d.', style: quiet),
                if (one.reason.isNotEmpty && !one.isSelling && one.status != 'sold')
                  Text('MarzNet\u2019s reason: ${one.reason}', style: quiet),
                if (one.proof.isNotEmpty && !one.isSelling)
                  Text('You told us: ${one.proof}', style: quiet),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (one.isSelling) ...[
                      button(
                        one.status == 'live' ? 'Pause' : 'Put on sale',
                        () => _do('changeDigital', {
                          'status': one.status == 'live' ? 'paused' : 'live',
                        }),
                      ),
                      button('Change prices', _prices),
                    ],
                    if (one.sold > 0)
                      button(
                        'Sales',
                        () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => MusicSalesPage(item: one, ask: widget.ask),
                          ),
                        ),
                      ),
                    if (explain) button('Explain why it is yours', _prove),
                    if (one.status != 'removed' && !(one.status == 'waiting' && one.matched))
                      button('Delete', _delete),
                  ],
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A price for each licence, with what the buyer pays.
class PriceFields extends StatefulWidget {
  const PriceFields({super.key, required this.licences, required this.prices, this.was = const {}});

  final List<MusicLicence> licences;

  /// What is typed for each licence.
  final Map<String, TextEditingController> prices;
  final Map<String, int> was;

  static Map<String, int> read(Map<String, TextEditingController> prices) => {
        for (final MapEntry(:key, :value) in prices.entries)
          if (penceIn(value.text) case final pence?) key: pence,
      };

  @override
  State<PriceFields> createState() => _PriceFieldsState();
}

class _PriceFieldsState extends State<PriceFields> {
  @override
  Widget build(BuildContext context) {
    final quiet = TextStyle(
      fontSize: 14,
      height: 1.4,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final licence in widget.licences) ...[
          Text(licence.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          Text(licence.short, style: quiet),
          const SizedBox(height: 6),
          Semantics(
            label: 'Price of the ${licenceName(licence.name).toLowerCase()}',
            child: TextField(
              controller: widget.prices[licence.id],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
                LengthLimitingTextInputFormatter(9),
              ],
              decoration: InputDecoration(
                prefixText: '\u00a3 ',
                hintText: widget.licences.length == 1 ? '20.00' : 'Leave empty to skip',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            switch (penceIn(widget.prices[licence.id]!.text)) {
              final pence? =>
                'You get ${pounds(pence)}. Buyers pay ${pounds(Fees.current.shown(pence))}.',
              null => 'Between \u00a31 and \u00a35,000',
            },
            style: quiet,
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}

class _PricesDialog extends StatefulWidget {
  const _PricesDialog({required this.licences, required this.was});

  final List<MusicLicence> licences;
  final Map<String, int> was;

  @override
  State<_PricesDialog> createState() => _PricesDialogState();
}

class _PricesDialogState extends State<_PricesDialog> {
  late final _prices = {
    for (final one in widget.licences)
      one.id: TextEditingController(
        text: switch (widget.was[one.id]) {
          final pence? => (pence / 100).toStringAsFixed(2),
          null => '',
        },
      ),
  };

  @override
  void dispose() {
    for (final one in _prices.values) {
      one.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Change prices'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: PriceFields(licences: widget.licences, prices: _prices, was: widget.was),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(
            onPressed: () => Navigator.pop(context, PriceFields.read(_prices)),
            child: const Text('Save prices'),
          ),
        ],
      );
}

class _ProofDialog extends StatefulWidget {
  const _ProofDialog();

  @override
  State<_ProofDialog> createState() => _ProofDialogState();
}

class _ProofDialogState extends State<_ProofDialog> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Why is it yours?'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Say where we can see that. For example, links to where you released it, or who has '
              'a licence for it.',
            ),
            const SizedBox(height: 16),
            WordsField(label: 'Your explanation', controller: _words, limit: 1000, lines: 4),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(
            onPressed: () => Navigator.pop(context, _words.text.trim()),
            child: const Text('Send to MarzNet'),
          ),
        ],
      );
}

/// Who bought a licence for an item, and where the money is.
class MusicSalesPage extends StatefulWidget {
  const MusicSalesPage({super.key, required this.item, required this.ask});

  final OwnMusic item;
  final Ask ask;

  @override
  State<MusicSalesPage> createState() => _MusicSalesPageState();
}

class _MusicSalesPageState extends State<MusicSalesPage> {
  late final Future<Map<String, dynamic>> _sales =
      widget.ask('digitalSales', {'id': widget.item.id});

  Future<void> _licence(String orderId) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      saveLicence(await widget.ask('digitalSales', {'licence': orderId}));
    } catch (e) {
      debugPrint('Could not get a licence: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('The licence could not be opened. Please try again.')),
      );
    }
  }

  static String _money(String state) => switch (state) {
        'held' => 'On hold for 14 days',
        'moving' => 'Being released',
        'released' => 'In your next Friday payment',
        'paying' => 'Being paid',
        'paid' => 'Paid',
        'refunded' => 'Refunded',
        _ => state,
      };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Sales of ${widget.item.title}')),
        body: FutureBuilder(
          future: _sales,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const EmptyState(
                title: 'Sales could not be loaded',
                message: 'Check your connection, then try again.',
              );
            }
            if (!snapshot.hasData) return const Center(child: OrbitLoader(size: 48));
            return ListView(
              children: [
                for (final one in listIn(snapshot.data, 'sales'))
                  ListTile(
                    title: Text(
                      '${pounds(wholeIn(one, 'pence') ?? 0)}, ${textIn(one, 'licence')}, '
                      'to ${textIn(one, 'buyer')}',
                    ),
                    subtitle: Text(
                      '${dayOf(timeIn(one, 'at'))}. ${_money(textIn(one, 'state'))}',
                    ),
                    trailing: TextButton(
                      onPressed: () => _licence(textIn(one, 'orderId')),
                      child: const Text('Licence'),
                    ),
                  ),
              ],
            );
          },
        ),
      );
}

/// Adds a beat, sample pack or set of presets to the shop.
class AddMusicPage extends StatefulWidget {
  const AddMusicPage({super.key, required this.desk, required this.ask});

  final SellDesk desk;
  final Ask ask;

  @override
  State<AddMusicPage> createState() => _AddMusicPageState();
}

typedef _File = ({String name, Uint8List bytes});

class _AddMusicPageState extends State<AddMusicPage> {
  final _title = TextEditingController(), _by = TextEditingController();
  final _description = TextEditingController(), _software = TextEditingController();
  final _bpm = TextEditingController(), _key = TextEditingController();
  late final _prices = {
    for (final all in widget.desk.licences.values)
      for (final one in all) one.id: TextEditingController(),
  };
  final _uploads = MediaUploadService();

  MusicKind _kind = MusicKind.beat;
  SoundGenre? _genre;
  _File? _main, _extra, _cover;
  bool _toSounds = false, _rights = false;
  String? _collecting;
  String? _step, _error;

  bool get _isBeat => _kind == MusicKind.beat;

  @override
  void dispose() {
    for (final one in [_title, _by, _description, _software, _bpm, _key, ..._prices.values]) {
      one.dispose();
    }
    super.dispose();
  }

  Future<void> _choose(List<String> ends, int most, ValueChanged<_File> use) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ends,
        withData: true,
      );
      final file = result?.files.first, bytes = file?.bytes;
      if (file == null || bytes == null || !mounted) return;
      final end = file.name.split('.').last.toLowerCase();
      setState(() {
        _error = !ends.contains(end)
            ? 'That has to be a ${ends.join(' or ').toUpperCase()} file.'
            : bytes.length > most * _mb
                ? 'That file is too large. It can be up to $most MB.'
                : null;
        if (_error == null) use((name: file.name, bytes: bytes));
      });
    } catch (e) {
      debugPrint('Could not open a file: $e');
      if (mounted) setState(() => _error = 'That file could not be opened. Please try another one.');
    }
  }

  String? _missing(Map<String, int> prices) {
    if (_title.text.trim().length < 2) return 'Give it a title.';
    if (_by.text.trim().length < 2) return 'Say who made it, as it should read on the licence.';
    if (_kind != MusicKind.presets && _genre == null) return 'Choose a genre.';
    if (_kind == MusicKind.presets && _software.text.trim().isEmpty) {
      return 'Say which program and version it is for.';
    }
    if (_main == null) return _isBeat ? 'Add the beat.' : 'Add the files.';
    if (!_isBeat && _extra == null) return 'Add a demo track.';
    if (prices.isEmpty) return 'Set at least one price.';
    if (_toSounds && _kind != MusicKind.presets && _collecting == null) {
      return 'Answer the question about PRS for Music.';
    }
    return _rights ? null : 'Confirm that you made it, or have permission.';
  }

  Future<void> _send() async {
    if (_step != null) return;
    final allowed = {for (final one in widget.desk.licences[_kind]!) one.id};
    final prices = PriceFields.read({
      for (final MapEntry(:key, :value) in _prices.entries)
        if (allowed.contains(key)) key: value,
    });
    if (_missing(prices) case final missing?) return setState(() => _error = missing);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return setState(() => _error = 'Sign in first.');
    setState(() {
      _error = null;
      _step = 'Sending the files';
    });
    Future<String> send(_File file, String what) => _uploads.uploadForSale(
          uid: uid,
          fileName: file.name,
          bytes: file.bytes,
          onProgress: (done) {
            if (mounted) setState(() => _step = 'Sending $what, ${(done * 100).round()}%');
          },
        );
    try {
      final input = {
        'kind': _kind.name,
        'title': _title.text.trim(),
        'by': _by.text.trim(),
        'description': _description.text.trim(),
        'ownsRights': true,
        'prices': prices,
        if (_kind != MusicKind.presets) 'genre': _genre!.name,
        if (_kind == MusicKind.presets) 'software': _software.text.trim(),
        if (_isBeat) 'key': _key.text.trim(),
        if (_isBeat && int.tryParse(_bpm.text) != null) 'bpm': int.parse(_bpm.text),
        if (_toSounds && _kind != MusicKind.presets) 'library': {'collecting': _collecting},
        'main': await send(_main!, _isBeat ? 'the beat' : 'the files'),
        if (_extra case final extra?)
          _isBeat ? 'stems' : 'demo': await send(extra, _isBeat ? 'the stems' : 'the demo'),
        if (_cover case final cover?)
          'coverUrl':
              await _uploads.uploadPhoto(uid: uid, fileName: cover.name, bytes: cover.bytes),
      };
      if (!mounted) return;
      setState(
        () => _step = 'Listening to it and checking the rights. This can take a few minutes, so '
            'keep this page open.',
      );
      final answer = await widget.ask('addDigital', input, wait: const Duration(minutes: 9));
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (_) => _AddedDialog(answer: answer));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      debugPrint('Could not add music: $e');
      if (!mounted) return;
      setState(() {
        _step = null;
        _error = e is ServerException
            ? e.message
            : 'It could not be sent. Check your connection, then try again.';
      });
    }
  }

  Widget _file({
    required String label,
    required String note,
    required _File? file,
    required VoidCallback onChoose,
    required VoidCallback onRemove,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FieldLabel(label),
          file == null
              ? FileChoice(
                  note: note,
                  actions: [('Choose a file', MarzIcons.music, onChoose)],
                )
              : ChosenFileTile(
                  icon: MarzIcons.music,
                  title: file.name,
                  note: '${(file.bytes.length / _mb).toStringAsFixed(1)} MB',
                  onRemove: onRemove,
                ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final licences = widget.desk.licences[_kind]!;
    return PopScope(
      canPop: _step == null,
      child: Scaffold(
        appBar: AppBar(title: const Text('Add music to the shop')),
        body: Column(
          children: [
            Expanded(
              child: FormBody(
                button: 'Add to the shop',
                busy: _step != null,
                error: _error,
                onDone: _send,
                children: [
                  ChoiceChips<MusicKind>(
                    options: MusicKind.values,
                    label: (kind) => kind.label,
                    selected: {_kind},
                    onTap: (kind) => setState(() {
                      // Each kind has other files.
                      if (kind != _kind) _main = _extra = null;
                      _kind = kind;
                      _error = null;
                    }),
                  ),
                  WordsField(label: 'Title', controller: _title, limit: 80),
                  WordsField(
                    label: 'Made by, as it should read on the licence',
                    controller: _by,
                    limit: 80,
                  ),
                  if (_kind == MusicKind.presets)
                    WordsField(
                      label: 'Program and version, such as Vital 1.5',
                      controller: _software,
                      limit: 60,
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const FieldLabel('Genre'),
                        ChoiceChips<SoundGenre>(
                          options: SoundGenre.values,
                          label: (genre) => genre.label,
                          selected: {if (_genre case final genre?) genre},
                          onTap: (genre) => setState(() => _genre = genre),
                        ),
                      ],
                    ),
                  if (_isBeat)
                    Row(
                      children: [
                        Expanded(
                          child: WordsField(
                            label: 'Tempo in BPM',
                            controller: _bpm,
                            limit: 3,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: WordsField(label: 'Key', controller: _key, limit: 12)),
                      ],
                    ),
                  WordsField(
                    label: 'Description',
                    controller: _description,
                    limit: 2000,
                    lines: 3,
                  ),
                  _file(
                    label: _isBeat ? 'The beat' : 'All the files',
                    note: switch (_kind) {
                      MusicKind.beat =>
                        'WAV, up to 10 minutes and 150 MB. MarzNet makes the MP3.',
                      MusicKind.samples => 'One ZIP with only WAV files inside, up to 250 MB.',
                      MusicKind.presets =>
                        'One ZIP of presets, banks or project files, up to 250 MB.',
                    },
                    file: _main,
                    onChoose: () => _isBeat
                        ? _choose(['wav'], 150, (file) => _main = file)
                        : _choose(['zip'], 250, (file) => _main = file),
                    onRemove: () => setState(() => _main = null),
                  ),
                  _file(
                    label: _isBeat ? 'Stems, if you have them' : 'A demo track',
                    note: _isBeat
                        ? 'One ZIP of WAVs. Unlimited and exclusive licences need them.'
                        : 'WAV or MP3. People hear up to a minute of it.',
                    file: _extra,
                    onChoose: () => _isBeat
                        ? _choose(['zip'], 250, (file) => _extra = file)
                        : _choose(['wav', 'mp3'], 150, (file) => _extra = file),
                    onRemove: () => setState(() => _extra = null),
                  ),
                  _file(
                    label: 'Cover picture, if you like',
                    note: 'Square looks best.',
                    file: _cover,
                    onChoose: () =>
                        _choose(['jpg', 'jpeg', 'png', 'webp'], 20, (file) => _cover = file),
                    onRemove: () => setState(() => _cover = null),
                  ),
                  PriceFields(licences: licences, prices: _prices),
                  if (_kind != MusicKind.presets) ..._soundsChoice(),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _rights,
                    onChanged: (on) => setState(() => _rights = on ?? false),
                    title: const Text(
                      'I made all of this, or have written permission from everyone who did, for '
                      'the recording and the music in it. I agree to the rules for digital items '
                      'and the licences above.',
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LegalPage(document: LegalDocument.terms),
                        ),
                      ),
                      child: const Text('Read the rules'),
                    ),
                  ),
                ],
              ),
            ),
            if (_step case final step?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Semantics(liveRegion: true, child: Text(step, textAlign: TextAlign.center)),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _soundsChoice() => [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Add ${_isBeat ? 'this beat' : 'the demo track'} to Sounds too'),
          subtitle: Text(
            'Others can use up to 60 seconds of it in posts that do not sell anything, with your '
            'name on it.${_isBeat ? ' If someone buys the exclusive licence, nobody new can use it.' : ''}',
          ),
          value: _toSounds,
          onChanged: (on) => setState(() => _toSounds = on),
        ),
        if (_toSounds)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FieldLabel(
                'Does anyone who wrote or performed it belong to PRS for Music, PPL or a similar '
                'group?',
              ),
              ChoiceChips<String>(
                options: const ['no', 'yes', 'unsure'],
                label: (answer) =>
                    switch (answer) { 'no' => 'No', 'yes' => 'Yes', _ => 'Not sure' },
                selected: {if (_collecting case final answer?) answer},
                onTap: (answer) => setState(() => _collecting = answer),
              ),
              if (_collecting == 'yes' || _collecting == 'unsure')
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'People can listen to it in Sounds, but nobody else can use it in posts for '
                    'now. The group may control some of the rights.',
                    style: TextStyle(fontSize: 14, height: 1.4),
                  ),
                ),
            ],
          ),
      ];
}

class _AddedDialog extends StatelessWidget {
  const _AddedDialog({required this.answer});

  final Map<String, dynamic> answer;

  @override
  Widget build(BuildContext context) {
    final live = textIn(answer, 'status') == 'live', like = textIn(answer, 'like');
    final library = textIn(answer, 'library');
    return AlertDialog(
      title: Text(live ? 'It is in the shop' : 'We have it'),
      content: Text(
        [
          if (live)
            'People can hear it and buy it now.'
          else if (like.isNotEmpty)
            'It sounds like \u201c$like\u201d. A person at MarzNet looks at it. If it is yours, '
                'explain that under your items.'
          else
            'A person at MarzNet looks at it before it goes on sale. We tell you when that is '
                'done.',
          if (library == 'failed')
            'It could not be added to Sounds. You can add it there yourself.'
          else if (library.isNotEmpty)
            like.isEmpty ? 'It is in Sounds too.' : 'It joins Sounds once it is checked.',
        ].join(' '),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
      ],
    );
  }
}
