/// Domestic X6 site client: public settings, GoCaptcha, SMS / email login,
/// 2FA, token refresh, device bootstrap, model refresh, and dual logout.
///
/// Response shapes (see the desktop client API spec):
/// - business envelope `{code: 0, message, data}` / `{code, message, reason}`
/// - auth middleware `{code: "TOKEN_EXPIRED", message}` (string `code`)
/// - GoCaptcha / nginx 403 `{code: 403, message}` (no `reason`)
/// - rate limit 429 `{error, message}` or `{code: "RATE_LIMITED"}`
///
/// Nothing here logs a token, a key, or a cookie.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'x6_captcha.dart';
import 'x6_flags.dart';
import 'x6_http.dart';
import 'x6_lines.dart';

/// User-facing failure from a domestic API call. Never contains a secret.
class X6AuthException implements Exception {
  const X6AuthException(
    this.message, {
    this.code,
    this.reason,
    this.status,
    this.retryAfter,
    this.metadata,
  });

  final String message;

  /// Auth-middleware string code (`TOKEN_EXPIRED`) or a business numeric
  /// code rendered as text. Prefer [reason] when it is set.
  final String? code;

  /// Stable business reason (`SMS_CODE_INVALID`, `CLIENT_DEVICE_NOT_FOUND`).
  final String? reason;
  final int? status;
  final int? retryAfter;
  final Map<String, String>? metadata;

  bool get tokenExpired =>
      code == 'TOKEN_EXPIRED' || reason == 'TOKEN_EXPIRED';

  bool get captchaRequired =>
      status == 403 &&
      (reason == null || reason!.isEmpty) &&
      (message.contains('人机验证') || code == '403');

  bool get deviceNotFound => reason == 'CLIENT_DEVICE_NOT_FOUND';

  bool get sessionRevoked =>
      reason == 'REFRESH_TOKEN_INVALID' ||
      reason == 'REFRESH_TOKEN_EXPIRED' ||
      reason == 'TOKEN_REVOKED' ||
      reason == 'SESSION_BINDING_MISMATCH' ||
      reason == 'USER_NOT_ACTIVE' ||
      code == 'INVALID_TOKEN' ||
      code == 'USER_NOT_FOUND' ||
      code == 'TOKEN_REVOKED' ||
      code == 'SESSION_BINDING_MISMATCH' ||
      code == 'USER_INACTIVE' ||
      code == 'harness.session_revoked' ||
      code == 'common.unauthenticated';

  bool get rateLimited =>
      status == 429 ||
      reason == 'SMS_COOLDOWN' ||
      reason == 'SMS_DAILY_LIMIT' ||
      reason == 'CLIENT_RATE_LIMITED' ||
      reason == 'RATE_LIMITED' ||
      code == 'RATE_LIMITED';

  @override
  String toString() => message;
}

class X6Tokens {
  const X6Tokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
  });

  final String accessToken;
  final String refreshToken;

  /// Seconds; 0 when the server did not say.
  final int expiresIn;
}

class X6UserSnapshot {
  const X6UserSnapshot({
    this.id,
    this.display,
    this.phoneMasked,
    this.emailMasked,
    this.email,
    this.balance,
    this.currency,
    this.subscription,
    this.subscriptions = const [],
  });

  final int? id;
  final String? display;
  final String? phoneMasked;
  final String? emailMasked;
  final String? email;
  final num? balance;
  final String? currency;
  final X6Subscription? subscription;
  final List<X6Subscription> subscriptions;

  /// Phone users must not show the placeholder `@phone.x6.local` email.
  String? get accountLabel {
    if (phoneMasked != null && phoneMasked!.isNotEmpty) return phoneMasked;
    if (display != null && display!.isNotEmpty) return display;
    if (emailMasked != null && emailMasked!.isNotEmpty) return emailMasked;
    if (email != null &&
        email!.isNotEmpty &&
        !email!.endsWith('@phone.x6.local')) {
      return email;
    }
    return display;
  }

  static X6UserSnapshot? fromJson(Object? json) {
    if (json is! Map) return null;
    final map = {for (final e in json.entries) '${e.key}': e.value};
    return X6UserSnapshot(
      id: _int(map['id']),
      display: _str(map['display']),
      phoneMasked: _str(map['phone_masked']),
      emailMasked: _str(map['email_masked']),
      email: _str(map['email']),
      balance: map['balance'] is num ? map['balance'] as num : _num(map['balance']),
      currency: _str(map['currency']),
      subscription: X6Subscription.fromJson(map['subscription']),
      subscriptions: [
        if (map['subscriptions'] is List)
          for (final s in map['subscriptions'] as List)
            if (X6Subscription.fromJson(s) != null) X6Subscription.fromJson(s)!,
      ],
    );
  }
}

class X6Subscription {
  const X6Subscription({
    this.id,
    this.groupId,
    this.plan,
    this.monthlyLimitUsd,
    this.monthlyUsedUsd,
    this.monthlyRemainingUsd,
    this.dailyLimitUsd,
    this.dailyUsedUsd,
    this.weeklyLimitUsd,
    this.weeklyUsedUsd,
    this.expiresAt,
  });

  final int? id;
  final int? groupId;
  final String? plan;
  final num? monthlyLimitUsd;
  final num? monthlyUsedUsd;
  final num? monthlyRemainingUsd;
  final num? dailyLimitUsd;
  final num? dailyUsedUsd;
  final num? weeklyLimitUsd;
  final num? weeklyUsedUsd;
  final DateTime? expiresAt;

  static X6Subscription? fromJson(Object? json) {
    if (json is! Map) return null;
    final map = {for (final e in json.entries) '${e.key}': e.value};
    return X6Subscription(
      id: _int(map['id']),
      groupId: _int(map['group_id']),
      plan: _str(map['plan']),
      monthlyLimitUsd: _num(map['monthly_limit_usd']),
      monthlyUsedUsd: _num(map['monthly_used_usd']),
      monthlyRemainingUsd: _num(map['monthly_remaining_usd']),
      dailyLimitUsd: _num(map['daily_limit_usd']),
      dailyUsedUsd: _num(map['daily_used_usd']),
      weeklyLimitUsd: _num(map['weekly_limit_usd']),
      weeklyUsedUsd: _num(map['weekly_used_usd']),
      expiresAt: DateTime.tryParse(_str(map['expires_at']) ?? ''),
    );
  }
}

class X6PublicSettings {
  const X6PublicSettings({
    this.smsEnabled = true,
    this.registrationEnabled = true,
    this.invitationCodeEnabled = false,
    this.promoCodeEnabled = false,
    this.totpEnabled = false,
    this.backendModeEnabled = false,
    this.siteName,
    this.apiBaseUrl,
  });

  final bool smsEnabled;
  final bool registrationEnabled;
  final bool invitationCodeEnabled;
  final bool promoCodeEnabled;
  final bool totpEnabled;
  final bool backendModeEnabled;
  final String? siteName;
  final String? apiBaseUrl;

  static X6PublicSettings fromJson(Object? json) {
    if (json is! Map) return const X6PublicSettings();
    bool flag(String k, {bool fallback = false}) {
      final v = json[k];
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) {
        final s = v.toLowerCase();
        if (s == 'true' || s == '1') return true;
        if (s == 'false' || s == '0') return false;
      }
      return fallback;
    }

    return X6PublicSettings(
      smsEnabled: flag('sms_enabled', fallback: true),
      registrationEnabled: flag('registration_enabled', fallback: true),
      invitationCodeEnabled: flag('invitation_code_enabled'),
      promoCodeEnabled: flag('promo_code_enabled'),
      totpEnabled: flag('totp_enabled'),
      backendModeEnabled: flag('backend_mode_enabled'),
      siteName: _str(json['site_name']),
      apiBaseUrl: _str(json['api_base_url']),
    );
  }
}

/// Login either issued tokens or asked for TOTP.
class X6LoginOutcome {
  const X6LoginOutcome.tokens(this.tokens, {this.user})
    : requires2fa = false,
      tempToken = null,
      userEmailMasked = null;

  const X6LoginOutcome.twoFactor({
    required this.tempToken,
    this.userEmailMasked,
  }) : requires2fa = true,
       tokens = null,
       user = null;

  final bool requires2fa;
  final X6Tokens? tokens;
  final X6UserSnapshot? user;
  final String? tempToken;
  final String? userEmailMasked;
}

class X6Bootstrap {
  const X6Bootstrap({
    required this.apiKey,
    required this.baseUrl,
    required this.models,
    this.keyId,
    this.keyName,
    this.keyCreated = false,
    this.deviceId,
    this.user,
  });

  final String apiKey;
  final String baseUrl;
  final List<Map<String, Object?>> models;
  final String? keyId;
  final String? keyName;
  final bool keyCreated;
  final String? deviceId;
  final X6UserSnapshot? user;
}

class X6ModelsRefresh {
  const X6ModelsRefresh({
    required this.baseUrl,
    required this.models,
    this.keyId,
    this.user,
  });

  final String baseUrl;
  final List<Map<String, Object?>> models;
  final String? keyId;
  final X6UserSnapshot? user;
}

/// Kept so older account-page code can still name a wallet-like snapshot.
class X6Wallet {
  const X6Wallet({
    this.name,
    this.availableBalance,
    this.currency,
    this.pointsRemaining,
    this.planName,
    this.subscriptionActive = false,
  });

  final String? name;
  final String? availableBalance;
  final String? currency;
  final String? pointsRemaining;
  final String? planName;
  final bool subscriptionActive;

  factory X6Wallet.fromUser(X6UserSnapshot? user) {
    if (user == null) return const X6Wallet();
    final sub = user.subscription;
    return X6Wallet(
      name: user.accountLabel,
      availableBalance: user.balance?.toString(),
      currency: user.currency,
      pointsRemaining: sub?.monthlyRemainingUsd?.toString(),
      planName: sub?.plan,
      subscriptionActive: sub != null,
    );
  }
}

String? _str(Object? v) => switch (v) {
  null => null,
  final String s => s.trim().isEmpty ? null : s.trim(),
  final num n => n.toString(),
  _ => v.toString(),
};

int? _int(Object? v) => switch (v) {
  final int n => n,
  final num n => n.toInt(),
  final String s => int.tryParse(s),
  _ => null,
};

num? _num(Object? v) => switch (v) {
  final num n => n,
  final String s => num.tryParse(s),
  _ => null,
};

/// Parse any domestic response body into JSON, or null.
Object? x6DecodeJson(http.Response response) {
  try {
    return jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    return null;
  }
}

int? x6RetryAfter(http.Response response) {
  final raw = response.headers['retry-after'];
  if (raw == null) return null;
  return int.tryParse(raw.trim());
}

/// Turn a failed domestic response into [X6AuthException]. Used by the
/// client and by unit tests.
X6AuthException x6ParseError(http.Response response) {
  final status = response.statusCode;
  final retry = x6RetryAfter(response);
  final body = x6DecodeJson(response);
  if (body is! Map) {
    return X6AuthException(
      status == 429 ? '请求过于频繁，请稍后再试。' : 'X6 返回了无法识别的响应（HTTP $status）。',
      status: status,
      retryAfter: retry,
    );
  }
  final map = {for (final e in body.entries) '${e.key}': e.value};
  final codeRaw = map['code'];
  final reason = _str(map['reason']);
  final message =
      _str(map['message']) ?? _str(map['error']) ?? '请求失败（HTTP $status）。';
  Map<String, String>? metadata;
  if (map['metadata'] is Map) {
    metadata = {
      for (final e in (map['metadata'] as Map).entries)
        '${e.key}': '${e.value}',
    };
  }

  // Auth middleware: string `code`, no `reason`.
  if (codeRaw is String && codeRaw.isNotEmpty) {
    return X6AuthException(
      message,
      code: codeRaw,
      reason: reason,
      status: status,
      retryAfter: retry,
      metadata: metadata,
    );
  }

  // IP rate limit on public auth endpoints: `{error, message}`.
  if (status == 429 && map['error'] != null && reason == null) {
    return X6AuthException(
      message,
      code: 'RATE_LIMITED',
      status: status,
      retryAfter: retry,
    );
  }

  final code = codeRaw is num ? '${codeRaw.toInt()}' : _str(codeRaw);
  return X6AuthException(
    message,
    code: code,
    reason: reason,
    status: status,
    retryAfter: retry,
    metadata: metadata,
  );
}

/// Unwrap `{code: 0, data}` or throw [X6AuthException].
Map<String, Object?> x6UnwrapEnvelope(http.Response response) {
  if (response.statusCode == 429 ||
      response.statusCode == 401 ||
      response.statusCode == 403 ||
      response.statusCode >= 400) {
    // Still try the envelope: some 4xx bodies are business errors.
    final body = x6DecodeJson(response);
    if (body is Map && body['code'] == 0) {
      final data = body['data'];
      return data is Map
          ? {for (final e in data.entries) '${e.key}': e.value}
          : {};
    }
    throw x6ParseError(response);
  }
  final body = x6DecodeJson(response);
  if (body is! Map) {
    throw X6AuthException(
      'X6 返回了无法识别的响应（HTTP ${response.statusCode}）。',
      status: response.statusCode,
    );
  }
  if (body['code'] != 0 && body['code'] != '0') {
    throw x6ParseError(response);
  }
  final data = body['data'];
  return data is Map
      ? {for (final e in data.entries) '${e.key}': e.value}
      : {};
}

X6Tokens x6TokensFrom(Map<String, Object?> data) {
  final access = _str(data['access_token']);
  if (access == null) {
    throw const X6AuthException('X6 未返回访问令牌，请重新登录。');
  }
  return X6Tokens(
    accessToken: access,
    refreshToken: _str(data['refresh_token']) ?? '',
    expiresIn: data['expires_in'] is num
        ? (data['expires_in']! as num).toInt()
        : 0,
  );
}

X6LoginOutcome x6LoginOutcomeFrom(Map<String, Object?> data) {
  if (data['requires_2fa'] == true) {
    final temp = _str(data['temp_token']);
    if (temp == null) {
      throw const X6AuthException('需要二次验证，但未返回临时令牌。');
    }
    return X6LoginOutcome.twoFactor(
      tempToken: temp,
      userEmailMasked: _str(data['user_email_masked']),
    );
  }
  return X6LoginOutcome.tokens(
    x6TokensFrom(data),
    user: X6UserSnapshot.fromJson(data['user']),
  );
}

List<Map<String, Object?>> x6ModelList(Object? raw) => [
  if (raw is List)
    for (final m in raw)
      if (m is Map) {for (final e in m.entries) '${e.key}': e.value},
];

class X6AuthClient {
  X6AuthClient({
    http.Client? client,
    X6CookieJar? cookieJar,
    String? siteOrigin,
    String? userAgent,
    this.timeout = const Duration(seconds: 30),
  }) : cookieJar = cookieJar ?? X6CookieJar(),
       _siteOverride = siteOrigin,
       _userAgent = userAgent ?? x6UserAgent() {
    final inner = client ?? http.Client();
    _client = inner is X6CookieClient
        ? inner
        : X6CookieClient(
            inner: inner,
            jar: this.cookieJar,
            userAgent: _userAgent,
          );
  }

  late final X6CookieClient _client;
  final X6CookieJar cookieJar;
  final String? _siteOverride;
  final String _userAgent;
  final Duration timeout;

  String get siteOrigin => x6CnSiteOrigin(_siteOverride);
  String get apiBase => '$siteOrigin/api/v1';

  Map<String, String> _headers({String? bearer, bool jsonBody = false}) =>
      x6DomesticHeaders(
        bearer: bearer,
        jsonBody: jsonBody,
        userAgent: _userAgent,
        cookie: cookieJar.cookieHeader(Uri.parse(siteOrigin)),
      );

  Future<http.Response> _get(Uri url, {String? bearer}) => _client
      .get(url, headers: _headers(bearer: bearer))
      .timeout(timeout);

  Future<http.Response> _post(
    Uri url,
    Map<String, Object?> body, {
    String? bearer,
  }) => _client
      .post(
        url,
        headers: _headers(bearer: bearer, jsonBody: true),
        body: jsonEncode(body),
      )
      .timeout(timeout);

  /// `GET /api/v1/settings/public`.
  Future<X6PublicSettings> publicSettings() async {
    final response = await _get(Uri.parse('$apiBase/settings/public'));
    final data = x6UnwrapEnvelope(response);
    return X6PublicSettings.fromJson(data);
  }

  /// `GET /x6h/challenge` (site root, not `/api/v1`).
  Future<X6CaptchaChallenge> captchaChallenge() async {
    final response = await _get(Uri.parse('$siteOrigin/x6h/challenge'));
    if (response.statusCode != 200) {
      throw x6ParseError(response);
    }
    final challenge = X6CaptchaChallenge.fromJson(x6DecodeJson(response));
    if (challenge == null) {
      throw const X6AuthException('人机验证题目获取失败，请重试。');
    }
    return challenge;
  }

  /// `POST /x6h/verify`. On success the cookie jar holds `x6h`.
  Future<void> captchaVerify({
    required String key,
    required List<int> dots,
  }) async {
    final response = await _post(Uri.parse('$siteOrigin/x6h/verify'), {
      'key': key,
      'dots': dots,
    });
    final body = x6DecodeJson(response);
    final ok = body is Map && body['ok'] == true;
    if (response.statusCode == 200 && ok) return;
    throw X6AuthException(
      '人机验证未通过，请重试。',
      status: response.statusCode,
      code: 'captcha_failed',
    );
  }

  /// `POST /api/v1/auth/sms/send`. Returns the countdown seconds.
  Future<int> sendSms(String phone, {String scene = 'login'}) async {
    final response = await _post(Uri.parse('$apiBase/auth/sms/send'), {
      'phone': phone,
      'scene': scene,
    });
    if (response.statusCode == 403) {
      final err = x6ParseError(response);
      if (err.captchaRequired || err.reason == null) {
        throw X6AuthException(
          err.message.isEmpty ? '请先完成人机验证' : err.message,
          code: err.code,
          reason: err.reason,
          status: 403,
        );
      }
      throw err;
    }
    final data = x6UnwrapEnvelope(response);
    final countdown = data['countdown'];
    if (countdown is num && countdown > 0) return countdown.toInt();
    return 60;
  }

  /// `POST /api/v1/auth/sms/login`. No invite / promo fields.
  Future<X6LoginOutcome> loginSms({
    required String phone,
    required String code,
  }) async {
    final response = await _post(Uri.parse('$apiBase/auth/sms/login'), {
      'phone': phone,
      'code': code,
    });
    return x6LoginOutcomeFrom(x6UnwrapEnvelope(response));
  }

  /// `POST /api/v1/auth/login`.
  Future<X6LoginOutcome> loginEmail({
    required String email,
    required String password,
  }) async {
    final response = await _post(Uri.parse('$apiBase/auth/login'), {
      'email': email,
      'password': password,
    });
    return x6LoginOutcomeFrom(x6UnwrapEnvelope(response));
  }

  /// `POST /api/v1/auth/login/2fa`.
  Future<X6LoginOutcome> login2fa({
    required String tempToken,
    required String totpCode,
  }) async {
    final response = await _post(Uri.parse('$apiBase/auth/login/2fa'), {
      'temp_token': tempToken,
      'totp_code': totpCode,
    });
    return x6LoginOutcomeFrom(x6UnwrapEnvelope(response));
  }

  /// `POST /api/v1/auth/refresh`.
  Future<X6Tokens> refresh(String refreshToken) async {
    final response = await _post(Uri.parse('$apiBase/auth/refresh'), {
      'refresh_token': refreshToken,
    });
    return x6TokensFrom(x6UnwrapEnvelope(response));
  }

  /// `POST /api/v1/client/bootstrap`.
  Future<X6Bootstrap> bootstrap({
    required String accessToken,
    required String deviceId,
    required String deviceName,
    String client = x6ClientId,
    String clientVersion = x6ClientVersion,
  }) async {
    final response = await _post(
      Uri.parse('$apiBase/client/bootstrap'),
      {
        'device_id': deviceId,
        'device_name': deviceName,
        'client': client,
        'client_version': clientVersion,
      },
      bearer: accessToken,
    );
    final data = x6UnwrapEnvelope(response);
    final apiKey = _str(data['api_key']);
    final baseUrl = _str(data['base_url']);
    if (apiKey == null) {
      throw const X6AuthException('未能获取 API Key，请重新登录。');
    }
    if (baseUrl == null) {
      throw const X6AuthException('服务端未返回网关地址。');
    }
    return X6Bootstrap(
      apiKey: apiKey,
      baseUrl: x6RequireGatewayBaseUrl(baseUrl),
      models: x6ModelList(data['models']),
      keyId: _str(data['key_id']),
      keyName: _str(data['key_name']),
      keyCreated: data['key_created'] == true,
      deviceId: _str(data['device_id']),
      user: X6UserSnapshot.fromJson(data['user']),
    );
  }

  /// `GET /api/v1/client/models?device_id=…`.
  Future<X6ModelsRefresh> clientModels({
    required String accessToken,
    required String deviceId,
  }) async {
    final url = Uri.parse(
      '$apiBase/client/models',
    ).replace(queryParameters: {'device_id': deviceId});
    final response = await _get(url, bearer: accessToken);
    final data = x6UnwrapEnvelope(response);
    final baseUrl = _str(data['base_url']);
    return X6ModelsRefresh(
      baseUrl: baseUrl == null
          ? ''
          : x6RequireGatewayBaseUrl(baseUrl),
      models: x6ModelList(data['models']),
      keyId: _str(data['key_id']),
      user: X6UserSnapshot.fromJson(data['user']),
    );
  }

  /// `POST /api/v1/client/logout`.
  Future<void> clientLogout({
    required String accessToken,
    required String deviceId,
    bool revokeKey = true,
  }) async {
    final response = await _post(
      Uri.parse('$apiBase/client/logout'),
      {'device_id': deviceId, 'revoke_key': revokeKey},
      bearer: accessToken,
    );
    x6UnwrapEnvelope(response);
  }

  /// `POST /api/v1/auth/logout`.
  Future<void> authLogout(String refreshToken) async {
    final response = await _post(Uri.parse('$apiBase/auth/logout'), {
      'refresh_token': refreshToken,
    });
    x6UnwrapEnvelope(response);
  }

  /// Gateway `GET {base_url}/models` with the device key. Used only as a
  /// fallback; catalog import prefers bootstrap / client/models.
  Future<List<Map<String, Object?>>> listModels(
    String apiKey, {
    required String baseUrl,
  }) async {
    final gateway = x6RequireGatewayBaseUrl(baseUrl);
    final response = await _client
        .get(
          Uri.parse('$gateway/models'),
          headers: {
            'Authorization': 'Bearer $apiKey',
            'Accept': 'application/json',
            'Accept-Language': 'zh-CN',
            'User-Agent': _userAgent,
          },
        )
        .timeout(timeout);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw X6AuthException(
        'API Key 无效或已过期，请重新登录 X6。',
        status: response.statusCode,
        code: 'INVALID_API_KEY',
      );
    }
    if (response.statusCode != 200) {
      throw X6AuthException(
        '无法获取模型列表（HTTP ${response.statusCode}）。',
        status: response.statusCode,
      );
    }
    final body = x6DecodeJson(response);
    final data = body is Map ? body['data'] : null;
    return x6ModelList(data);
  }
}
