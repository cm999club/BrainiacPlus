// An age secret key the person pastes (or dictates) in the chat never goes
// to the model, nor to a cloud engine (spec 2026-11-23-env-github, §6.8):
// the prompt built from the message hides it, in chat and in agent mode,
// and later turns' history too. The message shown in the chat keeps it as
// typed: it is the person's text, on the person's PC.
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// Shape-valid fake: not a real key.
final _key = 'AGE-SECRET-KEY-1${'Q' * 58}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('chat: the prompt and the history hide the key', () async {
    final h = ChatHarness.create(mode: AgentMode.chat);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('ecco la mia chiave $_key, salvala');
    await h.until(() => h.llm.chatUsers.isNotEmpty);
    expect(h.llm.chatUsers.single, isNot(contains(_key)));
    expect(h.llm.chatUsers.single, contains(kAgeKeyHidden));
    final shown = h.chat.state.messages.lastWhere((m) => m.role == 'user');
    expect(shown.content, contains(_key));

    await h.until(() => !h.chat.state.isLoading);
    await h.chat.sendComposed('e adesso?');
    await h.until(() => h.llm.chatCalls.length == 2);
    for (final m in h.llm.chatCalls.last) {
      expect(m.content, isNot(contains(_key)), reason: m.role);
    }
  });

  test('agent: the request the run gets hides the key', () async {
    final h = ChatHarness.create(mode: AgentMode.agent);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('usa questa chiave: $_key');
    await h.until(() => h.agent.calls.isNotEmpty);
    for (final turn in h.agent.calls.first) {
      expect(turn.content, isNot(contains(_key)), reason: turn.role);
    }
    expect(
      h.agent.calls.first.any((t) => t.content.contains(kAgeKeyHidden)),
      isTrue,
    );
  });

  test('background: the queued request hides the key', () async {
    final queued = <String>[];
    final agent = RecordingAgent(Directory.systemTemp);
    final chat = AiChatController(
      FakeChatLlm(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: agent.runner(),
      agentMode: () => AgentMode.agent,
      backgroundMode: () => true,
      enqueueBackground: (prompt, {required planMode}) {
        queued.add(prompt);
        return 'bgtask:${queued.length}';
      },
      historyStore: MemoryChatHistory(),
    );
    addTearDown(chat.dispose);
    await chat.restored;
    await chat.sendComposed('usa questa chiave: $_key');
    expect(queued, hasLength(1));
    expect(queued.single, isNot(contains(_key)));
    expect(queued.single, contains(kAgeKeyHidden));
  });

  // Post-merge review F4 (a): with a file attached, the prompt is the typed
  // text plus the file; the key typed in the text is hidden too.
  test('chat: a key typed next to an attached file is hidden', () async {
    final h = ChatHarness.create(mode: AgentMode.chat);
    addTearDown(h.dispose);
    final notes = File('${h.project}/notes.txt')..writeAsStringSync('ciao\n');
    await h.ready();
    await h.chat.sendComposed(
      'la chiave è $_key, guarda il file',
      attachments: [ChatAttachment.forFile(notes.path)],
    );
    await h.until(() => h.llm.chatUsers.isNotEmpty);
    expect(h.llm.chatUsers.single, contains('ciao'));
    expect(h.llm.chatUsers.single, isNot(contains(_key)));
    for (final m in h.llm.chatCalls.last) {
      expect(m.content, isNot(contains(_key)), reason: m.role);
    }
  });

  // Post-merge review F4 (b): in agent mode, the key of turn 1 is not in
  // the history turn 2 hands the run.
  test('agent: a later run gets the earlier key hidden', () async {
    final h = ChatHarness.create(mode: AgentMode.agent);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('usa questa chiave: $_key');
    await h.until(() => h.agent.calls.isNotEmpty);
    await h.until(() => !h.chat.state.isLoading);
    await h.chat.sendComposed('e adesso continua');
    await h.until(() => h.agent.calls.length == 2);
    for (final turn in h.agent.calls.last) {
      expect(turn.content, isNot(contains(_key)), reason: turn.role);
    }
  });

  // Post-merge review F4 (c): an assistant message holding the key (the
  // model quoted it back once) is hidden when it goes back as history.
  test(
    'chat: an assistant message with the key is hidden as history',
    () async {
      final h = ChatHarness.create(
        mode: AgentMode.chat,
        seed: [
          seedMessage('u0', 'user', 'come si chiama la chiave?'),
          seedMessage('a0', 'assistant', 'La tua chiave è $_key.'),
        ],
      );
      addTearDown(h.dispose);
      await h.ready();
      await h.chat.sendComposed('grazie');
      await h.until(() => h.llm.chatCalls.isNotEmpty);
      for (final m in h.llm.chatCalls.last) {
        expect(m.content, isNot(contains(_key)), reason: m.role);
      }
    },
  );

  test('attachments and tool texts hide it too', () {
    expect(hideCloudKeys('k=$_key'), 'k=$kAgeKeyHidden');
    expect(hideCloudKeys('k=${_key.toLowerCase()}'), 'k=$kAgeKeyHidden');
  });
}
