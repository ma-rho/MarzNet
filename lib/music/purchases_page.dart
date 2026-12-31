import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/music/music.dart';
import 'package:myapp/music/music_item_page.dart' show LicenceWords;
import 'package:myapp/music/music_shop.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/web/browser.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

String dayOf(DateTime? time) => time == null ? '' : DateFormat('d MMMM y', 'en_GB').format(time);

/// Saves a licence that the server made, as a PDF.
void saveLicence(Map<String, dynamic> made) => Browser.saveFile(
      base64Decode(textIn(made, 'pdf')),
      name: textIn(made, 'name'),
      type: 'application/pdf',
    );

@immutable
class MusicPurchase {
  MusicPurchase.read(Object? of)
      : orderId = textIn(of, 'orderId'),
        number = textIn(of, 'number'),
        title = textIn(of, 'title'),
        kind = MusicKind.of((of as Map?)?['kind']),
        seller = textIn(of, 'seller'),
        licence = textIn(of, 'licence'),
        coverUrl = textIn(of, 'coverUrl'),
        software = textIn(of, 'software'),
        may = wordsIn(of, 'may'),
        mayNot = wordsIn(of, 'mayNot'),
        pence = wholeIn(of, 'totalPence'),
        at = timeIn(of, 'at'),
        until = timeIn(of, 'until'),
        refunded = textIn(of, 'state') == 'refunded',
        opened = yesIn(of, 'opened'),
        files = wordsIn(of, 'files'),
        problem = yesIn(of, 'problem'),
        canCancel = yesIn(of, 'canCancel'),
        canReport = yesIn(of, 'canReport');

  final String orderId;
  final String number;
  final String title;
  final MusicKind kind;
  final String seller;
  final String licence;
  final String coverUrl;
  final String software;
  final List<String> may;
  final List<String> mayNot;
  final int? pence;
  final DateTime? at;

  /// The last moment for cancelling or reporting a problem.
  final DateTime? until;
  final bool refunded;

  /// They asked for the files, so it cannot be cancelled any more.
  final bool opened;
  final List<String> files;
  final bool problem;
  final bool canCancel;
  final bool canReport;
}

/// The beats, sample packs and presets that someone bought.
class PurchasesPage extends StatefulWidget {
  const PurchasesPage({
    super.key,
    this.paid,
    this.ask = Server.ask,
    this.pause = const Duration(seconds: 2),
  });

  /// The checkout they come back from Stripe for.
  final String? paid;
  final Ask ask;
  final Duration pause;

  @override
  State<PurchasesPage> createState() => _PurchasesPageState();
}

class _PurchasesPageState extends State<PurchasesPage> {
  List<MusicPurchase>? _all;
  String _consent = '';
  String? _error;
  bool _checking = false;

  Future<void> _load() async {
    try {
      final answer = await widget.ask('myPurchases', const {});
      if (!mounted) return;
      setState(() {
        _error = null;
        _consent = textIn(answer, 'consent');
        _all = [...listIn(answer, 'purchases').map(MusicPurchase.read)];
      });
    } catch (e) {
      debugPrint('Could not load purchases: $e');
      if (!mounted) return;
      setState(
        () => _error = e is ServerException ? e.message : 'Check your connection, then try again.',
      );
    }
  }

  Future<void> _confirm(String checkoutId) async {
    setState(() => _checking = true);
    var paid = false;
    for (var tries = 0; tries < 6 && !paid; tries++) {
      if (tries > 0) await Future<void>.delayed(widget.pause);
      if (!mounted) return;
      try {
        final answer = await widget.ask('checkPayment', {'checkoutId': checkoutId});
        paid = textIn(answer, 'status') == 'paid';
      } catch (e) {
        debugPrint('Could not check a payment: $e');
      }
    }
    await _load();
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (!paid) {
        _error = 'Your payment is not confirmed yet. Look here again in a few minutes before you '
            'pay again.';
      }
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(switch (widget.paid) { final checkoutId? => _confirm(checkoutId), null => _load() });
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    return Scaffold(
      appBar: AppBar(title: const Text('Music you bought')),
      body: _checking || (all == null && _error == null)
          ? const Center(child: OrbitLoader(size: 48))
          : all == null || (all.isEmpty && _error != null)
              ? EmptyState(
                  title: 'One moment',
                  message: _error!,
                  actionLabel: 'Try again',
                  onAction: _load,
                )
              : all.isEmpty
                  ? EmptyState(
                      title: 'Nothing here yet',
                      message: 'Beats, sample packs and presets that you buy stay here, with '
                          'their files and licences.',
                      actionLabel: 'Look around',
                      onAction: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          settings: const RouteSettings(name: '/music'),
                          builder: (_) => const MusicShopPage(),
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                        children: [
                          for (final one in all)
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 720),
                                child: PurchaseCard(
                                  key: ValueKey(one.orderId),
                                  purchase: one,
                                  consent: _consent,
                                  ask: widget.ask,
                                  onChanged: _load,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
    );
  }
}

class PurchaseCard extends StatefulWidget {
  const PurchaseCard({
    super.key,
    required this.purchase,
    required this.consent,
    required this.ask,
    required this.onChanged,
    this.save = Browser.saveFrom,
    this.savePdf = saveLicence,
  });

  final MusicPurchase purchase;

  /// What they agree to before they get the files, in the law's own terms.
  final String consent;
  final Ask ask;
  final Future<void> Function() onChanged;
  final void Function(Uri file) save;
  final void Function(Map<String, dynamic> made) savePdf;

  @override
  State<PurchaseCard> createState() => _PurchaseCardState();
}

class _PurchaseCardState extends State<PurchaseCard> {
  bool _agreed = false;
  String? _busy, _error;

  MusicPurchase get one => widget.purchase;

  Future<void> _do(String name, Future<void> Function() work) async {
    if (_busy != null) return;
    setState(() {
      _busy = name;
      _error = null;
    });
    String? error;
    try {
      await work();
    } catch (e) {
      debugPrint('$name did not work: $e');
      error = e is ServerException ? e.message : 'That did not work. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _error = error;
    });
  }

  Future<void> _change(String endpoint, [Map<String, dynamic> more = const {}]) =>
      _do(endpoint, () async {
        await widget.ask(endpoint, {'orderId': one.orderId, ...more});
        await widget.onChanged();
      });

  Future<void> _get(String file) => _do(file, () async {
        final made = await widget.ask('getPurchase', {'orderId': one.orderId, 'file': file});
        file == 'licence' ? widget.savePdf(made) : widget.save(Uri.parse(textIn(made, 'url')));
      });

  Future<void> _cancel() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this purchase?'),
        content: const Text('Your money goes back to the way you paid, and the licence ends.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel it'),
          ),
        ],
      ),
    );
    if (sure == true && mounted) await _change('cancelPurchase');
  }

  Future<void> _report() async {
    final words = await showDialog<String>(context: context, builder: (_) => const _ProblemDialog());
    if (words != null && mounted) await _change('reportProblem', {'words': words});
  }

  static String _fileName(String file) => switch (file) {
        'mp3' => 'MP3',
        'wav' => 'WAV',
        'stems' => 'Stems',
        'pack' => 'All files',
        'licence' => 'Licence (PDF)',
        _ => file,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.45, color: scheme.onSurfaceVariant);
    const plain = TextStyle(fontSize: 15, height: 1.45);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(dimension: 76, child: MusicCover(url: one.coverUrl)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      one.title,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${one.seller}. ${one.kind.label}'
                      '${one.software.isEmpty ? '' : ' for ${one.software}'}, '
                      '${licenceName(one.licence).toLowerCase()}',
                      style: plain,
                    ),
                    Text(
                      'Bought on ${dayOf(one.at)}'
                      '${one.pence == null ? '' : ' for ${pounds(one.pence!)}'}. '
                      'Order ${one.number}',
                      style: quiet,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (one.refunded)
            const Text('Refunded. The licence has ended, so please stop using it.', style: plain),
          if (one.problem)
            const Text(
              'You reported a problem. The seller\u2019s money is on hold while MarzNet looks at '
              'it.',
              style: plain,
            ),
          if (!one.refunded && !one.opened) ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _agreed,
              onChanged: (on) => setState(() => _agreed = on ?? false),
              title: Text(widget.consent, style: plain),
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _agreed && _busy == null
                      ? () => _change('openPurchase', {'agreed': true})
                      : null,
                  child: Text(_busy == 'openPurchase' ? 'Getting them' : 'Get my files'),
                ),
                if (one.canCancel)
                  OutlinedButton(
                    onPressed: _busy == null ? _cancel : null,
                    child: Text(
                      _busy == 'cancelPurchase' ? 'Cancelling' : 'Cancel and get my money back',
                    ),
                  ),
              ],
            ),
            if (one.canCancel)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'You can cancel until ${dayOf(one.until)}, if you have not got the files.',
                  style: quiet,
                ),
              ),
          ],
          if (!one.refunded && one.opened)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final file in [...one.files, 'licence'])
                  OutlinedButton(
                    onPressed: _busy == null ? () => _get(file) : null,
                    child: Text(_busy == file ? 'Getting it' : _fileName(file)),
                  ),
              ],
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
              ),
            ),
          if (!one.refunded) LicenceWords(name: one.licence, may: one.may, mayNot: one.mayNot),
          if (one.canReport && one.opened)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: _busy == null ? _report : null,
                child: const Text('Something is wrong with it'),
              ),
            ),
          const Divider(),
        ],
      ),
    );
  }
}

class _ProblemDialog extends StatefulWidget {
  const _ProblemDialog();

  @override
  State<_ProblemDialog> createState() => _ProblemDialogState();
}

class _ProblemDialogState extends State<_ProblemDialog> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('What is wrong?'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'For example, a file is broken, or it is not what the page said. MarzNet looks at '
              'it, and the seller\u2019s money stays on hold until then.',
            ),
            const SizedBox(height: 16),
            WordsField(label: 'Tell us what happened', controller: _words, limit: 1000, lines: 4),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
          TextButton(
            onPressed: () => Navigator.pop(context, _words.text.trim()),
            child: const Text('Send'),
          ),
        ],
      );
}
