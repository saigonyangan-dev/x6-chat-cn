// Domestic site / gateway URLs must be https (loopback http allowed for
// local tests). Native compaction on a Gemini-routed X6 model goes back to /v1.
import 'package:Kelivo/core/services/api/native_compaction_context.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:Kelivo/x6/x6_login_page.dart';
import 'package:Kelivo/x6/x6_protocol.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_rules_apply.dart';
import 'package:Kelivo/x6/x6_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('X6 addresses', () {
    test('http origin is refused, https accepted', () {
      expect(
        () => x6RequireSiteUrl('http://api.example.invalid', '站点地址'),
        throwsA(isA<X6ConfigException>()),
      );
      expect(
        x6RequireSiteUrl('https://x6.huibuluo.com', '站点地址'),
        'https://x6.huibuluo.com',
      );
      expect(x6CnSiteOrigin(), 'https://x6.huibuluo.com');
    });

    test('loopback http is allowed for local tests', () {
      expect(
        x6RequireSiteUrl('http://127.0.0.1:8080', '站点地址'),
        'http://127.0.0.1:8080',
      );
      expect(
        x6RequireSiteUrl('http://localhost:3000/', '站点地址'),
        'http://localhost:3000',
      );
    });

    test('bootstrap base_url uses the same scheme rules', () {
      expect(
        x6RequireGatewayBaseUrl('https://test.huibuluo.com/v1'),
        'https://test.huibuluo.com/v1',
      );
      expect(
        () => x6RequireGatewayBaseUrl('http://evil.example/v1'),
        throwsA(isA<X6ConfigException>()),
      );
    });

    test('empty origin gives a clear error', () {
      Object? error;
      try {
        x6RequireSiteUrl('', '站点地址');
      } catch (e) {
        error = e;
      }
      expect(error, isA<X6ConfigException>());
      final message = (error! as X6ConfigException).message;
      expect(message, contains('为空'));
      expect(x6LoginErrorText(error), message);
    });

    test('rules URLs: only https kept; x6.ai dropped; unusable config explained', () {
      expect(
        x6RulesEndpointsOf(
          'http://a.example.invalid/r.json, https://b.example.invalid/r.json,,ftp://c/r,https://x6.ai/r.json',
        ),
        ['https://b.example.invalid/r.json'],
      );
      expect(x6RulesConfigErrorOf('', const []), isNull);
      expect(
        x6RulesConfigErrorOf('https://b.example.invalid/r.json', const [
          'https://b.example.invalid/r.json',
        ]),
        isNull,
      );
      expect(x6RulesConfigErrorOf('x6s1:AAA', const []), contains('解密失败'));
      expect(
        x6RulesConfigErrorOf('http://a.example.invalid/r.json', const []),
        contains('https'),
      );
    });
  });

  test('native compaction on a Gemini-routed X6 model uses /v1', () {
    final cfg = x6ProviderWithKey(
      apiKey: 'k',
      baseUrl: 'https://x6.huibuluo.com/v1',
    );
    final gemini = x6ConfigForProtocol(cfg, X6Protocol.gemini);
    expect(gemini.baseUrl, 'https://x6.huibuluo.com/v1beta');
    final native = nativeResponsesConfig(gemini);
    expect(native.baseUrl, 'https://x6.huibuluo.com/v1');
    expect(native.useResponseApi, isTrue);
    expect(
      nativeResponsesEndpoint(gemini).toString(),
      'https://x6.huibuluo.com/v1/responses',
    );
  });
}
