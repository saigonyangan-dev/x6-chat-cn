/// Domestic in-app sign-in: SMS (default) or email + password, then 2FA.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../core/providers/settings_provider.dart';
import 'x6_auth.dart';
import 'x6_captcha_dialog.dart';
import 'x6_lines.dart';
import 'x6_service.dart';
import 'x6_strings.dart';

/// User-facing text for a sign-in failure (never contains a token).
String x6LoginErrorText(Object error) => switch (error) {
  X6AuthException e => e.message,
  X6ConfigException e => e.message,
  TimeoutException _ => X6Strings.loginTimeout,
  HandshakeException _ => '${X6Strings.loginFailed} [TLS]',
  SocketException _ => '${X6Strings.loginFailed} [NET]',
  HttpException _ => '${X6Strings.loginFailed} [HTTP]',
  http.ClientException _ => '${X6Strings.loginFailed} [CLIENT]',
  PlatformException e =>
    '${X6Strings.loginFailed} [OS:${e.code.isEmpty ? 'unknown' : e.code}]',
  _ => '${X6Strings.loginFailed} [ERR]',
};

final _phoneRe = RegExp(r'^1[3-9]\d{9}$');

String x6NormalizePhone(String raw) {
  var s = raw.trim().replaceAll(RegExp(r'[\s\-]'), '');
  if (s.startsWith('+86')) s = s.substring(3);
  if (s.startsWith('86') && s.length == 13) s = s.substring(2);
  return s;
}

class X6LoginPage extends StatefulWidget {
  const X6LoginPage({super.key, this.onDone, this.onSkip, this.service});

  final VoidCallback? onDone;
  final VoidCallback? onSkip;
  final X6Service? service;

  @override
  State<X6LoginPage> createState() => _X6LoginPageState();
}

class _X6LoginPageState extends State<X6LoginPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _phone = TextEditingController();
  final _smsCode = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _totp = TextEditingController();

  String? _error;
  String? _tempToken;
  int _countdown = 0;
  Timer? _timer;
  bool _sending = false;

  X6Service get _service => widget.service ?? X6Service.instance;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _service.load().then((_) => _service.loadPublicSettings()).then((s) {
      if (!mounted) return;
      if (!s.smsEnabled) _tabs.index = 1;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tabs.dispose();
    _phone.dispose();
    _smsCode.dispose();
    _email.dispose();
    _password.dispose();
    _totp.dispose();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    setState(() => _countdown = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdown <= 1) {
        t.cancel();
        setState(() => _countdown = 0);
      } else {
        setState(() => _countdown--);
      }
    });
  }

  Future<bool> _ensureCaptcha() async {
    return showX6CaptchaDialog(context, service: _service);
  }

  Future<void> _sendSms() async {
    final phone = x6NormalizePhone(_phone.text);
    if (!_phoneRe.hasMatch(phone)) {
      setState(() => _error = X6Strings.phoneInvalid);
      return;
    }
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final passed = await _ensureCaptcha();
      if (!passed) return;
      try {
        final wait = await _service.sendSms(phone);
        if (mounted) _startCountdown(wait);
      } on X6AuthException catch (e) {
        if (e.captchaRequired || e.status == 403 && e.reason == null) {
          final again = await _ensureCaptcha();
          if (!again) rethrow;
          final wait = await _service.sendSms(phone);
          if (mounted) _startCountdown(wait);
        } else {
          rethrow;
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = x6LoginErrorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _afterLogin(X6LoginOutcome outcome) async {
    if (outcome.requires2fa) {
      setState(() {
        _tempToken = outcome.tempToken;
        _error = null;
      });
      return;
    }
    if (!mounted) return;
    if (widget.onDone != null) {
      widget.onDone!();
    } else {
      Navigator.of(context).maybePop(true);
    }
  }

  Future<void> _submitSms() async {
    final phone = x6NormalizePhone(_phone.text);
    if (!_phoneRe.hasMatch(phone)) {
      setState(() => _error = X6Strings.phoneInvalid);
      return;
    }
    setState(() => _error = null);
    final settings = context.read<SettingsProvider>();
    try {
      final outcome = await _service.loginSms(
        settings,
        phone: phone,
        code: _smsCode.text.trim(),
      );
      await _afterLogin(outcome);
    } catch (e) {
      if (mounted) setState(() => _error = x6LoginErrorText(e));
    }
  }

  Future<void> _submitEmail() async {
    setState(() => _error = null);
    final settings = context.read<SettingsProvider>();
    try {
      final outcome = await _service.loginEmail(
        settings,
        email: _email.text.trim(),
        password: _password.text,
      );
      await _afterLogin(outcome);
    } catch (e) {
      if (mounted) setState(() => _error = x6LoginErrorText(e));
    }
  }

  Future<void> _submit2fa() async {
    final temp = _tempToken;
    if (temp == null) return;
    setState(() => _error = null);
    final settings = context.read<SettingsProvider>();
    try {
      final outcome = await _service.login2fa(
        settings,
        tempToken: temp,
        totpCode: _totp.text.trim(),
      );
      await _afterLogin(outcome);
    } catch (e) {
      if (mounted) setState(() => _error = x6LoginErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final busy = _service.busy || _sending;
        final settings = _service.publicSettings;
        final blocked = settings.backendModeEnabled;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset(
                          'assets/icons/x6-ai.png',
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        X6Strings.welcome,
                        style: Theme.of(context).textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        X6Strings.loginIntro,
                        style: TextStyle(
                          color: cs.onSurface.withValues(alpha: 0.7),
                          height: 1.4,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      if (blocked)
                        Text(
                          X6Strings.backendMode,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.error),
                        )
                      else if (_tempToken != null)
                        _twoFactorForm(busy)
                      else ...[
                        TabBar(
                          controller: _tabs,
                          tabs: const [
                            Tab(text: X6Strings.tabSms),
                            Tab(text: X6Strings.tabEmail),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 260,
                          child: TabBarView(
                            controller: _tabs,
                            children: [
                              _smsForm(busy, settings.smsEnabled),
                              _emailForm(busy),
                            ],
                          ),
                        ),
                      ],
                      if (busy && _service.status != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _service.status!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: cs.onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.error),
                        ),
                      ],
                      if (widget.onSkip != null && !busy) ...[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: widget.onSkip,
                          child: const Text(X6Strings.notNow),
                        ),
                      ],
                      const SizedBox(height: 24),
                      Text(
                        X6Strings.basedOnKelivo,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _smsForm(bool busy, bool smsEnabled) {
    if (!smsEnabled) {
      return const Center(child: Text(X6Strings.smsDisabled));
    }
    return Column(
      children: [
        TextField(
          controller: _phone,
          enabled: !busy,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: X6Strings.phoneLabel,
            hintText: X6Strings.phoneHint,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _smsCode,
                enabled: !busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: X6Strings.smsCodeLabel,
                  hintText: X6Strings.smsCodeHint,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: busy || _countdown > 0 ? null : _sendSms,
              child: Text(
                _countdown > 0
                    ? X6Strings.sendSmsWait(_countdown)
                    : X6Strings.sendSms,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('x6-login-button'),
            onPressed: busy ? null : _submitSms,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(X6Strings.loginButton),
            ),
          ),
        ),
      ],
    );
  }

  Widget _emailForm(bool busy) {
    return Column(
      children: [
        TextField(
          controller: _email,
          enabled: !busy,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: X6Strings.emailLabel),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          enabled: !busy,
          obscureText: true,
          decoration: const InputDecoration(labelText: X6Strings.passwordLabel),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: busy ? null : _submitEmail,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(X6Strings.loginButton),
            ),
          ),
        ),
      ],
    );
  }

  Widget _twoFactorForm(bool busy) {
    return Column(
      children: [
        Text(
          X6Strings.totpTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        const Text(X6Strings.totpHint, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        TextField(
          controller: _totp,
          enabled: !busy,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(labelText: X6Strings.totpLabel),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: busy ? null : _submit2fa,
            child: const Text(X6Strings.totpSubmit),
          ),
        ),
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  _tempToken = null;
                  _totp.clear();
                }),
          child: const Text(X6Strings.cancel),
        ),
      ],
    );
  }
}

/// Shows the app once there is an X6 provider (or the user skipped), the
/// sign-in screen otherwise.
class X6LoginGate extends StatefulWidget {
  const X6LoginGate({super.key, required this.child});

  final Widget child;

  @override
  State<X6LoginGate> createState() => _X6LoginGateState();
}

class _X6LoginGateState extends State<X6LoginGate> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final settings = context.read<SettingsProvider>();
    unawaited(() async {
      await settings.loaded;
      await X6Service.instance.load();
      unawaited(X6Service.instance.backgroundRefresh(settings));
    }());
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    return ListenableBuilder(
      listenable: X6Service.instance,
      builder: (context, _) {
        final service = X6Service.instance;
        if (service.skipped || X6Service.hasProvider(settings)) {
          return widget.child;
        }
        if (!service.loaded) {
          return const Scaffold(body: SizedBox.shrink());
        }
        return X6LoginPage(onDone: () => setState(() {}), onSkip: service.skip);
      },
    );
  }
}
