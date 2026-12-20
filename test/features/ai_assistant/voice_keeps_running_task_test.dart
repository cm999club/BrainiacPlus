import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OnlineOllama extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
}

class _MemoryStore implements ChatHistoryStore {
  @override
  Future<List<AiMessage>> load() async => const [];
  @override
  Future<void> save(List<AiMessage> messages) async {}
  @override
  Future<void> clear() async {}
}

/// Sorgente muta: il controller dell'orecchio si esercita senza hardware.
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
  Future<void> close() async {
    _open = false;
  }
}

/// La voce finta: ricorda cosa le si fa dire.
class _FakeSpeaker extends VoiceOutputService {
  _FakeSpeaker() : super(home: '/fake');

  final spoken = <String>[];

  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return true;
  }
}

/// Una chiamata al modello che non risponde finché non la si rilascia o
/// la si interrompe: la forma di un passo lungo di un compito agente.
class _BlockingChat {
  final calls = Completer<void>();
  final release = Completer<AgentChatReply>();
  var aborted = false;

  Future<AgentChatReply> call(
    List<AgentTurn> conversation, {
    CancellationSignal? signal,
  }) {
    if (!calls.isCompleted) calls.complete();
    final done = Completer<AgentChatReply>();
    signal?.attachAbort(() {
      aborted = true;
      if (!done.isCompleted) done.completeError(const AgentRunCancelled());
    });
    release.future.then((r) {
      if (!done.isCompleted) done.complete(r);
    });
    return done.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('voice_keeps_task');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// La chat vera dipende dalla conversazione attiva come in produzione:
  /// una sessione nuova ricostruisce il controller (ed è così che la voce
  /// fermava il compito).
  ProviderContainer containerWith(_BlockingChat chat, _FakeSpeaker speaker) {
    final workspace = Directory('${dir.path}/ws')..createSync();
    return ProviderContainer(
      overrides: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
        chatSessionsDirProvider.overrideWithValue(() async => dir),
        voiceOutputServiceProvider.overrideWithValue(speaker),
        chatHistoryStoreProvider.overrideWith((ref) {
          ref.watch(activeProjectProvider);
          ref.watch(activeChatSessionIdProvider);
          return _MemoryStore();
        }),
        aiChatControllerProvider.overrideWith(
          (ref) => AiChatController(
            _OnlineOllama(),
            AiOrchestratorService(
              registry: AgentRegistry(),
              guardrails: AiGuardrailsService(),
            ),
            AgentResponseParser(),
            agentRunner: AgenticRunner(
              chat: chat.call,
              executor: AgentToolExecutor(
                workspaceRoot: workspace.path,
                runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
              ),
            ),
            historyStore: ref.watch(chatHistoryStoreProvider),
            scopeGate: ChatScopeGate.read(ref.read),
            checkpointRoot: () => Directory('${dir.path}/cp'),
          ),
        ),
      ],
    );
  }

  test('a voice conversation started while an agent task runs in the '
      'global chat does not end the task, and its turn is answered when '
      'the task ends', () async {
    final chat = _BlockingChat();
    final speaker = _FakeSpeaker();
    final container = containerWith(chat, speaker);
    addTearDown(container.dispose);
    // La chat è a schermo, come quando si lancia un compito.
    container.listen(aiChatControllerProvider, (_, _) {});
    await container.read(chatSessionsProvider(null).notifier).ready;
    final sessionBefore = container.read(activeChatSessionIdProvider);

    final chatController = container.read(aiChatControllerProvider.notifier);
    final task = chatController.sendAgentTask('lavoro lungo');
    await chat.calls.future;
    expect(container.read(chatTaskRunningProvider), isTrue);

    final ear = container.read(ambientListeningProvider.notifier);
    final sent = <String>[];
    final answered = Completer<void>();
    ear.sendAndSpeak = (request) async {
      sent.add(request);
      if (!answered.isCompleted) answered.complete();
    };

    await ear.handleHeard(
      const AmbientHeard('brainiac che ore sono', addressed: true),
    );

    expect(
      chat.aborted,
      isFalse,
      reason: 'talking to the assistant must not stop a running task',
    );
    expect(
      identical(
        container.read(aiChatControllerProvider.notifier),
        chatController,
      ),
      isTrue,
      reason: 'the chat holding the task is not rebuilt under it',
    );
    expect(container.read(activeChatSessionIdProvider), sessionBefore);
    expect(
      sent,
      isEmpty,
      reason:
          'the chat is busy: the voice turn waits instead of '
          'interleaving with the task',
    );
    expect(
      speaker.spoken,
      hasLength(1),
      reason: 'whoever spoke to the room hears why there is no answer yet',
    );
    expect(speaker.spoken.single, contains('compito'));

    chat.release.complete(
      const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
    );
    await task;
    await answered.future.timeout(const Duration(seconds: 5));

    expect(sent, ['che ore sono'], reason: 'the voice turn is not lost');
    expect(
      container.read(activeChatSessionIdProvider),
      isNot(sessionBefore),
      reason:
          'once the task is over the voice conversation opens its own '
          'chat, as it always does',
    );
  });

  test('a voice turn heard while a project task runs waits too: it does not '
      'stream into the busy project chat', () async {
    final chat = _BlockingChat();
    final speaker = _FakeSpeaker();
    final container = containerWith(chat, speaker);
    addTearDown(container.dispose);
    container.read(activeProjectProvider.notifier).state = '/p/a';
    container.listen(aiChatControllerProvider, (_, _) {});

    final task = container
        .read(aiChatControllerProvider.notifier)
        .sendAgentTask('lavoro lungo');
    await chat.calls.future;

    final ear = container.read(ambientListeningProvider.notifier);
    final sent = <String>[];
    final answered = Completer<void>();
    ear.sendAndSpeak = (request) async {
      sent.add(request);
      if (!answered.isCompleted) answered.complete();
    };

    await ear.handleHeard(
      const AmbientHeard('brainiac che tempo fa', addressed: true),
    );
    expect(sent, isEmpty);
    expect(chat.aborted, isFalse);

    chat.release.complete(
      const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
    );
    await task;
    await answered.future.timeout(const Duration(seconds: 5));

    expect(sent, ['che tempo fa']);
    expect(
      container.read(activeProjectProvider),
      isNull,
      reason: 'the voice conversation lives in the global chat',
    );
  });
}
