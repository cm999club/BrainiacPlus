import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTasksInFlightProvider;
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/proposal_reload_token.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'research_panel_harness.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  const project = '/work/demo';

  late Completer<void> finish;
  late BackgroundAgentQueue queue;
  late ProviderContainer c;
  late List<Object> seen;

  setUp(() {
    finish = Completer<void>();
    queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await finish.future;
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 0,
            );
          },
    );
    c = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((_) => queue),
        stuckResearch(),
      ],
    );
    addTearDown(c.dispose);
    seen = [];
    c.listen(
      proposalReloadTokenProvider(project),
      (_, next) => seen.add(next),
      fireImmediately: false,
    );
  });

  Future<void> settle() => pumpEventQueue(times: 50);

  test('is quiet when nothing that can write a proposal happened', () async {
    c.read(proposalReloadTokenProvider(project));
    await settle();
    expect(seen, isEmpty);
  });

  test('moves when a research ends, not while it runs', () async {
    final ctrl = c.read(researchControllerProvider.notifier);
    ctrl.start(
      const ResearchRequest(projectPath: project, field: ContextField.rules),
    );
    await settle();
    expect(seen, isEmpty, reason: 'still running');

    ctrl.cancel();
    await settle();
    expect(seen, hasLength(1));
  });

  test('moves when a chat run ends, not when it starts or while another '
      'is still going', () async {
    final runs = c.read(chatTasksInFlightProvider.notifier);
    runs.state = 1;
    await settle();
    expect(seen, isEmpty, reason: 'a run starting is not news');

    runs.state = 2; // the next step of a plan starts before the last ends
    await settle();
    runs.state = 1;
    await settle();
    expect(seen, isEmpty, reason: 'one is still working');

    runs.state = 0;
    await settle();
    expect(seen, hasLength(1));

    runs.state = 1;
    await settle();
    runs.state = 0;
    await settle();
    expect(seen, hasLength(2), reason: 'every run that ends counts');
  });

  test('moves when a background task of the project completes', () async {
    queue.enqueue('lavoro', projectPath: project);
    await settle();
    expect(seen, isEmpty, reason: 'queued and running are not completed');

    finish.complete();
    await settle();
    expect(queue.state.activeCount, 0);
    expect(seen, hasLength(1));
  });

  test('a failed or cancelled task moves it as well: it may have proposed '
      'before it stopped', () async {
    final failing = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async => throw StateError('boom'),
    );
    final other = ProviderContainer(
      overrides: [backgroundAgentQueueProvider.overrideWith((_) => failing)],
    );
    addTearDown(other.dispose);
    final moves = <Object>[];
    other.listen(proposalReloadTokenProvider(project), (_, n) => moves.add(n));

    failing.enqueue('lavoro', projectPath: project);
    await settle();

    expect(failing.state.tasks.single.status, TaskStatus.failed);
    expect(moves, hasLength(1));
  });

  test('a task of another project does not move it', () async {
    queue.enqueue('altro', projectPath: '/work/other');
    await settle();
    finish.complete();
    await settle();
    expect(queue.state.activeCount, 0);
    expect(seen, isEmpty);
  });

  test('the same folder written another way is the same project', () async {
    queue.enqueue('lavoro', projectPath: '/work//demo/');
    await settle();
    finish.complete();
    await settle();
    expect(seen, hasLength(1));
  });

  test('a task with no project moves nothing', () async {
    queue.enqueue('senza progetto');
    await settle();
    finish.complete();
    await settle();
    expect(seen, isEmpty);
  });

  test('progress inside the queue (a task starting, waiting for the chat) '
      'does not move it', () async {
    queue.enqueue('uno', projectPath: project);
    queue.enqueue('due', projectPath: project);
    await settle();
    queue.setWaitingForChat(true);
    queue.setWaitingForChat(false);
    await settle();
    expect(seen, isEmpty);
  });

  test('two projects have their own tokens', () async {
    final other = <Object>[];
    c.listen(
      proposalReloadTokenProvider('/work/other'),
      (_, n) => other.add(n),
    );
    queue.enqueue('lavoro', projectPath: project);
    await settle();
    finish.complete();
    await settle();
    expect(seen, hasLength(1));
    expect(other, isEmpty);
  });
}
