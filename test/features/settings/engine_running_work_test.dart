import 'dart:async';

import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show activeProjectProvider;
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/services/engine_running_work.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'images_fakes.dart';
import 'settings_screen_fakes.dart';

/// One open call: the address it asked, its scope (none: null), and the
/// reserve's address when the reserve took it.
typedef OpenCall = (String url, ScopeKind? kind, String? reserveUrl);

/// A real meter with [calls] begun on it, each in its scope, none ended.
Future<InferenceActivity> meterWith(List<OpenCall> calls) async {
  final meter = InferenceActivity();
  for (final (url, kind, reserveUrl) in calls) {
    InferenceCall begin() => meter.begin(url: url, model: 'm');
    final call = kind == null
        ? begin()
        : await InferenceScope(kind).run(() async => begin());
    if (reserveUrl != null) call.servedBy(reserveUrl, 'm', reserve: true);
  }
  return meter;
}

/// The open calls of [meterWith].
Future<List<InferenceCallSnapshot>> open(List<OpenCall> calls) async =>
    (await meterWith(calls)).value.open;

BackgroundTask task(TaskStatus status) => BackgroundTask(
  id: 'bgtask:1',
  prompt: 'Rifai i test del parser',
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 11, 21),
);

/// A real queue with one running task, [prompt], whose run waits until the
/// test ends; nothing is kept on disk.
BackgroundAgentQueue runningQueue(String prompt) {
  final hold = Completer<void>();
  addTearDown(() {
    if (!hold.isCompleted) hold.complete();
  });
  final queue = BackgroundAgentQueue(
    store: _MemStore(),
    run:
        (
          task, {
          required onStep,
          required shouldContinue,
          required signal,
          required onTeamProgress,
        }) async {
          await hold.future;
          return const AgentRunResult(
            steps: [],
            completed: true,
            iterations: 0,
          );
        },
  );
  queue.enqueue(prompt);
  return queue;
}

List<String> said(List<RunningWorkItem> items) => [
  for (final i in items) '${i.label} — ${i.state}',
];

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  group('runningWorkOn', () {
    test('an open chat answer is work on the engine of its address', () async {
      final calls = await open([
        (LocalAiPresets.ds4BaseUrl, ScopeKind.chat, null),
      ]);
      const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
      expect(
        said(
          runningWorkOn(
            LocalAiBackend.ds4,
            tasks: const [],
            openCalls: calls,
            settings: s,
          ),
        ),
        ['Risposta della chat — in corso'],
      );
      expect(
        runningWorkOn(
          LocalAiBackend.llamacpp,
          tasks: const [],
          openCalls: calls,
          settings: s,
        ),
        isEmpty,
      );
    });
    test('an active task is work on the engine in use, not on its reserve', () {
      const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
      final tasks = [task(TaskStatus.running)];
      expect(
        said(
          runningWorkOn(
            LocalAiBackend.ds4,
            tasks: tasks,
            openCalls: const [],
            settings: s,
          ),
        ),
        ['Rifai i test del parser — in corso'],
      );
      expect(
        runningWorkOn(
          LocalAiBackend.ollama,
          tasks: tasks,
          openCalls: const [],
          settings: s,
        ),
        isEmpty,
      );
    });
    test('a queued task is work where an agent has its own model', () {
      const s = ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        agentModelOverrides: {
          'coordinator': AgentModelOverride(backendId: 'llamacpp'),
        },
      );
      expect(
        said(
          runningWorkOn(
            LocalAiBackend.llamacpp,
            tasks: [task(TaskStatus.queued)],
            openCalls: const [],
            settings: s,
          ),
        ),
        ['Rifai i test del parser — in coda'],
      );
    });
    test('a call the reserve is serving is work on the reserve', () async {
      final calls = await open([
        (
          LocalAiPresets.ds4BaseUrl,
          ScopeKind.chat,
          LocalAiPresets.ollamaBaseUrl,
        ),
      ]);
      const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
      expect(
        said(
          runningWorkOn(
            LocalAiBackend.ollama,
            tasks: const [],
            openCalls: calls,
            settings: s,
          ),
        ),
        ['Risposta della chat — in corso'],
      );
      expect(
        runningWorkOn(
          LocalAiBackend.ds4,
          tasks: const [],
          openCalls: calls,
          settings: s,
        ),
        isEmpty,
      );
    });
    // Review focus 1.
    test(
      'a background call on an engine no longer in use is still work there, while its task counts on the new engine only',
      () async {
        final calls = await open([
          (LocalAiPresets.ds4BaseUrl, ScopeKind.background, null),
        ]);
        const s = ExtendedAppSettings(aiBackendPreset: 'llamacpp');
        final tasks = [task(TaskStatus.running)];
        expect(
          said(
            runningWorkOn(
              LocalAiBackend.ds4,
              tasks: tasks,
              openCalls: calls,
              settings: s,
            ),
          ),
          ['Compito in background — in corso'],
        );
        expect(
          said(
            runningWorkOn(
              LocalAiBackend.llamacpp,
              tasks: tasks,
              openCalls: calls,
              settings: s,
            ),
          ),
          ['Rifai i test del parser — in corso'],
        );
      },
    );
    // Review focus 5.
    test(
      'Personalizzato at Ollama\'s address, however written, shares its work; a cloud call is nobody\'s here',
      () async {
        final local = await open([
          ('http://127.0.0.1:11434', ScopeKind.chat, null),
        ]);
        for (final saved in [
          'http://127.0.0.1:11434/v1',
          'http://localhost:11434/v1/',
        ]) {
          final s = ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaEndpoint: saved,
          );
          expect(
            runningWorkOn(
              LocalAiBackend.ollama,
              tasks: const [],
              openCalls: local,
              settings: s,
            ),
            isNotEmpty,
            reason: saved,
          );
          expect(
            runningWorkOn(
              LocalAiBackend.custom,
              tasks: const [],
              openCalls: local,
              settings: s,
            ),
            isNotEmpty,
            reason: saved,
          );
        }
        const s = ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaEndpoint: 'http://127.0.0.1:11434/v1',
        );
        final cloud = await open([
          ('https://api.openai.com', ScopeKind.chat, null),
        ]);
        for (final e in LocalAiBackend.values) {
          expect(
            runningWorkOn(e, tasks: const [], openCalls: cloud, settings: s),
            isEmpty,
            reason: '$e',
          );
        }
      },
    );
    test(
      'every kind of call has its name, once per kind; no scope is «Una risposta del modello»',
      () async {
        final calls = await open([
          (LocalAiPresets.ollamaBaseUrl, ScopeKind.news, null),
          (LocalAiPresets.ollamaBaseUrl, ScopeKind.task, null),
          (LocalAiPresets.ollamaBaseUrl, ScopeKind.research, null),
          (LocalAiPresets.ollamaBaseUrl, null, null),
          (LocalAiPresets.ollamaBaseUrl, ScopeKind.news, null),
        ]);
        expect(
          said(
            runningWorkOn(
              LocalAiBackend.ollama,
              tasks: const [],
              openCalls: calls,
              settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
            ),
          ),
          [
            'Notizie — in corso',
            'Compito della chat — in corso',
            'Ricerca — in corso',
            'Una risposta del modello — in corso',
          ],
        );
      },
    );
    // Review F1: a chat task in a tool step has no open call.
    test(
      'a chat task or a research between two calls is work where the tasks run, named once',
      () async {
        const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
        expect(
          said(
            runningWorkOn(
              LocalAiBackend.ds4,
              tasks: const [],
              openCalls: const [],
              settings: s,
              chatTask: true,
              research: true,
            ),
          ),
          ['Compito della chat — in corso', 'Ricerca — in corso'],
        );
        expect(
          runningWorkOn(
            LocalAiBackend.llamacpp,
            tasks: const [],
            openCalls: const [],
            settings: s,
            chatTask: true,
            research: true,
          ),
          isEmpty,
        );
        // Its own call open: the same work, said once.
        final calls = await open([
          (LocalAiPresets.ds4BaseUrl, ScopeKind.task, null),
        ]);
        expect(
          said(
            runningWorkOn(
              LocalAiBackend.ds4,
              tasks: const [],
              openCalls: calls,
              settings: s,
              chatTask: true,
            ),
          ),
          ['Compito della chat — in corso'],
        );
      },
    );
    test('an Ollama pull is work on Ollama, and only there', () {
      const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
      final pull = DownloadJob(
        key: 'ollama:qwen3:32b',
        kind: DownloadKind.ollama,
        label: 'qwen3:32b',
        startedAt: DateTime(2026, 11, 21),
      );
      expect(
        said(
          runningWorkOn(
            LocalAiBackend.ollama,
            tasks: const [],
            openCalls: const [],
            settings: s,
            download: pull,
          ),
        ),
        ['Scaricamento di qwen3:32b — in corso'],
      );
      expect(
        runningWorkOn(
          LocalAiBackend.ds4,
          tasks: const [],
          openCalls: const [],
          settings: s,
          download: pull,
        ),
        isEmpty,
      );
      final files = DownloadJob(
        key: 'files:flux',
        kind: DownloadKind.files,
        label: 'FLUX.1',
        startedAt: DateTime(2026, 11, 21),
      );
      expect(
        runningWorkOn(
          LocalAiBackend.ollama,
          tasks: const [],
          openCalls: const [],
          settings: s,
          download: files,
        ),
        isEmpty,
      );
    });
    test(
      'the provider reads the queue, the meter, the downloads and the settings',
      () async {
        final meter = await meterWith([
          (LocalAiPresets.ds4BaseUrl, ScopeKind.chat, null),
        ]);
        final pulls = FakeOllamaPullClient(answer: null);
        final container = ProviderContainer(
          overrides: [
            extendedSettingsProvider.overrideWith(
              (ref) => SeededSettings(
                const ExtendedAppSettings(aiBackendPreset: 'ds4'),
              ),
            ),
            inferenceActivityProvider.overrideWithValue(meter),
            backgroundAgentQueueProvider.overrideWith(
              (ref) => runningQueue('Rifai i test del parser'),
            ),
            ...imagesFakes(pullClient: pulls),
          ],
        );
        addTearDown(container.dispose);
        unawaited(
          container
              .read(modelDownloadsProvider.notifier)
              .pullOllama('qwen3:32b'),
        );
        await pumpEventQueue();
        final on = container.read(engineRunningWorkProvider);
        expect(said(on(LocalAiBackend.ds4)), [
          'Risposta della chat — in corso',
          'Rifai i test del parser — in corso',
        ]);
        expect(said(on(LocalAiBackend.ollama)), [
          'Scaricamento di qwen3:32b — in corso',
        ]);
        pulls.pulls.single.finish(const PullCancelled());
      },
    );
    // Review F1.
    test(
      'the provider counts a chat task and a research between calls, unless their project answers in the cloud',
      () async {
        ProviderContainer containerWith({String? project, bool cloud = false}) {
          final c = ProviderContainer(
            overrides: [
              extendedSettingsProvider.overrideWith(
                (ref) => SeededSettings(
                  const ExtendedAppSettings(aiBackendPreset: 'ds4'),
                ),
              ),
              inferenceActivityProvider.overrideWithValue(InferenceActivity()),
              backgroundAgentQueueProvider.overrideWith(
                (ref) => BackgroundAgentQueue(
                  store: _MemStore(),
                  run:
                      (
                        task, {
                        required onStep,
                        required shouldContinue,
                        required signal,
                        required onTeamProgress,
                      }) async => const AgentRunResult(
                        steps: [],
                        completed: true,
                        iterations: 0,
                      ),
                ),
              ),
              chatTasksInFlightProvider.overrideWith((ref) => 1),
              activeProjectProvider.overrideWith((ref) => project),
              researchControllerProvider.overrideWith(
                (ref) => _Researching(ref, project ?? '/home/tester/p'),
              ),
              projectCloudEngineProvider.overrideWith(
                (ref, path) => cloud && path == project
                    ? ProjectCloudEngine(
                        provider: CloudProviderId.anthropic,
                        model: 'claude-sonnet-4-5',
                        acceptedAt: DateTime(2026, 11, 21),
                      )
                    : null,
              ),
              ...imagesFakes(),
            ],
          );
          addTearDown(c.dispose);
          // The research is under way: it was started before the button.
          c.read(researchControllerProvider);
          return c;
        }

        final local = containerWith();
        expect(
          said(local.read(engineRunningWorkProvider)(LocalAiBackend.ds4)),
          ['Compito della chat — in corso', 'Ricerca — in corso'],
        );
        final cloud = containerWith(project: '/home/tester/p', cloud: true);
        expect(
          cloud.read(engineRunningWorkProvider)(LocalAiBackend.ds4),
          isEmpty,
        );
      },
    );
  });
}

/// A research under way on [project], as «Approfondisci» leaves it.
class _Researching extends ResearchController {
  _Researching(super.ref, String project) {
    state = ResearchState(
      request: ResearchRequest(
        projectPath: project,
        field: ContextField.description,
      ),
      progress: const ResearchProgress(stage: ResearchStage.questions),
    );
  }
}
