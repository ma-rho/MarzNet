import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/pages/login_page.dart' show authErrorMessage;
import 'package:myapp/services/account_details.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/fees.dart' show pounds;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// What has to finish before an account can go. [pence] is money on its way to
/// a seller, and [refused] is when their bank keeps sending it back.
typedef OpenThings = ({int buying, int selling, int pence, bool refused});

/// Whether someone asked to delete their account, and what it waits for.
typedef AccountClosing = ({bool asked, OpenThings open});

/// The parts of deleting an account that need the server.
class AccountCloser {
  const AccountCloser();

  Future<AccountClosing> look() => Server.accountClosing();

  /// Returns whether it is being deleted now, instead of waiting.
  Future<bool> close() => Server.closeAccount();
  Future<void> keep() => Server.keepAccount();
  Future<void> signOut() => signOutOfPhone();
}

/// Deletes the account, or lets someone keep it while it waits.
class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({
    super.key,
    required this.hasPassword,
    this.account = const AccountDetails(),
    this.closer = const AccountCloser(),
  });

  /// People who sign in with Google prove who they are there.
  final bool hasPassword;
  final AccountDetails account;
  final AccountCloser closer;

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  final _password = TextEditingController();
  AccountClosing? _closing;
  bool _busy = false, _tried = false, _failed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    setState(() => _failed = false);
    try {
      final closing = await widget.closer.look();
      if (mounted) setState(() => _closing = closing);
    } catch (e) {
      debugPrint('Could not look at the account: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Runs [work], and shows what went wrong.
  Future<void> _do(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await work();
    } on FirebaseAuthException catch (e) {
      error = switch (e.code) {
        'invalid-credential' || 'wrong-password' => 'That is not your password.',
        'user-mismatch' => 'That is a different Google account. Choose the one you use for MarzNet.',
        _ => authErrorMessage(e.code, e.message),
      };
    } on ServerException catch (e) {
      error = e.message;
    } catch (e) {
      debugPrint('Could not change the account: $e');
      error = 'That did not work. Please try again.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  Future<void> _delete() async {
    FocusScope.of(context).unfocus();
    setState(() => _tried = true);
    if (_busy || (widget.hasPassword && _password.text.isEmpty)) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete your account?'),
        content: const Text('Once it is deleted, nobody can bring it back.'),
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
    if (sure != true || !mounted) return;
    await _do(() async {
      if (!await widget.account.proveItIsMe(widget.hasPassword ? _password.text : null)) return;
      if (!await widget.closer.close()) {
        _password.clear();
        _tried = false;
        return _look();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          duration: Duration(seconds: 10),
          content: Text('Your account is being deleted. It can take a few minutes.'),
        ));
      // The sign-in page is behind this one.
      Navigator.of(context).popUntil((route) => route.isFirst);
      await widget.closer.signOut();
    });
  }

  Future<void> _keep() => _do(() async {
        await widget.closer.keep();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Your account stays.')));
        Navigator.of(context).pop();
      });

  @override
  Widget build(BuildContext context) {
    final closing = _closing;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Delete account')),
        body: closing == null
            ? _failed
                ? EmptyState(
                    title: 'This could not be loaded',
                    message: 'Check your connection, then try again.',
                    actionLabel: 'Try again',
                    onAction: _look,
                  )
                : const Center(child: OrbitLoader(size: 48))
            : closing.asked
                ? _waiting(closing.open)
                : _ask(closing.open),
      ),
    );
  }

  Widget _waiting(OpenThings open) => FormBody(
        button: 'Keep my account',
        busy: _busy,
        error: _error,
        onDone: _keep,
        children: [
          _Part(
            'Your account will be deleted',
            lines: waitingFor(open),
            before: waitingFor(open).isEmpty
                ? 'Everything is finished, so it goes within the hour.'
                : 'It goes by itself, once these are finished:',
          ),
          const _Part(
            'Until then',
            before: 'You can follow your orders and write to people. You cannot buy anything new, '
                'and your items are off sale.',
          ),
        ],
      );

  Widget _ask(OpenThings open) {
    final first = waitingFor(open);
    return FormBody(
      button: 'Delete my account',
      busy: _busy,
      error: _error,
      onDone: _delete,
      children: [
        const _Part(
          'What is deleted',
          lines: [
            'Your profile, username, followers and settings',
            'Your posts, stories, comments and likes',
            'Your messages, also for the people you wrote to',
            'Your sounds. Posts that use them go quiet',
            'Your addresses, number and saved things',
          ],
        ),
        const _Part(
          'What we keep',
          lines: [
            'Orders and invoices, for 6 years, as tax law asks',
            'Reports and safety decisions, for up to 6 years',
            'If you sold anything, what Stripe holds to check sellers',
          ],
        ),
        if (Plus.instance.active)
          const _Part(
            'MarzNet Plus',
            before: 'Cancel it in the App Store first, under Subscriptions. Deleting your account '
                'does not stop the App Store from charging you.',
          ),
        if (first.isNotEmpty)
          _Part(
            'What finishes first',
            before: 'Your account goes by itself after this. You can change your mind until then.',
            lines: first,
          )
        else
          const _Part('How long it takes', before: 'A few minutes. You are signed out everywhere.'),
        if (widget.hasPassword)
          LabelledField(
            label: 'Your password',
            controller: _password,
            password: true,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            errorText: _tried && _password.text.isEmpty ? 'Enter your password.' : null,
            onSubmitted: (_) => _delete(),
          )
        else
          const _Part('To be sure it is you', before: 'Google asks you to sign in once more.'),
      ],
    );
  }
}

/// What an account waits for, in words.
List<String> waitingFor(OpenThings open) => [
      if (open.buying > 0)
        open.buying == 1 ? 'An order you are waiting for' : '${open.buying} orders you are waiting for',
      if (open.selling > 0) open.selling == 1 ? 'An order you sold' : '${open.selling} orders you sold',
      if (open.pence > 0)
        open.refused
            ? '${pounds(open.pence)} that your bank refused. Check your details under '
                'Sell on MarzNet. After 30 days we close the account and keep the money for you, so '
                'write to us to get it'
            : '${pounds(open.pence)} on its way to your bank',
    ];

class _Part extends StatelessWidget {
  const _Part(this.title, {this.before, this.lines = const []});

  final String title;
  final String? before;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final quiet = TextStyle(
      fontSize: 15,
      height: 1.4,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 4),
        if (before case final text?) Text(text, style: quiet),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: Text('\u2022  ', style: quiet)),
                Expanded(child: Text(line, style: quiet)),
              ],
            ),
          ),
      ],
    );
  }
}
