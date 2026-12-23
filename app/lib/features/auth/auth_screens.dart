import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/ui.dart';
import 'auth_service.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PaceonWordmark(size: 32),
            Expanded(
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: context.motion(1400),
                  curve: Curves.easeInOutCubic,
                  builder: (_, v, _) => PaceonMark(size: MediaQuery.sizeOf(context).shortestSide * .62, progress: v),
                ),
              ),
            ),
            Text('Record it.\nShare the road.', style: display(48, color: context.colors.ink)),
            const SizedBox(height: 12),
            Text(
              'GPS tracking for runs, walks, rides and hikes. It keeps recording without a signal.',
              style: context.text.bodyLarge!.copyWith(color: context.colors.muted),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: () => context.push('/sign-up'), child: const Text('Create account')),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(onPressed: () => context.push('/sign-in'), child: const Text('Sign in')),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Shared frame: title, one line of help, a form.
class _AuthForm extends StatelessWidget {
  const _AuthForm({required this.formKey, required this.title, required this.help, required this.children});
  final GlobalKey<FormState> formKey;
  final String title, help;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: SafeArea(
      child: Form(
        key: formKey,
        child: AutofillGroup(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              Text(title, style: context.text.displaySmall),
              const SizedBox(height: 8),
              Text(help, style: context.text.bodyLarge!.copyWith(color: context.colors.muted)),
              const SizedBox(height: 28),
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}

class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.label = 'Password',
    this.isNew = false,
    this.onSubmitted,
  });
  final TextEditingController controller;
  final String label;
  final bool isNew;
  final VoidCallback? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: widget.controller,
    obscureText: _hidden,
    autofillHints: [widget.isNew ? AutofillHints.newPassword : AutofillHints.password],
    validator: widget.isNew ? validateNewPassword : (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
    onFieldSubmitted: (_) => widget.onSubmitted?.call(),
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.isNew ? 'At least 8 characters with letters and numbers' : null,
      suffixIcon: IconButton(
        tooltip: _hidden ? 'Show password' : 'Hide password',
        icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
        onPressed: () => setState(() => _hidden = !_hidden),
      ),
    ),
  );
}

Widget _emailField(TextEditingController c) => TextFormField(
  controller: c,
  keyboardType: TextInputType.emailAddress,
  autofillHints: const [AutofillHints.email],
  autocorrect: false,
  textInputAction: TextInputAction.next,
  validator: validateEmail,
  decoration: const InputDecoration(labelText: 'Email'),
);

class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key});
  @override
  ConsumerState<SignUpScreen> createState() => _SignUpState();
}

class _SignUpState extends ConsumerState<SignUpScreen> {
  final _form = GlobalKey<FormState>(), _email = TextEditingController(), _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await ref.read(authServiceProvider).signUp(_email.text, _password.text);
    TextInput.finishAutofillContext();
    if (mounted) unawaited(context.push('/verify?email=${Uri.encodeQueryComponent(_email.text.trim())}'));
  }

  @override
  Widget build(BuildContext context) => _AuthForm(
    formKey: _form,
    title: 'Create account',
    help: 'We will email you a code to confirm it is you.',
    children: [
      _emailField(_email),
      const SizedBox(height: 16),
      PasswordField(controller: _password, isNew: true),
      const SizedBox(height: 24),
      ActionButton('Create account', onPressed: _submit),
      const SizedBox(height: 8),
      TextButton(onPressed: () => context.pushReplacement('/sign-in'), child: const Text('I already have an account')),
    ],
  );
}

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});
  @override
  ConsumerState<SignInScreen> createState() => _SignInState();
}

class _SignInState extends ConsumerState<SignInScreen> {
  final _form = GlobalKey<FormState>(), _email = TextEditingController(), _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    try {
      await ref.read(authServiceProvider).signIn(_email.text, _password.text);
      TextInput.finishAutofillContext();
    } on AuthException catch (e) {
      if (e.code != 'email_not_confirmed') rethrow;
      await ref.read(authServiceProvider).resendCode(_email.text);
      if (mounted) unawaited(context.push('/verify?email=${Uri.encodeQueryComponent(_email.text.trim())}'));
    }
  }

  @override
  Widget build(BuildContext context) => _AuthForm(
    formKey: _form,
    title: 'Welcome back',
    help: 'Sign in to pick up where you left off.',
    children: [
      _emailField(_email),
      const SizedBox(height: 16),
      PasswordField(controller: _password),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(onPressed: () => context.push('/forgot'), child: const Text('Forgot password?')),
      ),
      const SizedBox(height: 8),
      ActionButton('Sign in', onPressed: _submit),
      const SizedBox(height: 8),
      TextButton(onPressed: () => context.pushReplacement('/sign-up'), child: const Text('Create an account')),
    ],
  );
}

/// Six-digit code entry, for a new account or a password reset.
class CodeScreen extends ConsumerStatefulWidget {
  const CodeScreen({super.key, required this.email, this.reset = false});
  final String email;
  final bool reset;
  @override
  ConsumerState<CodeScreen> createState() => _CodeState();
}

class _CodeState extends ConsumerState<CodeScreen> {
  final _form = GlobalKey<FormState>(), _code = TextEditingController();
  Timer? _timer;
  int _wait = 60;

  @override
  void initState() {
    super.initState();
    _countDown();
  }

  void _countDown() {
    _wait = 60;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (!_form.currentState!.validate()) return;
    final auth = ref.read(authServiceProvider);
    if (!widget.reset) return auth.verifySignUp(widget.email, _code.text);
    ref.read(resettingPassword.notifier).set(true);
    try {
      await auth.verifyReset(widget.email, _code.text);
    } catch (_) {
      ref.read(resettingPassword.notifier).set(false);
      rethrow;
    }
  }

  Future<void> _resend() async {
    final auth = ref.read(authServiceProvider);
    if (await attempt(
      context,
      () => widget.reset ? auth.sendReset(widget.email) : auth.resendCode(widget.email),
      success: 'New code sent',
    )) {
      setState(_countDown);
    }
  }

  @override
  Widget build(BuildContext context) => _AuthForm(
    formKey: _form,
    title: 'Check your email',
    help: widget.reset
        ? 'If ${widget.email} has an account, we sent it a 6-digit code.'
        : 'We sent a 6-digit code to ${widget.email}. Look in spam if it does not arrive.',
    children: [
      TextFormField(
        controller: _code,
        autofocus: true,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        style: display(34, color: context.colors.ink).copyWith(letterSpacing: 8),
        validator: (v) => (v ?? '').length == 6 ? null : 'Enter the 6 digits from the email',
        decoration: const InputDecoration(labelText: 'Code'),
      ),
      const SizedBox(height: 24),
      ActionButton('Confirm', onPressed: _verify),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _wait > 0 ? null : _resend,
        child: Text(_wait > 0 ? 'Send a new code in $_wait s' : 'Send a new code'),
      ),
    ],
  );
}

class ForgotScreen extends ConsumerStatefulWidget {
  const ForgotScreen({super.key});
  @override
  ConsumerState<ForgotScreen> createState() => _ForgotState();
}

class _ForgotState extends ConsumerState<ForgotScreen> {
  final _form = GlobalKey<FormState>(), _email = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AuthForm(
    formKey: _form,
    title: 'Reset password',
    help: 'Enter your email and we will send you a code.',
    children: [
      _emailField(_email),
      const SizedBox(height: 24),
      ActionButton(
        'Send code',
        onPressed: () async {
          if (!_form.currentState!.validate()) return;
          await ref.read(authServiceProvider).sendReset(_email.text);
          if (context.mounted) {
            unawaited(context.push('/verify-reset?email=${Uri.encodeQueryComponent(_email.text.trim())}'));
          }
        },
      ),
    ],
  );
}

class NewPasswordScreen extends ConsumerStatefulWidget {
  const NewPasswordScreen({super.key});
  @override
  ConsumerState<NewPasswordScreen> createState() => _NewPasswordState();
}

class _NewPasswordState extends ConsumerState<NewPasswordScreen> {
  final _form = GlobalKey<FormState>(), _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AuthForm(
    formKey: _form,
    title: 'New password',
    help: 'Choose the password you will use from now on.',
    children: [
      PasswordField(controller: _password, isNew: true, label: 'New password'),
      const SizedBox(height: 24),
      ActionButton(
        'Save password',
        onPressed: () async {
          if (!_form.currentState!.validate()) return;
          await ref.read(authServiceProvider).setPassword(_password.text);
          ref.read(resettingPassword.notifier).set(false);
        },
      ),
    ],
  );
}

/// Shown when the app was built without backend settings.
class NotConfiguredScreen extends StatelessWidget {
  const NotConfiguredScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: SafeArea(
      child: Notice(
        icon: Icons.settings_ethernet_rounded,
        title: 'Backend not configured',
        body: 'Build with --dart-define-from-file=env/dev.json and set SUPABASE_URL and SUPABASE_KEY. See docs/DEPLOYMENT.md.',
      ),
    ),
  );
}

/// Shown when a signed-in account could not be loaded and there is no saved copy.
class AccountErrorScreen extends ConsumerWidget {
  const AccountErrorScreen({super.key, required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: SafeArea(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ErrorNotice(error, onRetry: onRetry),
          if (!isOffline(error))
            TextButton(onPressed: ref.read(authServiceProvider).signOut, child: const Text('Sign out')),
        ],
      ),
    ),
  );
}
