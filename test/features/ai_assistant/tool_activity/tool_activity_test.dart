import 'dart:typed_data';

import 'package:brainiac_plus/core/services/inference_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/tool_outcome.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/operation_words.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_activity.dart';
import 'package:flutter_test/flutter_test.dart';

// Not const: a call is recognised by its identity.
AgentToolCall _call() => AgentToolCall(
  tool: ToolType.mcp,
  mcpTool: 'mcp__draw__line',
  mcpArguments: '{}',
);

void main() {
  late DateTime now;
  late ToolActivity feed;
  late InferenceScope scope;
  setUp(() {
    now = DateTime(2026);
    feed = ToolActivity(now: () => now);
    scope = InferenceScope(ScopeKind.chat);
  });

  Future<OperationHandle?> begin({
    AgentToolCall? call,
    bool waiting = false,
    InferenceScope? of,
    String server = 'draw',
  }) => (of ?? scope).run(
    () async => feed.begin(
      call ?? _call(),
      server: server,
      words: const OperationWords('line'),
      waiting: waiting,
    ),
  );
  ToolWork work() => feed.worksOf(scope.id).single;

  test('outside a run nobody looks', () {
    expect(
      feed.begin(_call(), server: 'draw', words: const OperationWords('x')),
      isNull,
    );
  });

  test('the time is the program\'s, not the wait for the yes', () async {
    final op = (await begin(waiting: true))!;
    expect(work().current!.phase, OperationPhase.waiting);
    now = now.add(const Duration(minutes: 2));
    op.running();
    op.progress(0.5, 'half');
    expect(work().current!.progress, 0.5);
    expect(work().current!.note, 'half');
    now = now.add(const Duration(seconds: 3));
    op.finished(ok: true);
    expect(work().current!.phase, OperationPhase.done);
    expect(work().took, const Duration(seconds: 3));
    op.progress(0.9, null);
    expect(work().current!.progress, 0.5, reason: 'late news of a closed call');
  });

  test('failures and refusals are counted', () async {
    (await begin())!.finished(ok: false);
    (await begin(waiting: true))!.refused();
    (await begin())!.finished(ok: true);
    expect(work().failed, 2);
    expect(work().count, 3);
  });

  test('a stopped run leaves no call open, and an answer that comes late '
      'does not change it', () async {
    final op = (await begin())!;
    feed.closeRun(scope.id);
    op.finished(ok: true);
    expect(work().current!.phase, OperationPhase.stopped);
  });

  test('each run has its own programs', () async {
    final other = InferenceScope(ScopeKind.background);
    await begin();
    await begin(of: other, server: 'blender');
    expect(work().server, 'draw');
    expect(feed.worksOf(other.id).single.server, 'blender');
    expect(feed.worksOf(null), isEmpty);
  });

  test('a message finds the run that wrote it', () async {
    final call = _call();
    await begin(call: call);
    feed.bind('m1', [_call(), call]);
    expect(feed.worksOfMessages(['m0', 'm1']).single.server, 'draw');
    expect(feed.worksOfMessages(['m0']), isEmpty);
  });

  test('place and picture stay with the program', () async {
    final first = (await begin())!;
    expect(first.isLast, isTrue);
    first
      ..place(WorkPlace.openWindow)
      ..image(Uint8List.fromList([1]));
    await begin();
    expect(first.isLast, isFalse);
    expect(work().place, WorkPlace.openWindow);
    expect(work().image, [1]);
  });

  test('old operations and old runs go, the count stays', () async {
    for (var i = 0; i < ToolActivity.maxOperations + 5; i++) {
      await begin();
    }
    expect(work().operations, hasLength(ToolActivity.maxOperations));
    expect(work().count, ToolActivity.maxOperations + 5);
    for (var i = 0; i < ToolActivity.maxRuns; i++) {
      await begin(of: InferenceScope(ScopeKind.chat));
    }
    expect(feed.worksOf(scope.id), isEmpty);
  });

  test('a burst tells once', () async {
    var told = 0;
    feed.addListener(() => told++);
    await scope.run(() async {
      for (var i = 0; i < 50; i++) {
        feed.begin(_call(), server: 'draw', words: const OperationWords('x'));
      }
    });
    await Future<void>.delayed(Duration.zero);
    expect(told, 1);
  });

  test('a saved chat gives what was called and how it went', () {
    final works = ToolWork.fromOutcomes(const [
      ToolOutcome(tool: ToolType.mcp, ok: true, server: 'a', name: 'x_y'),
      ToolOutcome(tool: ToolType.grep, ok: true),
      ToolOutcome(tool: ToolType.mcp, ok: false, server: 'a', name: 'z'),
    ]);
    expect(works.single.operations.map((o) => o.words.title), ['x y', 'z']);
    expect(works.single.failed, 1);
    expect(works.single.took, Duration.zero);
  });
}
