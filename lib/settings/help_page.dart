import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/help_notices.dart';
import 'package:myapp/settings/help_answers.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/settings/profile_menu.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

/// An order that MarzNet or a bank is looking into.
typedef OpenProblem = ({Order order, bool selling});

/// The person's own orders with something unsettled.
Future<List<OpenProblem>> myOpenProblems() async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return const [];
  final orders = FirebaseFirestore.instance.collection('orders');
  final found = <String, OpenProblem>{};
  await Future.wait([
    for (final side in ['buyerId', 'sellerId'])
      for (final (field, value) in [('problem.open', true), ('dispute.state', 'open')])
        orders
            .where(side, isEqualTo: uid)
            .where(field, isEqualTo: value as Object)
            .limit(20)
            .get()
            .then((page) {
          for (final doc in page.docs) {
            found[doc.id] =
                (order: Order.read(doc.data(), id: doc.id), selling: side == 'sellerId');
          }
        }),
  ]);
  return found.values.toList();
}

/// Problems that are open now, answers to common questions, and how to reach
/// MarzNet.
class HelpPage extends StatefulWidget {
  const HelpPage({
    super.key,
    this.notices = const HelpNotices(),
    this.problems = myOpenProblems,
    this.open = launchUrl,
  });

  final HelpNotices notices;
  final Future<List<OpenProblem>> Function() problems;
  final Future<bool> Function(Uri address) open;

  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  final _search = TextEditingController();
  HelpInfo _info = HelpNotices.empty;
  List<OpenProblem> _problems = const [];

  @override
  void initState() {
    super.initState();
    widget.notices.load().then((info) {
      if (mounted) setState(() => _info = info);
    });
    widget.problems().then(
      (problems) {
        if (mounted) setState(() => _problems = problems);
      },
      onError: (Object e) => debugPrint('Could not load open problems: $e'),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _write() async {
    final messenger = ScaffoldMessenger.of(context);
    final address = Uri(
      scheme: 'mailto',
      path: _info.support,
      query: 'subject=${Uri.encodeComponent('Help with MarzNet')}',
    );
    var opened = false;
    try {
      opened = await widget.open(address);
    } catch (e) {
      debugPrint('Could not open the mail app: $e');
    }
    if (!opened) messenger.showSnackBar(SnackBar(content: Text('Write to ${_info.support}.')));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final query = _search.text.trim();
    final groups = searchHelp(helpAnswers(Fees.current), query);
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Help')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'What do you need help with?',
                prefixIcon: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: MarzIcon(MarzIcons.search, size: 22),
                  ),
                ),
                contentPadding: EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
          if (query.isEmpty && _info.notices.isNotEmpty) ...[
            const MenuHeading('Happening now'),
            for (final (:title, :body) in _info.notices)
              ListTile(
                leading: Icon(Icons.info_outline, color: scheme.error),
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: body.isEmpty ? null : Text(body, style: quiet),
              ),
          ],
          if (query.isEmpty && _problems.isNotEmpty) ...[
            const MenuHeading('Your open problems'),
            for (final (:order, :selling) in _problems)
              ListTile(
                leading: const Icon(Icons.hourglass_empty),
                title: Text(order.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  order.bankIsChecking ? order.status(selling: selling) : 'MarzNet is looking into it',
                  style: quiet,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => OrderPage(order: order, selling: selling),
                  ),
                ),
              ),
          ],
          if (groups.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: EmptyState(
                title: 'No answers match',
                message: 'Try another word, or write to us below.',
              ),
            ),
          for (final (:title, :answers) in groups) ...[
            MenuHeading(title),
            for (final (:question, :answer) in answers)
              ExpansionTile(
                key: PageStorageKey(question),
                shape: const Border(),
                collapsedShape: const Border(),
                expandedAlignment: Alignment.centerLeft,
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                title: Text(
                  question,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                ),
                children: [Text(answer, style: const TextStyle(fontSize: 16, height: 1.5))],
              ),
          ],
          const MenuHeading('Still stuck?'),
          if (_info.support.isNotEmpty)
            MenuEntry(
              icon: Icons.mail_outline,
              title: 'Write to us',
              note: _info.support,
              onTap: _write,
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                'For anything about an order, open it and press Report a problem.',
                style: quiet,
              ),
            ),
          const MenuHeading('Legal'),
          for (final document in LegalDocument.values)
            MenuEntry(
              icon: Icons.description_outlined,
              title: document.title,
              onTap: () => openLegal(context, document),
            ),
        ],
      ),
    );
  }
}

/// For staff: the support address, and notices about anything that is broken.
class HelpNoticesPage extends StatefulWidget {
  const HelpNoticesPage({super.key, this.notices = const HelpNotices()});

  final HelpNotices notices;

  @override
  State<HelpNoticesPage> createState() => _HelpNoticesPageState();
}

class _HelpNoticesPageState extends State<HelpNoticesPage> {
  static const _most = 5;

  final _support = TextEditingController();
  final _notices = <(TextEditingController, TextEditingController)>[];
  bool _loaded = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.notices.load().then((info) {
      if (!mounted) return;
      setState(() {
        _support.text = info.support;
        for (final (:title, :body) in info.notices) {
          _notices.add((TextEditingController(text: title), TextEditingController(text: body)));
        }
        _loaded = true;
      });
    });
  }

  @override
  void dispose() {
    _support.dispose();
    for (final (title, body) in _notices) {
      title.dispose();
      body.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context), navigator = Navigator.of(context);
    try {
      await widget.notices.save((
        support: _support.text.trim(),
        notices: [
          for (final (title, body) in _notices)
            if (title.text.trim().isNotEmpty) (title: title.text.trim(), body: body.text.trim()),
        ],
      ));
      messenger.showSnackBar(const SnackBar(content: Text('Everyone sees this under Help now.')));
      navigator.pop();
    } catch (e) {
      debugPrint('Could not save the notices: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'That could not be saved. Please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Help page notices')),
        body: !_loaded
            ? const Center(child: OrbitLoader(size: 44))
            : FormBody(
                button: 'Save',
                busy: _busy,
                error: _error,
                onDone: _save,
                children: [
                  WordsField(
                    label: 'Email that people can write to',
                    controller: _support,
                    limit: 100,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const Text(
                    'Tell people about anything that is broken, in a few plain words. Clear it once '
                    'it is fixed.',
                    style: TextStyle(fontSize: 15, height: 1.45),
                  ),
                  for (final (index, (title, body)) in _notices.indexed)
                    Column(
                      children: [
                        WordsField(label: 'What is wrong', controller: title, limit: 80),
                        const SizedBox(height: 10),
                        WordsField(
                          label: 'What people should do',
                          controller: body,
                          limit: 300,
                          lines: 2,
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => setState(() => _notices.removeAt(index)),
                            child: const Text('Remove'),
                          ),
                        ),
                      ],
                    ),
                  if (_notices.length < _most)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setState(
                          () => _notices.add((TextEditingController(), TextEditingController())),
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('Add a notice'),
                      ),
                    ),
                ],
              ),
      );
}
