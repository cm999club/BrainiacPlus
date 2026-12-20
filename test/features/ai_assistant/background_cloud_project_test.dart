import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/code_map_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/cloud/cloud_bridge_support.dart' as cloud;

String _done() =>
    '```tool\n${jsonEncode({'tool': 'done', 'summary': 'fatto'})}\n```';

/// Anthropic's answer: one text block, the tool call the runner reads.
ResponseBody _anthropicText(String text) {
  String ev(String type, Map<String, Object?> data) =>
      'event: $type\ndata: ${jsonEncode({'type': type, ...data})}\n\n';
  final body = StringBuffer()
    ..write(
      ev('message_start', {
        'message': {
          'model': 'claude-opus-5-5',
          'usage': {'input_tokens': 100, 'output_tokens': 1},
        },
      }),
    )
    ..write(
      ev('content_block_start', {
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      }),
    )
    ..write(
      ev('content_block_delta', {
        'index': 0,
        'delta': {'type': 'text_delta', 'text': text},
      }),
    )
    ..write(ev('content_block_stop', {'index': 0}))
    ..write(
      ev('message_delta', {
        'delta': {'stop_reason': 'end_turn'},
        'usage': {'output_tokens': 20},
      }),
    )
    ..write(ev('message_stop', {}));
  return ResponseBody(
    Stream.value(Uint8List.fromList(utf8.encode(body.toString()))),
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );
}

class _Local extends OllamaService {
  final calls = <List<ChatMessage>>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    calls.add(messages);
    return _done();
  }
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _SilentNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late String root;
  late cloud.FakeInner inner;
  late _Local local;
  final now = DateTime.now();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('background_cloud');
    root = p.normalize(Directory('${home.path}/rete7').absolute.path);
    Directory(root).createSync();
    File(
      '$root/.env',
    ).writeAsStringSync('ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
    inner = cloud.FakeInner((_) => _anthropicText(_done()));
    local = _Local();
  });
  tearDown(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  ProviderContainer app({List<CloudSpendRecord> spent = const []}) {
    final store = CloudEngineStore(home: home.path)
      ..write(
        root,
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-opus-5-5',
          acceptedAt: now,
        ),
      );
    final ledger = cloud.MemoryLedger()..records.addAll(spent);
    final c = ProviderContainer(
      overrides: [
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        ollamaServiceProvider.overrideWithValue(local),
        llmClientForAgentProvider.overrideWith((ref, _) => local),
        codeMapFeaturesProvider.overrideWith(
          (ref, _) => CodeMapFeatures.shipped,
        ),
        sourceGraphScannerProvider.overrideWithValue(
          const SourceGraphScanner(inIsolate: false),
        ),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        backgroundCheckpointRootProvider.overrideWithValue(
          () => Directory('${home.path}/checkpoints'),
        ),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudInnerAdapterProvider.overrideWithValue(inner),
        cloudSpendLedgerProvider.overrideWithValue(ledger),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<BackgroundTask> run(
    ProviderContainer c, {
    TaskOrigin origin = TaskOrigin.person,
    AgentRef? agent,
  }) async {
    // The spend history is read once at start.
    c.read(cloudSpendRecordsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final queue = c.read(backgroundAgentQueueProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    queue.enqueue(
      'scrivi la fisica della palla',
      projectPath: root,
      origin: origin,
      agent: agent,
    );
    final until = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final tasks = c.read(backgroundAgentQueueProvider).tasks;
      if (tasks.isNotEmpty && !tasks.single.isActive) return tasks.single;
    }
    fail('the background task never finished');
  }

  test('il compito della persona in un progetto cloud va a Claude', () async {
    final task = await run(app());
    expect(task.status, TaskStatus.completed, reason: task.error);
    expect(inner.seen, isNotEmpty);
    expect(
      inner.seen.first.options.uri.toString(),
      'https://api.anthropic.com/v1/messages',
    );
    expect(local.calls, isEmpty);
  });

  test('il compito di un\'automazione resta locale', () async {
    final task = await run(app(), origin: TaskOrigin.automation);
    expect(task.status, TaskStatus.completed, reason: task.error);
    expect(inner.seen, isEmpty);
    expect(local.calls, isNotEmpty);
  });

  test('un sottoagente con un modello Claude lavora con quello', () async {
    final agents = Directory('$root/.brainiac/agents')
      ..createSync(recursive: true);
    File('${agents.path}/gameplay.md').writeAsStringSync('''---
name: "Gameplay"
role: "Regole della partita"
folders: ["lib/game"]
tools: ["read_file", "write_file"]
model: "claude-haiku-5-5"
---
Sei il responsabile del gameplay.
''');
    final task = await run(
      app(),
      agent: AgentRef(
        kind: AgentRefKind.project,
        projectPath: root,
        agentId: 'gameplay',
      ),
    );
    expect(task.status, TaskStatus.completed, reason: task.error);
    expect(
      inner.seen.map((s) => s.json['model']),
      everyElement('claude-haiku-5-5'),
    );
  });

  test('al tetto il compito si ferma col motivo, e non va al locale', () async {
    final task = await run(
      app(
        spent: [
          CloudSpendRecord(
            at: now,
            project: CloudEngineStore.keyFor(root),
            provider: CloudProviderId.anthropic,
            model: 'claude-opus-5-5',
            usage: const CloudUsage(outputTokens: 1),
            usd: 25,
          ),
        ],
      ),
    );
    expect(task.status, TaskStatus.failed);
    expect(
      '${task.error} ${task.summary}',
      contains('Tetto mensile di 20,00 \$ raggiunto per questo progetto'),
    );
    expect(inner.seen, isEmpty);
    expect(local.calls, isEmpty);
  });
}
