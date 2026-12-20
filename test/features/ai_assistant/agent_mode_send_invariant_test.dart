import 'dart:io';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

import '../../support/find_tooltip.dart';

/// The invariant behind the 2026-10-12 incident: with the pill on Agent,
/// every send a user can make either runs the agent, or says plainly —
/// before the reply — that this one does not. The model is never told to
/// send the user to Agent mode when the pill already says Agent. And every
/// send stamps the session it belongs to.
///
/// One row per entry point: the composer, ↻, a suggestion chip, the voice,
/// and the project page's direct tasks (console «Risolvi con AI», a plan
/// step).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Ran the agent, or a note saying it did not came before the reply.
  void expectAgentOrNote(ChatHarness h, List<AiMessage> messages) {
    if (h.agent.calls.isNotEmpty) return;
    final note = messages.indexWhere(
      (m) => m.content.contains('Modalità Agent attiva'),
    );
    final reply = messages.lastIndexWhere(
      (m) => m.role == 'assistant' && m.agentId == 'ai_assistant',
    );
    expect(note, isNot(-1), reason: 'no agent run and no note');
    expect(note, lessThan(reply), reason: 'the note comes after the reply');
  }

  group('from the panel', () {
    testWidgets('the composer', (tester) async {
      final h = await pumpChatPanel(tester, stoppedTaskTranscript());
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatInputBar),
          matching: find.byType(TextField),
        ),
        'correggi gli errori di build',
      );
      await tester.pump();
      await tapAndRun(tester, find.byIcon(AppIcons.send));

      expectAgentOrNote(h, h.messages);
      expect(h.anyChatToldToSwitch, isFalse);
      expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));
      await tearDownPanel(tester, h);
    });

    testWidgets('↻ on the last reply', (tester) async {
      final h = await pumpChatPanel(tester, chatAnsweredTranscript());
      // A reply to «continua»: ↻ takes up the task it continues.
      await tapAndRun(tester, findTooltip('Riprova il compito'));

      expectAgentOrNote(h, h.messages);
      expect(h.anyChatToldToSwitch, isFalse);
      expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));
      await tearDownPanel(tester, h);
    });

    testWidgets('a suggestion chip on a fresh chat', (tester) async {
      final h = await pumpChatPanel(tester, const []);
      await tapAndRun(tester, find.byType(ActionChip).first);

      expectAgentOrNote(h, h.messages);
      expect(h.anyChatToldToSwitch, isFalse);
      expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));
      await tearDownPanel(tester, h);
    });
  });

  test('the project page\'s direct task (console «Risolvi con AI», a plan '
      'step) runs the agent and stamps the session', () async {
    final h = ChatHarness.create(seed: stoppedTaskTranscript());
    addTearDown(h.dispose);
    await h.ready();

    await h.chat.sendAgentTask('Risolvi questo errore della console');

    expect(h.agent.calls, isNotEmpty);
    expect(h.sessionUpdatedAt, isNot(kStaleUpdatedAt));
  });

  test('the voice, with the pill on Agent: a conversation that says so '
      'first, and never sends the user to the mode they are in', () async {
    final speaker = _FakeSpeaker();
    final h = ChatHarness.create(
      extra: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
        voiceOutputServiceProvider.overrideWithValue(speaker),
      ],
    );
    addTearDown(h.dispose);
    await h.ready();

    await h.container
        .read(ambientListeningProvider.notifier)
        .handleHeard(
          const AmbientHeard('Brainiac, continua.', addressed: true),
        );
    await h.settle();

    expect(h.llm.chatSystems, isNotEmpty, reason: 'the voice was answered');
    expectAgentOrNote(h, h.messages);
    expect(h.anyChatToldToSwitch, isFalse);
    expect(speaker.spoken, isNotEmpty, reason: 'the reply is still spoken');
    // The voice opens its own global conversation: that one is stamped.
    final voice = h.container.read(chatSessionsProvider(null));
    expect(
      voice.sessions.firstWhere((s) => s.id == voice.activeId).updatedAt,
      isNotNull,
    );
  });

  group('the conversation prompt knows the mode', () {
    final orchestrator = AiOrchestratorService(
      registry: AgentRegistry(),
      guardrails: AiGuardrailsService(),
    );

    test('in Chat mode it may point to Agent mode', () {
      expect(
        orchestrator.route('crea un file').systemPrompt,
        contains('switch to Agent mode'),
      );
    });

    test('with the pill on Agent it never does', () {
      for (final reason in [
        ConversationReason.executorUnavailable,
        ConversationReason.voice,
      ]) {
        final prompt = orchestrator
            .route('crea un file', reason: reason)
            .systemPrompt;
        expect(prompt, contains(kNoToolsPrompt));
        expect(prompt, isNot(contains('switch to Agent mode')));
        expect(prompt, contains('already on'));
      }
    });
  });

  test('outside the controller, nothing reaches the plain chat directly: '
      'every send goes through sendComposed, which reads the mode', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.endsWith('controllers/ai_chat_controller.dart')) continue;
      final text = f.readAsStringSync();
      if (text.contains('.sendMessageStream(') ||
          text.contains('.sendMessage(')) {
        offenders.add(f.path);
      }
    }
    expect(offenders, isEmpty);
  });
}

class _SilentSource implements AudioSource {
  bool _open = false;
  @override
  String get label => 'sorgente finta';
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => _open;
  @override
  Future<bool> open() async => _open = true;
  @override
  Future<void> close() async => _open = false;
}

class _FakeSpeaker extends VoiceOutputService {
  _FakeSpeaker() : super(home: '/fake');
  final spoken = <String>[];
  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return true;
  }
}
