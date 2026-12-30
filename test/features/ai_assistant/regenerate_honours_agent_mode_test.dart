import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

import '../../support/find_tooltip.dart';

/// The 2026-10-12 incident: the pill said Agent, the user pressed ↻ on the
/// last bubble of a stopped task, and the answer came from the plain chat —
/// «TOOLS: you have NONE … switch to Agent mode» — with nothing executed
/// and the session's last-used stamp untouched. ↻, «Riprova» and the retry
/// on an unparsed tool call all went straight to the conversation branch,
/// whatever the mode said.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('↻ on a stopped task, in Agent mode, runs the task again — '
      'from the request it was working on, keeping its log', (tester) async {
    final h = await pumpChatPanel(tester, stoppedTaskTranscript());
    expect(findTooltip('Rigenera la risposta'), findsNothing);

    await tapAndRun(tester, findTooltip('Riprova il compito'));

    expect(h.agent.calls, isNotEmpty, reason: 'the agent never ran');
    // The task itself, not the memory: the memory holds the build log
    // whatever the run is given.
    expect(
      h.agent.calls.first.last.content,
      kBuildLog,
      reason: 'the bare «continua» is not the task: the build log is',
    );
    expect(
      h.messages.lastWhere((m) => m.task != null).task!.request,
      kBuildLog,
    );
    expect(h.llm.chatSystems.where((s) => s.contains(kNoToolsPrompt)), isEmpty);
    // The run's bubbles record what happened: they stay.
    expect(h.messages.map((m) => m.id), containsAll(['a1', 'a2', 'a3']));
    expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));

    await tearDownPanel(tester, h);
  });

  testWidgets('↻ on a chat reply to «continua», in Agent mode, takes up the '
      'task it continues — not the bare word — and says so', (tester) async {
    final h = await pumpChatPanel(tester, chatAnsweredTranscript());
    expect(findTooltip('Rigenera la risposta'), findsNothing);

    await tapAndRun(tester, findTooltip('Riprova il compito'));

    expect(h.agent.calls, isNotEmpty);
    // The request the run is given, and the one it is recorded under.
    expect(h.agent.calls.first.last.content, kBuildLog);
    expect(
      h.messages.lastWhere((m) => m.task != null).task!.request,
      kBuildLog,
    );
    expect(h.llm.chatSystems.where((s) => s.contains(kNoToolsPrompt)), isEmpty);
    expect(h.anyChatToldToSwitch, isFalse);
    // The chat reply being replaced is gone; the question is asked once.
    expect(h.messages.any((m) => m.id == 'a4'), isFalse);
    expect(
      h.messages.where((m) => m.role == 'user' && m.content == 'continua'),
      hasLength(1),
    );
    expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));

    await tearDownPanel(tester, h);
  });

  testWidgets('↻ on a chat reply to any other question, in Agent mode, asks '
      'it again through the agent', (tester) async {
    final h = await pumpChatPanel(tester, [
      ...chatAnsweredTranscript().take(4),
      seedMessage('u3', 'user', 'come si chiama il widget principale?'),
      seedMessage(
        'a4',
        'assistant',
        'Si chiama Rete7App.',
        agentId: 'ai_assistant',
        intent: 'unknown',
      ),
    ]);

    await tapAndRun(tester, findTooltip('Rigenera la risposta'));

    expect(
      h.agent.calls.first.last.content,
      'come si chiama il widget principale?',
    );
    expect(h.messages.any((m) => m.id == 'a4'), isFalse);

    await tearDownPanel(tester, h);
  });

  testWidgets('«Riprova» on an error, in Agent mode, runs the agent', (
    tester,
  ) async {
    final h = await pumpChatPanel(tester, [
      seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
      seedMessage('u1', 'user', 'correggi gli errori di build'),
      seedMessage(
        'e1',
        'assistant',
        '**Il motore AI non risponde.**',
        isError: true,
      ),
    ]);

    await tapAndRun(tester, find.widgetWithText(OutlinedButton, 'Riprova'));

    expect(h.agent.calls, isNotEmpty);
    expect(h.agent.transcript, contains('correggi gli errori di build'));
    expect(h.llm.chatSystems, isEmpty);
    expect(h.messages.any((m) => m.isError), isFalse);

    await tearDownPanel(tester, h);
  });

  testWidgets('the retry on an unparsed tool call, in Agent mode, runs the '
      'agent', (tester) async {
    final h = await pumpChatPanel(tester, [
      seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
      seedMessage('u1', 'user', 'elenca i file del progetto'),
      seedMessage(
        'a1',
        'assistant',
        '<tool_call><function=Bash>ls</function></tool_call>',
        agentId: 'ai_assistant',
        intent: 'unknown',
      ),
    ]);

    await tapAndRun(tester, find.widgetWithText(TextButton, 'Riprova'));

    expect(h.agent.calls, isNotEmpty);
    expect(h.llm.chatSystems, isEmpty);

    await tearDownPanel(tester, h);
  });

  testWidgets('in Chat mode ↻ still asks the conversation again', (
    tester,
  ) async {
    final h = await pumpChatPanel(
      tester,
      chatAnsweredTranscript(),
      mode: AgentMode.chat,
    );

    await tapAndRun(tester, findTooltip('Rigenera la risposta'));

    expect(h.agent.calls, isEmpty);
    expect(h.llm.chatSystems.single, contains(kNoToolsPrompt));
    expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));

    await tearDownPanel(tester, h);
  });

  group('sendComposed, without the panel', () {
    AiChatController controller({
      required FakeChatLlm llm,
      RecordingAgent? agent,
      List<String>? queued,
    }) => AiChatController(
      llm,
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: agent?.runner(),
      agentMode: () => AgentMode.agent,
      enqueueBackground: (prompt, {required planMode, words}) {
        queued?.add(prompt);
        return 'bgtask:1';
      },
    );

    test('a task sent to the background is queued, and the next one '
        'runs here again', () async {
      final queued = <String>[];
      final agent = RecordingAgent(Directory.systemTemp);
      final chat = controller(llm: FakeChatLlm(), agent: agent, queued: queued);
      addTearDown(chat.dispose);
      await chat.sendComposed('rifai la build', background: true);
      expect(queued, ['rifai la build']);
      expect(agent.calls, isEmpty);
      expect(chat.state.messages.last.content, contains('background'));

      // The choice was for that task: there is no switch to turn off.
      await chat.sendComposed('ora i test');
      expect(queued, ['rifai la build']);
      expect(agent.calls, isNotEmpty);
    });

    test('Agent mode with no executor says so before the conversation '
        'answers, and ↻ after it asks the question again', () async {
      final llm = FakeChatLlm();
      final chat = controller(llm: llm);
      addTearDown(chat.dispose);
      await chat.sendComposed('che ore sono?');
      final texts = chat.state.messages.map((m) => m.content).toList();
      final note = texts.indexWhere((t) => t.contains('Modalità Agent'));
      expect(note, greaterThan(0));
      expect(note, lessThan(texts.length - 1));
      await chat.retryLast();
      expect(llm.chatUsers, ['che ore sono?', 'che ore sono?']);
    });

    test('the note is not a run\'s report: the turn it closes is not '
        'remembered as a task, with the pill on Plan too', () async {
      // Plan, so the note does not start with the old «Modalità Agent
      // attiva,» that is excluded by its text: only its intent tells it
      // from a run's report.
      final store = MemoryChatHistory();
      final agent = RecordingAgent(Directory.systemTemp);
      AgenticRunner? runner;
      AiChatController open() => AiChatController(
        FakeChatLlm(),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        runner: () => runner,
        agentMode: () => AgentMode.plan,
        historyStore: store,
      );
      // No executor: each send posts the note, then the conversation
      // answers. The second note closes the first question's turn.
      final first = open();
      await first.restored;
      await first.sendComposed('che ore sono?');
      await first.sendComposed('e che giorno è?');
      expect(
        store.saved.where((m) => m.content.startsWith('Modalità Plan attiva')),
        hasLength(2),
      );
      first.dispose();

      // The executor is back, after a restart: the agent's memory is
      // rebuilt from the history.
      runner = agent.runner(planMode: true);
      final second = open();
      addTearDown(second.dispose);
      await second.restored;
      await second.sendComposed('prepara il piano');

      final told = agent.calls.first.map((t) => t.content).toList();
      expect(told.last, 'prepara il piano');
      expect(
        told,
        isNot(contains('che ore sono?')),
        reason: 'a conversation turn was remembered as a task',
      );
    });
  });
}
