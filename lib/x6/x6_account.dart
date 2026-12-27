/// The signed-in domestic X6 account (device identity + site session).
///
/// Stored as one JSON value in the platform keystore (flutter_secure_storage).
/// `api_key`, `refresh_token` and `device_id` live here; the data-plane key
/// is also copied onto the X6 provider so Kelivo can call models.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'x6_auth.dart';

class X6Account {
  const X6Account({
    required this.deviceId,
    required this.deviceName,
    this.lineId = 'cn',
    this.refreshToken = '',
    this.accessToken = '',
    this.accessExpiresAt,
    this.apiKey = '',
    this.baseUrl = '',
    this.keyPrefix,
    this.apiKeyId,
    this.display,
    this.phoneMasked,
    this.emailMasked,
    this.balance,
    this.currency,
    this.planName,
    this.subscriptionExpiresAt,
    this.monthlyRemainingUsd,
    this.connectedAt,
    this.modelsSyncedAt,
  });

  final String lineId;
  final String deviceId;
  final String deviceName;
  final String refreshToken;
  final String accessToken;
  final DateTime? accessExpiresAt;
  final String apiKey;
  final String baseUrl;
  final String? keyPrefix;
  final String? apiKeyId;
  final String? display;
  final String? phoneMasked;
  final String? emailMasked;
  final num? balance;
  final String? currency;
  final String? planName;
  final DateTime? subscriptionExpiresAt;
  final num? monthlyRemainingUsd;
  final DateTime? connectedAt;
  final DateTime? modelsSyncedAt;

  /// Whether a device key was issued (signed in).
  bool get connected => connectedAt != null && apiKey.isNotEmpty;

  String? get accountLabel {
    if (phoneMasked != null && phoneMasked!.isNotEmpty) return phoneMasked;
    if (display != null && display!.isNotEmpty) return display;
    if (emailMasked != null && emailMasked!.isNotEmpty) return emailMasked;
    return null;
  }

  bool accessUsable(DateTime now) =>
      accessToken.isNotEmpty &&
      (accessExpiresAt == null ||
          now.add(const Duration(minutes: 1)).isBefore(accessExpiresAt!));

  X6Account copyWith({
    String? lineId,
    String? deviceId,
    String? deviceName,
    String? refreshToken,
    String? accessToken,
    Object? accessExpiresAt = _keep,
    String? apiKey,
    String? baseUrl,
    Object? keyPrefix = _keep,
    Object? apiKeyId = _keep,
    Object? display = _keep,
    Object? phoneMasked = _keep,
    Object? emailMasked = _keep,
    Object? balance = _keep,
    Object? currency = _keep,
    Object? planName = _keep,
    Object? subscriptionExpiresAt = _keep,
    Object? monthlyRemainingUsd = _keep,
    Object? connectedAt = _keep,
    Object? modelsSyncedAt = _keep,
  }) => X6Account(
    lineId: lineId ?? this.lineId,
    deviceId: deviceId ?? this.deviceId,
    deviceName: deviceName ?? this.deviceName,
    refreshToken: refreshToken ?? this.refreshToken,
    accessToken: accessToken ?? this.accessToken,
    accessExpiresAt: identical(accessExpiresAt, _keep)
        ? this.accessExpiresAt
        : accessExpiresAt as DateTime?,
    apiKey: apiKey ?? this.apiKey,
    baseUrl: baseUrl ?? this.baseUrl,
    keyPrefix: identical(keyPrefix, _keep)
        ? this.keyPrefix
        : keyPrefix as String?,
    apiKeyId: identical(apiKeyId, _keep) ? this.apiKeyId : apiKeyId as String?,
    display: identical(display, _keep) ? this.display : display as String?,
    phoneMasked: identical(phoneMasked, _keep)
        ? this.phoneMasked
        : phoneMasked as String?,
    emailMasked: identical(emailMasked, _keep)
        ? this.emailMasked
        : emailMasked as String?,
    balance: identical(balance, _keep) ? this.balance : balance as num?,
    currency: identical(currency, _keep) ? this.currency : currency as String?,
    planName: identical(planName, _keep) ? this.planName : planName as String?,
    subscriptionExpiresAt: identical(subscriptionExpiresAt, _keep)
        ? this.subscriptionExpiresAt
        : subscriptionExpiresAt as DateTime?,
    monthlyRemainingUsd: identical(monthlyRemainingUsd, _keep)
        ? this.monthlyRemainingUsd
        : monthlyRemainingUsd as num?,
    connectedAt: identical(connectedAt, _keep)
        ? this.connectedAt
        : connectedAt as DateTime?,
    modelsSyncedAt: identical(modelsSyncedAt, _keep)
        ? this.modelsSyncedAt
        : modelsSyncedAt as DateTime?,
  );

  X6Account applyUser(X6UserSnapshot? user) {
    if (user == null) return this;
    return copyWith(
      display: user.accountLabel ?? display,
      phoneMasked: user.phoneMasked ?? phoneMasked,
      emailMasked: user.emailMasked ?? emailMasked,
      balance: user.balance ?? balance,
      currency: user.currency ?? currency,
      planName: user.subscription?.plan,
      subscriptionExpiresAt: user.subscription?.expiresAt,
      monthlyRemainingUsd: user.subscription?.monthlyRemainingUsd,
    );
  }

  /// Signed out: keeps the device identity (the server reuses it), drops
  /// tokens, the API key and the account snapshot.
  X6Account signedOut() => X6Account(
    lineId: lineId,
    deviceId: deviceId,
    deviceName: deviceName,
  );

  Map<String, Object?> toJson() => {
    'lineId': lineId,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'refreshToken': refreshToken,
    'accessToken': accessToken,
    'apiKey': apiKey,
    'baseUrl': baseUrl,
    if (accessExpiresAt != null)
      'accessExpiresAt': accessExpiresAt!.toUtc().toIso8601String(),
    'keyPrefix': ?keyPrefix,
    'apiKeyId': ?apiKeyId,
    'display': ?display,
    'phoneMasked': ?phoneMasked,
    'emailMasked': ?emailMasked,
    if (balance != null) 'balance': balance,
    'currency': ?currency,
    'planName': ?planName,
    if (subscriptionExpiresAt != null)
      'subscriptionExpiresAt': subscriptionExpiresAt!.toUtc().toIso8601String(),
    if (monthlyRemainingUsd != null) 'monthlyRemainingUsd': monthlyRemainingUsd,
    if (connectedAt != null)
      'connectedAt': connectedAt!.toUtc().toIso8601String(),
    if (modelsSyncedAt != null)
      'modelsSyncedAt': modelsSyncedAt!.toUtc().toIso8601String(),
  };

  static X6Account? fromJson(Object? json) {
    if (json is! Map) return null;
    String? s(String k) => json[k] is String ? json[k] as String : null;
    DateTime? t(String k) => DateTime.tryParse(s(k) ?? '');
    num? n(String k) => json[k] is num ? json[k] as num : num.tryParse('${json[k] ?? ''}');
    final deviceId = s('deviceId');
    if (deviceId == null || deviceId.isEmpty) return null;
    return X6Account(
      lineId: s('lineId') ?? 'cn',
      deviceId: deviceId,
      deviceName: s('deviceName') ?? 'X6 Chat',
      refreshToken: s('refreshToken') ?? '',
      accessToken: s('accessToken') ?? '',
      accessExpiresAt: t('accessExpiresAt'),
      apiKey: s('apiKey') ?? '',
      baseUrl: s('baseUrl') ?? '',
      keyPrefix: s('keyPrefix'),
      apiKeyId: s('apiKeyId'),
      display: s('display'),
      phoneMasked: s('phoneMasked'),
      emailMasked: s('emailMasked'),
      balance: n('balance'),
      currency: s('currency'),
      planName: s('planName'),
      subscriptionExpiresAt: t('subscriptionExpiresAt'),
      monthlyRemainingUsd: n('monthlyRemainingUsd'),
      connectedAt: t('connectedAt'),
      modelsSyncedAt: t('modelsSyncedAt'),
    );
  }
}

const Object _keep = Object();

/// Where the account JSON lives.
abstract interface class X6AccountStore {
  Future<X6Account?> read();
  Future<void> write(X6Account account);
}

/// Platform keystore (Android Keystore-backed encrypted preferences).
class X6SecureAccountStore implements X6AccountStore {
  const X6SecureAccountStore();

  static const _key = 'x6chat.account.v1';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<X6Account?> read() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      return X6Account.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(X6Account account) =>
      _storage.write(key: _key, value: jsonEncode(account.toJson()));
}

/// In-memory store (tests).
class X6MemoryAccountStore implements X6AccountStore {
  X6Account? value;

  @override
  Future<X6Account?> read() async => value;

  @override
  Future<void> write(X6Account account) async => value = account;
}
