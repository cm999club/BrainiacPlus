import 'dart:io';

import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_send_harness.dart';

/// One SSE chunk with [content] in its delta, as the meter reads it.
Map<String, Object?> _text(String content) => {
  'choices': [
    {
      'index': 0,
      'delta': {'content': content},
      'finish_reason': null,
    },
  ],
};

/// A model that measures itself the way the real client does: `begin`
/// inside the stream body (so the zone it is listened in attributes it),
/// a hundred pieces 20 ms apart on the fake clock, `end`. It records the
/// scope it found itself in at every entry point.
class _MeteredLlm extends OllamaService {
  _MeteredLlm(this.activity, this.clock);

  final InferenceActivity activity;
  final DateTime Function() clock;
  void Function(Duration)? advance;

  /// The scope seen by `chatStream`, `chat` and `chatCollected`, in order.
  final streamScopes = <InferenceScope?>[];
  final chatScopes = <InferenceScope?>[];

  /// What the stream does before its first piece: null streams normally.
  Object? streamFailure;

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  void _generate(InferenceCall call) {
    for (var i = 0; i < 100; i++) {
      advance?.call(const Duration(milliseconds: 20));
      call.onEvent(_text('ab'));
    }
  }

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    streamScopes.add(InferenceScope.current);
    final failure = streamFailure;
    if (failure != null) throw failure;
    final call = activity.begin(url: 'http://127.0.0.1:1', model: 'm');
    advance?.call(const Duration(seconds: 1));
    _generate(call);
    call.end(CallEnd.ok);
    yield 'Ciao.';
  }

  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    chatScopes.add(InferenceScope.current);
    return 'Ciao.';
  }
}

AiOrchestratorService _orchestrator() => AiOrchestratorService(
  registry: AgentRegistry(),
  guardrails: AiGuardrailsService(),
);

void main() {
  late DateTime now;
  late InferenceActivity activity;
  late _MeteredLlm llm;

  setUp(() {
    now = DateTime(2026, 10, 21, 9);
    activity = InferenceActivity(now: () => now, frame: Duration.zero);
    llm = _MeteredLlm(activity, () => now)..advance = (d) => now = now.add(d);
  });

  AiChatController controller({AgenticRunner? runner}) {
    final c = AiChatController(
      llm,
      _orchestrator(),
      AgentResponseParser(),
      agentRunner: runner,
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      inferenceActivity: activity,
    );
    addTearDown(c.dispose);
    return c;
  }

  group('a chat reply', () {
    test('opens a chat scope owned by this controller and closes it', () async {
      final c = controller();
      await c.sendMessageStream('ciao');

      final scope = llm.streamScopes.single;
      expect(scope, isNotNull);
      expect(scope!.kind, ScopeKind.chat);
      expect(identical(scope.owner, c), isTrue);
      // The call was attributed to that scope while it ran…
      expect(c.state.messages.last.content, 'Ciao.');
      // …and the scope is gone once the reply is in: no totals, no call.
      expect(activity.totalsOf(scope), isNull);
      expect(activity.callOf(scope), isNull);
    });

    test('the non-streaming fallback runs in the same chat scope', () async {
      llm.streamFailure = Exception('no stream');
      final c = controller();
      await c.sendMessageStream('ciao');

      expect(llm.chatScopes, hasLength(1));
      expect(identical(llm.chatScopes.single, llm.streamScopes.single), isTrue);
      expect(llm.chatScopes.single!.kind, ScopeKind.chat);
      expect(activity.totalsOf(llm.chatScopes.single), isNull);
    });

    test(
      'the plain chat() path runs in a chat scope of this controller',
      () async {
        final c = controller();
        await c.sendMessage('ciao');

        final scope = llm.chatScopes.single;
        expect(scope, isNotNull);
        expect(scope!.kind, ScopeKind.chat);
        expect(identical(scope.owner, c), isTrue);
        expect(activity.totalsOf(scope), isNull);
      },
    );
  });

  group('a task', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('scope_task'));
    tearDown(() => workspace.deleteSync(recursive: true));

    test(
      'opens a task scope, puts it on the activity, reports from its totals, '
      'closes it',
      () async {
        InferenceScope? seen;
        InferenceScope? onActivity;
        late AiChatController c;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            seen = InferenceScope.current;
            onActivity = c.state.activity?.inferenceScope;
            final call = activity.begin(url: 'http://127.0.0.1:1', model: 'm');
            now = now.add(const Duration(seconds: 1));
            llm._generate(call);
            call.end(CallEnd.ok);
            return const AgentChatReply(
              'Fatto.\n```tool\n{"tool":"done","summary":"ok"}\n```',
            );
          },
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
        );
        c = controller(runner: runner);

        await c.sendAgentTask('fai qualcosa');

        expect(seen, isNotNull);
        expect(seen!.kind, ScopeKind.task);
        expect(identical(seen!.owner, c), isTrue);
        expect(identical(onActivity, seen), isTrue);

        // The report takes its numbers from the scope's totals (D12): a
        // hundred estimated tokens over two seconds of generation.
        final report = c.state.messages.last;
        expect(report.stats, isNotNull);
        expect(
          answerMetaLine(report.stats!),
          matches(RegExp(r'^~100 token · ~(49|5\d) tok/s · ')),
        );
        expect(report.stats!.measuredTokensPerSecond, isNotNull);
        expect(report.stats!.completionTokens, isNull);

        expect(c.state.activity, isNull);
        expect(activity.totalsOf(seen), isNull);
      },
    );
  });

  testWidgets('twenty meter publications rebuild AiChatPanel zero times', (
    tester,
  ) async {
    final meter = InferenceActivity(frame: Duration.zero);
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final h = ChatHarness.create(
      extra: [inferenceActivityProvider.overrideWithValue(meter)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: const MaterialApp(
          home: Scaffold(body: AiChatPanel(lockScope: true)),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    var rebuilds = 0;
    final before = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is AiChatPanel) rebuilds++;
    };
    try {
      final call = meter.begin(url: 'http://127.0.0.1:1', model: 'm');
      for (var i = 0; i < 20; i++) {
        call.onEvent(_text('a'));
        await tester.pump();
      }
      call.end(CallEnd.ok);
      await tester.pump();
    } finally {
      debugOnRebuildDirtyWidget = before;
    }
    expect(rebuilds, 0);

    await tearDownPanel(tester, h);
  });
}
