import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart'
    show ModelParamsSource;
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

/// A client whose every call fails the way a real backend can.
class _FailingOllama extends OllamaService {
  final Object error;
  _FailingOllama(this.error);

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async => throw error;
}

/// [_FailingOllama] that counts the calls that reach it.
class _CountingFailingOllama extends _FailingOllama {
  _CountingFailingOllama(super.error);

  void Function()? onCall;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) {
    onCall?.call();
    return super.chatCollected(
      messages,
      params: params,
      cancelToken: cancelToken,
      tools: tools,
    );
  }
}

/// A client whose reply came back with a `finish_reason` and no `usage`
/// map — llama.cpp streaming, where the usage chunk is optional.
class _FinishedOllama extends OllamaService {
  final String reply;
  final String? finishReason;
  final int? completionTokens;
  _FinishedOllama(this.reply, {this.finishReason, this.completionTokens});

  /// What the last call was asked with.
  ModelParams? asked;

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    asked = params;
    return reply;
  }

  @override
  String? get lastFinishReason => finishReason;

  @override
  Usage? get lastUsage => completionTokens == null
      ? null
      : Usage(completionTokens: completionTokens);
}

/// A client scripted by call: [script] says what call N does (throws or
/// answers), and each call's [ModelParams] are kept, as the transport got
/// them.
class _ScriptedOllama extends OllamaService {
  _ScriptedOllama(this.script);

  final String Function(int index) script;
  final params = <ModelParams>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    this.params.add(params);
    return script(this.params.length - 1);
  }
}

/// Serves one SSE reply per request, in order: `(text, finish)`. No usage
/// chunk, as llama.cpp by configuration: the only word on why the reply
/// stopped is the `finish_reason`.
Future<HttpServer> _sseSequence(
  List<({String text, String? finish})> replies,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var next = 0;
  server.listen((request) async {
    await request.drain<void>();
    final reply = replies[next++ % replies.length];
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response.write(
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': reply.text},
            'finish_reason': null,
          },
        ],
      })}\n\n',
    );
    if (reply.finish != null) {
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {'delta': {}, 'finish_reason': reply.finish},
          ],
        })}\n\n',
      );
    }
    request.response.write('data: [DONE]\n\n');
    await request.response.close();
  });
  return server;
}

/// Ollama con un nome di modello che non ha: lo stream risponde «modello
/// mancante», la chiamata di riserva un 404 nudo.
class _MissingModelOllama extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) => Stream.error(
    OllamaModelMissingException(
      'qwen3:14b',
      baseUrl: 'http://127.0.0.1:11434',
      available: const ['qwen3:8b'],
    ),
  );

  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async => throw OllamaException('nf', statusCode: 404);
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// The Agente profile as the app resolves it, for each call of a test.
ModelParams _agent() =>
    resolveModelParams(ModelProfiles.defaults, ModelUse.agentStep);

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('transport'));
  tearDown(() => workspace.deleteSync(recursive: true));

  AgentToolExecutor executor() => AgentToolExecutor(
    workspaceRoot: workspace.path,
    runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
  );

  group('the client\'s errors become kinds the runner can act on', () {
    Future<Object?> thrown(
      Object error, {
      ModelParams Function() params = _agent,
    }) async {
      try {
        await buildOllamaChat(_FailingOllama(error), params: params)(const [
          AgentTurn('user', 'hi'),
        ]);
      } catch (e) {
        return e;
      }
      return null;
    }

    for (final (error, kind) in [
      (OllamaException('not found', statusCode: 404), TransportKind.notReady),
      (OllamaException('loading', statusCode: 503), TransportKind.notReady),
      (OllamaException('bad', statusCode: 400), TransportKind.rejected),
      (OllamaException('bad', statusCode: 422), TransportKind.rejected),
      (OllamaException('boom', statusCode: 500), TransportKind.other),
      (OllamaUnreachableException('down'), TransportKind.backendDown),
      (OllamaEmptyReplyException('empty'), TransportKind.malformed),
      (OllamaTimeoutException('slow'), TransportKind.timeout),
      (OllamaException('who knows'), TransportKind.other),
    ]) {
      test('$error → ${kind.name}', () async {
        final e = await thrown(error);
        expect(e, isA<AgentTransportError>());
        expect((e! as AgentTransportError).kind, kind);
        expect('$e', isNot(contains('Instance of')));
      });
    }

    test('reasoning exhausted maps to its own kind, not malformed', () async {
      final e = await thrown(
        OllamaReasoningExhaustedException(
          reasoningChars: 40000,
          reasoningTokens: 16384,
        ),
      );

      expect(e, isA<AgentTransportError>());
      final error = e! as AgentTransportError;
      expect(error.kind, TransportKind.reasoningExhausted);
      expect(error.kind, isNot(TransportKind.malformed));
      expect(error.httpStatus, isNull);
      expect('$e', isNot(contains('Instance of')));
    });

    test('a plain empty reply is still malformed: only the reasoning that '
        'ate the budget has its own kind', () async {
      final e = await thrown(OllamaEmptyReplyException('empty'));
      expect((e! as AgentTransportError).kind, TransportKind.malformed);
    });

    test('its cause says the reasoning ate the tokens, not «risposta '
        'vuota»', () {
      final cause = transportCause(TransportKind.reasoningExhausted);

      expect(cause, 'il ragionamento ha esaurito i token');
      expect(cause, isNot(contains('vuota')));
      expect(cause, isNot(contains('non raggiungibile')));
    });

    test('a 404 keeps its status code', () async {
      final e = await thrown(OllamaException('nf', statusCode: 404));
      expect((e! as AgentTransportError).httpStatus, 404);
    });

    test('a model the engine does not have is its own kind, and names the '
        'model', () async {
      final e = await thrown(
        OllamaModelMissingException(
          'qwen3:14b',
          baseUrl: 'http://127.0.0.1:11434',
          available: const ['qwen3:8b'],
        ),
      );
      final error = e! as AgentTransportError;
      expect(error.kind, TransportKind.modelMissing);
      expect(error.httpStatus, 404);
      expect(error.message, 'qwen3:14b');
    });

    test('a cancel is still a cancel', () async {
      expect(
        await thrown(OllamaCancelledException()),
        isA<AgentRunCancelled>(),
      );
    });

    // The profile's «Tempo massimo per risposta» ran out before a byte
    // came: it fell to `other` («errore imprevisto del motore AI») and the
    // autopilot waited and made the identical call again, with the
    // identical limit.
    group(
      'a reply that hit the profile\'s time limit with nothing to keep',
      () {
        ModelParams ninety() =>
            _agent().copyWith(timeLimit: const Duration(seconds: 90));

        test(
          'is its own kind, not `other`, and names the profile\'s limit',
          () async {
            final e = await thrown(
              OllamaReplyTimeLimitException(),
              params: ninety,
            );
            final error = e! as AgentTransportError;
            expect(error.kind, isNot(TransportKind.other));
            expect(error.kind, TransportKind.replyTimeLimit);
            expect(error.message, '90 s');
            expect('$error', isNot(contains('Instance of')));
          },
        );

        test('is not the 20-minute silence timeout (AgentChatTimeout), '
            'whose cause says «20 minuti»', () async {
          final e = await thrown(
            OllamaReplyTimeLimitException(),
            params: ninety,
          );
          expect(e, isNot(isA<AgentChatTimeout>()));
        });

        test('the cause names the limit the user set, never «20 minuti» nor '
            '«imprevisto»', () {
          final cause = transportCause(
            TransportKind.replyTimeLimit,
            message: '90 s',
          );
          expect(cause, contains('90 s'));
          expect(cause, contains('tempo massimo'));
          expect(cause, isNot(contains('20 minuti')));
          expect(cause, isNot(contains('imprevisto')));
          // A limit that is no longer set still reads.
          expect(
            transportCause(TransportKind.replyTimeLimit),
            contains('tempo massimo'),
          );
        });

        test('ends the segment after ONE call, and the autopilot asks instead '
            'of waiting to make the same call again', () async {
          var calls = 0;
          final ollama = _CountingFailingOllama(OllamaReplyTimeLimitException())
            ..onCall = () => calls++;
          final runner = AgenticRunner(
            chat: buildOllamaChat(ollama, params: ninety),
            executor: executor(),
          );

          final result = await runner.run('sistema il progetto');

          expect(calls, 1);
          expect(result.endReason, SegmentEndReason.transport);
          final (move, _) = decide(
            SegmentFacts.from(result),
            AutopilotLedger.start(DateTime.utc(2026, 10, 22, 9)),
            const AutopilotLimits(),
            planMode: false,
            attended: true,
            now: DateTime.utc(2026, 10, 22, 9, 5),
          );
          expect(move, isNot(isA<RetryMove>()));
          expect(move, isA<AskMove>());
          final ask = move as AskMove;
          expect(ask.kind, AskKind.replyTimeLimit);
          expect(ask.text, contains('90 s'));
          expect(ask.text, contains('Tempo massimo per risposta'));
          expect(ask.text, contains(kSettingsModelParams));
          expect(ask.text, isNot(contains('20 minuti')));
          expect(stopCodeForAsk(ask.kind), StopCode.transportError);
        });

        test('and the chat says so in Italian, offering «Continua»', () async {
          final controller = AiChatController(
            _FailingOllama(OllamaReplyTimeLimitException()),
            AiOrchestratorService(
              registry: AgentRegistry(),
              guardrails: AiGuardrailsService(),
            ),
            AgentResponseParser(),
            agentRunner: AgenticRunner(
              chat: (_, {signal}) async => throw const AgentTransportError(
                TransportKind.replyTimeLimit,
                message: '90 s',
              ),
              executor: executor(),
            ),
            checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
          );

          await controller.sendAgentTask('sistema il progetto');

          final last = controller.state.messages.last;
          expect(last.content, contains('90 s'));
          expect(last.content, contains('tempo massimo'));
          expect(last.content, isNot(contains('imprevisto')));
          expect(last.content, isNot(contains('20 minuti')));
          expect(controller.canResume(last.id), isTrue);
        });
      },
    );
  });

  test('in the chat, a 404 says what happened and offers «Continua»', () async {
    final controller = AiChatController(
      _FailingOllama(OllamaException('nf', statusCode: 404)),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: AgenticRunner(
        chat: (_, {signal}) async => throw const AgentTransportError(
          TransportKind.notReady,
          httpStatus: 404,
        ),
        executor: executor(),
      ),
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
    );

    await controller.sendAgentTask('sistema il progetto');

    final last = controller.state.messages.last;
    expect(last.content, contains('Il motore AI non ha risposto'));
    expect(last.content, contains('HTTP 404'));
    expect(last.content, isNot(contains('Instance of')));
    expect(last.content, isNot(startsWith('✅')));
    expect(controller.canResume(last.id), isTrue);
    expect(controller.state.isLoading, isFalse);
  });

  test('in the chat, the step that came out of a retry without reasoning '
      'says so, in Italian', () async {
    final controller = AiChatController(
      _FailingOllama(OllamaException('unused')),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: AgenticRunner(
        chat: (_, {signal}) async =>
            throw const AgentTransportError(TransportKind.reasoningExhausted),
        chatNoReasoning: (_, {signal}) async =>
            const AgentChatReply('Fatto, in prosa.'),
        executor: executor(),
      ),
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
    );

    await controller.sendAgentTask('sistema il progetto');

    final said = [for (final m in controller.state.messages) m.content];
    expect(
      said.any(
        (m) => m.contains(
          'Il ragionamento ha esaurito i token: ripeto senza '
          'ragionare, e così per il resto di questo compito',
        ),
      ),
      isTrue,
      reason: said.join('\n---\n'),
    );
    expect(
      said.any((m) => m.contains('Il motore AI non ha risposto')),
      isFalse,
      reason: 'the engine answered: nothing here says it did not',
    );
    expect(controller.state.isLoading, isFalse);
  });

  group('an unexpected engine error reads in Italian', () {
    // Com'è davvero: il toString di una DioException, su più righe.
    const raw =
        'Failed to stream chat: DioException [unknown]: null\n'
        'Error: HttpException: Connection closed before full header was '
        'received, uri = http://127.0.0.1:11434/v1/chat/completions';

    test('the cause is an Italian sentence, the detail short and after '
        'it', () {
      final cause = transportCause(TransportKind.other, message: raw);
      expect(cause, startsWith('errore imprevisto del motore AI · `'));
      expect(cause, contains('Failed to stream chat'));
      expect(cause, isNot(contains('\n')));
      expect(cause, isNot(contains('HttpException')));
      expect(cause.length, lessThan(130));
    });

    test('an HTTP status is the whole detail', () {
      expect(
        transportCause(TransportKind.other, httpStatus: 500, message: raw),
        'errore imprevisto del motore AI · `HTTP 500`',
      );
    });

    test('with no detail, the sentence alone', () {
      expect(
        transportCause(TransportKind.other),
        'errore imprevisto del motore AI',
      );
    });

    test('in the chat, the stop line leads with Italian, not with the '
        'exception', () async {
      final controller = AiChatController(
        _FailingOllama(OllamaException(raw)),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        agentRunner: AgenticRunner(
          chat: (_, {signal}) async => throw const AgentTransportError(
            TransportKind.other,
            message: raw,
          ),
          executor: executor(),
        ),
        checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      );

      await controller.sendAgentTask('sistema il progetto');

      final last = controller.state.messages.last.content;
      expect(
        last,
        startsWith(
          '⚠️ **Il motore AI non ha risposto** (errore imprevisto del '
          'motore AI · `',
        ),
      );
      expect(last, isNot(contains('HttpException')));
    });
  });

  test('in the chat, a reply asked of a model the engine does not have '
      'names the model, in Italian', () async {
    final controller = AiChatController(
      _MissingModelOllama(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
    );

    await controller.sendMessageStream('ciao');

    final last = controller.state.messages.last;
    expect(last.content, contains('non ha il modello `qwen3:14b`'));
    expect(last.content, isNot(contains('OllamaException')));
    expect(last.content, isNot(contains('not found')));
  });

  test('in the background, a run cut by the engine is failed, not '
      'completed', () async {
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async => const AgentRunResult(
            steps: [],
            completed: false,
            iterations: 3,
            endReason: SegmentEndReason.transport,
            transportKind: TransportKind.backendDown,
          ),
    );
    queue.enqueue('lavora');
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    final task = queue.state.tasks.single;
    expect(task.status, TaskStatus.failed);
    expect(task.error, contains('non raggiungibile'));
    expect(task.outcome?.stopCode, StopCode.backendUnavailable);
  });

  test('in a team, a subtask cut by the engine is failed, not done', () async {
    var call = 0;
    Future<AgentChatReply> chat(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    }) async {
      call++;
      if (call == 1) {
        return const AgentChatReply(
          '{"mode":"team","subtasks":['
          '{"title":"Build","prompt":"Build it","agentId":"dashboard"},'
          '{"title":"Test","prompt":"Test it","agentId":"test"}]}',
        );
      }
      if (call == 2) {
        throw const AgentTransportError(TransportKind.timeout);
      }
      if (call == 3) {
        return const AgentChatReply(
          '```tool\n{"tool":"done","summary":"tested"}\n```',
        );
      }
      return const AgentChatReply('sintesi');
    }

    final registry = AgentRegistry();
    final orchestrator = TeamOrchestrator(
      planner: TeamPlanner(chat: chat, registry: registry),
      registry: registry,
      buildRunner: (persona, agentId) =>
          AgenticRunner(chat: chat, executor: executor()),
    );
    final progress = <List<TeamSubtaskState>>[];

    final result = await orchestrator.execute(
      BackgroundTask(
        id: 'bgtask:1',
        prompt:
            "crea l'app e poi testala e poi documentala, con cura per ogni "
            'passo',
        projectPath: null,
        planMode: false,
        status: TaskStatus.running,
        createdAt: DateTime.utc(2026, 10, 10),
      ),
      onStep: (_) {},
      shouldContinue: () => true,
      signal: CancellationSignal(),
      onTeamProgress: progress.add,
    );

    expect(progress.last.first.status, TeamSubtaskStatus.failed);
    expect(progress.last.last.status, TeamSubtaskStatus.done);
    expect(result.completed, isFalse);
  });

  group('a reasoning that ate the tokens even switched off is never told as '
      'the engine not answering', () {
    // What every surface must say: the fact, and what to do about it.
    void saysTheReasoning(String? text) {
      expect(text, isNotNull);
      expect(
        text,
        contains('Il ragionamento ha esaurito i token anche spento'),
      );
      expect(text, contains('dividi il compito in passi più piccoli'));
      expect(text, contains('«Risposta»'));
      expect(text, contains(kSettingsModelParams));
      expect(text, isNot(contains('non ha risposto')));
      expect(text, isNot(contains('non risponde')));
    }

    test('in the chat, with the autopilot off, the stop line and the '
        'recorded verdict say what happened and what to do', () async {
      // The app's runner: the step is retried without reasoning, and that
      // retry eats the tokens too.
      final ollama = _ScriptedOllama(
        (_) => throw OllamaReasoningExhaustedException(
          reasoningChars: 40000,
          reasoningTokens: 16384,
        ),
      );
      final metas = <RunMeta>[];
      final controller = AiChatController(
        _FailingOllama(OllamaException('unused')),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        agentRunner: buildAgenticRunner(
          use: ModelUse.agentStep,
          ollama: ollama,
          projectPath: null,
          planMode: false,
          attended: true,
        ),
        onAgentRun: (taskId, request, steps, meta) => metas.add(meta),
        checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      );

      await controller.sendAgentTask('sistema il progetto');

      expect(ollama.params, hasLength(2), reason: 'the retry did happen');
      final last = controller.state.messages.last;
      saysTheReasoning(last.content);
      expect(
        last.content,
        startsWith('⚠️'),
        reason: 'the Plan panel reads it as a step not done',
      );
      expect(last.content, contains('al passo 1'));
      expect(controller.canResume(last.id), isTrue);
      final verdict = metas.single.verdict!;
      saysTheReasoning(verdict.rationale);
      expect(verdict.verdict, RunVerdict.failed);
      expect(
        verdict.stopCode,
        StopCode.transportError,
        reason: 'a transport error, as before: never backendUnavailable',
      );
    });

    test('in the background, the task\'s error and verdict say what '
        'happened and what to do', () async {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => const AgentRunResult(
              steps: [],
              completed: false,
              iterations: 2,
              endReason: SegmentEndReason.transport,
              transportKind: TransportKind.reasoningExhausted,
            ),
      );
      queue.enqueue('lavora');
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      final task = queue.state.tasks.single;
      expect(task.status, TaskStatus.failed);
      saysTheReasoning(task.error);
      saysTheReasoning(task.outcome?.rationale);
      expect(task.outcome?.stopCode, StopCode.transportError);
    });

    test('in a team, the subtask\'s line says what happened and what to '
        'do', () async {
      var call = 0;
      Future<AgentChatReply> chat(
        List<AgentTurn> conversation, {
        CancellationSignal? signal,
      }) async {
        call++;
        if (call == 1) {
          return const AgentChatReply(
            '{"mode":"team","subtasks":['
            '{"title":"Build","prompt":"Build it","agentId":"dashboard"},'
            '{"title":"Test","prompt":"Test it","agentId":"test"}]}',
          );
        }
        if (call == 2) {
          throw const AgentTransportError(TransportKind.reasoningExhausted);
        }
        if (call == 3) {
          return const AgentChatReply(
            '```tool\n{"tool":"done","summary":"tested"}\n```',
          );
        }
        return const AgentChatReply('sintesi');
      }

      final registry = AgentRegistry();
      final recorded = <RunMeta>[];
      final orchestrator = TeamOrchestrator(
        planner: TeamPlanner(chat: chat, registry: registry),
        registry: registry,
        buildRunner: (persona, agentId) =>
            AgenticRunner(chat: chat, executor: executor()),
        onSubtaskRecorded: (id, prompt, steps, meta) => recorded.add(meta),
      );

      await orchestrator.execute(
        BackgroundTask(
          id: 'bgtask:1',
          prompt:
              "crea l'app e poi testala e poi documentala, con cura per ogni "
              'passo',
          projectPath: null,
          planMode: false,
          status: TaskStatus.running,
          createdAt: DateTime.utc(2026, 10, 10),
        ),
        onStep: (_) {},
        shouldContinue: () => true,
        signal: CancellationSignal(),
        onTeamProgress: (_) {},
      );

      expect(recorded.first.outcome, 'failed');
      expect(recorded.first.summary, startsWith('ERRORE: '));
      saysTheReasoning(recorded.first.summary);
    });

    test('every other kind still says the engine did not answer, word for '
        'word as before', () async {
      final queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => const AgentRunResult(
              steps: [],
              completed: false,
              iterations: 1,
              endReason: SegmentEndReason.transport,
              transportKind: TransportKind.notReady,
              httpStatus: 404,
            ),
      );
      queue.enqueue('lavora');
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(
        queue.state.tasks.single.error,
        'Il motore AI non ha risposto (HTTP 404: probabilmente sta ancora '
        'caricando il modello).',
      );
    });
  });

  group('the app\'s runner retries a step whose reasoning ate the budget', () {
    // The reply that ate the budget, as the client throws it.
    String exhaust() => throw OllamaReasoningExhaustedException(
      reasoningChars: 40000,
      reasoningTokens: 16384,
    );

    test('the same step is asked again with the profile\'s own parameters and '
        'reasoning off, through the mapper', () async {
      final ollama = _ScriptedOllama(
        (i) => i == 0 ? exhaust() : 'Fatto, risposto in prosa.',
      );
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: ollama,
        projectPath: null,
        planMode: false,
        attended: false,
      );
      final steps = <AgentStep>[];

      final result = await runner.run('ciao', onStep: steps.add);

      expect(result.completed, isTrue);
      expect(ollama.params, hasLength(2));
      final first = ollama.params[0];
      final retry = ollama.params[1];
      expect(first.thinking, isNot(ThinkingMode.off));
      expect(retry.thinking, ThinkingMode.off);
      // The rest is the profile's: only the switch differs, and with it the
      // total (the answer alone, no room to reason).
      expect(retry.use, first.use);
      expect(retry.temperature, first.temperature);
      expect(retry.answerTokens, first.answerTokens);
      expect(retry.maxTokens, first.answerTokens.tokens);
      expect(steps.single.note, AgenticRunner.reasoningOffNote);
    });

    test('and every step after it, in that run', () async {
      final ollama = _ScriptedOllama(
        (i) => switch (i) {
          0 => exhaust(),
          1 => '```tool\n{"tool":"list_dir","path":"."}\n```',
          _ => 'Fatto.',
        },
      );
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: ollama,
        projectPath: null,
        planMode: false,
        attended: false,
      );

      await runner.run('guarda');

      expect(
        [for (final p in ollama.params) p.thinking == ThinkingMode.off],
        [false, true, true],
      );

      // The next run starts from the profile again.
      await runner.run('di nuovo');
      expect(ollama.params[3].thinking, isNot(ThinkingMode.off));
    });

    test('a profile that already has reasoning off gets no retry: the same '
        'call would only eat the budget again', () async {
      final off = ModelProfiles.defaults.withProfile(
        ModelProfileId.agent,
        ModelProfiles.defaults
            .profileFor(ModelProfileId.agent)
            .copyWith(thinking: ThinkingMode.off),
      );
      final ollama = _ScriptedOllama((_) => exhaust());
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: ollama,
        modelParams: ModelParamsSource.fixed(off),
        projectPath: null,
        planMode: false,
        attended: false,
      );

      final result = await runner.run('ciao');

      expect(ollama.params, hasLength(1));
      expect(result.endReason, SegmentEndReason.transport);
      expect(result.transportKind, TransportKind.reasoningExhausted);
    });
  });

  group('the app\'s runner reads the profile\'s reasoning at the call, not '
      'when it was built', () {
    // The chat's runner outlives many runs and is not rebuilt when the
    // profile moves (it reads the profiles with `ref.read`): what the retry
    // does must follow Settings → AI as the parameters of every call do
    // (spec 2026-10-20-model-params, R8).
    String exhaust() => throw OllamaReasoningExhaustedException(
      reasoningChars: 40000,
      reasoningTokens: 16384,
    );

    ModelProfiles agentWith(ThinkingMode mode) =>
        ModelProfiles.defaults.withProfile(
          ModelProfileId.agent,
          ModelProfiles.defaults
              .profileFor(ModelProfileId.agent)
              .copyWith(thinking: mode),
        );

    test('a runner built with reasoning off, then a profile that reasons: the '
        'exhausted step is retried without', () async {
      var profiles = agentWith(ThinkingMode.off);
      final ollama = _ScriptedOllama(
        (i) => i == 0 ? exhaust() : 'Fatto, risposto in prosa.',
      );
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: ollama,
        modelParams: ModelParamsSource.from(() => profiles),
        projectPath: null,
        planMode: false,
        attended: false,
      );

      // Settings → AI, after the runner exists: reasoning is back on.
      profiles = ModelProfiles.defaults;
      final result = await runner.run('ciao');

      expect(result.completed, isTrue);
      expect(ollama.params, hasLength(2));
      expect(ollama.params[0].thinking, isNot(ThinkingMode.off));
      expect(ollama.params[1].thinking, ThinkingMode.off);
    });

    test('a runner built with reasoning on, then a profile that has it off: '
        'nothing to switch off, no retry', () async {
      var profiles = ModelProfiles.defaults;
      final ollama = _ScriptedOllama((_) => exhaust());
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: ollama,
        modelParams: ModelParamsSource.from(() => profiles),
        projectPath: null,
        planMode: false,
        attended: false,
      );

      profiles = agentWith(ThinkingMode.off);
      final result = await runner.run('ciao');

      expect(
        ollama.params,
        hasLength(1),
        reason: 'the retry would be the same call',
      );
      expect(result.endReason, SegmentEndReason.transport);
      expect(result.transportKind, TransportKind.reasoningExhausted);
    });

    test('one runner, a profile moved both ways between its runs: each run '
        'decides from the profile it finds', () async {
      var profiles = ModelProfiles.defaults;
      var stubborn = false;
      late final _ScriptedOllama ollama;
      // Reasoning ate the budget whenever it was on; with it off, only when
      // [stubborn] says the task is too big even for that.
      ollama = _ScriptedOllama(
        (i) => stubborn || ollama.params[i].thinking != ThinkingMode.off
            ? exhaust()
            : 'Fatto.',
      );
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: ollama,
        modelParams: ModelParamsSource.from(() => profiles),
        projectPath: null,
        planMode: false,
        attended: false,
      );

      // Reasoning on: exhausted, retried without, answered.
      final first = await runner.run('uno');
      expect(first.completed, isTrue);
      expect(ollama.params, hasLength(2));

      // Reasoning off in Settings: the exhausted step has nothing more to
      // switch off, so it is not retried.
      profiles = agentWith(ThinkingMode.off);
      stubborn = true;
      final second = await runner.run('due');
      expect(ollama.params, hasLength(3));
      expect(second.transportKind, TransportKind.reasoningExhausted);

      // And on again: retried, as the first time.
      profiles = ModelProfiles.defaults;
      stubborn = false;
      final third = await runner.run('tre');
      expect(third.completed, isTrue);
      expect(ollama.params, hasLength(5));
    });
  });

  group('a reply cut at the cap is truncated by what the backend said', () {
    // rete7 (2026-10-21): `truncated` came only from usage —
    // completionTokens >= the cap. A backend that streams no usage chunk
    // (llama.cpp, by configuration) still says `finish_reason: length`,
    // and the runner took a half reply as whole.
    test('a reply with finish_reason length is truncated even without '
        'usage', () async {
      final ollama = _FinishedOllama('half a sent', finishReason: 'length');
      expect(ollama.lastUsage, isNull);

      final reply = await buildOllamaChat(ollama, params: _agent)(const [
        AgentTurn('user', 'hi'),
      ]);

      expect(reply.text, 'half a sent');
      expect(reply.truncated, isTrue);
    });

    test('a finish_reason stop without usage is whole', () async {
      final reply = await buildOllamaChat(
        _FinishedOllama('done.', finishReason: 'stop'),
        params: _agent,
      )(const [AgentTurn('user', 'hi')]);
      expect(reply.truncated, isFalse);
    });

    // The profile decides how a reply can end (spec 2026-10-20-model-params):
    // the time limit and the repetition guard are the app's own finish
    // reasons, and the cap is the resolved total, not a constant.
    for (final reason in ['time_limit', 'repetition']) {
      test('agent truncated comes from finish reason: $reason', () async {
        final reply = await buildOllamaChat(
          _FinishedOllama('half a sent', finishReason: reason),
          params: _agent,
        )(const [AgentTurn('user', 'hi')]);

        expect(reply.text, 'half a sent');
        expect(reply.truncated, isTrue);
      });
    }

    test('a finish_reason the engine gave decides: stop at the very total '
        'is whole', () async {
      final total = _agent().maxTokens!;
      final reply = await buildOllamaChat(
        _FinishedOllama('done.', finishReason: 'stop', completionTokens: total),
        params: _agent,
      )(const [AgentTurn('user', 'hi')]);
      expect(reply.truncated, isFalse);
    });

    test('with no finish_reason, a completion that reached the profile\'s '
        'total is truncated, and one under it is whole', () async {
      final total = _agent().maxTokens!;
      Future<bool> truncatedAt(int completion) async => (await buildOllamaChat(
        _FinishedOllama('x', completionTokens: completion),
        params: _agent,
      )(const [AgentTurn('user', 'hi')])).truncated;

      expect(await truncatedAt(total), isTrue);
      expect(await truncatedAt(total - 1), isFalse);
    });

    test('the total is the call\'s own, not 16 384: a smaller profile is '
        'cut sooner', () async {
      ModelParams small() => ModelParams(
        use: ModelUse.agentStep,
        thinking: ThinkingMode.off,
        answerTokens: const TokenLimit.limited(500),
      );
      final ollama = _FinishedOllama('x', completionTokens: 500);

      final reply = await buildOllamaChat(ollama, params: small)(const [
        AgentTurn('user', 'hi'),
      ]);

      expect(reply.truncated, isTrue);
      expect(ollama.asked!.maxTokens, 500);
    });

    test('a profile with no limit has no total to reach: only the engine\'s '
        'word truncates', () async {
      ModelParams open() => const ModelParams(
        use: ModelUse.agentStep,
        thinking: ThinkingMode.off,
      );
      Future<bool> truncated(_FinishedOllama o) async => (await buildOllamaChat(
        o,
        params: open,
      )(const [AgentTurn('user', 'hi')])).truncated;

      expect(
        await truncated(_FinishedOllama('x', completionTokens: 999999)),
        isFalse,
      );
      expect(
        await truncated(_FinishedOllama('x', finishReason: 'length')),
        isTrue,
      );
    });

    test('the params are read at every call: the next step asks with the '
        'profile as it is then', () async {
      var current = _agent();
      final ollama = _FinishedOllama('ok', finishReason: 'stop');
      final chat = buildOllamaChat(ollama, params: () => current);

      await chat(const [AgentTurn('user', 'one')]);
      expect(ollama.asked!.maxTokens, 16384);

      current = current.copyWith(answerTokens: const TokenLimit.limited(1000));
      await chat(const [AgentTurn('user', 'two')]);
      expect(ollama.asked!.maxTokens, 9192);
    });

    // The two tests above override the getter and so never touch the
    // plumbing: buildOllamaChat reads the real client's chatCollected, which
    // used to drop the finish_reason (the rete7 defect stayed open).
    group('through the real client, over SSE', () {
      Future<(OllamaService, AgentChat)> client(
        List<({String text, String? finish})> replies,
      ) async {
        final server = await _sseSequence(replies);
        addTearDown(() => server.close(force: true));
        final service = OllamaService(
          baseUrl: 'http://127.0.0.1:${server.port}',
        );
        return (service, buildOllamaChat(service, params: _agent));
      }

      test(
        'a stream with finish_reason length and no usage is truncated',
        () async {
          final (service, chat) = await client([
            (text: 'half a sent', finish: 'length'),
          ]);

          final reply = await chat(const [AgentTurn('user', 'hi')]);

          expect(service.lastUsage, isNull);
          expect(service.lastFinishReason, 'length');
          expect(reply.text, 'half a sent');
          expect(reply.truncated, isTrue);
        },
      );

      test('a whole reply after a cut chat reply on the same client is not '
          'truncated', () async {
        final (service, chat) = await client([
          (text: 'chat, cut at its cap', finish: 'length'),
          (text: 'done.', finish: 'stop'),
          (text: 'chat, cut at its cap', finish: 'length'),
          (text: 'done.', finish: null),
        ]);

        // The chat screen streams on the same client and hits its cap.
        await service.chatStream([ChatMessage.user('hi')]).join();
        expect(service.lastFinishReason, 'length');
        expect(
          (await chat(const [AgentTurn('user', 'hi')])).truncated,
          isFalse,
        );

        // And a backend that never says why it stopped.
        await service.chatStream([ChatMessage.user('hi')]).join();
        expect(
          (await chat(const [AgentTurn('user', 'hi')])).truncated,
          isFalse,
        );
      });
    });
  });
}
