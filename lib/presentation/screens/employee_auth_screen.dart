import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/google_auth_service.dart';
import '../../data/services/saas_service.dart';
import '../routing/app_routes.dart';

const _background = Color(0xff080a0a);
const _surface = Color(0xff111414);
const _ink = Color(0xfff5f5f5);
const _secondary = Color(0xffa6afad);
const _line = Color(0x20ffffff);
const _accent = Color(0xff7fd1b9);

/// Where employees go after signing in.
const employeeHome = '/employee-workspaces';

/// Sign-in for team members invited by a property owner.
///
/// Unlike the owner sign-in, Google here asks only for name and email (no
/// Sheets or Drive), and everyone lands on their workspaces afterwards.
class EmployeeAuthScreen extends StatefulWidget {
  /// The invited email from the invitation link, if any.
  final String? email;
  final String? initialMessage;

  /// A specific employee page to return to after signing in.
  final String? destination;

  /// False when [initialMessage] is good news (shown in green).
  final bool messageIsError;
  const EmployeeAuthScreen(
      {super.key,
      this.email,
      this.initialMessage,
      this.destination,
      this.messageIsError = true});

  String get home => destination?.startsWith(employeeHome) == true
      ? destination!
      : employeeHome;

  @override
  State<EmployeeAuthScreen> createState() => _EmployeeAuthScreenState();
}

enum _Mode { signIn, register, reset }

class _EmployeeAuthScreenState extends State<EmployeeAuthScreen> {
  late _Mode _mode = _Mode.signIn;
  bool _busy = false;
  bool _googleBusy = false;
  bool _hidePassword = true;
  late String? _message = widget.initialMessage;
  late bool _messageIsError = widget.messageIsError;
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email ?? '');
  final _name = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  void _show(String message, {bool error = true}) => setState(() {
        _message = message;
        _messageIsError = error;
      });

  void _setMode(_Mode mode) => setState(() {
        _mode = mode;
        _message = null;
        _password.clear();
        _form.currentState?.reset();
      });

  Future<void> _google() async {
    setState(() {
      _googleBusy = true;
      _message = null;
    });
    try {
      SaasService.startupAuthError = null;
      await AppRouteIntent.save(widget.home);
      await SaasService.markTeamSignIn();
      await GoogleAuthService().signInForEmployee();
    } catch (_) {
      if (mounted) _show('Could not continue with Google. Please try again.');
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate() || !SaasService.configured) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final email = _email.text.trim().toLowerCase();
    try {
      SaasService.startupAuthError = null;
      await AppRouteIntent.save(widget.home);
      final auth = SaasService.client.auth;
      switch (_mode) {
        case _Mode.register:
          final result = await auth.signUp(
            email: email,
            password: _password.text,
            emailRedirectTo: SaasService.authRedirectUrl,
            data: {
              'display_name': _name.text.trim(),
              'account_type': 'employee',
            },
          );
          if (result.session == null && mounted) {
            _show(
                'Almost there. We sent a confirmation link to $email. '
                'Open it on this device, then sign in here.',
                error: false);
            setState(() => _mode = _Mode.signIn);
          }
        case _Mode.signIn:
          await auth.signInWithPassword(email: email, password: _password.text);
        case _Mode.reset:
          await auth.resetPasswordForEmail(email,
              redirectTo: SaasService.authRedirectUrl);
          if (mounted) {
            _show(
                'If $email has a Bedspace account, a link to choose a new '
                'password is on its way.',
                error: false);
          }
      }
      if (mounted && SaasService.userId != null) {
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          router.go(widget.home);
        } else {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    } on AuthException catch (error) {
      if (mounted) _show(_friendly(error));
    } catch (_) {
      if (mounted) {
        _show('Could not reach the account service. Check your connection '
            'and try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendly(AuthException error) {
    final text = error.message.toLowerCase();
    if (text.contains('invalid login')) {
      return 'That email and password do not match. New here? Create an '
          'account with the email your employer invited.';
    }
    if (text.contains('email not confirmed')) {
      return 'Confirm your email first: open the link we sent you, then sign '
          'in.';
    }
    if (text.contains('already registered')) {
      return 'This email already has an account. Sign in instead.';
    }
    return error.message;
  }

  Future<void> _goHome() async {
    if (kIsWeb && Uri.base.path.startsWith('/app')) {
      await launchUrl(Uri.base.replace(path: '/', query: '', fragment: ''),
          webOnlyWindowName: '_self');
    } else if (mounted) {
      GoRouter.maybeOf(context)?.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'Inter',
          scaffoldBackgroundColor: _background,
          colorScheme: const ColorScheme.dark(
              primary: _ink,
              onPrimary: _background,
              surface: _surface,
              onSurface: _ink,
              outline: _line),
          textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                  foregroundColor: _ink,
                  textStyle:
                      const TextStyle(fontFamily: 'Inter', fontSize: 13))),
        ),
        child: Scaffold(
          body: SafeArea(
            child: LayoutBuilder(builder: (context, constraints) {
              final wide = constraints.maxWidth >= 960;
              return Column(children: [
                _navigation(constraints.maxWidth < 480),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                        wide ? 48 : 20, wide ? 40 : 24, wide ? 48 : 20, 32),
                    child: Center(
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: wide ? 1080 : 480),
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                    Expanded(child: _intro(large: true)),
                                    const SizedBox(width: 64),
                                    Expanded(child: _card()),
                                  ])
                            : Column(children: [
                                _intro(large: false),
                                const SizedBox(height: 28),
                                _card(),
                              ]),
                      ),
                    ),
                  ),
                ),
              ]);
            }),
          ),
        ),
      );

  TextStyle _serif(double size) => TextStyle(
      fontFamily: 'HedvigLetters',
      fontSize: size,
      color: _ink,
      height: 1.12,
      letterSpacing: -.8);

  Widget _navigation(bool compact) => Container(
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: _line))),
        padding:
            EdgeInsets.symmetric(horizontal: compact ? 16 : 40, vertical: 16),
        child: Row(children: [
          Image.asset('assets/logo.png',
              width: 32, height: 36, semanticLabel: 'Bedspace logo'),
          const SizedBox(width: 10),
          Flexible(
            child: Text('Bedspace',
                overflow: TextOverflow.ellipsis,
                style: _serif(compact ? 23 : 27)),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                border: Border.all(color: _accent.withValues(alpha: .5)),
                borderRadius: BorderRadius.circular(20)),
            child: const Text('TEAM',
                style: TextStyle(
                    fontFamily: 'GeistMono',
                    fontSize: 10,
                    letterSpacing: 1.2,
                    color: _accent)),
          ),
          const Spacer(),
          TextButton(
            style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: _busy ? null : _goHome,
            child: Text(compact ? 'Owner' : 'Property owner? Sign in'),
          ),
        ]),
      );

  Widget _intro({required bool large}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('FOR TEAM MEMBERS',
              style: TextStyle(
                  fontFamily: 'GeistMono',
                  color: _accent,
                  fontSize: 10,
                  letterSpacing: 1.3)),
          const SizedBox(height: 16),
          Text('Your shift\nstarts here.', style: _serif(large ? 56 : 40)),
          const SizedBox(height: 16),
          const Text(
              'Sign in to the workspaces your employer shared with you. '
              'Collect rent, check guests in and keep rooms up to date, all '
              'from one place.',
              style: TextStyle(color: _secondary, fontSize: 14, height: 1.8)),
          const SizedBox(height: 28),
          for (final step in const [
            (
              CupertinoIcons.mail,
              'Check the invitation',
              'Your employer invites you by email address.'
            ),
            (
              CupertinoIcons.person_crop_circle_badge_checkmark,
              'Sign in with that email',
              'Use Google or create a Bedspace password.'
            ),
            (
              CupertinoIcons.building_2_fill,
              'Join the workspace',
              'Tap Join on the invitation and start working.'
            ),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                        color: _accent.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(10)),
                    child: Icon(step.$1, size: 18, color: _accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(step.$2,
                            style: const TextStyle(
                                color: _ink, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(step.$3,
                            style: const TextStyle(
                                color: _secondary, fontSize: 13)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );

  Widget _card() {
    final (title, subtitle, action) = switch (_mode) {
      _Mode.signIn => (
          'Team sign-in',
          'Use your invited email and the temporary password your employer '
              'gave you. You will choose your own password next.',
          'Sign in',
        ),
      _Mode.register => (
          'Create your team account',
          'Use the exact email address your employer invited.',
          'Create account',
        ),
      _Mode.reset => (
          'Reset your password',
          'We will email you a link to choose a new password.',
          'Send reset link',
        ),
    };
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
          color: _surface,
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title,
              style: const TextStyle(
                  color: _ink, fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(subtitle,
              style: const TextStyle(color: _secondary, fontSize: 13)),
          const SizedBox(height: 22),
          if (_mode != _Mode.reset) ...[
            _googleButton(),
            const SizedBox(height: 20),
            const Row(children: [
              Expanded(child: Divider(color: _line)),
              Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text('or with email',
                      style: TextStyle(color: _secondary, fontSize: 12))),
              Expanded(child: Divider(color: _line)),
            ]),
            const SizedBox(height: 20),
          ],
          Form(
            key: _form,
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_mode == _Mode.register) ...[
                    TextFormField(
                      controller: _name,
                      enabled: !_busy,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.name],
                      style: const TextStyle(color: _ink),
                      decoration: _field('Your name', CupertinoIcons.person,
                          helper: 'Shown to your employer and on receipts.'),
                      validator: (value) => (value?.trim().length ?? 0) < 2
                          ? 'Enter your name'
                          : null,
                    ),
                    const SizedBox(height: 14),
                  ],
                  TextFormField(
                    controller: _email,
                    enabled: !_busy,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: _mode == _Mode.reset
                        ? TextInputAction.done
                        : TextInputAction.next,
                    autofillHints: const [AutofillHints.email],
                    style: const TextStyle(color: _ink),
                    decoration: _field('Email address', CupertinoIcons.mail),
                    validator: (value) => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                            .hasMatch(value?.trim() ?? '')
                        ? null
                        : 'Enter a valid email address',
                    onFieldSubmitted: (_) {
                      if (_mode == _Mode.reset && !_busy) _submit();
                    },
                  ),
                  if (_mode != _Mode.reset) ...[
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _password,
                      enabled: !_busy,
                      obscureText: _hidePassword,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: [
                        _mode == _Mode.register
                            ? AutofillHints.newPassword
                            : AutofillHints.password
                      ],
                      style: const TextStyle(color: _ink),
                      decoration: _field(
                        'Bedspace password',
                        CupertinoIcons.lock,
                        helper: _mode == _Mode.register
                            ? 'At least 8 characters. Not your Google password.'
                            : null,
                      ).copyWith(
                        suffixIcon: IconButton(
                          tooltip:
                              _hidePassword ? 'Show password' : 'Hide password',
                          onPressed: () =>
                              setState(() => _hidePassword = !_hidePassword),
                          icon: Icon(
                              _hidePassword
                                  ? CupertinoIcons.eye
                                  : CupertinoIcons.eye_slash,
                              size: 20),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Enter your password';
                        }
                        if (_mode == _Mode.register && value.length < 8) {
                          return 'Use at least 8 characters';
                        }
                        return null;
                      },
                      onFieldSubmitted: (_) {
                        if (!_busy) _submit();
                      },
                    ),
                  ],
                  if (_mode == _Mode.signIn)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _busy ? null : () => _setMode(_Mode.reset),
                        child: const Text('Forgot password?',
                            style: TextStyle(color: _secondary)),
                      ),
                    )
                  else
                    const SizedBox(height: 16),
                  FilledButton(
                    onPressed:
                        _busy || !SaasService.configured ? null : _submit,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        shape: const StadiumBorder()),
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(action),
                  ),
                ],
              ),
            ),
          ),
          if (_message != null || !SaasService.configured) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: (_messageIsError ? const Color(0xffffc4b5) : _accent)
                      .withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                        _messageIsError
                            ? CupertinoIcons.exclamationmark_circle
                            : CupertinoIcons.checkmark_circle,
                        size: 18,
                        color: _messageIsError
                            ? const Color(0xffffc4b5)
                            : _accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                          _message ??
                              'Account sign-in is not configured for this '
                                  'deployment. Contact the site administrator.',
                          style: const TextStyle(
                              color: _ink, fontSize: 13, height: 1.6)),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: switch (_mode) {
              _Mode.signIn => [
                  const Text('First time here?',
                      style: TextStyle(color: _secondary, fontSize: 13)),
                  TextButton(
                      onPressed: _busy ? null : () => _setMode(_Mode.register),
                      child: const Text('Create a team account')),
                ],
              _ => [
                  const Text('Already have an account?',
                      style: TextStyle(color: _secondary, fontSize: 13)),
                  TextButton(
                      onPressed: _busy ? null : () => _setMode(_Mode.signIn),
                      child: const Text('Sign in')),
                ],
            },
          ),
          const Divider(color: _line, height: 24),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(CupertinoIcons.lock_shield, size: 16, color: _secondary),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                    'Team members never connect their own Google Sheets or '
                    'Drive. You only see what your employer allows.',
                    style: TextStyle(
                        color: _secondary, fontSize: 11, height: 1.7)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _googleButton() => FilledButton(
        onPressed:
            _busy || _googleBusy || !SaasService.configured ? null : _google,
        style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xff1f1f1f),
            disabledBackgroundColor: const Color(0xff333a38),
            disabledForegroundColor: _secondary,
            minimumSize: const Size.fromHeight(52),
            shape: const StadiumBorder()),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (_googleBusy)
            const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
          else
            Image.asset('assets/auth/google_g.png',
                width: 20, height: 20, excludeFromSemantics: true),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
                _googleBusy ? 'Opening Google…' : 'Continue with Google',
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ]),
      );

  InputDecoration _field(String label, IconData icon, {String? helper}) =>
      InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 2,
        helperStyle: const TextStyle(color: _secondary, fontSize: 11),
        labelStyle: const TextStyle(color: _secondary, fontSize: 13),
        prefixIcon: Icon(icon, size: 18, color: _secondary),
        filled: true,
        fillColor: _background,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _line)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _line)),
        errorMaxLines: 2,
      );
}

/// Shown right after an employee signs in with the temporary password their
/// employer gave them: they choose their own before opening any workspace.
class SetPasswordScreen extends StatefulWidget {
  const SetPasswordScreen({super.key});

  @override
  State<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends State<SetPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final auth = SaasService.client.auth;
      final email = auth.currentUser?.email;
      await SaasService.client.functions.invoke('workspace-employees',
          body: {'action': 'set_password', 'password': _password.text});
      // The password is saved. Changing it ends the old session, so sign in
      // fresh with the new password (this also picks up the cleared "must
      // change" flag) instead of refreshing the old session.
      try {
        if (email == null) throw StateError('No email');
        await auth.signInWithPassword(email: email, password: _password.text);
      } catch (_) {
        await auth.signOut().catchError((_) {});
        if (mounted) {
          GoRouter.maybeOf(context)?.go(Uri(path: '/join', queryParameters: {
            if (email != null) 'email': email,
            'saved': '1',
          }).toString());
        }
        return;
      }
      if (mounted) GoRouter.maybeOf(context)?.go(employeeHome);
    } on FunctionException catch (error) {
      final details = error.details;
      if (mounted) {
        setState(() => _error = details is Map && details['error'] is String
            ? details['error'] as String
            : 'Could not save your password. Try again.');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            _error = 'Could not save your password. Check your connection.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A simple strength guide: length and a mix of character types.
  (double, String, Color) get _strength {
    final text = _password.text;
    var score = 0;
    if (text.length >= 8) score++;
    if (text.length >= 12) score++;
    if (RegExp(r'[A-Z]').hasMatch(text) && RegExp(r'[a-z]').hasMatch(text)) {
      score++;
    }
    if (RegExp(r'\d').hasMatch(text)) score++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(text)) score++;
    if (text.isEmpty) return (0, '', _secondary);
    if (score <= 2) return (.33, 'Weak', const Color(0xffffc4b5));
    if (score <= 3) return (.66, 'Good', const Color(0xffffd479));
    return (1, 'Strong', _accent);
  }

  @override
  Widget build(BuildContext context) {
    final email = SaasService.configured
        ? SaasService.client.auth.currentUser?.email ?? ''
        : '';
    final (level, label, color) = _strength;
    return Theme(
      data: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        fontFamily: 'Inter',
        scaffoldBackgroundColor: _background,
        colorScheme: const ColorScheme.dark(
            primary: _ink,
            onPrimary: _background,
            surface: _surface,
            onSurface: _ink,
            outline: _line),
      ),
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                      color: _surface,
                      border: Border.all(color: _line),
                      borderRadius: BorderRadius.circular(20)),
                  child: Form(
                    key: _form,
                    child: AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                  color: _accent.withValues(alpha: .12),
                                  shape: BoxShape.circle),
                              child: const Icon(CupertinoIcons.lock_rotation,
                                  color: _accent),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text('Choose your own password',
                              style: TextStyle(
                                  color: _ink,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          Text(
                              'You signed in with a temporary password from your '
                              'employer. Replace it with one only you know.'
                              '${email.isEmpty ? '' : '\n$email'}',
                              style: const TextStyle(
                                  color: _secondary, height: 1.6)),
                          const SizedBox(height: 22),
                          TextFormField(
                            controller: _password,
                            enabled: !_busy,
                            autofocus: true,
                            obscureText: _hide,
                            autofillHints: const [AutofillHints.newPassword],
                            style: const TextStyle(color: _ink),
                            onChanged: (_) => setState(() {}),
                            decoration: _decoration('New password').copyWith(
                              suffixIcon: IconButton(
                                tooltip:
                                    _hide ? 'Show password' : 'Hide password',
                                onPressed: () => setState(() => _hide = !_hide),
                                icon: Icon(
                                    _hide
                                        ? CupertinoIcons.eye
                                        : CupertinoIcons.eye_slash,
                                    size: 20),
                              ),
                            ),
                            validator: (value) => (value?.length ?? 0) < 8
                                ? 'Use at least 8 characters'
                                : null,
                          ),
                          if (label.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                  value: level,
                                  minHeight: 4,
                                  color: color,
                                  backgroundColor: _line),
                            ),
                            const SizedBox(height: 4),
                            Text(label,
                                style: TextStyle(color: color, fontSize: 12)),
                          ],
                          const SizedBox(height: 14),
                          TextFormField(
                            controller: _confirm,
                            enabled: !_busy,
                            obscureText: _hide,
                            autofillHints: const [AutofillHints.newPassword],
                            style: const TextStyle(color: _ink),
                            decoration: _decoration('Confirm new password'),
                            validator: (value) => value != _password.text
                                ? 'The passwords do not match'
                                : null,
                            onFieldSubmitted: (_) {
                              if (!_busy) _save();
                            },
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 14),
                            Text(_error!,
                                style: const TextStyle(
                                    color: Color(0xffffc4b5), height: 1.5)),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _busy ? null : _save,
                            style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(50),
                                shape: const StadiumBorder()),
                            child: _busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2))
                                : const Text('Save and continue'),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => SaasService.client.auth.signOut(),
                            child: const Text('Sign out',
                                style: TextStyle(color: _secondary)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: _secondary, fontSize: 13),
        prefixIcon:
            const Icon(CupertinoIcons.lock, size: 18, color: _secondary),
        filled: true,
        fillColor: _background,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _line)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _line)),
        errorMaxLines: 2,
      );
}
