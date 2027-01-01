import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/main_logo_widget.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/testers_only.dart';

/// Signing in, and creating an account. AuthGate opens the app afterwards, so
/// nothing here navigates.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

enum _Field { name, username, email, password }

class _LoginPageState extends State<LoginPage> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _scroll = ScrollController();

  bool _signingUp = false;
  bool _busy = false;
  Map<_Field, String> _fieldErrors = const {};
  String? _error;
  String? _info;
  Widget? _testersOnly;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _email.dispose();
    _password.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _show({required bool signingUp}) {
    FocusScope.of(context).unfocus();
    setState(() {
      _signingUp = signingUp;
      _fieldErrors = const {};
      _error = null;
      _info = null;
      _testersOnly = null;
      _password.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Runs one sign-in action at a time and shows what went wrong, if anything.
  Future<void> _run(Future<void> Function() action, {String? done}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _fieldErrors = const {};
      _error = null;
      _info = null;
      _testersOnly = null;
    });
    String? error;
    Widget? testersOnly;
    try {
      await action();
    } on UsernameTakenException {
      error = 'This username is already taken. Please choose another one.';
    } on NotATesterException catch (e) {
      testersOnly = TestersOnly(email: _email.text.trim(), signUp: e.signUp);
    } on FirebaseAuthException catch (e) {
      error = authErrorMessage(e.code, e.message);
    } catch (e) {
      debugPrint('Sign-in failed: $e');
      error = 'Something went wrong. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _testersOnly = testersOnly;
      _info = error == null && testersOnly == null ? done : null;
    });
  }

  /// Shows [problems] under their fields. Returns true when there are none.
  bool _accept(Map<_Field, String?> problems) {
    final errors = <_Field, String>{
      for (final MapEntry(:key, :value) in problems.entries)
        if (value != null) key: value,
    };
    setState(() {
      _fieldErrors = errors;
      _error = null;
      _info = null;
    });
    return errors.isEmpty;
  }

  String? _missing(TextEditingController field, String message) =>
      field.text.trim().isEmpty ? message : null;

  Future<void> _signIn() async {
    if (!_accept({
      _Field.email: _missing(_email, 'Enter your email.'),
      _Field.password: _password.text.isEmpty ? 'Enter your password.' : null,
    })) {
      return;
    }
    await _run(() => AuthService().signIn(_email.text.trim(), _password.text));
  }

  Future<void> _signUp() async {
    final name = _name.text.trim();
    final username = _username.text.trim();
    if (!_accept({
      _Field.name: AccountService.validateName(name),
      _Field.username: AccountService.validateUsername(username),
      _Field.email: _missing(_email, 'Enter your email.'),
      _Field.password: _password.text.isEmpty ? 'Choose a password.' : null,
    })) {
      return;
    }
    await _run(
      () => AuthService().signUp(
        name: name,
        username: username,
        email: _email.text.trim(),
        password: _password.text,
      ),
    );
  }

  Future<void> _signInWithGoogle() => _run(() => AuthService().signInWithGoogle());

  Future<void> _resetPassword() async {
    if (!_accept({_Field.email: _missing(_email, 'Enter your email here first.')})) {
      return;
    }
    await _run(
      () => AuthService().sendPasswordReset(_email.text.trim()),
      done: 'If that email has an account, a reset link is on its way.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: Stack(
          children: [
            Positioned(
              top: -140,
              right: -140,
              child: ExcludeSemantics(
                child: CustomPaint(
                  size: const Size.square(294),
                  painter: OrbitPainter(
                    ring: scheme.primaryContainer,
                    moon: scheme.secondary,
                    angle: 2.36,
                    gap: 0,
                    strokeWidth: 1.5,
                    moonRadius: 7,
                  ),
                ),
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  controller: _scroll,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 420, minHeight: box.maxHeight),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 32, 24, 8),
                          child: AutofillGroup(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: _signingUp ? _signUpForm() : _signInForm(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _signInForm() => [
        const Align(
          alignment: Alignment.centerLeft,
          child: MainLogoWidget(size: 42, planet: true),
        ),
        const SizedBox(height: 40),
        const _Title('Welcome back'),
        ..._messages(),
        _emailField(),
        const SizedBox(height: 14),
        _passwordField(hint: AutofillHints.password, onSubmitted: _signIn),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: _busy ? null : _resetPassword,
            child: const Text('Forgot password?'),
          ),
        ),
        const SizedBox(height: 4),
        PrimaryButton(label: 'Sign in', busy: _busy, onPressed: _signIn),
        const _OrDivider(),
        GoogleButton(onPressed: _busy ? null : _signInWithGoogle),
        const SizedBox(height: 4),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onPressed: _busy ? null : () => AppSession.instance.guest = true,
          child: const Text('Look around as a guest'),
        ),
        const Spacer(),
        const SizedBox(height: 16),
        _switchMode('New to MarzNet?', 'Create an account', signingUp: true),
      ];

  List<Widget> _signUpForm() => [
        const Align(alignment: Alignment.centerLeft, child: MainLogoWidget(size: 28)),
        const SizedBox(height: 28),
        const _Title('Create your account'),
        ..._messages(),
        LabelledField(
          label: 'Name',
          controller: _name,
          errorText: _fieldErrors[_Field.name],
          enabled: !_busy,
          keyboardType: TextInputType.name,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.name],
        ),
        const SizedBox(height: 14),
        LabelledField(
          label: 'Username',
          controller: _username,
          errorText: _fieldErrors[_Field.username],
          helperText: 'Up to 20 letters, numbers, underscores and full stops.',
          enabled: !_busy,
          autofillHints: const [AutofillHints.newUsername],
        ),
        const SizedBox(height: 14),
        _emailField(),
        const SizedBox(height: 14),
        _passwordField(hint: AutofillHints.newPassword, onSubmitted: _signUp),
        const SizedBox(height: 16),
        const AgreeLine(),
        const SizedBox(height: 16),
        PrimaryButton(label: 'Create account', busy: _busy, onPressed: _signUp),
        const SizedBox(height: 12),
        GoogleButton(onPressed: _busy ? null : _signInWithGoogle),
        const Spacer(),
        const SizedBox(height: 16),
        _switchMode('Already have an account?', 'Sign in', signingUp: false),
      ];

  List<Widget> _messages() => [
        ?_testersOnly,
        if (_error != null) _Message(_error!, isError: true),
        if (_info != null) _Message(_info!, isError: false),
      ];

  Widget _emailField() => LabelledField(
        label: 'Email',
        controller: _email,
        errorText: _fieldErrors[_Field.email],
        enabled: !_busy,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
      );

  Widget _passwordField({required String hint, required VoidCallback onSubmitted}) =>
      LabelledField(
        label: 'Password',
        controller: _password,
        errorText: _fieldErrors[_Field.password],
        enabled: !_busy,
        password: true,
        textInputAction: TextInputAction.done,
        autofillHints: [hint],
        onSubmitted: (_) => onSubmitted(),
      );

  Widget _switchMode(String question, String action, {required bool signingUp}) => Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            question,
            style: TextStyle(
              fontSize: 15,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
            onPressed: _busy ? null : () => _show(signingUp: signingUp),
            child: Text(action),
          ),
        ],
      );
}

/// Plain wording for the sign-in problems people can do something about.
String authErrorMessage(String code, String? fallback) => switch (code) {
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' =>
        'That email and password do not match an account.',
      'invalid-email' => 'That does not look like an email address.',
      'email-already-in-use' => 'That email already has an account. Try signing in.',
      'weak-password' => 'Choose a longer password, with at least 6 characters.',
      'user-disabled' => 'This account has been switched off.',
      'too-many-requests' => 'Too many tries. Wait a few minutes, then try again.',
      'network-request-failed' => 'No connection. Check your internet and try again.',
      _ => fallback ?? 'Something went wrong. Please try again.',
    };

/// What creating an account means, with links to read it.
class AgreeLine extends StatelessWidget {
  const AgreeLine({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.4, color: scheme.onSurfaceVariant);
    Widget link(LegalDocument document, String text) => TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(0, 44),
            textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          onPressed: () => openLegal(context, document),
          child: Text(text),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'You must be ${LegalDetails.minimumAge} or over. By creating an account you agree to our '
          'terms, and to how we use your information.',
          style: quiet,
        ),
        Wrap(
          children: [
            link(LegalDocument.terms, 'Terms of use'),
            link(LegalDocument.privacy, 'Privacy policy'),
          ],
        ),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Semantics(header: true, child: Text(text, style: AppText.display(size: 28))),
      );
}

class _Message extends StatelessWidget {
  const _Message(this.text, {required this.isError});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              size: 20,
              color: isError ? scheme.error : scheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.35,
                  color: isError ? scheme.error : scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'or',
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
      );
}
