import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:myapp/services/help_notices.dart';
import 'package:myapp/shop/earnings_page.dart' show sellerRules;
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/orders_page.dart' show pagePadding;
import 'package:myapp/widgets/orbit.dart';

/// What only MarzNet's owner can fill in. Until all of it is here, and a
/// solicitor has checked the words, every policy says that it is a draft.
abstract final class LegalDetails {
  static const isDraft = true;

  /// The company's full name, number and registered address.
  static const company = 'MarzNet';

  /// From the Information Commissioner's Office.
  static const icoNumber = '';
  static const minimumAge = 16;
  static const decideInDays = 5;
  static const updated = '29 December 2026';
}

enum LegalDocument {
  terms('Terms of use', 'terms'),
  privacy('Privacy policy', 'privacy'),
  refunds('Refund policy', 'refunds');

  const LegalDocument(this.title, this._file);

  final String title;
  final String _file;

  /// The words, with today's fees in them.
  Future<String> load({required String email}) async =>
      fill(await rootBundle.loadString('assets/legal/$_file.md'), Fees.current, email: email);

  static String fill(String words, Fees fees, {required String email}) {
    final [charge, ...costs] = sellerRules(fees);
    final small = fees.smallPence == 0
        ? ''
        : ', plus ${pounds(fees.smallPence)} when the items cost less than '
            '${pounds(fees.smallUnderPence)}';
    return {
      '{{company}}': LegalDetails.company,
      '{{ico}}': LegalDetails.icoNumber.isEmpty ? 'not issued yet' : LegalDetails.icoNumber,
      '{{email}}': email.isEmpty ? 'the address under Help' : email,
      '{{age}}': '${LegalDetails.minimumAge}',
      '{{decide}}': '${LegalDetails.decideInDays}',
      '{{buyerFees}}': '${fees.percent}% of the items, plus ${pounds(fees.fixedPence)}, plus '
          '${pounds(fees.processingPence)} for processing the order$small.',
      '{{sellerRules}}': [for (final rule in [charge, ...costs]) '- $rule'].join('\n'),
      '{{sellerCosts}}': [for (final rule in costs) '- $rule'].join('\n'),
    }.entries.fold(words, (text, one) => text.replaceAll(one.key, one.value));
  }
}

Future<void> openLegal(BuildContext context, LegalDocument document) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => LegalPage(document: document)),
    );

class LegalPage extends StatefulWidget {
  const LegalPage({super.key, required this.document, this.notices = const HelpNotices()});

  final LegalDocument document;
  final HelpNotices notices;

  @override
  State<LegalPage> createState() => _LegalPageState();
}

class _LegalPageState extends State<LegalPage> {
  late final Future<String> _words = _load();

  Future<String> _load() async =>
      widget.document.load(email: (await widget.notices.load()).support);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.document.title)),
      body: FutureBuilder(
        future: _words,
        builder: (context, snapshot) {
          final words = snapshot.data;
          if (words == null) return const Center(child: OrbitLoader(size: 44));
          return SelectionArea(
            child: ListView(
              padding: pagePadding(context),
              children: [
                if (LegalDetails.isDraft)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'This is a draft. It is not in force until MarzNet opens to the public.',
                      style: TextStyle(fontSize: 15, height: 1.4, fontWeight: FontWeight.w600),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'Updated ${LegalDetails.updated}',
                    style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  ),
                ),
                ...plainWords(words),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Headings, bullets and paragraphs, from a few Markdown marks.
List<Widget> plainWords(String words) {
  const style = TextStyle(fontSize: 16, height: 1.5);
  return [
    for (final line in words.split('\n').map((line) => line.trim()))
      if (line.startsWith('## '))
        Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 4),
          child: Semantics(
            header: true,
            child: Text(
              line.substring(3),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        )
      else if (line.startsWith('- '))
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ExcludeSemantics(child: Text('\u2022  ', style: style)),
              Expanded(child: Text(line.substring(2), style: style)),
            ],
          ),
        )
      else if (line.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(line, style: style),
        ),
  ];
}
