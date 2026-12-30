import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/autopilot_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/person_order.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BackgroundTask', () {
    final base = BackgroundTask(
      id: 'bgtask:1',
      prompt: 'add a widget',
      projectPath: '/home/u/proj',
      planMode: false,
      status: TaskStatus.queued,
      createdAt: DateTime.utc(2026, 7, 20, 12),
    );

    test('copyWith changes only the given fields', () {
      final running = base.copyWith(
        status: TaskStatus.running,
        startedAt: DateTime.utc(2026, 7, 20, 12, 1),
        stepCount: 3,
      );
      expect(running.status, TaskStatus.running);
      expect(running.stepCount, 3);
      expect(running.startedAt, DateTime.utc(2026, 7, 20, 12, 1));
      // untouched
      expect(running.id, base.id);
      expect(running.prompt, base.prompt);
      expect(running.projectPath, base.projectPath);
    });

    test('isActive is true only for queued/running', () {
      expect(base.isActive, isTrue);
      expect(base.copyWith(status: TaskStatus.running).isActive, isTrue);
      expect(base.copyWith(status: TaskStatus.completed).isActive, isFalse);
      expect(base.copyWith(status: TaskStatus.failed).isActive, isFalse);
      expect(base.copyWith(status: TaskStatus.cancelled).isActive, isFalse);
      expect(base.copyWith(status: TaskStatus.interrupted).isActive, isFalse);
    });

    test('the person\'s order and the chat it came from survive a restart', () {
      final at = DateTime.utc(2026, 12, 30, 19);
      final task = BackgroundTask(
        id: 'o',
        projectPath: null,
        prompt: 'p',
        planMode: false,
        status: TaskStatus.queued,
        createdAt: at,
        order: PersonOrder('manda a Marco', at),
        chatSession: 'chat-1',
      );
      final back = BackgroundTask.fromJson(
        task.copyWith(status: TaskStatus.running).toJson(),
      );
      expect(back.order!.words, 'manda a Marco');
      expect(back.order!.at.toUtc(), at);
      expect(back.chatSession, 'chat-1');
      expect(BackgroundTask.fromJson(base.toJson()).order, isNull);
    });

    test('JSON round-trips every field', () {
      final full = base.copyWith(
        status: TaskStatus.completed,
        startedAt: DateTime.utc(2026, 7, 20, 12, 1),
        finishedAt: DateTime.utc(2026, 7, 20, 12, 5),
        stepCount: 7,
        iterations: 7,
        completed: true,
        summary: 'wrote foo.dart',
      );
      final restored = BackgroundTask.fromJson(full.toJson());
      final withQa = BackgroundTask.fromJson(
        BackgroundTask(
          id: 'q',
          prompt: 'p',
          projectPath: '/p',
          planMode: false,
          requiredQa: const ['npm run build'],
          status: TaskStatus.queued,
          createdAt: DateTime.utc(2026),
        ).copyWith(stepCount: 1).toJson(),
      );
      expect(withQa.requiredQa, ['npm run build']);
      expect(restored.requiredQa, isEmpty);
      expect(restored.id, full.id);
      expect(restored.prompt, full.prompt);
      expect(restored.projectPath, full.projectPath);
      expect(restored.planMode, full.planMode);
      expect(restored.status, full.status);
      expect(restored.createdAt, full.createdAt);
      expect(restored.startedAt, full.startedAt);
      expect(restored.finishedAt, full.finishedAt);
      expect(restored.stepCount, full.stepCount);
      expect(restored.iterations, full.iterations);
      expect(restored.completed, full.completed);
      expect(restored.summary, full.summary);
    });

    test(
      'fromJson tolerates an unknown status by falling back to interrupted',
      () {
        final json = base.toJson()..['status'] = 'bogus';
        expect(BackgroundTask.fromJson(json).status, TaskStatus.interrupted);
      },
    );

    test('fromJson handles a null projectPath (global scope)', () {
      final json = base.copyWith().toJson()..['projectPath'] = null;
      expect(BackgroundTask.fromJson(json).projectPath, isNull);
    });
  });

  group('TeamSubtaskState', () {
    test('JSON round-trips title, agentId, and status', () {
      const sub = TeamSubtaskState(
        title: 'Build UI',
        agentId: 'dashboard',
        status: TeamSubtaskStatus.running,
      );
      final restored = TeamSubtaskState.fromJson(sub.toJson());
      expect(restored.title, 'Build UI');
      expect(restored.agentId, 'dashboard');
      expect(restored.status, TeamSubtaskStatus.running);
    });

    test('an unknown status falls back to pending', () {
      final restored = TeamSubtaskState.fromJson({
        'title': 't',
        'agentId': 'a',
        'status': 'bogus',
      });
      expect(restored.status, TeamSubtaskStatus.pending);
    });

    test('copyWith changes only the status', () {
      const sub = TeamSubtaskState(title: 't', agentId: 'a');
      final done = sub.copyWith(status: TeamSubtaskStatus.done);
      expect(done.status, TeamSubtaskStatus.done);
      expect(done.title, 't');
      expect(done.agentId, 'a');
    });
  });

  group('BackgroundTask.teamSubtasks', () {
    final base = BackgroundTask(
      id: 'bgtask:2',
      prompt: 'team job',
      projectPath: null,
      planMode: false,
      status: TaskStatus.running,
      createdAt: DateTime.utc(2026, 7, 23),
    );

    test('round-trips through JSON when present', () {
      final task = base.copyWith(
        teamSubtasks: const [
          TeamSubtaskState(
            title: 'A',
            agentId: 'dashboard',
            status: TeamSubtaskStatus.done,
          ),
          TeamSubtaskState(title: 'B', agentId: 'test'),
        ],
      );
      final restored = BackgroundTask.fromJson(task.toJson());
      expect(restored.teamSubtasks, hasLength(2));
      expect(restored.teamSubtasks!.first.status, TeamSubtaskStatus.done);
      expect(restored.teamSubtasks!.last.title, 'B');
      expect(restored.teamSubtasks!.last.status, TeamSubtaskStatus.pending);
    });

    test('stays null through JSON when absent (single run)', () {
      final json = base.toJson();
      expect(json.containsKey('teamSubtasks'), isFalse);
      expect(BackgroundTask.fromJson(json).teamSubtasks, isNull);
    });

    test('fromJson tolerates malformed entries by skipping them', () {
      final json = base.toJson()
        ..['teamSubtasks'] = [
          {'title': 'ok', 'agentId': 'test', 'status': 'done'},
          'not a map',
        ];
      final restored = BackgroundTask.fromJson(json);
      expect(restored.teamSubtasks, hasLength(1));
      expect(restored.teamSubtasks!.single.title, 'ok');
    });

    test('a non-list teamSubtasks value becomes null', () {
      final json = base.toJson()..['teamSubtasks'] = 'garbage';
      expect(BackgroundTask.fromJson(json).teamSubtasks, isNull);
    });
  });

  group('BackgroundTask.agent (office, O1.3)', () {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/home/u/proj',
      agentId: 'gameplay',
    );
    final withAgent = BackgroundTask(
      id: 'bgtask:2',
      prompt: 'fai la palla',
      projectPath: '/home/u/proj',
      planMode: true,
      status: TaskStatus.queued,
      createdAt: DateTime.utc(2026, 11, 12),
      agent: ref,
    );

    test('round-trips through JSON under «agent»', () {
      final json = withAgent.toJson();
      expect(json['agent'], ref.toJson());
      expect(BackgroundTask.fromJson(json).agent, ref);
    });

    test('a task saved before the field has no agent, and writes none', () {
      final old = BackgroundTask(
        id: 'bgtask:3',
        prompt: 'x',
        projectPath: null,
        planMode: false,
        status: TaskStatus.completed,
        createdAt: DateTime.utc(2026, 1, 1),
      );
      expect(old.toJson().containsKey('agent'), isFalse);
      expect(BackgroundTask.fromJson(old.toJson()).agent, isNull);
    });

    test('copyWith keeps the agent', () {
      expect(
        withAgent.copyWith(status: TaskStatus.running, stepCount: 2).agent,
        ref,
      );
    });

    test('an agent that no longer reads stays an agent that is not valid — '
        'never a task with no agent, which would run with the whole '
        'perimeter', () {
      for (final garbage in <Object?>[
        'gameplay',
        {'kind': 'registry', 'projectPath': '/home/u/proj'},
        {'kind': 'project'},
        42,
      ]) {
        final json = withAgent.toJson()..['agent'] = garbage;
        final read = BackgroundTask.fromJson(json).agent;
        expect(read, isNotNull, reason: '$garbage');
        expect(read!.isValid, isFalse, reason: '$garbage');
        // …and it stays so across another save.
        final again = BackgroundTask.fromJson(
          BackgroundTask.fromJson(json).toJson(),
        ).agent;
        expect(again, isNotNull);
        expect(again!.isValid, isFalse);
      }
    });
  });

  group('BackgroundTask events, pending question, meter (O2 format)', () {
    List<Map<String, dynamic>> fixture() {
      final raw = File(
        'test/features/ai_assistant/fixtures/background_tasks_v1.json',
      ).readAsStringSync();
      return [
        for (final t in jsonDecode(raw) as List)
          Map<String, dynamic>.from(t as Map),
      ];
    }

    test('(a) tasks written before this round read as they were, and write '
        'back the same map', () {
      final saved = fixture();
      expect(saved, hasLength(3));
      for (final json in saved) {
        final task = BackgroundTask.fromJson(json);
        expect(task.events, isEmpty, reason: task.id);
        expect(task.pendingAskJson, isNull, reason: task.id);
        expect(task.pendingAsk, isNull, reason: task.id);
        expect(task.meter, isNull, reason: task.id);
        expect(task.extra, isEmpty, reason: task.id);
        expect(task.toJson(), equals(json), reason: task.id);
      }
      final tasks = [for (final j in saved) BackgroundTask.fromJson(j)];
      expect(tasks[0].status, TaskStatus.completed);
      expect(tasks[1].status, TaskStatus.needsInput);
      expect(tasks[1].agent, isNotNull);
      expect(tasks[2].status, TaskStatus.failed);
      expect(tasks[2].teamSubtasks, hasLength(2));
    });

    final t0 = DateTime.utc(2026, 11, 13, 10);
    const request = InteractionRequest(
      id: 'ask-1-1763028000000',
      kind: InteractionKind.question,
      title: 'Quale database?',
      questions: [
        InteractionQuestion(
          header: 'Database',
          question: 'Quale database?',
          options: [
            InteractionOption(label: 'Postgres'),
            InteractionOption(label: 'SQLite', description: 'un file solo'),
          ],
        ),
        InteractionQuestion(
          header: 'Test',
          question: 'Scrivo anche i test?',
          options: [
            InteractionOption(label: 'Sì'),
            InteractionOption(label: 'No'),
          ],
          allowText: false,
        ),
      ],
    );
    final meter = AutopilotMeter(
      segments: 2,
      maxSegments: 8,
      activeSeconds: 65,
      maxMinutes: 90,
      generatedTokens: null,
      maxGeneratedTokens: 300000,
      segmentSteps: 4,
      maxSegmentSteps: 12,
      at: t0.add(const Duration(seconds: 65)),
    );
    final asking = BackgroundTask(
      id: 'bgtask:9',
      prompt: 'fai il db',
      projectPath: '/home/u/proj',
      planMode: false,
      status: TaskStatus.needsInput,
      createdAt: t0,
      agent: const AgentRef(
        kind: AgentRefKind.project,
        projectPath: '/home/u/proj',
        agentId: 'backend',
      ),
      events: [
        TaskEvent(TaskEventKind.given, t0),
        TaskEvent(TaskEventKind.started, t0.add(const Duration(seconds: 5))),
        TaskEvent(
          TaskEventKind.asked,
          t0.add(const Duration(seconds: 65)),
          text: 'Quale database?',
          steps: 4,
        ),
      ],
      pendingAskJson: request.toJson(),
      meter: meter,
    );

    test('(b) a full task round-trips field by field', () {
      final back = BackgroundTask.fromJson(
        jsonDecode(jsonEncode(asking.toJson())) as Map<String, dynamic>,
      );
      expect(back.events, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(back.events[i].kind, asking.events[i].kind);
        expect(back.events[i].at, asking.events[i].at);
        expect(back.events[i].text, asking.events[i].text);
        expect(back.events[i].steps, asking.events[i].steps);
        expect(back.events[i].status, asking.events[i].status);
      }
      expect(back.pendingAskJson, request.toJson());
      final ask = back.pendingAsk!;
      expect(ask.id, request.id);
      expect(ask.title, request.title);
      expect(ask.questions, hasLength(2));
      expect(ask.questions[1].allowText, isFalse);
      expect(ask.questions[0].options[1].description, 'un file solo');
      expect(back.meter, meter);
      expect(back.meter!.generatedTokens, isNull);
      expect(back.extra, isEmpty);
      expect(back.toJson(), equals(asking.toJson()));
    });

    test(
      '(c) what a newer build wrote stays and is written back as it was',
      () {
        final unknownEvent = {
          'kind': 'teleported',
          'at': '2026-11-13T10:00:00Z',
          'who': 'z',
        };
        final json = asking.toJson()
          ..['mood'] = {'x': 1}
          ..['events'] = [unknownEvent, 7]
          ..['pendingAsk'] = (request.toJson()..['future'] = true);
        final task = BackgroundTask.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
        );
        expect(task.extra, {
          'mood': {'x': 1},
        });
        expect(task.events, hasLength(1));
        expect(task.events.single.kind, isNull);
        expect(task.events.single.raw, unknownEvent);
        expect(task.pendingAsk!.id, request.id);

        final again = task.toJson();
        expect(again['mood'], {'x': 1});
        expect(again['events'], [unknownEvent]);
        expect((again['pendingAsk'] as Map)['future'], isTrue);
        // …and once more through a save, unchanged.
        expect(
          BackgroundTask.fromJson(
            jsonDecode(jsonEncode(again)) as Map<String, dynamic>,
          ).toJson(),
          equals(again),
        );
      },
    );

    test('(d) a key named like a known one never ends up in extra, and '
        'extra never wins over a known key', () {
      final json = asking.toJson()..['status'] = 'completed';
      final task = BackgroundTask.fromJson(json);
      expect(task.extra.containsKey('status'), isFalse);
      expect(task.status, TaskStatus.completed);

      final forced = BackgroundTask(
        id: 'bgtask:10',
        prompt: 'p',
        projectPath: null,
        planMode: false,
        status: TaskStatus.queued,
        createdAt: t0,
        extra: const {
          'status': 'completed',
          'events': ['finto'],
          'pendingAsk': {'id': 'finto'},
          'meter': 1,
          'other': 'kept',
        },
      );
      final out = forced.toJson();
      expect(out['status'], 'queued');
      expect(out.containsKey('events'), isFalse);
      expect(out.containsKey('pendingAsk'), isFalse);
      expect(out.containsKey('meter'), isFalse);
      expect(out['other'], 'kept');
    });

    test(
      'a pending question that does not read is kept, and reads as none',
      () {
        final json = asking.toJson()
          ..['pendingAsk'] = {'kind': 'somethingNew', 'id': 'x'};
        final task = BackgroundTask.fromJson(json);
        expect(task.pendingAsk, isNull);
        expect(task.pendingAskJson, {'kind': 'somethingNew', 'id': 'x'});
        expect(task.toJson()['pendingAsk'], {
          'kind': 'somethingNew',
          'id': 'x',
        });
      },
    );

    test('copyWith keeps the new fields, and clears question and meter only '
        'when asked', () {
      final running = asking.copyWith(status: TaskStatus.running);
      expect(running.events, hasLength(3));
      expect(running.pendingAskJson, request.toJson());
      expect(running.meter, meter);

      final withMore = asking.copyWith(
        events: appendTaskEvent(
          asking.events,
          TaskEvent(TaskEventKind.answered, t0, text: 'Postgres'),
        ),
        meter: meter.withStep(),
      );
      expect(withMore.events, hasLength(4));
      expect(withMore.meter!.segmentSteps, 5);

      final cleared = asking.copyWith(clearPendingAsk: true, clearMeter: true);
      expect(cleared.pendingAskJson, isNull);
      expect(cleared.pendingAsk, isNull);
      expect(cleared.meter, isNull);
      expect(cleared.toJson().containsKey('pendingAsk'), isFalse);
      expect(cleared.toJson().containsKey('meter'), isFalse);
      expect(cleared.events, hasLength(3));

      final withExtra = BackgroundTask.fromJson(
        asking.toJson()..['mood'] = 'calmo',
      );
      expect(withExtra.copyWith(stepCount: 2).extra, {'mood': 'calmo'});
    });

    test('a task with no events writes no «events» key', () {
      final none = asking.copyWith(events: const []);
      expect(none.toJson().containsKey('events'), isFalse);
    });
  });
}
