import 'dart:io';

import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';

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

/// One recorded model request: which kind of call it was (told apart by its
/// system prompt) and the tool schemas it put on the wire.
typedef _Request = ({
  String kind,
  List<Map<String, dynamic>>? tools,
  ModelParams params,
});

/// The layer under [buildOllamaChat]: records the `tools` every request
/// carries and answers like a backend would — a team plan to the planner,
/// prose to the workers, a reasoning-wrapped paragraph to the synthesis.
class _RecordingOllama extends OllamaService {
  final requests = <_Request>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    final system = messages.first.content;
    if (system.startsWith('You are a task planner')) {
      requests.add((kind: 'planner', tools: tools, params: params));
      return '{"mode":"team","subtasks":['
          '{"title":"Build","prompt":"Build the app","agentId":"dashboard"},'
          '{"title":"Test","prompt":"Test the app","agentId":"test"}]}';
    }
    if (system.startsWith('Summarize what a team')) {
      requests.add((kind: 'synthesis', tools: tools, params: params));
      return '<think>riassumo</think>Team run: build and test done.';
    }
    requests.add((kind: 'worker', tools: tools, params: params));
    // Prose, no tool call: the worker's run ends after one step.
    return 'All good, nothing to change.';
  }
}

Set<String> _names(List<Map<String, dynamic>> schemas) => {
  for (final s in schemas) (s['function'] as Map)['name'] as String,
};

/// Yields until the queued task reaches a terminal state. The run reads its
/// undo record from disk, so the bound is time, not a count of event-loop
/// turns: on a loaded machine that read outlasted 500 turns. A regression
/// still fails instead of hanging.
Future<BackgroundTask> _settle(ProviderContainer c) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 10)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final tasks = c.read(backgroundAgentQueueProvider).tasks;
    if (tasks.isNotEmpty &&
        tasks.single.status != TaskStatus.queued &&
        tasks.single.status != TaskStatus.running) {
      return tasks.single;
    }
  }
  fail('the background task never finished');
}

void main() {
  // The profiles come from the settings store: a binding and an empty one.
  TestWidgetsFlutterBinding.ensureInitialized();
  // The runs keep their undo records here, never in the real
  // ~/.local/share/brainiac/checkpoints.
  late Directory checkpoints;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    checkpoints = Directory.systemTemp.createTempSync('team_lean_calls');
  });
  tearDown(() => checkpoints.deleteSync(recursive: true));

  test('planner and synthesis calls send no tool schemas; worker calls '
      'still send the full catalogue', () async {
    final ollama = _RecordingOllama();
    final container = ProviderContainer(
      overrides: [
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(ollama),
        // Planner, synthesis and workers all resolve their client here.
        llmClientForAgentProvider.overrideWith((ref, agentId) => ollama),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        // The default autopilot, without reading the settings file.
        autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
        backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
      ],
    );
    addTearDown(container.dispose);

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    // Multi-line → passes the prefilter, so the planner really runs.
    queue.enqueue('crea l\'app\npoi testala');
    final task = await _settle(container);

    expect(ollama.requests.map((r) => r.kind), [
      'planner',
      'worker',
      'worker',
      'synthesis',
    ]);
    final byKind = {
      for (final kind in const ['planner', 'synthesis'])
        kind: ollama.requests.firstWhere((r) => r.kind == kind),
    };
    // JSON-only and prose-only calls: ~2K tokens of schemas they can never
    // use is pure prefill on every call.
    expect(
      byKind['planner']!.tools,
      isNull,
      reason: 'the planner must answer with JSON, not tool calls',
    );
    expect(
      byKind['synthesis']!.tools,
      isNull,
      reason: 'the synthesis must answer in plain text, not tool calls',
    );
    // The agentic runner is unchanged: native tool calling stays on.
    for (final worker in ollama.requests.where((r) => r.kind == 'worker')) {
      expect(worker.tools, isNotNull);
      // Today's catalogue: code_map only with its switch (F7 spec §4.5).
      // This task has no project, so the workers run in the sandbox: no
      // propose_update there, nobody to review a proposal.
      expect(
        _names(worker.tools!),
        containsAll(
          _names(
            AgentToolSchemas.forRun(CodeMapFeatures.shipped, sandbox: true),
          ),
        ),
      );
      expect(_names(worker.tools!), isNot(contains('code_map')));
      expect(_names(worker.tools!), isNot(contains('propose_update')));
    }

    // And the parent summary reaches the user without the raw reasoning.
    expect(task.summary, 'Team run: build and test done.');
  });

  test('planner and synthesis read teamPlanner and teamSynthesis, the '
      'workers backgroundStep: three rows of one profile', () async {
    final ollama = _RecordingOllama();
    final container = ProviderContainer(
      overrides: [
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(ollama),
        llmClientForAgentProvider.overrideWith((ref, agentId) => ollama),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        autopilotLimitsProvider.overrideWithValue(const AutopilotLimits()),
        backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
      ],
    );
    addTearDown(container.dispose);
    // Three different lengths and temperatures, so each call can only be
    // told apart by the row it read.
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          ExtendedAppSettings(
            modelProfiles: ModelProfiles.fromJson({
              'v': 1,
              'profiles': {
                'background': {
                  'thinking': 'off',
                  'calls': {
                    'backgroundStep': {
                      'answerTokens': 5000,
                      'temperature': 0.5,
                    },
                    'teamPlanner': {'answerTokens': 700, 'temperature': 0.1},
                    'teamSynthesis': {'answerTokens': 900, 'temperature': 0.9},
                  },
                },
              },
            }),
          ),
        );

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    queue.enqueue('crea l\'app\npoi testala');
    await _settle(container);

    ({int? total, double? temperature, ModelUse use}) of(String kind) {
      final p = ollama.requests.firstWhere((r) => r.kind == kind).params;
      return (total: p.maxTokens, temperature: p.temperature, use: p.use);
    }

    expect(of('planner'), (
      total: 700,
      temperature: 0.1,
      use: ModelUse.teamPlanner,
    ));
    expect(of('synthesis'), (
      total: 900,
      temperature: 0.9,
      use: ModelUse.teamSynthesis,
    ));
    expect(of('worker'), (
      total: 5000,
      temperature: 0.5,
      use: ModelUse.backgroundStep,
    ));
  });
}
