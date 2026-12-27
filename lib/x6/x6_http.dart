/// Domestic X6 HTTP conventions: fixed User-Agent, `Accept-Language: zh-CN`,
/// and a cookie jar so the HttpOnly `x6h` cookie from `/x6h/verify` is sent
/// with `/api/v1/auth/sms/send`.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'x6_flags.dart';

/// Fixed User-Agent for every domestic API call. Session binding on the
/// server keys off IP + UA, so this string must stay stable across a login.
String x6UserAgent({String? platform}) {
  final os = platform ?? _platformLabel();
  return '$x6ClientId/$x6ClientVersion ($os)';
}

String _platformLabel() {
  if (kIsWeb) return 'Web';
  try {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    return Platform.operatingSystem;
  } catch (_) {
    return 'Android';
  }
}

/// Headers every domestic request carries, plus optional extras.
Map<String, String> x6DomesticHeaders({
  String? bearer,
  String? cookie,
  String? userAgent,
  bool jsonBody = false,
}) => {
  'Accept': 'application/json',
  'Accept-Language': 'zh-CN',
  'User-Agent': userAgent ?? x6UserAgent(),
  if (jsonBody) 'Content-Type': 'application/json; charset=utf-8',
  if (bearer != null && bearer.isNotEmpty) 'Authorization': 'Bearer $bearer',
  if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
};

/// One stored cookie (name, value, optional expiry).
class X6Cookie {
  const X6Cookie({required this.name, required this.value, this.expiresAt});

  final String name;
  final String value;
  final DateTime? expiresAt;

  bool expired(DateTime now) =>
      expiresAt != null && !now.isBefore(expiresAt!);
}

/// In-memory cookie jar keyed by host. Enough for the `x6h` pass cookie.
class X6CookieJar {
  final Map<String, Map<String, X6Cookie>> _byHost = {};

  /// Parse `Set-Cookie` header(s) from [headers] for [uri]'s host.
  void storeFromResponse(Uri uri, Map<String, String> headers, {DateTime? now}) {
    final raw = headers['set-cookie'] ?? headers['Set-Cookie'];
    if (raw == null || raw.isEmpty) return;
    for (final part in _splitSetCookie(raw)) {
      final cookie = parseSetCookie(part, now: now ?? DateTime.now());
      if (cookie == null) continue;
      final host = uri.host.toLowerCase();
      final bucket = _byHost.putIfAbsent(host, () => {});
      if (cookie.value.isEmpty ||
          (cookie.expiresAt != null &&
              !cookie.expiresAt!.isAfter(now ?? DateTime.now()))) {
        bucket.remove(cookie.name);
      } else {
        bucket[cookie.name] = cookie;
      }
    }
  }

  /// `Cookie` request header for [uri], or null when nothing applies.
  String? cookieHeader(Uri uri, {DateTime? now}) {
    final bucket = _byHost[uri.host.toLowerCase()];
    if (bucket == null || bucket.isEmpty) return null;
    final t = now ?? DateTime.now();
    final parts = <String>[];
    final stale = <String>[];
    for (final c in bucket.values) {
      if (c.expired(t)) {
        stale.add(c.name);
      } else {
        parts.add('${c.name}=${c.value}');
      }
    }
    for (final name in stale) {
      bucket.remove(name);
    }
    return parts.isEmpty ? null : parts.join('; ');
  }

  /// The `x6h` pass cookie for [host], if still stored.
  String? x6h(String host, {DateTime? now}) {
    final c = _byHost[host.toLowerCase()]?['x6h'];
    if (c == null || c.expired(now ?? DateTime.now())) return null;
    return c.value;
  }

  bool hasX6h(String host, {DateTime? now}) => x6h(host, now: now) != null;

  void clear() => _byHost.clear();

  void clearHost(String host) => _byHost.remove(host.toLowerCase());
}

/// Parse one `Set-Cookie` value. Returns null when there is no `name=value`.
X6Cookie? parseSetCookie(String raw, {required DateTime now}) {
  final pieces = raw.split(';');
  if (pieces.isEmpty) return null;
  final nv = pieces.first.trim();
  final eq = nv.indexOf('=');
  if (eq <= 0) return null;
  final name = nv.substring(0, eq).trim();
  final value = nv.substring(eq + 1).trim();
  if (name.isEmpty) return null;
  DateTime? expiresAt;
  for (final attr in pieces.skip(1)) {
    final a = attr.trim();
    final lower = a.toLowerCase();
    if (lower.startsWith('max-age=')) {
      final seconds = int.tryParse(a.substring(8).trim());
      if (seconds != null) {
        expiresAt = now.add(Duration(seconds: seconds));
      }
    } else if (lower.startsWith('expires=')) {
      expiresAt = _parseHttpDate(a.substring(8).trim()) ?? expiresAt;
    }
  }
  return X6Cookie(name: name, value: value, expiresAt: expiresAt);
}

/// Split a possibly comma-joined `Set-Cookie` header without breaking
/// `Expires=Wed, 21 Oct 2015 07:28:00 GMT`.
List<String> _splitSetCookie(String raw) {
  final out = <String>[];
  final buf = StringBuffer();
  var i = 0;
  while (i < raw.length) {
    if (raw[i] == ',') {
      final rest = raw.substring(i + 1).trimLeft();
      // A new cookie starts with `token=` and is not a weekday in Expires.
      if (RegExp(r'^[A-Za-z0-9!#$%&+\-.^_`|~]+=').hasMatch(rest) &&
          !_looksLikeHttpDateContinuation(buf.toString())) {
        final piece = buf.toString().trim();
        if (piece.isNotEmpty) out.add(piece);
        buf.clear();
        i++;
        continue;
      }
    }
    buf.write(raw[i]);
    i++;
  }
  final last = buf.toString().trim();
  if (last.isNotEmpty) out.add(last);
  return out;
}

bool _looksLikeHttpDateContinuation(String soFar) {
  final lower = soFar.toLowerCase();
  final idx = lower.lastIndexOf('expires=');
  if (idx < 0) return false;
  // Still inside the Expires attribute if no `;` followed it.
  return !soFar.substring(idx).contains(';');
}

DateTime? _parseHttpDate(String raw) {
  try {
    return DateTime.parse(raw).toUtc();
  } catch (_) {}
  // RFC 1123: Wed, 21 Oct 2015 07:28:00 GMT
  const months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  final m = RegExp(
    r'^[A-Za-z]{3}, (\d{1,2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
  ).firstMatch(raw.trim());
  if (m == null) return null;
  final month = months[m.group(2)!.toLowerCase()];
  if (month == null) return null;
  return DateTime.utc(
    int.parse(m.group(3)!),
    month,
    int.parse(m.group(1)!),
    int.parse(m.group(4)!),
    int.parse(m.group(5)!),
    int.parse(m.group(6)!),
  );
}

/// [http.Client] wrapper that stamps domestic headers and runs the cookie jar.
class X6CookieClient extends http.BaseClient {
  X6CookieClient({
    http.Client? inner,
    X6CookieJar? jar,
    String? userAgent,
  }) : _inner = inner ?? http.Client(),
       jar = jar ?? X6CookieJar(),
       userAgent = userAgent ?? x6UserAgent();

  final http.Client _inner;
  final X6CookieJar jar;
  final String userAgent;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    request.headers.putIfAbsent('Accept', () => 'application/json');
    request.headers['Accept-Language'] = 'zh-CN';
    request.headers['User-Agent'] = userAgent;
    final cookie = jar.cookieHeader(request.url);
    if (cookie != null) {
      request.headers['Cookie'] = cookie;
    }
    final response = await _inner.send(request);
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null) {
      jar.storeFromResponse(request.url, {'set-cookie': setCookie});
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
