import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// The note that says a message runs as a conversation, without tools,
/// while the pill says the assistant executes.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Index of the tool-less note, checked to come before the last reply.
  int noteBeforeReply(List<AiMessage> messages) {
    final note = messages.indexWhere(
      (m) => m.intent == 'note' && m.content.contains('senza strumenti'),
    );
    final reply = messages.lastIndexWhere(
      (m) => m.role == 'assistant' && m.agentId == 'ai_assistant',
    );
    expect(note, isNot(-1), reason: 'no note');
    expect(note, lessThan(reply), reason: 'the note comes after the reply');
    return note;
  }

  test('after «Svuota la chat», the next spoken request says again that '
      'it runs without tools', () async {
    final h = ChatHarness.create();
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('ciao', origin: ComposeOrigin.voice);
    noteBeforeReply(h.messages);

    h.chat.clearChat();
    await h.settle();
    await h.chat.sendComposed(
      'correggi gli errori di build',
      origin: ComposeOrigin.voice,
    );

    expect(h.agent.calls, isEmpty);
    noteBeforeReply(h.messages);
  });

  group('the notes and the prompt name the mode the pill is on', () {
    for (final mode in [AgentMode.agent, AgentMode.plan]) {
      final other = mode == AgentMode.agent ? AgentMode.plan : AgentMode.agent;

      test('${mode.label}: a spoken request', () async {
        final h = ChatHarness.create(mode: mode);
        addTearDown(h.dispose);
        await h.ready();

        await h.chat.sendComposed('ciao', origin: ComposeOrigin.voice);

        final note = h.messages[noteBeforeReply(h.messages)];
        expect(note.content, startsWith('Modalità ${mode.label} attiva,'));
        final prompt = h.llm.chatSystems.single;
        expect(prompt, contains('${mode.label} mode is already on'));
        expect(prompt, isNot(contains('${other.label} mode is already on')));
        expect(prompt, isNot(contains('switch to Agent mode')));
      });

      test('${mode.label}: no executor', () async {
        final llm = FakeChatLlm();
        final chat = AiChatController(
          llm,
          AiOrchestratorService(
            registry: AgentRegistry(),
            guardrails: AiGuardrailsService(),
          ),
          AgentResponseParser(),
          agentMode: () => mode,
        );
        addTearDown(chat.dispose);

        await chat.sendComposed('correggi gli errori di build');

        final note = chat.state.messages[noteBeforeReply(chat.state.messages)];
        expect(note.content, startsWith('Modalità ${mode.label} attiva,'));
        final prompt = llm.chatSystems.single;
        expect(prompt, contains('${mode.label} mode is already on'));
        expect(prompt, isNot(contains('${other.label} mode is already on')));
      });
    }
  });
}
