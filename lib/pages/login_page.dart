import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/auth_service.dart';
import '../widgets/main_logo_widget.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with TickerProviderStateMixin {
  late TabController _tabBarController;
  final _emailLoginController = TextEditingController();
  final _passwordLoginController = TextEditingController();
  final _emailCreateController = TextEditingController();
  final _passwordCreateController = TextEditingController();
  final _nameCreateController = TextEditingController();
  final _ageCreateController = TextEditingController();
  final _usernameCreateController = TextEditingController();
  String _errorMessage = '';
  String _infoMessage = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabBarController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabBarController.dispose();
    _emailLoginController.dispose();
    _passwordLoginController.dispose();
    _emailCreateController.dispose();
    _passwordCreateController.dispose();
    _nameCreateController.dispose();
    _ageCreateController.dispose();
    _usernameCreateController.dispose();
    super.dispose();
  }

  /// Runs one sign-in action at a time and shows what went wrong, if anything.
  /// AuthGate opens the app afterwards, so nothing here navigates.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _errorMessage = '';
      _infoMessage = '';
    });
    String error = '';
    try {
      await action();
    } on UsernameTakenException {
      error = 'This username is already taken. Please choose another one.';
    } on FirebaseAuthException catch (e) {
      error = e.message ?? 'Something went wrong. Please try again.';
    } catch (e) {
      debugPrint('Sign-in failed: $e');
      error = 'Something went wrong. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _errorMessage = error;
    });
  }

  Future<void> _handleSignIn() => _run(
        () => AuthService().signIn(
          _emailLoginController.text.trim(),
          _passwordLoginController.text,
        ),
      );

  Future<void> _handleGoogleSignIn() => _run(() => AuthService().signInWithGoogle());

  Future<void> _handleCreateAccount() async {
    final name = _nameCreateController.text.trim();
    final username = _usernameCreateController.text.trim();
    final problem = AccountService.validateName(name) ??
        AccountService.validateUsername(username) ??
        AccountService.validateAge(_ageCreateController.text);
    if (problem != null) {
      setState(() => _errorMessage = problem);
      return;
    }
    await _run(
      () => AuthService().signUp(
        name: name,
        username: username,
        age: int.parse(_ageCreateController.text.trim()),
        email: _emailCreateController.text.trim(),
        password: _passwordCreateController.text,
      ),
    );
  }

  Future<void> _handlePasswordReset() async {
    final email = _emailLoginController.text.trim();
    if (email.isEmpty) {
      setState(() => _errorMessage = 'Enter your email above first.');
      return;
    }
    await _run(() async {
      await AuthService().sendPasswordReset(email);
      _infoMessage = 'If that email has an account, a reset link is on its way.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData(
      primaryColor: AppColors.brand,
      hintColor: Colors.grey,
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Colors.grey, width: 2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Colors.grey, width: 2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.brand, width: 2),
        ),
        labelStyle: const TextStyle(color: Colors.grey),
      ),
    );

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(32),
              child: Container(
                width: double.infinity,
                height: 230,
                decoration: BoxDecoration(
                  color: Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: const AlignmentDirectional(0, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 20, bottom: 12),
                      child: MainLogoWidget(),
                    ),
                    if (_infoMessage.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Text(_infoMessage, textAlign: TextAlign.center),
                      ),
                    if (_errorMessage.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Text(
                          _errorMessage,
                          style: const TextStyle(color: Colors.red),
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                ),
              ).animate().fade(duration: 400.ms).move(begin: const Offset(0, 80)),
            ),
            Align(
              alignment: AlignmentDirectional.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 170),
                child: SingleChildScrollView(
                  child: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxWidth: 570),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      boxShadow: [
                        BoxShadow(
                          blurRadius: 4,
                          color: Colors.black.withOpacity(0.2),
                          offset: const Offset(0, 2),
                        ),
                      ],
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.shade200, width: 2),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Theme(
                        data: theme,
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: TabBar(
                                controller: _tabBarController,
                                labelStyle: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black,
                                ),
                                unselectedLabelStyle: const TextStyle(
                                  color: Colors.grey,
                                ),
                                labelColor: Colors.black,
                                unselectedLabelColor: Colors.grey,
                                indicatorSize: TabBarIndicatorSize.tab,
                                indicator: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                tabs: const [
                                  Tab(text: 'Sign In'),
                                  Tab(text: 'Sign Up'),
                                ],
                              ),
                            ),
                            SizedBox(
                              height: 350,
                              child: TabBarView(
                                controller: _tabBarController,
                                children: [
                                  _buildSignInForm(),
                                  _buildSignUpForm(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ).animate().fade(duration: 400.ms, delay: 300.ms).move(begin: const Offset(0, 20), delay: 300.ms),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSignInForm() {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Welcome Back', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const Text('Fill out the information below to access your account.', style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 24),
            TextFormField(
              controller: _emailLoginController,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _passwordLoginController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password'),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _busy ? null : _handleSignIn,
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('Sign In'),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _handlePasswordReset,
                child: const Text('Forgot password?'),
              ),
            ),
            _buildSocialLoginButtons(),
          ],
        ),
      ),
    );
  }

  Widget _buildSignUpForm() {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Create Account', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const Text('Fill out the information below to create a new account.', style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 24),
            TextFormField(
              controller: _nameCreateController,
              decoration: const InputDecoration(labelText: 'Name'),
              keyboardType: TextInputType.text,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _usernameCreateController,
              decoration: const InputDecoration(labelText: 'Username (up to 20: a-z, 0-9, _, .)',),
              keyboardType: TextInputType.text,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _ageCreateController,
              decoration: const InputDecoration(labelText: 'Age'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _emailCreateController,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _passwordCreateController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password'),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _busy ? null : _handleCreateAccount,
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('Sign Up'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSocialLoginButtons() {
    return Column(
      children: [
        const Text(
          'or',
          style: TextStyle(color: Colors.grey),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _busy ? null : _handleGoogleSignIn,
          style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
          icon: const Icon(Icons.g_mobiledata),
          label: const Text('Sign in with Google'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : () => AppSession.instance.guest = true,
          child: const Text('Continue as guest'),
        ),
      ],
    );
  }
}
