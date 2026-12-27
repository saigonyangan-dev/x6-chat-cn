/// Domestic X6 site configuration.
///
/// Production talks to `https://x6.huibuluo.com`. Staging / local builds
/// override the origin with `--dart-define=X6_CN_SITE_URL=...`. The model
/// gateway `base_url` is never derived here: it comes from bootstrap.
library;

/// A build-time or bootstrap X6 address that cannot be used.
class X6ConfigException implements Exception {
  const X6ConfigException(this.message);

  final String message;

  @override
  String toString() => 'X6ConfigException: $message';
}

/// Default production origin of the domestic site.
const String x6CnDefaultSiteUrl = 'https://x6.huibuluo.com';

/// Build-time site origin (`--dart-define=X6_CN_SITE_URL=...`).
const String x6CnSiteUrlDefine = String.fromEnvironment(
  'X6_CN_SITE_URL',
  defaultValue: x6CnDefaultSiteUrl,
);

/// Whether [host] is a loopback name allowed to use plain `http` in tests.
bool x6IsLoopbackHost(String host) {
  final h = host.toLowerCase();
  return h == '127.0.0.1' || h == 'localhost';
}

/// [value] when it is a usable domestic site or gateway URL: non-empty,
/// `https` with a host, or `http` on `127.0.0.1` / `localhost` for local
/// tests. Trailing slashes are stripped. Throws [X6ConfigException]
/// otherwise. The message names which address and why, never a secret.
String x6RequireSiteUrl(String value, String what) {
  final v = value.trim();
  if (v.isEmpty) {
    throw X6ConfigException('X6 $what不可用：地址为空。');
  }
  final uri = Uri.tryParse(v);
  if (uri == null || uri.host.isEmpty) {
    throw X6ConfigException('X6 $what必须是 https 地址，已拒绝使用。');
  }
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  if (scheme == 'https') {
    return _trim(v);
  }
  if (scheme == 'http' && x6IsLoopbackHost(host)) {
    return _trim(v);
  }
  throw X6ConfigException('X6 $what必须是 https 地址，已拒绝使用。');
}

/// Alias kept for call sites that still say "https".
String x6RequireHttps(String value, String what) => x6RequireSiteUrl(value, what);

/// The bootstrap `base_url` after the same scheme rules as the site origin.
String x6RequireGatewayBaseUrl(String value) =>
    x6RequireSiteUrl(value, '网关地址');

/// Domestic site origin (no trailing slash).
String x6CnSiteOrigin([String? override]) =>
    x6RequireSiteUrl(override ?? x6CnSiteUrlDefine, '站点地址');

/// `{site}/api/v1`.
String x6CnApiBase([String? site]) => '${x6CnSiteOrigin(site)}/api/v1';

String _trim(String s) => s.replaceFirst(RegExp(r'/+$'), '');

/// Compatibility shim: the domestic edition has a single site, not a
/// 国内/全球 line picker. [origin] is the site, not the model gateway.
class X6Line {
  const X6Line({this.id = 'cn', this.label = '国内'});

  final String id;
  final String label;

  /// Domestic site origin. Throws [X6ConfigException] when unusable.
  String get origin => x6CnSiteOrigin();
}

const x6LineCn = X6Line();

const x6Lines = [x6LineCn];

/// Always the domestic site; [id] is ignored.
X6Line x6LineById(String? id) => x6LineCn;
