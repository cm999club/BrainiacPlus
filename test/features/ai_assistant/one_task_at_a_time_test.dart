import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project_plan_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// One chat, one task at a time. A plan step started from the project page
/// while a composer task worked ran beside it: two inferences on a GPU
/// that holds one, and «Ferma» reached only the second, because the first
/// one's signal had been overwritten.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a task asked while another runs does not start, says so, and '
      '«Ferma» still stops the one running', () async {
    final h = ChatHarness.create(mode: AgentMode.plan);
    addTearDown(h.dispose);
    h.agent.hold = Completer<void>();
    await h.ready();

    final first = h.chat.sendComposed('rifai il layout');
    await h.until(() => h.agent.calls.isNotEmpty);
    // What a plan step does from the project page: Agent mode, then a task.
    h.container.read(agentModeProvider.notifier).state = AgentMode.agent;
    await h.chat.sendAgentTask('Esegui il passo 1 del piano');
    await h.settle();

    expect(h.agent.calls, hasLength(1), reason: 'two inferences at once');
    expect(h.container.read(chatTasksInFlightProvider), 1);
    expect(
      h.messages.where((m) => m.role == 'user').map((m) => m.content),
      isNot(contains('Esegui il passo 1 del piano')),
    );
    final refusal = h.messages.last;
    expect(refusal.content, contains('già un compito in corso'));
    expect(refusal.content, contains('Esegui il passo 1 del piano'));
    expect(refusal.intent, 'note');

    h.chat.stopAgentTask();
    await h.settle();
    h.agent.hold!.complete();
    await first;

    final report = h.messages.lastWhere((m) => m.task != null);
    expect(report.task!.request, 'rifai il layout');
    expect(report.content, contains('Compito fermato'));
    expect(h.container.read(chatTasksInFlightProvider), 0);
  });

  test('the next plan step, started as the previous one ends, still '
      'runs', () async {
    final h = ChatHarness.create();
    addTearDown(h.dispose);
    await h.ready();
    // What the project page does with «Esegui i prossimi»: the next step
    // starts from the listener that sees the previous one end.
    var chained = false;
    Future<void>? second;
    h.container.listen<AiChatState>(aiChatControllerProvider, (prev, next) {
      if (chained || prev?.isLoading != true || next.isLoading) return;
      chained = true;
      second = h.chat.sendAgentTask('Esegui il passo 2 del piano');
    });

    await h.chat.sendAgentTask('Esegui il passo 1 del piano');
    await second;

    expect(h.agent.calls, hasLength(2));
    expect(
      h.messages.where((m) => m.task != null).map((m) => m.task!.request),
      ['Esegui il passo 1 del piano', 'Esegui il passo 2 del piano'],
    );
    expect(h.messages.any((m) => m.content.contains('già un compito')), false);
  });

  group('the plan panel', () {
    /// Every way to start a step is there and off: the current step's two
    /// buttons and the play on each open row.
    void expectNothingStarts(WidgetTester tester) {
      for (final key in ['plan-run-now', 'plan-run-next']) {
        final button = tester.widget<GlassButton>(find.byKey(Key(key)));
        expect(button.onPressed, isNull, reason: key);
      }
      final play = find.widgetWithIcon(IconButton, AppIcons.play);
      expect(play, findsNWidgets(2));
      for (final button in tester.widgetList<IconButton>(play)) {
        expect(button.onPressed, isNull);
      }
    }

    late Directory project;
    setUp(() {
      project = Directory.systemTemp.createTempSync('plan');
      const ProjectPlanService().save(
        project.path,
        PlanChecklist(
          goal: null,
          steps: const [PlanStep('uno'), PlanStep('due')],
        ),
      );
    });
    tearDown(() => project.deleteSync(recursive: true));

    testWidgets('starts nothing while a chat task runs', (tester) async {
      // Tall enough for both open rows: the list builds only what shows.
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final runs = <int>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatTasksInFlightProvider.overrideWith((ref) => 1)],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 950,
                child: ProjectPlanPanel(
                  projectPath: project.path,
                  onRunStep: runs.add,
                  onRunNext: () => runs.add(-1),
                ),
              ),
            ),
          ),
        ),
      );

      expectNothingStarts(tester);
      expect(runs, isEmpty);
    });

    testWidgets('starts nothing while the chat writes a reply', (tester) async {
      // Tall enough for both open rows: the list builds only what shows.
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      // A reply streaming is no agent task: the in-flight count is 0, but
      // a step asked now would not start (one thing at a time per chat).
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 950,
                child: ProjectPlanPanel(
                  projectPath: project.path,
                  chatBusy: true,
                  onRunStep: (_) {},
                  onRunNext: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expectNothingStarts(tester);
    });
  });
}
