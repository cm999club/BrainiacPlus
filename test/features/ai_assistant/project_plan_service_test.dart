import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlanChecklist', () {
    test('reads and writes a Markdown checklist', () {
      const md =
          '# Piano\n\n'
          'Obiettivo: gioco di calcetto\n\n'
          '- [x] Crea le entità\n'
          '- [ ] Disegna il campo\n'
          '- [ ] Aggiungi i controlli\n';
      final plan = PlanChecklist.parse(md);
      expect(plan.goal, 'gioco di calcetto');
      expect(plan.steps.map((s) => s.text), [
        'Crea le entità',
        'Disegna il campo',
        'Aggiungi i controlli',
      ]);
      expect(plan.steps.map((s) => s.done), [true, false, false]);
      expect(plan.nextOpen, 1);
      expect(
        PlanChecklist.parse(plan.toMarkdown()).toMarkdown(),
        plan.toMarkdown(),
      );
    });

    test('editing returns a new checklist', () {
      final plan = PlanChecklist(
        goal: null,
        steps: const [PlanStep('a'), PlanStep('b')],
      );
      final next = plan.toggled(0).edited(1, 'B').added('c').removed(0);
      expect(next.steps.map((s) => s.text), ['B', 'c']);
      expect(plan.steps.first.done, isFalse);
    });
  });

  group('extractPlanSteps', () {
    test('takes the numbered list the model ends with', () {
      const reply =
          'Ho guardato il progetto.\n\n'
          'Piano:\n'
          '1. Crea `lib/game/entities.dart` con Vec e Ball\n'
          '2) Scrivi il painter del campo\n'
          '3. Collega i tap al passaggio\n\n'
          'Fatto.';
      expect(extractPlanSteps(reply), [
        'Crea `lib/game/entities.dart` con Vec e Ball',
        'Scrivi il painter del campo',
        'Collega i tap al passaggio',
      ]);
    });

    test(
      'checkbox and bullet lists work too; fewer than two steps is no plan',
      () {
        expect(extractPlanSteps('- [ ] uno\n- [ ] due'), ['uno', 'due']);
        expect(extractPlanSteps('1. solo questo'), isEmpty);
        expect(extractPlanSteps('niente lista qui'), isEmpty);
      },
    );

    test('with several lists, the last one wins', () {
      const reply = '1. a\n2. b\n\nPoi:\n1. x\n2. y\n3. z';
      expect(extractPlanSteps(reply), ['x', 'y', 'z']);
    });
  });

  group('ProjectPlanService', () {
    late Directory project;
    setUp(() async => project = await Directory.systemTemp.createTemp('plan'));
    tearDown(() => project.delete(recursive: true));

    test('saves to .brainiac/plan.md and loads it back', () {
      const svc = ProjectPlanService();
      expect(svc.load(project.path), isNull);
      svc.save(
        project.path,
        PlanChecklist(goal: 'g', steps: const [PlanStep('a', done: true)]),
      );
      expect(File('${project.path}/.brainiac/plan.md').existsSync(), isTrue);
      expect(svc.load(project.path)!.steps.single.done, isTrue);
    });

    test('the plan reaches the agent as context, done steps marked', () {
      const svc = ProjectPlanService();
      expect(svc.planBlock(project.path), isEmpty);
      svc.save(
        project.path,
        PlanChecklist(
          goal: 'g',
          steps: const [PlanStep('a', done: true), PlanStep('b')],
        ),
      );
      final block = svc.planBlock(project.path);
      expect(block, contains('PIANO DEL PROGETTO'));
      expect(block, contains('- [x] a'));
      expect(block, contains('- [ ] b'));
    });
  });

  group('afterPlanStep', () {
    final plan = PlanChecklist(
      goal: null,
      steps: const [PlanStep('a'), PlanStep('b'), PlanStep('c')],
    );

    test('a step that ended well is ticked; chaining picks the next', () {
      final r = afterPlanStep(plan, 0, ok: true, chain: true);
      expect(r.plan!.steps.first.done, isTrue);
      expect(r.next, 1);
    });

    test('a step that did not end well stops the chain, unticked', () {
      final r = afterPlanStep(plan, 0, ok: false, chain: true);
      expect(r.plan!.steps.first.done, isFalse);
      expect(r.next, isNull);
    });

    test('a single run never chains; the last step ends the chain', () {
      expect(afterPlanStep(plan, 1, ok: true, chain: false).next, isNull);
      final allButLast = plan.markedDone(0).markedDone(1);
      expect(afterPlanStep(allButLast, 2, ok: true, chain: true).next, isNull);
    });

    test('success means the agent closed with ✅', () {
      expect(planStepSucceeded('✅ **Fatto:** scritto lib/a.dart'), isTrue);
      expect(planStepSucceeded('⚠️ **Fermo dopo 12 passi**'), isFalse);
      expect(
        planStepSucceeded(
          '⚠️ **Fermo al limite di 12 passi.** Ha letto 9 file, non ha '
          'modificato nulla, nessuna verifica.',
        ),
        isFalse,
      );
      expect(planStepSucceeded('✅ ok', isError: true), isFalse);
      expect(planStepSucceeded(null), isFalse);
      // Le due pause nuove non spuntano mai un passo.
      expect(
        planStepSucceeded(
          '⚠️ **Fermo:** ha detto «fatto» ma la verifica non passa '
          '(2 errori, il primo in `lib/a.dart:3`).',
        ),
        isFalse,
      );
      expect(
        planStepSucceeded(
          '⚠️ **Fermo:** la risposta si è interrotta al limite di lunghezza.',
        ),
        isFalse,
      );
    });
  });
}
