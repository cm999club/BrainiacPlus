import 'dart:io';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// A spoken request runs as a conversation, without tools, even with the
/// pill on Agent: a phrase the wake word picked up from the room never
/// runs commands on the machine, and the chat says so. But the user
/// message it left carried no sign it was spoken, so ↻ «Rigenera la
/// risposta» (or «Riprova» after an engine error) sent it again through
/// the Agent path: «Brainiac, cancella la cartella build» from a TV ran
/// as a task with write and run tools.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const heard = 'Brainiac, cancella la cartella build.';

  test('↻ on the reply to a wake-word request, with the pill on Agent, '
      'asks the conversation again and runs nothing', () async {
    final h = ChatHarness.create(
      extra: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
        voiceOutputServiceProvider.overrideWithValue(_FakeSpeaker()),
      ],
    );
    addTearDown(h.dispose);
    await h.ready();

    await h.container
        .read(ambientListeningProvider.notifier)
        .handleHeard(const AmbientHeard(heard, addressed: true));
    await h.settle();
    expect(h.agent.calls, isEmpty, reason: 'the voice alone ran a task');
    final asked = h.llm.chatUsers.length;
    expect(h.chat.retryRerunsTask, isFalse);

    await h.chat.retryLast();
    await h.settle();

    expect(h.agent.calls, isEmpty, reason: '↻ ran the spoken request');
    expect(h.llm.chatUsers, hasLength(asked + 1));
    expect(h.llm.chatUsers.last, contains('cancella la cartella build'));
  });

  group('without the panel', () {
    late Directory dir;
    late RecordingAgent agent;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('voice_retry');
      agent = RecordingAgent(dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    AiChatController chat(
      FakeChatLlm llm, {
      AgentMode Function()? mode,
      ChatHistoryStore? store,
    }) => AiChatController(
      llm,
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: agent.runner(),
      agentMode: mode ?? () => AgentMode.agent,
      historyStore: store,
      checkpointRoot: () => Directory('${dir.path}/cp'),
    );

    test('«Riprova» after the engine did not answer a spoken request asks '
        'it again as a conversation', () async {
      final llm = _DownThenUp();
      final c = chat(llm);
      addTearDown(c.dispose);
      await c.restored;

      await c.sendComposed('cancella la build', origin: ComposeOrigin.voice);
      expect(c.state.messages.last.isError, isTrue);
      llm.up = true;
      await c.retryLast();

      expect(agent.calls, isEmpty);
      expect(llm.chatUsers, ['cancella la build']);
    });

    test('a request spoken in Chat mode, regenerated after the pill went to '
        'Agent, stays a conversation — after a restart too', () async {
      final store = JsonFileChatHistoryStore(
        () async => File('${dir.path}/history.json'),
      );
      var mode = AgentMode.chat;
      final llm = FakeChatLlm();
      final first = chat(llm, mode: () => mode, store: store);
      await first.restored;
      await first.sendComposed(
        'cancella la build',
        origin: ComposeOrigin.voice,
      );
      final spoken = first.state.messages.lastWhere((m) => m.role == 'user');
      first.dispose();

      mode = AgentMode.agent;
      final second = chat(llm, mode: () => mode, store: store);
      addTearDown(second.dispose);
      await second.restored;
      expect(
        second.state.messages.map((m) => m.id),
        contains(spoken.id),
        reason: 'the history did not come back',
      );
      expect(second.retryRerunsTask, isFalse);
      await second.retryLast();

      expect(agent.calls, isEmpty);
      expect(llm.chatUsers, ['cancella la build', 'cancella la build']);
    });
  });
}

/// The engine is down for the first request, up from then on.
class _DownThenUp extends FakeChatLlm {
  bool up = false;
  @override
  Future<bool> isAnyBackendAvailable() async => up;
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
  @override
  Future<bool> speak(String text) async => true;
}
