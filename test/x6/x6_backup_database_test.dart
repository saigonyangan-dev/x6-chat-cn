// The SQLite half of a backup: the snapshot's provider_rows must not carry
// the X6 device key (审计 j). The settings-JSON half is in
// x6_hardening_test.dart.
import 'dart:convert';

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/backup_portability.dart';
import 'package:Kelivo/core/database/business_data.dart';
import 'package:Kelivo/core/database/business_repository.dart';
import 'package:Kelivo/core/services/backup/data_sync.dart';
import 'package:Kelivo/x6/x6_backup.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _provider(
  String id,
  String baseUrl, {
  String apiKey = 'sk-secret',
}) => {
  'id': id,
  'enabled': true,
  'name': id,
  'apiKey': apiKey,
  'baseUrl': baseUrl,
  'multiKeyEnabled': true,
  'apiKeys': [
    {'id': 'k1', 'key': 'sk-multi-secret', 'isEnabled': true},
  ],
};

void main() {
  late AppDatabase database;
  late BusinessRepository repository;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    repository = BusinessRepository(database);
    var order = 0;
    for (final entry in {
      x6ProviderKey: _provider(x6ProviderKey, 'https://api.example.invalid/v1'),
      'X6 copy': _provider('X6 copy', 'https://api.x6.ai/v1'),
      'OpenAI': _provider('OpenAI', 'https://api.openai.com/v1'),
    }.entries) {
      await repository.upsertEntity(
        BusinessEntityKind.provider,
        BusinessEntityValue(
          id: entry.key,
          sortOrder: order++,
          payload: jsonEncode(entry.value),
        ),
      );
    }
  });

  tearDown(() => database.close());

  Future<Map<String, Map<String, dynamic>>> providerRows() async {
    final rows = await database
        .customSelect('SELECT provider_key, payload FROM provider_rows')
        .get();
    return {
      for (final r in rows)
        r.read<String>('provider_key'):
            jsonDecode(r.read<String>('payload')) as Map<String, dynamic>,
    };
  }

  test('sanitizeDatabase clears X6 apiKey/apiKeys in provider_rows', () async {
    expect(x6Build, isTrue);
    await BackupPortability.sanitizeDatabase(database);
    final rows = await providerRows();
    for (final key in [x6ProviderKey, 'X6 copy']) {
      expect(rows[key]!['apiKey'], '', reason: key);
      expect(rows[key]!['apiKeys'], isNull, reason: key);
      expect(rows[key]!['multiKeyEnabled'], isFalse, reason: key);
    }
    // Other providers keep their keys (upstream backup behaviour).
    expect(rows['OpenAI']!['apiKey'], 'sk-secret');
    expect(rows['OpenAI']!['apiKeys'], isNotEmpty);
    // No trace of the X6 secrets anywhere in the snapshot's provider rows.
    final raw = await database
        .customSelect('SELECT payload FROM provider_rows')
        .get();
    final x6Payloads = raw
        .map((r) => r.read<String>('payload'))
        .where((p) => p.contains('x6'));
    for (final p in x6Payloads) {
      expect(p, isNot(contains('sk-secret')));
      expect(p, isNot(contains('sk-multi-secret')));
    }
  });

  test('settings export from the database also drops the X6 key', () async {
    final exported = await DataSync.exportBusinessSettingsFrom(repository);
    final settings = jsonDecode(exported.settingsJson) as Map<String, dynamic>;
    final providers =
        jsonDecode(settings[x6ProviderConfigsSettingsKey] as String) as Map;
    expect(providers[x6ProviderKey]['apiKey'], '');
    expect(providers['X6 copy']['apiKey'], '');
    expect(providers['OpenAI']['apiKey'], 'sk-secret');
  });

  test('x6IsX6ProviderEntry matches by id, x6.ai, or domestic host', () {
    expect(x6IsX6ProviderEntry(x6ProviderKey, {}), isTrue);
    expect(x6IsX6ProviderEntry('a', {'baseUrl': 'https://x6.ai/v1'}), isTrue);
    expect(
      x6IsX6ProviderEntry('a', {'baseUrl': 'https://cn.api.x6.ai/v1'}),
      isTrue,
    );
    expect(
      x6IsX6ProviderEntry('a', {'baseUrl': 'https://x6.huibuluo.com/v1'}),
      isTrue,
    );
    expect(
      x6IsX6ProviderEntry('a', {'baseUrl': 'https://api.openai.com/v1'}),
      isFalse,
    );
    expect(x6StripProviderPayload('a', 'not json'), isNull);
  });

  test('backup settings drop session secrets as well as the provider key', () {
    final settings = <String, dynamic>{
      'provider_configs_v1': jsonEncode({
        x6ProviderKey: {'id': x6ProviderKey, 'apiKey': 'sk-device'},
      }),
      'x6chat.account.v1':
          '{"refreshToken":"rt-secret","apiKey":"sk-device","accessToken":"at"}',
      'x6.refresh_token': 'rt-secret',
    };
    x6StripBackupSecrets(settings);
    expect(settings.containsKey('x6chat.account.v1'), isFalse);
    expect(settings.containsKey('x6.refresh_token'), isFalse);
    expect(jsonEncode(settings), isNot(contains('sk-device')));
    expect(jsonEncode(settings), isNot(contains('rt-secret')));
  }, skip: x6Build ? false : 'X6 build only');
}
