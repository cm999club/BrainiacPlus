/// Cloud engine, live check (spec 2026-11-20-cloud-engine-keys): the real
/// Anthropic API with the person's own key, through the app's own bridge
/// (`CloudBridgeAdapter` under `OllamaService`, as a cloud project's chat).
///
/// It spends Console credit: run it only with the person's ok. Skipped
/// unless `CLOUD_LIVE=1`, so the normal suite ignores it:
///
///   CLOUD_LIVE=1 CLOUD_LIVE_PROJECT=/path/to/project \
///     flutter test test/live/cloud_engine_live_check_test.dart
///
/// `CLOUD_LIVE_SERVICE=openai|gemini|openrouter|meta` checks another service
/// (default `anthropic`). The key comes from the project's `.env` (the
/// service's variable) and is never printed. The model is the service's
/// cheapest; the spend goes to a temporary ledger, and the whole check
/// must cost less than one cent.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore: avoid_print
void _log(String line) => print('CLOUD-LIVE $line');

void main() {
  final live = Platform.environment['CLOUD_LIVE'] == '1';
  final projectPath = Platform.environment['CLOUD_LIVE_PROJECT'] ?? '';
  final Object skip = !live
      ? 'CLOUD_LIVE=1 to run: it spends Console credit'
      : projectPath.isEmpty
      ? 'CLOUD_LIVE_PROJECT=<a project with the service key in its .env>'
      : false;

  final service = Platform.environment['CLOUD_LIVE_SERVICE'] ?? 'anthropic';
  final provider = CloudProviders.all.firstWhere(
    (p) => p.id.name == service,
    orElse: () => CloudProviders.anthropic,
  );
  // The cheapest model of each service.
  final model = switch (provider.id) {
    CloudProviderId.anthropic => 'claude-haiku-5-5',
    CloudProviderId.openai => 'gpt-6-luna',
    CloudProviderId.gemini => 'gemini-3.5-flash-lite',
    CloudProviderId.openrouter => 'deepseek/deepseek-v4.1-flash',
    CloudProviderId.meta => 'muse-ember-1.1',
  };
  // Claude's reasoning stays adaptive and shares max_tokens with the
  // answer: 256 leaves room for both, for less than 0,001 $.
  const params = ModelParams(
    use: ModelUse.chatReply,
    thinking: ThinkingMode.off,
    answerTokens: TokenLimit.limited(256),
  );

  late Directory scratch;
  late JsonlCloudSpendLedger ledger;
  var key = '';

  setUpAll(() {
    scratch = Directory.systemTemp.createTempSync('cloud_live');
    ledger = JsonlCloudSpendLedger(
      () async => File('${scratch.path}/cloud_spend.jsonl'),
    );
    if (projectPath.isNotEmpty) {
      key = ProjectKeyReader(projectPath).keyFor(provider.envVar) ?? '';
    }
  });
  tearDownAll(() => scratch.deleteSync(recursive: true));

  OllamaService client() => OllamaService(
    baseUrl: provider.baseUrl,
    model: model,
    httpClientAdapter: CloudBridgeAdapter(
      provider: provider,
      projectPath: projectPath,
      keyOf: () => key,
      ledger: ledger,
      gate: () =>
          const CloudGate(state: BudgetState.ok, capUsd: 0.05, spentUsd: 0),
      // None of these models has the server-side fallback.
      refusalFallback: (_) => false,
    ),
  );

  test('la chiave del progetto è valida', () async {
    expect(
      key,
      isNotEmpty,
      reason: '${provider.envVar} is missing in the .env of $projectPath',
    );
    expect(await verifyCloudKey(provider, key), KeyCheck.valid);
  }, skip: skip);

  test('una risposta in streaming', () async {
    final text = await client().chatStream([
      ChatMessage.user('Rispondi con una parola sola: pronto'),
    ], params: params).join();
    _log('risposta: ${text.trim()}');
    expect(text.trim(), isNotEmpty);
  }, skip: skip);

  test('una chiamata di strumento', () async {
    final c = client();
    await c.chatCollected(
      [
        ChatMessage.user(
          'Che ore sono a Roma? Usa lo strumento ora_locale, non indovinare.',
        ),
      ],
      params: params,
      tools: const [
        {
          'type': 'function',
          'function': {
            'name': 'ora_locale',
            'description': "L'ora attuale in una città.",
            'parameters': {
              'type': 'object',
              'properties': {
                'citta': {'type': 'string'},
              },
              'required': ['citta'],
            },
          },
        },
      ],
    );
    expect(c.lastToolCalls, isNotEmpty);
    expect(c.lastToolCalls.first.name, 'ora_locale');
    _log('strumento: ${c.lastToolCalls.first.arguments}');
  }, skip: skip);

  test('la spesa: meno di un centesimo', () async {
    final records = await ledger.readAll();
    expect(records, isNotEmpty);
    var usd = 0.0;
    for (final r in records) {
      usd += r.usd;
      final u = r.usage;
      _log(
        '${r.model}: input ${u.inputTokens}, cache scritta '
        '${u.cacheWriteTokens}, cache letta ${u.cacheReadTokens}, output '
        '${u.outputTokens}: ${r.usd.toStringAsFixed(5)} \$'
        '${r.estimated ? ' (stimato)' : ''}',
      );
    }
    _log('totale: ${usd.toStringAsFixed(5)} \$');
    expect(usd, lessThan(0.01));
  }, skip: skip);
}
