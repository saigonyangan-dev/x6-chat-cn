/// Domestic X6 sign-in, bootstrap, model sync and rules (one instance per app).
library;

import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/providers/settings_provider.dart';
import 'x6_account.dart';
import 'x6_auth.dart';
import 'x6_captcha.dart';
import 'x6_flags.dart';
import 'x6_lines.dart';
import 'x6_rules.dart';
import 'x6_setup.dart';
import 'x6_strings.dart';

class X6Service extends ChangeNotifier {
  X6Service({
    X6AccountStore? store,
    X6AuthClient? client,
    X6RulesStore? rules,
  }) : _store = store ?? const X6SecureAccountStore(),
       _client = client ?? X6AuthClient(),
       rules = rules ?? X6RulesStore();

  static final X6Service instance = X6Service();

  final X6AccountStore _store;
  final X6AuthClient _client;
  final X6RulesStore rules;

  X6AuthClient get client => _client;

  X6Account? _account;
  X6Account? get account => _account;
  bool _loaded = false;
  bool get loaded => _loaded;
  Future<void>? _loading;

  bool _busy = false;
  bool get busy => _busy;
  String? _status;

  /// What the running operation is doing (for the UI).
  String? get status => _status;

  bool _skipped = false;

  /// Bumped on every sign-in and sign-out; work started under an older value
  /// (a model sync, a token refresh) must not write its result back.
  int _epoch = 0;

  /// The token refresh in flight, shared by concurrent callers.
  Future<String>? _refreshing;

  X6PublicSettings _publicSettings = const X6PublicSettings();
  X6PublicSettings get publicSettings => _publicSettings;

  /// The user chose "not now" on the sign-in screen (this run only).
  bool get skipped => _skipped;
  void skip() {
    _skipped = true;
    notifyListeners();
  }

  X6Line get line => x6LineCn;

  /// Loads the stored account (creating a device id on first launch) and
  /// the offline rules (once).
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    _account = await _store.read();
    if (_account == null || _account!.deviceId.isEmpty) {
      _account = X6Account(
        deviceId: const Uuid().v4(),
        deviceName: await _deviceName(),
      );
      await _store.write(_account!);
    }
    try {
      await rules.loadOffline();
    } catch (_) {
      // No rules: models fall back to the vendor guess.
    }
    _loaded = true;
    notifyListeners();
  }

  /// Whether the X6 provider exists with a key.
  static bool hasProvider(SettingsProvider settings) {
    final cfg = settings.providerConfigs[x6ProviderKey];
    return cfg != null && cfg.apiKey.trim().isNotEmpty;
  }

  void _setBusy(bool busy, [String? status]) {
    _busy = busy;
    _status = status;
    notifyListeners();
  }

  Future<String> _deviceName() async {
    try {
      if (Platform.isAndroid) {
        final info = await DeviceInfoPlugin().androidInfo;
        final model = info.model.trim();
        if (model.isNotEmpty) return 'X6 Chat · $model';
      }
    } catch (_) {
      // Fall through to the plain name.
    }
    return 'X6 Chat · ${Platform.operatingSystem}';
  }

  /// Reads `/api/v1/settings/public` so the login page can adapt.
  Future<X6PublicSettings> loadPublicSettings() async {
    try {
      _publicSettings = await _client.publicSettings();
    } catch (_) {
      // Keep the last / default settings; login still works.
    }
    notifyListeners();
    return _publicSettings;
  }

  Future<X6CaptchaChallenge> captchaChallenge() => _client.captchaChallenge();

  Future<void> captchaVerify({required String key, required List<int> dots}) =>
      _client.captchaVerify(key: key, dots: dots);

  Future<int> sendSms(String phone) => _client.sendSms(phone);

  /// Completes SMS login (and 2FA / bootstrap when tokens are issued).
  Future<X6LoginOutcome> loginSms(
    SettingsProvider settings, {
    required String phone,
    required String code,
  }) => _loginThenBootstrap(
    settings,
    () => _client.loginSms(phone: phone, code: code),
  );

  Future<X6LoginOutcome> loginEmail(
    SettingsProvider settings, {
    required String email,
    required String password,
  }) => _loginThenBootstrap(
    settings,
    () => _client.loginEmail(email: email, password: password),
  );

  Future<X6LoginOutcome> login2fa(
    SettingsProvider settings, {
    required String tempToken,
    required String totpCode,
  }) => _loginThenBootstrap(
    settings,
    () => _client.login2fa(tempToken: tempToken, totpCode: totpCode),
  );

  Future<X6LoginOutcome> _loginThenBootstrap(
    SettingsProvider settings,
    Future<X6LoginOutcome> Function() login,
  ) async {
    if (_busy) {
      throw const X6AuthException(X6Strings.busyLogin, code: 'x6.busy');
    }
    _setBusy(true, X6Strings.statusOpening);
    try {
      await load();
      final outcome = await login();
      if (outcome.requires2fa) return outcome;
      await _finishLogin(settings, outcome);
      return outcome;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _finishLogin(
    SettingsProvider settings,
    X6LoginOutcome outcome,
  ) async {
    final tokens = outcome.tokens;
    if (tokens == null) {
      throw const X6AuthException('X6 未返回访问令牌，请重新登录。');
    }
    _setBusy(true, X6Strings.statusBootstrap);
    var account = _account!;
    final now = DateTime.now();
    account = account
        .copyWith(
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
          accessExpiresAt: tokens.expiresIn > 0
              ? now.add(Duration(seconds: tokens.expiresIn))
              : null,
        )
        .applyUser(outcome.user);
    _account = account;
    await _store.write(account);

    final boot = await _bootstrapWithToken(tokens.accessToken);
    await _applyBootstrap(settings, boot, connectedAt: now);
  }

  Future<X6Bootstrap> _bootstrapWithToken(String accessToken) async {
    final account = _account!;
    return _withAuthRetry(
      (token) => _client.bootstrap(
        accessToken: token,
        deviceId: account.deviceId,
        deviceName: account.deviceName,
      ),
      accessToken: accessToken,
    );
  }

  Future<void> _applyBootstrap(
    SettingsProvider settings,
    X6Bootstrap boot, {
    DateTime? connectedAt,
  }) async {
    final epoch = _epoch;
    var account = _account!;
    final prefix = boot.apiKey.length >= 8
        ? boot.apiKey.substring(0, 8)
        : boot.apiKey;
    account = account
        .copyWith(
          apiKey: boot.apiKey,
          baseUrl: boot.baseUrl,
          apiKeyId: boot.keyId,
          keyPrefix: prefix,
          connectedAt: connectedAt ?? account.connectedAt ?? DateTime.now(),
          modelsSyncedAt: boot.models.isEmpty
              ? account.modelsSyncedAt
              : DateTime.now(),
        )
        .applyUser(boot.user);
    if (boot.deviceId != null && boot.deviceId!.isNotEmpty) {
      account = account.copyWith(deviceId: boot.deviceId);
    }
    _epoch++;
    _account = account;
    await _store.write(account);

    await settings.setProviderConfig(
      x6ProviderKey,
      x6ProviderWithKey(
        apiKey: boot.apiKey,
        baseUrl: boot.baseUrl,
        existing: settings.providerConfigs[x6ProviderKey],
      ),
    );
    _skipped = false;

    if (boot.models.isNotEmpty && epoch + 1 == _epoch) {
      await _applyCatalog(settings, boot.models, boot.baseUrl, boot.apiKey);
    }
    notifyListeners();
  }

  /// Fetches client models (or re-bootstraps) and rewrites the X6 provider.
  Future<int> syncModels(SettingsProvider settings) async {
    if (_busy) {
      return settings.providerConfigs[x6ProviderKey]?.models.length ?? 0;
    }
    _setBusy(true, X6Strings.statusSyncing);
    try {
      return await _syncModels(settings);
    } finally {
      _setBusy(false);
    }
  }

  Future<int> _syncModels(SettingsProvider settings) async {
    final epoch = _epoch;
    await load();
    final key = (_account?.apiKey ??
            settings.providerConfigs[x6ProviderKey]?.apiKey ??
            '')
        .trim();
    if (key.isEmpty) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }

    List<Map<String, Object?>> catalog = const [];
    var baseUrl = _account?.baseUrl ??
        settings.providerConfigs[x6ProviderKey]?.baseUrl ??
        '';
    var apiKey = key;
    X6UserSnapshot? user;

    try {
      final token = await _accessToken();
      final refreshed = await _withAuthRetry(
        (t) => _client.clientModels(
          accessToken: t,
          deviceId: _account!.deviceId,
        ),
        accessToken: token,
      );
      catalog = refreshed.models;
      if (refreshed.baseUrl.isNotEmpty) baseUrl = refreshed.baseUrl;
      user = refreshed.user;
    } on X6AuthException catch (e) {
      if (e.deviceNotFound || e.status == 401 || e.code == 'INVALID_API_KEY') {
        final boot = await _recoverBootstrap(settings);
        catalog = boot.models;
        baseUrl = boot.baseUrl;
        apiKey = boot.apiKey;
        user = boot.user;
      } else {
        rethrow;
      }
    }

    if (user == null) {
      try {
        final boot = await _recoverBootstrap(settings);
        if (boot.models.isNotEmpty) catalog = boot.models;
        baseUrl = boot.baseUrl;
        apiKey = boot.apiKey;
        user = boot.user;
      } catch (_) {
        // Keep models from client/models; balance stays as last stored.
      }
    }

    if (epoch != _epoch) {
      throw const X6AuthException(X6Strings.syncAbandoned, code: 'x6.stale');
    }
    if (catalog.isEmpty) {
      throw const X6AuthException(X6Strings.emptyCatalog);
    }
    if (baseUrl.isEmpty) {
      throw const X6AuthException('尚未获得网关地址，请重新登录。');
    }

    await _applyCatalog(settings, catalog, baseUrl, apiKey);
    final acct = _account;
    if (acct != null && epoch == _epoch) {
      _account = acct
          .copyWith(baseUrl: baseUrl, modelsSyncedAt: DateTime.now())
          .applyUser(user);
      await _store.write(_account!);
    }
    notifyListeners();
    return settings.providerConfigs[x6ProviderKey]?.models.length ??
        catalog.length;
  }

  Future<X6Bootstrap> _recoverBootstrap(SettingsProvider settings) async {
    final token = await _accessToken();
    final boot = await _bootstrapWithToken(token);
    await settings.setProviderConfig(
      x6ProviderKey,
      x6ProviderWithKey(
        apiKey: boot.apiKey,
        baseUrl: boot.baseUrl,
        existing: settings.providerConfigs[x6ProviderKey],
      ),
    );
    final acct = _account;
    if (acct != null) {
      _account = acct
          .copyWith(
            apiKey: boot.apiKey,
            baseUrl: boot.baseUrl,
            apiKeyId: boot.keyId,
          )
          .applyUser(boot.user);
      await _store.write(_account!);
    }
    return boot;
  }

  Future<void> _applyCatalog(
    SettingsProvider settings,
    List<Map<String, Object?>> catalog,
    String baseUrl,
    String apiKey,
  ) async {
    final cfg = x6BuildProviderConfig(
      apiKey: apiKey,
      baseUrl: baseUrl,
      catalog: catalog,
      rules: rules.current,
      existing: settings.providerConfigs[x6ProviderKey],
    );
    await settings.setProviderConfig(x6ProviderKey, cfg);
    final current = settings.currentModelProvider;
    final currentId = settings.currentModelId;
    final stillValid =
        current == x6ProviderKey &&
        currentId != null &&
        cfg.isModelEnabled(currentId);
    if (!stillValid) {
      final pick = x6PickDefaultModel(cfg.enabledModels.toList());
      if (pick != null) await settings.setCurrentModel(x6ProviderKey, pick);
    }
  }

  /// Checks for a newer signed rule set; when one is taken and the user is
  /// signed in, re-applies it to the models.
  Future<String?> refreshRules(SettingsProvider settings) async {
    final doc = await rules.refresh();
    notifyListeners();
    if (doc == null) return null;
    if (hasProvider(settings)) {
      try {
        await syncModels(settings);
      } catch (_) {
        // The new rules apply on the next sync.
      }
    }
    return doc.revision;
  }

  /// Startup work after sign-in: newer rules, and a daily model sync.
  Future<void> backgroundRefresh(SettingsProvider settings) async {
    await load();
    if (!hasProvider(settings)) return;
    String? revision;
    try {
      revision = await refreshRules(settings);
    } catch (_) {}
    final synced = _account?.modelsSyncedAt;
    if (revision == null &&
        (synced == null ||
            DateTime.now().difference(synced) > const Duration(hours: 24))) {
      try {
        await syncModels(settings);
      } catch (_) {
        // Keep the models from the last sync.
      }
    }
  }

  /// A usable access token. Refreshes (and rotates) it when it is known to
  /// be expiring, or when [force] (the server said `TOKEN_EXPIRED`).
  /// Concurrent callers share one refresh.
  Future<String> _accessToken({bool force = false}) async {
    final acct = _account;
    if (acct == null || acct.accessToken.isEmpty && acct.refreshToken.isEmpty) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    if (!force && acct.accessUsable(DateTime.now())) return acct.accessToken;
    if (!force && acct.accessToken.isNotEmpty && acct.accessExpiresAt == null) {
      return acct.accessToken;
    }
    final running = _refreshing;
    if (running != null) return running;
    final refresh = _refresh(acct);
    _refreshing = refresh;
    try {
      return await refresh;
    } finally {
      if (identical(_refreshing, refresh)) _refreshing = null;
    }
  }

  Future<String> _refresh(X6Account acct) async {
    if (acct.refreshToken.isEmpty) {
      await _dropSession();
      throw const X6AuthException(
        X6Strings.sessionExpired,
        code: 'REFRESH_TOKEN_INVALID',
        reason: 'REFRESH_TOKEN_INVALID',
      );
    }
    final epoch = _epoch;
    final X6Tokens tokens;
    try {
      tokens = await _client.refresh(acct.refreshToken);
    } on X6AuthException catch (e) {
      if (e.sessionRevoked && epoch == _epoch) await _dropSession();
      rethrow;
    }
    final current = _account;
    if (epoch != _epoch || current == null) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    final next = current.copyWith(
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken.isEmpty
          ? current.refreshToken
          : tokens.refreshToken,
      accessExpiresAt: tokens.expiresIn > 0
          ? DateTime.now().add(Duration(seconds: tokens.expiresIn))
          : null,
    );
    _account = next;
    await _store.write(next);
    return next.accessToken;
  }

  /// Run [call]; on `TOKEN_EXPIRED` refresh once (single-flight) and retry.
  Future<T> _withAuthRetry<T>(
    Future<T> Function(String token) call, {
    String? accessToken,
  }) async {
    final token = accessToken ?? await _accessToken();
    try {
      return await call(token);
    } on X6AuthException catch (e) {
      if (!e.tokenExpired) rethrow;
      final next = await _accessToken(force: true);
      return call(next);
    }
  }

  Future<void> _dropSession() async {
    final acct = _account;
    if (acct == null) return;
    _account = acct.copyWith(
      accessToken: '',
      refreshToken: '',
      accessExpiresAt: null,
    );
    await _store.write(_account!);
    notifyListeners();
  }

  /// Account snapshot for the account page. Prefers a live models/bootstrap
  /// refresh; falls back to the stored snapshot.
  Future<X6Wallet> wallet({String? locale}) async {
    final acct = _account;
    if (acct == null || !acct.connected) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    return X6Wallet(
      name: acct.accountLabel,
      availableBalance: acct.balance?.toString(),
      currency: acct.currency,
      pointsRemaining: acct.monthlyRemainingUsd?.toString(),
      planName: acct.planName,
      subscriptionActive: acct.planName != null,
    );
  }

  /// Dual logout: revoke the device key, revoke the refresh token, then
  /// always clear local credentials even if the network calls fail.
  Future<void> logout(SettingsProvider settings) async {
    _epoch++;
    _refreshing = null;
    final acct = _account;
    final access = acct?.accessToken ?? '';
    final refresh = acct?.refreshToken ?? '';
    final deviceId = acct?.deviceId ?? '';
    try {
      if (access.isNotEmpty && deviceId.isNotEmpty) {
        try {
          await _withAuthRetry(
            (token) => _client.clientLogout(
              accessToken: token,
              deviceId: deviceId,
              revokeKey: true,
            ),
            accessToken: access,
          );
        } catch (_) {
          // Offline / already gone: still clear locally.
        }
      }
      if (refresh.isNotEmpty) {
        try {
          await _client.authLogout(refresh);
        } catch (_) {}
      }
    } finally {
      if (acct != null) {
        _account = acct.signedOut();
        await _store.write(_account!);
      }
      _client.cookieJar.clear();
      final cfg = settings.providerConfigs[x6ProviderKey];
      if (cfg != null) {
        await settings.setProviderConfig(
          x6ProviderKey,
          cfg.copyWith(
            apiKey: '',
            apiKeys: const [],
            multiKeyEnabled: false,
            enabled: false,
          ),
        );
      }
      if (settings.currentModelProvider == x6ProviderKey) {
        await settings.resetCurrentModel();
      }
      _skipped = false;
      notifyListeners();
    }
  }
}
