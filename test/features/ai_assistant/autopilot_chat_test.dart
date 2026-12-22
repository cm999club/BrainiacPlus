import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Online extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;
}

/// Spento al primo controllo, acceso dopo: il modello stava caricando.
class _LoadingThenOnline extends OllamaService {
  var probes = 0;
  @override
  Future<bool> isAnyBackendAvailable() async => probes++ > 0;
}

class _Store implements ChatHistoryStore {
  final saves = <List<AiMessage>>[];
  @override
  Future<List<AiMessage>> load() async => const [];
  @override
  Future<void> save(List<AiMessage> messages) async =>
      saves.add(List.of(messages));
  @override
  Future<void> clear() async {}
}

String _write(String f) =>
    '```tool\n{"tool":"write_file","path":"$f","content":"x"}\n```';
String _read(String f) => '```tool\n{"tool":"read_file","path":"$f"}\n```';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';

void main() {
  late Directory workspace;
  setUp(() {
    workspace = Directory.systemTemp.createTempSync('autopilot_chat');
    File('${workspace.path}/a.txt').writeAsStringSync('A');
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  final metas = <RunMeta>[];
  setUp(metas.clear);

  /// One step per segment: every reply is a segment of its own.
  AgenticRunner runner(
    List<String> replies, {
    Future<AgentChatReply?> Function(int call)? at,
  }) {
    var i = 0;
    return AgenticRunner(
      chat: (_, {signal}) async {
        final call = i++;
        final scripted = at == null ? null : await at(call);
        if (scripted != null) return scripted;
        return AgentChatReply(call < replies.length ? replies[call] : 'fine');
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
      maxIterations: 1,
    );
  }

  AiChatController controller(
    AgenticRunner r, {
    AutopilotLimits limits = const AutopilotLimits(),
    ChatHistoryStore? store,
  }) => AiChatController(
    _Online(),
    AiOrchestratorService(
      registry: AgentRegistry(),
      guardrails: AiGuardrailsService(),
    ),
    AgentResponseParser(),
    agentRunner: r,
    historyStore: store,
    autopilotLimits: () => limits,
    autopilotDelay: (d, signal) async => true,
    checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
    onAgentRun: (taskId, request, steps, meta) => metas.add(meta),
  );

  test('three segments, one task: one loading window, decisions in the '
      'chat, ✅ at the end', () async {
    final c = controller(
      runner([_write('b.txt'), _write('c.txt'), _done('fatto')]),
    );
    var windows = 0;
    var wasLoading = false;
    c.addListener((s) {
      if (wasLoading && !s.isLoading) windows++;
      wasLoading = s.isLoading;
    }, fireImmediately: false);

    await c.sendAgentTask('scrivi b e c');

    expect(windows, 1, reason: 'the Plan panel ticks once, at the end');
    final texts = c.state.messages.map((m) => m.content).toList();
    expect(
      texts.where((t) => t.startsWith('🔁 **Continuo da solo**')),
      hasLength(2),
    );
    final last = c.state.messages.last.content;
    expect(last, startsWith('✅ **Fatto:**'));
    expect(last, contains('_Autopilota: 3 segmenti'));
    expect(last, contains('ripreso da solo 2 volte'));
    expect(planStepSucceeded(last), isTrue);
    expect(metas, hasLength(1), reason: 'one graph record per task');
    expect(metas.single.iterations, 3);
    expect(metas.single.outcome, 'completed');
  });

  test('one segment after waiting for the engine: the footer says '
      '«1 segmento»', () async {
    final c = AiChatController(
      _LoadingThenOnline(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: AgenticRunner(
        chat: (_, {signal}) async =>
            AgentChatReply('${_write('b.txt')}\n${_done('fatto')}'),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
      ),
      autopilotLimits: () => const AutopilotLimits(),
      autopilotDelay: (d, signal) async => true,
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
    );

    await c.sendAgentTask('scrivi b');

    final last = c.state.messages.last.content;
    expect(last, startsWith('✅ **Fatto:**'));
    expect(last, contains('_Autopilota: 1 segmento,'));
    expect(last, contains('ripreso da solo 1 volta'));
  });

  test('every step and decision is saved as it happens', () async {
    final store = _Store();
    final c = controller(
      runner([_write('b.txt'), _done('fatto')]),
      store: store,
    );
    await Future<void>.delayed(Duration.zero);

    await c.sendAgentTask('scrivi b');

    final whileLoading = store.saves.where(
      (s) => s.any((m) => m.content.startsWith('🔁')),
    );
    expect(whileLoading, isNotEmpty);
    expect(
      store.saves.first.any((m) => m.content.contains('Wrote b.txt')),
      isTrue,
      reason: 'the first step reached the disk before the task ended',
    );
  });

  test('Ferma mid-task: stopped, and nothing resumes it', () async {
    final gate = Completer<void>();
    late AiChatController c;
    final r = runner(
      [_write('b.txt')],
      at: (call) async {
        if (call == 1) {
          gate.complete();
          // The model is thinking when Ferma arrives.
          await Future<void>.delayed(const Duration(milliseconds: 1));
          c.stopAgentTask();
          throw const AgentRunCancelled();
        }
        return null;
      },
    );
    c = controller(r);

    await c.sendAgentTask('scrivi b');

    final last = c.state.messages.last;
    expect(last.content, startsWith('⏹ **Compito fermato**'));
    expect(c.canResume(last.id), isFalse);
    expect(metas.single.verdict?.stopCode, StopCode.cancelled);
  });

  test('a Plan step chained from the end of the one before: Ferma stops it, '
      'and «Annulla» covers its files', () async {
    // Il pannello Piano fa partire il passo dopo dal listener di fine del
    // precedente, prima che quello chiuda il suo `finally`.
    final release = Completer<void>();
    var calls = 0;
    late AiChatController c;
    final r = AgenticRunner(
      chat: (_, {signal}) async {
        final call = calls++;
        if (call == 0) return AgentChatReply(_write('b.txt'));
        if (call == 1) return AgentChatReply(_done('passo 1'));
        if (call == 2) return AgentChatReply(_write('c.txt'));
        // Il passo 2 sta pensando quando arriva «Ferma».
        final reply = Completer<AgentChatReply>();
        signal?.attachAbort(() {
          if (!reply.isCompleted) {
            reply.completeError(const AgentRunCancelled());
          }
        });
        unawaited(
          release.future.then((_) {
            if (!reply.isCompleted) reply.complete(AgentChatReply(_done('2')));
          }),
        );
        return reply.future;
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
    c = controller(r);
    Future<void>? second;
    c.addListener((s) {
      if (second == null &&
          !s.isLoading &&
          s.messages.last.content.startsWith('✅')) {
        second = c.sendAgentTask('passo 2');
      }
    }, fireImmediately: false);

    await c.sendAgentTask('passo 1');
    expect(second, isNotNull, reason: 'step 2 was chained');
    // Il passo 2 scrive un file vero: su una macchina carica ci mette di più.
    final waited = Stopwatch()..start();
    while (calls < 4 && waited.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(calls, 4, reason: 'step 2 is thinking');

    c.stopAgentTask();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    release.complete(); // se «Ferma» non ha fatto niente, il passo chiude
    await second;

    final last = c.state.messages.last;
    expect(last.content, startsWith('⏹ **Compito fermato**'));
    expect(c.canUndo(last.id), isTrue, reason: 'c.txt is in its record');
  });

  test('a ceiling asks; «Continua» is consent for one more round', () async {
    final c = controller(
      runner([_write('b.txt'), _done('fatto')]),
      limits: const AutopilotLimits(maxSegments: 1),
    );

    await c.sendAgentTask('scrivi b');
    final ask = c.state.messages.last;
    expect(ask.content, startsWith('⏸ **Mi fermo.**'));
    expect(ask.content, contains('1 segmenti'));
    expect(c.canResume(ask.id), isTrue);
    expect(planStepSucceeded(ask.content), isFalse);
    expect(metas.single.verdict?.stopCode, StopCode.budgetExhausted);

    await c.resumeAgentRun(ask.id);
    expect(c.state.messages.last.content, startsWith('✅ **Fatto:**'));
  });

  test('two rounds that only read: it asks, and the record says no '
      'progress', () async {
    final c = controller(
      runner([_read('a.txt'), _read('a.txt'), _read('a.txt')]),
    );

    await c.sendAgentTask('guarda a');

    final last = c.state.messages.last.content;
    expect(last, startsWith('⏸ **Mi fermo.** Due segmenti di fila'));
    expect(metas, hasLength(1));
    expect(metas.single.verdict?.stopCode, StopCode.noProgress);
    expect(metas.single.iterations, 3);
  });

  test(
    'switched off: today\'s stop at the limit, and today\'s «Continua»',
    () async {
      final c = controller(
        runner([_write('b.txt'), _done('fatto')]),
        limits: const AutopilotLimits(enabled: false),
      );

      await c.sendAgentTask('scrivi b');

      final last = c.state.messages.last;
      expect(last.content, startsWith('⚠️ **Fermo al limite di 1 passi.**'));
      expect(c.canResume(last.id), isTrue);
    },
  );
}
