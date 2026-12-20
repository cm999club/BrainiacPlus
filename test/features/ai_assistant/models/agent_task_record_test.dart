import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a run report keeps its task record through the history file', () {
    final message = assistantMessage(
      '⚠️ **Fermo al limite di 12 passi.**',
      agentId: 'coordinator',
      intent: 'action',
      task: const AgentTaskRecord(
        request: 'correggi gli errori di build',
        checkpointId: 'cp1',
        changed: ['lib/a.dart'],
        digest: 'Stopped after 12 steps, unfinished.',
        resumable: true,
        planMode: true,
      ),
    );

    final back = AiMessage.fromJson(message.toJson()).task!;

    expect(back.request, 'correggi gli errori di build');
    expect(back.checkpointId, 'cp1');
    expect(back.changed, ['lib/a.dart']);
    expect(back.digest, startsWith('Stopped'));
    expect(back.resumable, isTrue);
    expect(back.planMode, isTrue);
  });

  // F4 spec §5.5, commit 22: the folder the run worked in and the files a
  // plan proposed travel with the record, so the impact strip can be drawn
  // under the report after a restart; a record from before has neither.
  test('the run folder and the proposed files survive the history file', () {
    final message = assistantMessage(
      '📋 **Piano pronto**',
      task: const AgentTaskRecord(
        request: 'aggiungi i livelli',
        digest: 'Planned.',
        planMode: true,
        proposed: ['lib/game/levels.dart'],
        root: '/home/u/BrainiacPlus/agent_workspace/rete7',
      ),
    );

    final json = message.toJson();
    final back = AiMessage.fromJson(json).task!;

    expect(back.proposed, ['lib/game/levels.dart']);
    expect(back.root, '/home/u/BrainiacPlus/agent_workspace/rete7');
    expect(back.changed, isEmpty);
  });

  test('a record saved before roots has no root and proposes nothing', () {
    final old = {
      ...assistantMessage('✅ **Fatto:** modificato lib/a.dart').toJson(),
      'task': {
        'request': 'r',
        'digest': 'd',
        'changed': ['lib/a.dart'],
        'resumable': false,
      },
    };

    final task = AiMessage.fromJson(old).task!;

    expect(task.root, isNull);
    expect(task.proposed, isEmpty);
    expect(task.changed, ['lib/a.dart']);
    // Nothing new is written for a record without them.
    final again = task.toJson();
    expect(again.containsKey('root'), isFalse);
    expect(again.containsKey('proposed'), isFalse);
  });

  test('messages without a record, or with a damaged one, still load', () {
    final plain = userMessage('ciao').toJson();
    expect(AiMessage.fromJson(plain).task, isNull);

    final damaged = {
      ...assistantMessage('resoconto').toJson(),
      'task': {'request': 42},
    };
    final loaded = AiMessage.fromJson(damaged);
    expect(loaded.content, 'resoconto');
    expect(loaded.task, isNull);
  });
}
