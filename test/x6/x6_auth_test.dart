// Domestic auth client: captcha cookie jar, SMS / email / 2FA, bootstrap,
// error and rate-limit parsing, HTTPS is covered in x6_build3_test.
import 'dart:convert';

import 'package:Kelivo/x6/x6_auth.dart';
import 'package:Kelivo/x6/x6_captcha.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _ok(Object data) =>
    _json({'code': 0, 'message': 'success', 'data': data}, 200);

http.Response _biz(
  int status,
  String message, {
  String? reason,
  Map<String, String>? metadata,
}) => _json({
  'code': status,
  'message': message,
  'reason': ?reason,
  'metadata': ?metadata,
}, status);

void main() {
  const site = 'https://x6.huibuluo.com';

  test('GoCaptcha coordinate mapping uses the 300×220 space', () {
    final mid = x6MapCaptchaTap(
      tapX: 150,
      tapY: 110,
      displayWidth: 300,
      displayHeight: 220,
    );
    expect(mid, (x: 150, y: 110));
    final scaled = x6MapCaptchaTap(
      tapX: 75,
      tapY: 55,
      displayWidth: 150,
      displayHeight: 110,
    );
    expect(scaled, (x: 150, y: 110));
    expect(x6CaptchaDots([(x: 52, y: 131), (x: 188, y: 64)]), [
      52,
      131,
      188,
      64,
    ]);
  });

  test('captcha verify stores x6h and sms/send sends the cookie', () async {
    final seen = <String, String?>{};
    final jar = X6CookieJar();
    final client = X6AuthClient(
      cookieJar: jar,
      siteOrigin: site,
      client: MockClient((req) async {
        seen[req.url.path] = req.headers['Cookie'] ?? req.headers['cookie'];
        expect(req.headers['User-Agent'] ?? req.headers['user-agent'], contains(x6ClientId));
        expect(
          req.headers['Accept-Language'] ?? req.headers['accept-language'],
          'zh-CN',
        );
        if (req.url.path == '/x6h/challenge') {
          return _json({
            'key': 'abc',
            'image': 'data:image/jpeg;base64,QQ==',
            'thumb': 'data:image/png;base64,Qg==',
            'n': 3,
          }, 200);
        }
        if (req.url.path == '/x6h/verify') {
          expect(jsonDecode(req.body), {
            'key': 'abc',
            'dots': [52, 131, 188, 64, 240, 170],
          });
          return http.Response.bytes(
            utf8.encode(jsonEncode({'ok': true})),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'set-cookie':
                  'x6h=pass.1.hmac; Path=/; Max-Age=900; HttpOnly; Secure; SameSite=Lax',
            },
          );
        }
        if (req.url.path == '/api/v1/auth/sms/send') {
          return _ok({'message': '验证码已发送', 'countdown': 60});
        }
        return http.Response('not found', 404);
      }),
    );

    final challenge = await client.captchaChallenge();
    expect(challenge.n, 3);
    await client.captchaVerify(
      key: challenge.key,
      dots: [52, 131, 188, 64, 240, 170],
    );
    expect(jar.hasX6h('x6.huibuluo.com'), isTrue);
    final wait = await client.sendSms('13800138000');
    expect(wait, 60);
    expect(seen['/api/v1/auth/sms/send'], contains('x6h=pass.1.hmac'));
  });

  test('sms login returns tokens; new phone has no invite field', () async {
    late Map body;
    final client = X6AuthClient(
      siteOrigin: site,
      client: MockClient((req) async {
        expect(req.url.path, '/api/v1/auth/sms/login');
        body = jsonDecode(req.body) as Map;
        return _ok({
          'access_token': 'A',
          'refresh_token': 'R',
          'expires_in': 86400,
          'user': {
            'id': 1,
            'phone_masked': '138****8000',
            'email': '13800138000@phone.x6.local',
            'balance': 0,
          },
        });
      }),
    );
    final outcome = await client.loginSms(phone: '13800138000', code: '482913');
    expect(body.containsKey('invitation_code'), isFalse);
    expect(body.containsKey('promo_code'), isFalse);
    expect(outcome.requires2fa, isFalse);
    expect(outcome.tokens!.accessToken, 'A');
    expect(outcome.user!.accountLabel, '138****8000');
  });

  test('email login and 2FA branch', () async {
    var step = 0;
    final client = X6AuthClient(
      siteOrigin: site,
      client: MockClient((req) async {
        if (req.url.path == '/api/v1/auth/login') {
          step++;
          return _ok({
            'requires_2fa': true,
            'temp_token': 'tmp',
            'user_email_masked': 'u***@example.com',
          });
        }
        if (req.url.path == '/api/v1/auth/login/2fa') {
          step++;
          expect(jsonDecode(req.body), {
            'temp_token': 'tmp',
            'totp_code': '123456',
          });
          return _ok({
            'access_token': 'A2',
            'refresh_token': 'R2',
            'expires_in': 100,
          });
        }
        return http.Response('no', 404);
      }),
    );
    final first = await client.loginEmail(
      email: 'user@example.com',
      password: 'secret',
    );
    expect(first.requires2fa, isTrue);
    expect(first.tempToken, 'tmp');
    final second = await client.login2fa(tempToken: 'tmp', totpCode: '123456');
    expect(second.tokens!.refreshToken, 'R2');
    expect(step, 2);
  });

  test('bootstrap keeps model ids verbatim and validates base_url', () async {
    final client = X6AuthClient(
      siteOrigin: site,
      client: MockClient((req) async {
        expect(req.url.path, '/api/v1/client/bootstrap');
        expect(req.headers['Authorization'] ?? req.headers['authorization'], 'Bearer A');
        final body = jsonDecode(req.body) as Map;
        expect(body['client'], 'x6-chat-cn');
        expect(body['device_id'], 'dev-1');
        return _ok({
          'api_key': 'sk-device',
          'base_url': 'https://x6.huibuluo.com/v1',
          'models': [
            {'id': 'zhipu/glm-5.4-discount', 'vendor': 'zhipu'},
          ],
          'user': {'balance': 12.5, 'currency': 'USD', 'display': '138****8000'},
        });
      }),
    );
    final boot = await client.bootstrap(
      accessToken: 'A',
      deviceId: 'dev-1',
      deviceName: 'phone',
    );
    expect(boot.apiKey, 'sk-device');
    expect(boot.baseUrl, 'https://x6.huibuluo.com/v1');
    expect(boot.models.single['id'], 'zhipu/glm-5.4-discount');
    expect(boot.user!.balance, 12.5);
  });

  test('bootstrap refuses a non-https gateway', () async {
    final client = X6AuthClient(
      siteOrigin: site,
      client: MockClient(
        (req) async => _ok({
          'api_key': 'sk',
          'base_url': 'http://evil.example/v1',
          'models': [],
        }),
      ),
    );
    expect(
      () => client.bootstrap(
        accessToken: 'A',
        deviceId: 'dev-1',
        deviceName: 'n',
      ),
      throwsA(anything),
    );
  });

  test('business / middleware / captcha / rate-limit errors parse', () {
    final biz = x6ParseError(_biz(400, '验证码错误或已过期', reason: 'SMS_CODE_INVALID'));
    expect(biz.reason, 'SMS_CODE_INVALID');
    expect(biz.message, '验证码错误或已过期');

    final expired = x6ParseError(
      _json({'code': 'TOKEN_EXPIRED', 'message': 'Token has expired'}, 401),
    );
    expect(expired.tokenExpired, isTrue);
    expect(expired.reason, isNull);

    final captcha = x6ParseError(
      _json({'code': 403, 'message': '请先完成人机验证'}, 403),
    );
    expect(captcha.captchaRequired, isTrue);

    final ipLimit = x6ParseError(
      http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'error': 'rate limit exceeded',
            'message': 'Too many requests, please try again later',
          }),
        ),
        429,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'retry-after': '12',
        },
      ),
    );
    expect(ipLimit.rateLimited, isTrue);
    expect(ipLimit.retryAfter, 12);

    final panel = x6ParseError(
      _json({
        'code': 'RATE_LIMITED',
        'message': 'Too many requests, please slow down and try again later',
      }, 429),
    );
    expect(panel.code, 'RATE_LIMITED');
    expect(panel.rateLimited, isTrue);
  });

  test('public settings adapt sms and backend mode', () async {
    final client = X6AuthClient(
      siteOrigin: site,
      client: MockClient(
        (req) async => _ok({
          'sms_enabled': false,
          'backend_mode_enabled': true,
          'site_name': 'X6',
        }),
      ),
    );
    final s = await client.publicSettings();
    expect(s.smsEnabled, isFalse);
    expect(s.backendModeEnabled, isTrue);
    expect(s.siteName, 'X6');
  });
}
