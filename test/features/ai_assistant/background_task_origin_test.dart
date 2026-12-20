import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_spool_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  BackgroundTask task({TaskOrigin origin = TaskOrigin.person}) =>
      BackgroundTask(
        id: 'bgtask:1',
        prompt: 'fai',
        projectPath: '/p/a',
        planMode: false,
        status: TaskStatus.queued,
        createdAt: DateTime(2026, 11, 21),
        origin: origin,
      );

  group('il campo origin', () {
    test('andata e ritorno in JSON', () {
      final json = task(origin: TaskOrigin.automation).toJson();
      expect(json['origin'], 'automation');
      expect(BackgroundTask.fromJson(json).origin, TaskOrigin.automation);
    });

    test('la persona non si scrive; un file vecchio vale persona, uno '
        'sconosciuto programma', () {
      expect(task().toJson().containsKey('origin'), isFalse);
      final old = task().toJson()..remove('origin');
      expect(BackgroundTask.fromJson(old).origin, TaskOrigin.person);
      // Review: an origin this version does not know (a damaged file, a
      // newer app) is a program's, so it stays local.
      expect(
        BackgroundTask.fromJson({...old, 'origin': 'sconosciuta'}).origin,
        TaskOrigin.automation,
      );
    });

    test('copyWith la conserva', () {
      final t = task(origin: TaskOrigin.mcp).copyWith(stepCount: 3);
      expect(t.origin, TaskOrigin.mcp);
    });
  });

  group('la coda', () {
    late BackgroundAgentQueue queue;

    setUp(() {
      queue = BackgroundAgentQueue(
        store: _MemStore(),
        // Il compito resta in corso: qui conta solo chi l'ha messo in coda.
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => Completer<AgentRunResult>().future,
      );
    });
    tearDown(() => queue.dispose());

    BackgroundTask only() => queue.state.tasks.single;

    test('enqueue: la persona per difetto', () {
      queue.enqueue('fai', projectPath: '/p/a');
      expect(only().origin, TaskOrigin.person);
    });

    test('le automazioni accodano come automazione', () async {
      await dispatchAutomationToAgent(queue, 'ogni notte', projectPath: '/p/a');
      expect(only().origin, TaskOrigin.automation);
      expect(only().projectPath, '/p/a');
    });

    test('lo spool MCP accoda come programma, in plan mode', () {
      spoolEnqueueFor(queue)('da fuori', projectPath: '/p/a', planMode: true);
      expect(only().origin, TaskOrigin.mcp);
      expect(only().planMode, isTrue);
    });
  });
}
