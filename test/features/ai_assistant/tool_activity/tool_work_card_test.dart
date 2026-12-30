import 'package:brainiac_plus/core/services/inference_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/operation_words.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_work_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late ToolActivity feed;
  late InferenceScope scope;
  setUp(() {
    feed = ToolActivity();
    scope = InferenceScope(ScopeKind.chat);
  });

  Future<OperationHandle> begin(String title, {AgentToolCall? call}) =>
      scope.run(
        () async => feed.begin(
          call ?? AgentToolCall(tool: ToolType.mcp),
          server: 'notes',
          words: OperationWords(title),
        )!,
      );

  Future<void> show(WidgetTester t, Widget card) => t.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: card)),
      ),
    ),
  );

  testWidgets('live it follows the calls', (t) async {
    await show(t, ToolWorkCards.live(scope: scope.id, feed: feed));
    expect(find.byType(ToolWorkCard), findsNothing);
    final op = await begin('first');
    await t.pump();
    await t.pump();
    expect(find.textContaining('first'), findsWidgets);
    op.finished(ok: true);
    for (var i = 0; i < 20; i++) {
      (await begin('step $i')).finished(ok: true);
    }
    await t.pump();
    await t.pump();
    expect(find.text('first'), findsNothing, reason: 'only the last ones');
    await t.tap(find.byKey(const ValueKey('tool-work.earlier')));
    await t.pump();
    expect(find.text('first'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a failure among the calls is not a green tick', (t) async {
    final calls = [
      for (var i = 0; i < 2; i++) AgentToolCall(tool: ToolType.mcp),
    ];
    (await begin('first', call: calls[0])).finished(ok: false);
    (await begin('second', call: calls[1])).finished(ok: true);
    feed
      ..bind('m', calls)
      ..closeRun(scope.id);
    await show(
      t,
      ToolWorkCards.finished(
        messageIds: const ['m'],
        saved: const [],
        feed: feed,
      ),
    );
    await t.pump();
    expect(find.byIcon(LucideIcons.triangleAlert), findsOneWidget);
    expect(find.byIcon(LucideIcons.check), findsNothing);
  });

  testWidgets('finished it is one line that opens', (t) async {
    final call = AgentToolCall(tool: ToolType.mcp);
    (await begin('write note', call: call)).finished(ok: true);
    feed
      ..bind('m', [call])
      ..closeRun(scope.id);
    await show(
      t,
      ToolWorkCards.finished(
        messageIds: const ['m'],
        saved: const [],
        feed: feed,
      ),
    );
    await t.pump();
    expect(find.text('write note'), findsNothing);
    await t.tap(find.byKey(const ValueKey('tool-work.toggle')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('write note'), findsOneWidget);
  });
}
