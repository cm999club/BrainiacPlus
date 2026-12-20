import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Ollama is never reachable in tests; sendMessage exits on the
/// availability check, after the pipeline and activity logging ran.
class OfflineOllamaService extends OllamaService {
  @override
  Future<bool> isAvailable() async => false;
}

/// Reports available and captures the messages passed to [chat], so a test can
/// assert what system prompt reached the model.
class CapturingOllamaService extends OllamaService {
  List<ChatMessage>? captured;

  /// The parameters of the last [chat].
  ModelParams? capturedParams;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    captured = messages;
    capturedParams = params;
    return 'ok';
  }
}

/// Streams whatever the test pushes, and ends with an error when the
/// request is cancelled — the way dio aborts a real stream.
class ScriptedStreamService extends OllamaService {
  final chunks = StreamController<String>();
  CancelToken? token;

  /// What the last [chatStream] was asked with.
  ModelParams? params;

  /// What the backend says when the stream ends.
  String? finishReason;

  @override
  String? get lastFinishReason => finishReason;

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) {
    token = cancelToken;
    this.params = params;
    cancelToken?.whenCancel.then((_) {
      if (!chunks.isClosed) {
        chunks.addError(Exception('cancelled'));
        chunks.close();
      }
    });
    return chunks.stream;
  }
}

/// Answers every stream with «ok» at once, and keeps what each was asked.
class _RecordingStreamService extends OllamaService {
  final seen = <ModelParams>[];

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) {
    seen.add(params);
    return Stream.value('ok');
  }
}

/// A stream that fails before its first chunk, so the chat falls back to
/// the non-streaming call; both record what they were asked.
class _StreamFailsService extends OllamaService {
  ModelParams? streamParams;
  ModelParams? chatParams;

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) {
    streamParams = params;
    return Stream.error(Exception('the stream failed at once'));
  }

  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    chatParams = params;
    return 'ok';
  }
}

void main() {
  late List<ActivityEntry> logged;
  late AiChatController controller;

  setUp(() {
    logged = [];
    controller = AiChatController(
      OfflineOllamaService(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      onActivity: logged.add,
    );
  });

  tearDown(() => controller.dispose());

  test('user queries are reported to the activity log', () async {
    await controller.sendMessage('che tempo fa domani?');

    expect(logged, hasLength(1));
    expect(logged.single.type, ActivityType.ai);
    expect(logged.single.title, 'AI query');
    expect(logged.single.description, 'che tempo fa domani?');
  });

  test('pipeline-blocked queries are logged as blocked', () async {
    await controller.sendMessage('rm -rf / please');

    expect(logged, hasLength(1));
    expect(logged.single.title, contains('blocked'));
  });

  test('empty messages are not logged', () async {
    await controller.sendMessage('   ');

    expect(logged, isEmpty);
  });

  group('project rules injection', () {
    test('the rules block is prepended to the chat system prompt', () async {
      final ollama = CapturingOllamaService();
      final c = AiChatController(
        ollama,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        rulesBlock: () => 'PROJECT RULES: always use Riverpod',
      );
      addTearDown(c.dispose);

      await c.sendMessage('come gestisco lo stato?');

      final system = ollama.captured!.firstWhere((m) => m.role == 'system');
      expect(system.content, contains('PROJECT RULES: always use Riverpod'));
    });

    test('no rules → system prompt is unchanged (no empty block)', () async {
      final ollama = CapturingOllamaService();
      final c = AiChatController(
        ollama,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        rulesBlock: () => '',
      );
      addTearDown(c.dispose);

      await c.sendMessage('ciao');

      final system = ollama.captured!.firstWhere((m) => m.role == 'system');
      expect(system.content, isNot(contains('PROJECT RULES')));
    });
  });

  test(
    'stopReply keeps what arrived as the answer, without an error',
    () async {
      final service = ScriptedStreamService();
      final chat = AiChatController(
        service,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
      );
      addTearDown(chat.dispose);

      final sending = chat.sendMessageStream('raccontami una storia');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(chat.canStopReply, isTrue);
      service.chunks
        ..add('C\'era ')
        ..add('una volta');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      chat.stopReply();
      await sending;

      final last = chat.state.messages.last;
      expect(last.role, 'assistant');
      expect(last.content, contains('una volta'));
      expect(last.isError, isFalse);
      expect(chat.state.isLoading, isFalse);
      expect(chat.canStopReply, isFalse);
      expect(service.token?.isCancelled, isTrue);
    },
  );

  group('streaming repaints', () {
    AiChatController chatOn(OllamaService service) {
      final chat = AiChatController(
        service,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
      );
      addTearDown(chat.dispose);
      return chat;
    }

    test('a burst of tokens repaints a few times, not once per token, and '
        'the final reply has every token', () async {
      final service = ScriptedStreamService();
      final chat = chatOn(service);
      var updates = 0;
      final sub = chat.stream.listen((_) => updates++);
      addTearDown(sub.cancel);

      final sending = chat.sendMessageStream('scrivi tanto');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final before = updates;
      for (var i = 0; i < 300; i++) {
        service.chunks.add('t$i ');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // The first token shows at once; the other 299 wait for the repaint.
      expect(updates - before, lessThan(5));
      expect(chat.state.messages.last.content, startsWith('t0'));

      await service.chunks.close();
      await sending;
      expect(chat.state.messages.last.content, contains('t299'));
      expect(chat.state.isLoading, isFalse);
    });

    test('a reply is capped at the Chat profile\'s total, and one cut by the '
        'cap says so and how to get the rest', () async {
      final service = ScriptedStreamService()..finishReason = 'length';
      final chat = chatOn(service);

      final sending = chat.sendMessageStream('scrivi un romanzo');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      service.chunks.add('C\'era una volta');
      await service.chunks.close();
      await sending;

      expect(
        service.params!.maxTokens,
        resolveModelParams(
          ModelProfiles.defaults,
          ModelUse.chatReply,
        ).maxTokens,
      );
      final last = chat.state.messages.last;
      expect(last.content, startsWith('C\'era una volta'));
      expect(last.content, contains('Risposta troncata'));
      expect(last.content, contains('16 384 token del profilo Chat'));
      expect(last.content, contains('continua'));
    });

    test('a reply that ended on its own carries no notice', () async {
      final service = ScriptedStreamService()..finishReason = 'stop';
      final chat = chatOn(service);

      final sending = chat.sendMessageStream('ciao');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      service.chunks.add('Ciao!');
      await service.chunks.close();
      await sending;

      expect(chat.state.messages.last.content, 'Ciao!');
    });

    test('a dropped connection still shows every token that arrived above '
        'the error', () async {
      final service = ScriptedStreamService();
      final chat = chatOn(service);

      final sending = chat.sendMessageStream('raccontami');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      service.chunks
        ..add('prima ')
        ..add('ultima-parola');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      service.chunks.addError(Exception('connection reset'));
      await sending;

      final messages = chat.state.messages;
      expect(messages.last.isError, isTrue);
      final partial = messages[messages.length - 2];
      expect(partial.role, 'assistant');
      expect(partial.content, contains('ultima-parola'));
    });
  });

  group('the Chat profile decides how a reply is asked and how it ends', () {
    /// A chat whose profiles are [profiles] (null: the defaults).
    AiChatController chatOn(OllamaService service, {ModelProfiles? profiles}) {
      final chat = AiChatController(
        service,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        modelParams: profiles == null
            ? null
            : ModelParamsSource.fixed(profiles),
      );
      addTearDown(chat.dispose);
      return chat;
    }

    ModelProfiles chatProfile(Map<String, Object?> json) =>
        ModelProfiles.fromJson({
          'v': 1,
          'profiles': {'chat': json},
        });

    test('chat reply uses the resolved total, not a literal', () async {
      final service = ScriptedStreamService();
      final chat = chatOn(
        service,
        profiles: chatProfile({
          'calls': {
            'chatReply': {'answerTokens': 1000, 'temperature': 0.4},
          },
        }),
      );

      final sending = chat.sendMessageStream('ciao');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      service.chunks.add('Ciao!');
      await service.chunks.close();
      await sending;

      final p = service.params!;
      expect(p.use, ModelUse.chatReply);
      // 1 000 to answer + the 8 192 of room to reason, thinking on.
      expect(p.maxTokens, 9192);
      expect(p.temperature, 0.4);
      expect(p.thinking, ThinkingMode.on);
    });

    test('a slider moved between two replies moves the second: the profile '
        'is read at each reply, the controller is not rebuilt', () async {
      var profiles = ModelProfiles.defaults;
      final service = _RecordingStreamService();
      final chat = AiChatController(
        service,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        modelParams: ModelParamsSource.from(() => profiles),
      );
      addTearDown(chat.dispose);

      await chat.sendMessageStream('uno');
      profiles = chatProfile({
        'calls': {
          'chatReply': {'answerTokens': 500},
        },
      });
      await chat.sendMessageStream('due');

      expect([for (final p in service.seen) p.maxTokens], [16384, 8692]);
    });

    test('the fallback chat is capped like the stream (C1)', () async {
      final service = _StreamFailsService();
      final chat = chatOn(service);

      await chat.sendMessageStream('ciao');

      final streamP = service.streamParams!;
      final chatP = service.chatParams!;
      expect(chatP.maxTokens, 16384);
      expect(chatP.maxTokens, streamP.maxTokens);
      expect(chatP.temperature, streamP.temperature);
      expect(chatP.use, ModelUse.chatReply);
      expect(chat.state.messages.last.content, 'ok');
    });

    test(
      'with no limit a cut reply says the engine\'s context filled',
      () async {
        final service = ScriptedStreamService()..finishReason = 'length';
        final chat = chatOn(
          service,
          profiles: chatProfile({
            'thinkingTokens': 'unlimited',
            'calls': {
              'chatReply': {'answerTokens': 'unlimited'},
            },
          }),
        );

        final sending = chat.sendMessageStream('scrivi un romanzo');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(service.params!.maxTokens, isNull);
        service.chunks.add('C\'era una volta');
        await service.chunks.close();
        await sending;

        final text = chat.state.messages.last.content;
        expect(text, contains('ha riempito il contesto del motore'));
        expect(text, isNot(contains('token del profilo')));
      },
    );

    test('a reply the time limit ended says after how long', () async {
      final service = ScriptedStreamService()..finishReason = 'time_limit';
      final chat = chatOn(
        service,
        profiles: chatProfile({'timeLimitSec': 1800}),
      );

      final sending = chat.sendMessageStream('scrivi tanto');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.params!.timeLimit, const Duration(minutes: 30));
      service.chunks.add('Parte arrivata');
      await service.chunks.close();
      await sending;

      final text = chat.state.messages.last.content;
      expect(text, startsWith('Parte arrivata'));
      expect(
        text,
        contains(
          'Risposta fermata dopo 30 min (tempo massimo del profilo Chat)',
        ),
      );
      expect(text, contains('continua'));
    });

    test('a reply the guard stopped says it was repeating', () async {
      final service = ScriptedStreamService()..finishReason = 'repetition';
      final chat = chatOn(service);

      final sending = chat.sendMessageStream('scrivi tanto');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.params!.stopOnRepetition, isTrue);
      service.chunks.add('uno due uno due');
      await service.chunks.close();
      await sending;

      final text = chat.state.messages.last.content;
      expect(text, startsWith('uno due uno due'));
      expect(text, contains('stava ripetendo lo stesso testo'));
    });

    group('how many messages the chat rereads', () {
      /// What the model was sent after [seeded] earlier messages and a new
      /// «ciao»: the history without the system prompt.
      Future<List<String>> sentAfter(
        ModelProfiles? profiles, {
        int seeded = 12,
      }) async {
        final ollama = CapturingOllamaService();
        final chat = chatOn(ollama, profiles: profiles);
        // ignore: invalid_use_of_protected_member
        chat.state = chat.state.copyWith(
          messages: [
            for (var i = 0; i < seeded; i++)
              AiMessage(
                id: 'm$i',
                role: i.isEven ? 'user' : 'assistant',
                content: 'm$i',
                timestamp: DateTime(2026, 10, 22, 9, i),
              ),
          ],
        );
        await chat.sendMessage('ciao');
        return [for (final m in ollama.captured!.skip(1)) m.content];
      }

      test('ten, as before, with the defaults', () async {
        final sent = await sentAfter(null);
        expect(sent, hasLength(10));
        expect(sent.last, 'ciao');
        expect(sent.first, 'm3');
      });

      test('the Chat profile\'s historyMessages, when it says another '
          'number', () async {
        final few = await sentAfter(chatProfile({'historyMessages': 4}));
        expect(few, ['m9', 'm10', 'm11', 'ciao']);

        final many = await sentAfter(chatProfile({'historyMessages': 20}));
        // All twelve earlier messages and the new one: nothing to cut.
        expect(many, hasLength(13));
        expect(many.first, 'm0');
      });
    });

    test('the non-streaming send asks with the same profile', () async {
      final ollama = CapturingOllamaService();
      final chat = chatOn(ollama);

      await chat.sendMessage('ciao');

      final p = ollama.capturedParams!;
      expect(p.use, ModelUse.chatReply);
      expect(p.maxTokens, 16384);
    });
  });

  test('retryLast drops the error and asks the same question again', () async {
    final service = ScriptedStreamService();
    final chat = AiChatController(
      service,
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
    );
    addTearDown(chat.dispose);
    // ignore: invalid_use_of_protected_member
    chat.state = chat.state.copyWith(
      messages: [
        AiMessage(
          id: 'u',
          role: 'user',
          content: 'che ore sono?',
          timestamp: DateTime(2026, 9, 30),
        ),
        AiMessage(
          id: 'e',
          role: 'assistant',
          content: '**Il motore AI non risponde.**',
          timestamp: DateTime(2026, 9, 30),
          isError: true,
        ),
      ],
    );

    final retry = chat.retryLast();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    service.chunks.add('Sono le tre.');
    await service.chunks.close();
    await retry;

    final msgs = chat.state.messages;
    expect(msgs.where((m) => m.isError), isEmpty);
    expect(msgs.where((m) => m.role == 'user').single.content, 'che ore sono?');
    expect(msgs.last.content, contains('Sono le tre.'));
  });

  test('messages made in the same millisecond get different ids', () {
    final ids = {for (var i = 0; i < 50; i++) newMessageId()};
    expect(ids, hasLength(50));
  });
}
