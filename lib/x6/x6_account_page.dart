/// Settings → X6 account: identity, balance, subscription, refresh, logout.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/providers/settings_provider.dart';
import '../shared/widgets/snackbar.dart';
import 'x6_flags.dart';
import 'x6_lines.dart';
import 'x6_login_page.dart';
import 'x6_service.dart';
import 'x6_strings.dart';

class X6AccountPage extends StatefulWidget {
  const X6AccountPage({super.key});

  @override
  State<X6AccountPage> createState() => _X6AccountPageState();
}

class _X6AccountPageState extends State<X6AccountPage> {
  bool _rulesChecking = false;

  X6Service get _service => X6Service.instance;

  @override
  void initState() {
    super.initState();
    _service.load();
  }

  Future<void> _syncModels() async {
    final settings = context.read<SettingsProvider>();
    try {
      final n = await _service.syncModels(settings);
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: X6Strings.modelsSynced(n),
        type: NotificationType.success,
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: x6LoginErrorText(e),
        type: NotificationType.error,
      );
    }
  }

  Future<void> _checkRules() async {
    final settings = context.read<SettingsProvider>();
    setState(() => _rulesChecking = true);
    try {
      final revision = await _service.refreshRules(settings);
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: revision == null
            ? X6Strings.rulesUpToDate
            : X6Strings.rulesUpdated(revision),
        type: NotificationType.success,
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: e is X6ConfigException
            ? e.message
            : X6Strings.rulesCheckFailed,
        type: NotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _rulesChecking = false);
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(X6Strings.logoutConfirmTitle),
        content: const Text(X6Strings.logoutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(X6Strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(X6Strings.logout),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _service.logout(context.read<SettingsProvider>());
    if (!mounted) return;
    showAppSnackBar(
      context,
      message: X6Strings.loggedOut,
      type: NotificationType.info,
    );
  }

  Future<void> _login() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const X6LoginPage()));
    if (mounted) setState(() {});
  }

  String _date(DateTime? t) {
    if (t == null) return '—';
    final l = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final acct = _service.account;
        final connected = acct?.connected ?? false;
        final hasKey = X6Service.hasProvider(settings);
        final signedIn = hasKey;
        final canLogout = hasKey || connected;
        final cfg = settings.providerConfigs[x6ProviderKey];
        final rules = _service.rules.current;
        Widget row(String label, String value) => ListTile(
          dense: true,
          title: Text(label),
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(color: cs.onSurface.withValues(alpha: 0.7)),
            ),
          ),
        );
        String balance() {
          if (acct?.balance == null) return '—';
          final currency = acct!.currency;
          return '${acct.balance}${currency == null ? '' : ' $currency'}';
        }

        return Scaffold(
          appBar: AppBar(title: const Text(X6Strings.accountTitle)),
          body: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              row(
                X6Strings.status,
                signedIn ? X6Strings.signedIn : X6Strings.signedOut,
              ),
              if (signedIn) ...[
                if (acct?.accountLabel != null)
                  row(X6Strings.account, acct!.accountLabel!),
                row(X6Strings.balance, balance()),
                if (acct?.planName != null) row(X6Strings.plan, acct!.planName!),
                if (acct?.monthlyRemainingUsd != null)
                  row(
                    X6Strings.remaining(
                      '${acct!.monthlyRemainingUsd} ${acct.currency ?? 'USD'}',
                    ),
                    '',
                  ),
                if (acct?.subscriptionExpiresAt != null)
                  row(
                    X6Strings.subscriptionExpires,
                    _date(acct!.subscriptionExpiresAt),
                  ),
                row(
                  X6Strings.deviceKey,
                  acct?.keyPrefix == null
                      ? X6Strings.deviceKeyIssued
                      : '${acct!.keyPrefix}…',
                ),
                row(X6Strings.signedInAt, _date(acct?.connectedAt)),
                row(X6Strings.modelCount, '${cfg?.models.length ?? 0}'),
                row(X6Strings.modelsSyncedAt, _date(acct?.modelsSyncedAt)),
              ],
              row(
                X6Strings.rulesRevision,
                rules == null
                    ? X6Strings.rulesNotLoaded
                    : '${rules.revision}（${rules.source == 'bundled'
                          ? X6Strings.rulesBundled
                          : rules.source == 'cache'
                          ? X6Strings.rulesCached
                          : X6Strings.rulesOnline}）',
              ),
              const Divider(),
              if (_service.busy && _service.status != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(_service.status!),
                ),
              if (signedIn) ...[
                ListTile(
                  leading: const Icon(Icons.sync),
                  title: const Text(X6Strings.refreshModels),
                  subtitle: const Text(X6Strings.refreshModelsHint),
                  enabled: !_service.busy,
                  onTap: _syncModels,
                ),
                ListTile(
                  leading: const Icon(Icons.rule),
                  title: const Text(X6Strings.checkRules),
                  trailing: _rulesChecking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  enabled: !_rulesChecking && !_service.busy,
                  onTap: _checkRules,
                ),
              ] else
                ListTile(
                  leading: const Icon(Icons.login),
                  title: const Text(X6Strings.loginButton),
                  enabled: !_service.busy,
                  onTap: _login,
                ),
              if (canLogout)
                ListTile(
                  leading: Icon(Icons.logout, color: cs.error),
                  title: Text(
                    X6Strings.logout,
                    style: TextStyle(color: cs.error),
                  ),
                  enabled: !_service.busy,
                  onTap: _logout,
                ),
            ],
          ),
        );
      },
    );
  }
}
