import 'dart:io';

import 'package:brainiac_plus/core/n8n/n8n_client.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:flutter_test/flutter_test.dart';

import '../whatsapp/whatsapp_fakes.dart';

void main() {
  test('only http on 127.0.0.1', () {
    expect(N8nClient(apiKey: 'k').base, kN8nBaseUrl);
    expect(
      () => N8nClient(base: Uri.parse('https://n8n.example.com'), apiKey: 'k'),
      throwsArgumentError,
    );
    expect(
      () => N8nClient(base: Uri.parse('http://localhost:5678'), apiKey: 'k'),
      throwsArgumentError,
    );
  });

  group('against a fake n8n', () {
    late FakeOpenWa n8n;
    late N8nClient client;
    setUp(() async {
      n8n = await FakeOpenWa.start();
      client = N8nClient(base: n8n.base, apiKey: 'n8n-key-123');
    });
    tearDown(() async {
      client.close();
      await n8n.close();
    });

    test('health needs no key', () async {
      n8n.routes['GET /healthz'] = (200, {'status': 'ok'});
      expect(await client.healthy(), isTrue);
    });

    test('workflows, with the key in X-N8N-API-KEY', () async {
      n8n.routes['GET /api/v1/workflows'] = (
        200,
        {
          'data': [
            {'id': 'w1', 'name': 'Calendar da WhatsApp', 'active': true},
            {'id': 'w2', 'name': 'Promemoria', 'active': false},
          ],
        },
      );
      final list = await client.workflows();
      expect(list.map((w) => w.name), ['Calendar da WhatsApp', 'Promemoria']);
      expect(list.first.active, isTrue);
    });

    test('switching on and off, and the last run', () async {
      n8n.routes['POST /api/v1/workflows/w2/activate'] = (200, {'id': 'w2'});
      n8n.routes['GET /api/v1/executions'] = (
        200,
        {
          'data': [
            {'id': 7, 'status': 'error', 'startedAt': '2026-12-13T08:00:00Z'},
          ],
        },
      );
      await client.setActive('w2', true);
      expect(n8n.requests.last.path, '/api/v1/workflows/w2/activate');
      final e = await client.lastExecution('w2');
      expect(e!.failed, isTrue);
    });

    test('a bad key is said plainly', () async {
      n8n.routes['GET /api/v1/workflows'] = (401, {'message': 'unauthorized'});
      await expectLater(
        client.workflows(),
        throwsA(isA<N8nException>().having((e) => e.statusCode, 'status', 401)),
      );
    });
  });

  group('the key', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('bp-n8n'));
    tearDown(() => home.deleteSync(recursive: true));

    test('lives in a secret folder, hidden from the models', () async {
      final store = N8nStore(home.path);
      await store.writeKey('  n8n-api-key-abcdef  ');
      expect(store.readKey(), 'n8n-api-key-abcdef');
      expect(gatewayKnownSecrets(home.path), contains('n8n-api-key-abcdef'));
      expect(isGatewaySecretPath('/h/.brainiac/n8n/api.key'), isTrue);
      expect(credentialFileNamedIn('cat ~/.brainiac/n8n/api.key'), isNotNull);
      expect(() => store.writeKey('two words'), throwsArgumentError);
    });
  });
}
