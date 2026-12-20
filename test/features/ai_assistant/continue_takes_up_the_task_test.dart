import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// A typed «continua» asks to take up the task the chat was working on.
/// It only did when the very last message was a run that could be
/// resumed. In the real rete7 chat the last turn was a conversation — a
/// «continua» answered without tools, «passa ad Agent mode» — so with the
/// pill on Agent a new task started whose whole request was the word
/// «continua», and that is the request its record kept: every later
/// «Continua» took up «continua» again.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  AiMessage report(ChatHarness h) =>
      h.messages.lastWhere((m) => m.task != null);

  for (final (name, transcript) in [
    ('after a conversation reply (the rete7 chat)', chatAnsweredTranscript),
    ('after a run that stopped', stoppedTaskTranscript),
  ]) {
    test('typed «continua» $name, saved before task records existed, runs '
        'the build-log task', () async {
      final h = ChatHarness.create(seed: transcript());
      addTearDown(h.dispose);
      await h.ready();

      await h.chat.sendComposed('continua');

      expect(h.agent.calls, hasLength(1));
      expect(h.agent.calls.first.last.content, kBuildLog);
      expect(report(h).task!.request, kBuildLog);
      // What the user typed stays what the bubble says.
      expect(h.messages.lastWhere((m) => m.role == 'user').content, 'continua');
    });
  }

  test('a run stopped at the limit, a «continua» answered in Chat mode, '
      'then «continua» in Agent mode: the stopped run is resumed', () async {
    final h = ChatHarness.create();
    addTearDown(h.dispose);
    h.agent
      ..maxIterations = 1
      ..script = [kReadReply];
    await h.ready();
    await h.chat.sendComposed('correggi gli errori di build');
    final stopped = h.messages.last;
    expect(h.chat.canResume(stopped.id), isTrue);

    final mode = h.container.read(agentModeProvider.notifier);
    mode.state = AgentMode.chat;
    await h.chat.sendComposed('continua');
    expect(h.agent.calls, hasLength(1), reason: 'Chat mode ran the agent');
    mode.state = AgentMode.agent;
    await h.chat.sendComposed('continua');

    expect(h.agent.calls, hasLength(2));
    // The suspended run itself, not a new task: its own transcript goes
    // on, with the note that says to continue.
    final resumed = h.agent.calls[1];
    expect(resumed[1].content, 'correggi gli errori di build');
    expect(resumed.last.content, contains('Continue the same task'));
    expect(h.chat.canResume(stopped.id), isFalse);
    expect(report(h).task!.request, 'correggi gli errori di build');
  });

  test('«continua» after a conversation about something else is not a '
      'task to take up: it goes to the agent as it is', () async {
    final h = ChatHarness.create(
      seed: [
        ...stoppedTaskTranscript(),
        seedMessage('u3', 'user', 'che ore sono?'),
        seedMessage(
          'a4',
          'assistant',
          'Sono le 3.',
          agentId: 'ai_assistant',
          intent: 'unknown',
        ),
      ],
    );
    addTearDown(h.dispose);
    await h.ready();

    await h.chat.sendComposed('continua');

    expect(h.agent.calls.first.last.content, 'continua');
  });

  test('↻ says it reruns a task on a chat reply to «continua» only in a '
      'mode that executes', () async {
    final h = ChatHarness.create(seed: chatAnsweredTranscript());
    addTearDown(h.dispose);
    await h.ready();
    expect(h.chat.retryRerunsTask, isTrue);

    h.container.read(agentModeProvider.notifier).state = AgentMode.chat;
    expect(h.chat.retryRerunsTask, isFalse);
  });

  /// ↻ on a run asks for that task again: the request it was working on,
  /// not the «continua» that took it up. Once that run finished, a
  /// «continua» sent as it is starts nothing of the sort.
  for (final record in [false, true]) {
    test('↻ on a finished run that a «continua» took up runs the build-log '
        'task again${record ? ', from its record' : ''}', () async {
      final h = ChatHarness.create(
        seed: continuedThenFinishedTranscript(record: record),
      );
      addTearDown(h.dispose);
      await h.ready();
      expect(h.chat.retryRerunsTask, isTrue);

      await h.chat.retryLast();

      expect(h.agent.calls, hasLength(1));
      expect(h.agent.calls.first.last.content, kBuildLog);
      expect(report(h).task!.request, kBuildLog);
      // The run's log stays: its bubbles record what really happened.
      expect(h.messages.map((m) => m.id), containsAll(['a1', 'a2', 'a3']));
    });
  }

  test('a note between the stopped run and the «continua» does not hide '
      'the stop', () async {
    // The executor was away for a moment: its note closes the stopped
    // run's turn, before the «continua» answered without tools.
    final h = ChatHarness.create(
      seed: [
        ...stoppedTaskTranscript().take(4),
        seedMessage(
          'n1',
          'assistant',
          'Modalità Agent attiva, ma l\'esecutore non è disponibile: questo '
              'messaggio parte come conversazione, senza strumenti.',
          agentId: 'coordinator',
          intent: 'note',
        ),
        ...chatAnsweredTranscript().skip(4),
      ],
    );
    addTearDown(h.dispose);
    await h.ready();

    await h.chat.sendComposed('continua');

    expect(h.agent.calls.first.last.content, kBuildLog);
  });

  /// Only a task that stopped is taken up. A «procedi» after a finished
  /// task ran the finished task again: the commit the user agreed to was
  /// never asked for.
  group('a «continua» after a task that did not stop', () {
    const request = 'aggiungi una riga al CHANGELOG';
    AiMessage report(
      String content, {
      bool resumable = false,
      bool plan = false,
    }) => AiMessage(
      id: 'r1',
      role: 'assistant',
      content: content,
      timestamp: DateTime(2026, 10, 11, 19, 13),
      agentId: 'coordinator',
      intent: 'action',
      task: AgentTaskRecord(
        request: request,
        digest: 'Done.',
        resumable: resumable,
        planMode: plan,
      ),
    );
    List<AiMessage> asked(List<AiMessage> turn) => [
      seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
      seedMessage('u1', 'user', request),
      ...turn,
    ];

    for (final (name, seed, said) in [
      (
        'that finished',
        asked([
          report(
            '✅ **Fatto:** modificato CHANGELOG.md\n\nRiga aggiunta. Vuoi '
            'che faccia anche il commit?',
          ),
        ]),
        'procedi',
      ),
      (
        'that was a plan, now ready',
        asked([report('📋 **Piano pronto**.', plan: true)]),
        'procedi',
      ),
      (
        'handed to the background queue',
        asked([
          seedMessage(
            'q1',
            'assistant',
            '🛰️ Queued as a background task — track it in the Agents '
                'panel.',
            agentId: 'coordinator',
            intent: 'action',
          ),
        ]),
        'continua',
      ),
      (
        'that stopped, and whose changes were undone',
        asked([
          report('⚠️ **Fermo al limite di 12 passi.**', resumable: true),
          seedMessage(
            'n1',
            'assistant',
            '↩️ **Modifiche annullate:** ripristinati 1 file com\'erano '
                'prima di quel compito.',
            agentId: 'coordinator',
            intent: 'action',
          ),
        ]),
        'continua',
      ),
      (
        'that finished, saved before task records existed',
        asked([
          seedMessage(
            'a1',
            'assistant',
            '✓ scrive CHANGELOG.md',
            agentId: 'action',
            intent: 'action',
          ),
          seedMessage(
            'a2',
            'assistant',
            '✅ **Fatto:** modificato CHANGELOG.md',
            agentId: 'coordinator',
            intent: 'action',
          ),
        ]),
        'avanti',
      ),
    ]) {
      test('$name: «$said» goes to the agent as it is', () async {
        final h = ChatHarness.create(seed: seed);
        addTearDown(h.dispose);
        await h.ready();

        await h.chat.sendComposed(said);

        expect(h.agent.calls, hasLength(1));
        expect(h.agent.calls.first.last.content, said);
        expect(h.messages.lastWhere((m) => m.task != null).task!.request, said);
      });

      test('$name: ↻ on a chat reply to «$said» does not say it reruns '
          'the task', () async {
        final h = ChatHarness.create(
          seed: [
            ...seed,
            seedMessage('u2', 'user', said),
            seedMessage(
              'c1',
              'assistant',
              'Fatto, nient\'altro da fare.',
              agentId: 'ai_assistant',
              intent: 'unknown',
            ),
          ],
        );
        addTearDown(h.dispose);
        await h.ready();

        expect(h.chat.retryRerunsTask, isFalse);
      });
    }

    test('a «continua» that ran as its own task after a finished one, and '
        'stopped, is taken up as itself — the finished task does not run '
        'again', () async {
      // Saved before task records: only the closing lines tell.
      final h = ChatHarness.create(
        seed: asked([
          seedMessage(
            'a1',
            'assistant',
            '✅ **Fatto:** modificato CHANGELOG.md',
            agentId: 'coordinator',
            intent: 'action',
          ),
          seedMessage('u2', 'user', 'continua'),
          seedMessage(
            'a2',
            'assistant',
            '⏹ **Compito fermato** dopo 3 passi: una parte del lavoro '
                'potrebbe essere già stata applicata.',
            agentId: 'coordinator',
            intent: 'action',
          ),
        ]),
      );
      addTearDown(h.dispose);
      await h.ready();

      await h.chat.sendComposed('continua');

      expect(h.agent.calls.first.last.content, 'continua');
    });
  });
}
