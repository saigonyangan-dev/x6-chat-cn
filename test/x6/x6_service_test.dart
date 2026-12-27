import 'dart:convert';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/x6/x6_account.dart';
import 'package:Kelivo/x6/x6_auth.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/business_test_harness.dart';

class _NoNetworkRules extends X6RulesStore {
  @override
  Future<X6RulesDoc?> loadOffline() async => null;
  @override
  Future<X6RulesDoc?> refresh() async => null;
}

http.Response _ok(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode({'code': 0, 'message': 'success', 'data': data})),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('first launch seeds no upstream providers', () async {
    final harness = await createBusinessTestHarness();
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;
    addTearDown(settings.dispose);
    expect(settings.providerConfigs.keys, isNot(contains('KelivoIN')));
    expect(settings.providerConfigs.keys, isNot(contains('Sean AI')));
    expect(X6Service.hasProvider(settings), isFalse);
  });

  test('first launch persists a device id', () async {
    final store = X6MemoryAccountStore();
    final service = X6Service(
      store: store,
      client: X6AuthClient(
        client: MockClient((_) async => http.Response('no', 404)),
      ),
      rules: _NoNetworkRules(),
    );
    await service.load();
    expect(store.value!.deviceId, isNotEmpty);
    final again = store.value!.deviceId;
    await service.load();
    expect(store.value!.deviceId, again);
  });

  test(
    'sms login → bootstrap → X6 provider uses returned base_url and models',
    () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);

      final calls = <String>[];
      final mock = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        switch (req.url.path) {
          case '/api/v1/auth/sms/login':
            return _ok({
              'access_token': 'A',
              'refresh_token': 'R',
              'expires_in': 900,
              'user': {'phone_masked': '138****8000', 'balance': 1},
            });
          case '/api/v1/client/bootstrap':
            final body = jsonDecode(req.body) as Map;
            expect(body['client'], 'x6-chat-cn');
            expect(req.headers['Authorization'] ?? req.headers['authorization'], 'Bearer A');
            return _ok({
              'api_key': 'sk-device',
              'base_url': 'https://x6.huibuluo.com/v1',
              'models': [
                {'id': 'zhipu/glm-5.4-discount'},
                {'id': 'deepseek/deepseek-flash-discount'},
                {'id': 'anthropic/claude-sonnet-5-5-discount'},
              ],
              'user': {
                'display': '138****8000',
                'phone_masked': '138****8000',
                'balance': 12.5,
                'currency': 'USD',
                'subscription': {
                  'plan': '积分月卡 · 标准',
                  'monthly_remaining_usd': 25.8,
                },
              },
            });
        }
        return http.Response('not found ${req.url.path}', 404);
      });
      final store = X6MemoryAccountStore();
      final service = X6Service(
        store: store,
        client: X6AuthClient(client: mock, siteOrigin: 'https://x6.huibuluo.com'),
        rules: _NoNetworkRules(),
      );

      final outcome = await service.loginSms(
        settings,
        phone: '13800138000',
        code: '482913',
      );
      expect(outcome.requires2fa, isFalse);
      expect(calls, [
        'POST /api/v1/auth/sms/login',
        'POST /api/v1/client/bootstrap',
      ]);

      final cfg = settings.providerConfigs[x6ProviderKey]!;
      expect(cfg.apiKey, 'sk-device');
      expect(cfg.baseUrl, 'https://x6.huibuluo.com/v1');
      expect(cfg.models, [
        'zhipu/glm-5.4-discount',
        'deepseek/deepseek-flash-discount',
        'anthropic/claude-sonnet-5-5-discount',
      ]);
      expect(settings.currentModelProvider, x6ProviderKey);
      expect(X6Service.hasProvider(settings), isTrue);
      expect(store.value!.refreshToken, 'R');
      expect(store.value!.apiKey, 'sk-device');
      expect(store.value!.accountLabel, '138****8000');
      expect(store.value!.balance, 12.5);
      expect(store.value!.planName, '积分月卡 · 标准');

      await service.logout(settings);
      expect(X6Service.hasProvider(settings), isFalse);
      expect(settings.providerConfigs[x6ProviderKey]!.enabled, isFalse);
      expect(store.value!.connected, isFalse);
      expect(store.value!.deviceId, isNotEmpty, reason: 'device id is kept');
      expect(store.value!.apiKey, isEmpty);
      expect(store.value!.refreshToken, isEmpty);
    },
  );
}
