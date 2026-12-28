import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTasksInFlightProvider;
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project_plan_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'research_panel_harness.dart';

import '../../support/find_tooltip.dart';

void main() {
  late Directory project;
  setUp(() async => project = await Directory.systemTemp.createTemp('plan'));
  tearDown(() => project.delete(recursive: true));

  /// Room for the whole plan: the tests are about the steps, not the scroll.
  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<List<int>> pump(
    WidgetTester tester, {
    int? running,
    List<Override> overrides = const [],
  }) async {
    tall(tester);
    final runs = <int>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 1000,
              child: ProjectPlanPanel(
                projectPath: project.path,
                runningStep: running,
                onRunStep: runs.add,
                onRunNext: () => runs.add(-1),
              ),
            ),
          ),
        ),
      ),
    );
    return runs;
  }

  testWidgets('no plan yet says how to get one', (tester) async {
    await pump(tester);
    expect(find.textContaining('modalità Plan'), findsOneWidget);
  });

  testWidgets('steps can be ticked and run; ticking writes plan.md', (
    tester,
  ) async {
    const ProjectPlanService().save(
      project.path,
      PlanChecklist(
        goal: 'Gioco',
        steps: const [PlanStep('uno'), PlanStep('due')],
      ),
    );
    final runs = await pump(tester);
    expect(find.text('1. uno'), findsOneWidget);
    expect(find.text('0 di 2 fatti'), findsOneWidget);

    await tester.tap(find.text('Esegui i prossimi'));
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(find.text('1 di 2 fatti'), findsOneWidget);
    expect(
      const ProjectPlanService().load(project.path)!.steps.first.done,
      isTrue,
    );

    await tester.tap(findTooltip('Esegui questo passo').last);
    expect(runs, [-1, 1]);
    expect(
      find.text('Esegui i prossimi'),
      findsNothing,
      reason: 'one step left: «Esegui» does it',
    );
  });

  testWidgets('while a step runs, nothing else can start', (tester) async {
    const ProjectPlanService().save(
      project.path,
      PlanChecklist(
        goal: null,
        steps: const [PlanStep('uno'), PlanStep('due')],
      ),
    );
    await pump(tester, running: 0);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    final next = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Esegui i prossimi'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton),
      ),
    );
    expect(next.onPressed, isNull);
  });

  testWidgets('a step added by hand lands in the plan', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'Scrivi i test');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('1. Scrivi i test'), findsOneWidget);
    expect(const ProjectPlanService().load(project.path)!.steps, hasLength(1));
  });

  group('onSaved', () {
    late int saved;
    setUp(() => saved = 0);

    Future<void> pumpPanel(WidgetTester tester) {
      tall(tester);
      return tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 1000,
                child: ProjectPlanPanel(
                  projectPath: project.path,
                  onRunStep: (_) {},
                  onRunNext: () {},
                  onSaved: () => saved++,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('is called by a step added, ticked and removed', (
      tester,
    ) async {
      await pumpPanel(tester);
      expect(saved, 0);

      await tester.enterText(find.byType(TextField), 'Scrivi i test');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(saved, 1);

      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      expect(saved, 2);

      await tester.tap(findTooltip('Togli il passo'));
      await tester.pump();
      expect(saved, 3);
    });

    testWidgets('is called when a proposed plan is accepted', (tester) async {
      const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.plan,
          origin: ProposalOrigin.agent,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '',
          content: '- [ ] uno\n- [ ] due',
          rationale: 'Un piano in due passi',
          sourceIds: const [],
        ),
      );
      await pumpPanel(tester);
      expect(saved, 0);
      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();
      expect(saved, 1);
    });
  });

  group('proposals', () {
    void propose(String content, {String base = ''}) {
      const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.plan,
          origin: ProposalOrigin.agent,
          createdAt: DateTime(2026, 10, 3),
          baseContent: base,
          content: content,
          rationale: 'Un piano in due passi',
          sourceIds: const [],
        ),
      );
    }

    File proposalFile() =>
        File('${project.path}/.brainiac/proposals/prop-1.json');

    testWidgets('a plan proposed while there is none: accepting it shows '
        'the steps', (tester) async {
      propose('- [ ] uno\n- [ ] due');
      await pump(tester);
      expect(find.textContaining('Proposta'), findsOneWidget);
      expect(find.text('1. uno'), findsNothing, reason: 'not accepted yet');

      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('proposal-edit')), findsNothing);
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();

      expect(find.text('1. uno'), findsOneWidget);
      expect(find.text('2. due'), findsOneWidget);
      expect(
        const ProjectPlanService().load(project.path)!.steps,
        hasLength(2),
      );
      expect(proposalFile().existsSync(), isFalse);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });

    testWidgets('discarding leaves the plan as it is', (tester) async {
      const ProjectPlanService().save(
        project.path,
        const PlanChecklist(goal: null, steps: [PlanStep('uno')]),
      );
      propose('- [ ] altro');
      await pump(tester);

      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-discard')));
      await tester.pumpAndSettle();

      expect(find.text('1. uno'), findsOneWidget);
      expect(proposalFile().existsSync(), isFalse);
    });
  });

  group('a proposal the agent files while a chat run works', () {
    void agentProposes() => const ProjectProposalsService().save(
      project.path,
      ContextProposal(
        id: 'prop-1',
        field: ContextField.plan,
        origin: ProposalOrigin.agent,
        createdAt: DateTime(2026, 10, 18),
        baseContent: '',
        content: '- [ ] uno\n- [ ] due',
        rationale: 'Un piano in due passi',
        sourceIds: const [],
      ),
    );

    testWidgets('shows up as soon as the run ends, not before', (tester) async {
      await pump(tester);
      final c = containerOf(tester, ProjectPlanPanel);
      c.read(chatTasksInFlightProvider.notifier).state = 1;
      await tester.pump();

      agentProposes(); // propose_update, in the middle of the run
      await tester.pump();
      expect(find.byKey(const Key('proposal-review')), findsNothing);

      c.read(chatTasksInFlightProvider.notifier).state = 0; // the run ends
      await tester.pump();

      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });
  });

  group('research', () {
    const twoSteps = '- [ ] Login con OAuth\n- [ ] Test';

    void start(WidgetTester tester) => containerOf(tester, ProjectPlanPanel)
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(projectPath: project.path, field: ContextField.plan),
        );

    testWidgets('«Approfondisci» is there while there is no plan', (
      tester,
    ) async {
      await pump(tester, overrides: [fakeResearch()]);
      expect(find.byKey(const Key('research-open')), findsOneWidget);
      expect(find.text('Approfondisci'), findsOneWidget);
    });

    testWidgets('«Approfondisci» is there next to a plan', (tester) async {
      const ProjectPlanService().save(
        project.path,
        const PlanChecklist(goal: null, steps: [PlanStep('uno')]),
      );
      await pump(tester, overrides: [fakeResearch()]);
      expect(find.byKey(const Key('research-open')), findsOneWidget);
      expect(find.text('1. uno'), findsOneWidget);
    });

    testWidgets('a research that ends puts its plan in the banner; accepting '
        'it shows the steps', (tester) async {
      await pump(tester, overrides: [fakeResearch(content: twoSteps)]);

      start(tester);
      await tester.pump();
      await tester.pump();

      expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
      expect(find.text('1. Login con OAuth'), findsNothing);

      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();

      expect(find.text('1. Login con OAuth'), findsOneWidget);
      expect(find.text('2. Test'), findsOneWidget);
    });

    testWidgets('accepting a plan whose review was open while a research '
        'ended still shows its steps', (tester) async {
      const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.plan,
          origin: ProposalOrigin.agent,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '',
          content: '- [ ] uno\n- [ ] due',
          rationale: 'Un piano in due passi',
          sourceIds: const [],
        ),
      );
      await pump(tester, overrides: [fakeResearch(content: twoSteps)]);
      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();

      start(tester);
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();

      expect(find.text('1. uno'), findsOneWidget);
      expect(find.text('2. due'), findsOneWidget);
    });
  });
}
