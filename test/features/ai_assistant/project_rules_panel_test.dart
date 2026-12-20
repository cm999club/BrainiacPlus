import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTasksInFlightProvider;
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_rules_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/rules_views.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/research_button.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'research_panel_harness.dart';

import '../../support/find_tooltip.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  late Directory proj;
  setUp(() => proj = Directory.systemTemp.createTempSync('rulespanel'));
  tearDown(() => proj.deleteSync(recursive: true));

  Widget host({List<Override> overrides = const []}) => ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      home: Scaffold(
        body: ProjectRulesPanel(
          initialView: RulesView.markdown,
          projectPath: proj.path,
        ),
      ),
    ),
  );

  testWidgets('loads an adopted CLAUDE.md and shows its badge', (t) async {
    File('${proj.path}/CLAUDE.md').writeAsStringSync('use riverpod always');
    await t.pumpWidget(host());

    expect(find.text('adottate da CLAUDE.md'), findsOneWidget);
    expect(find.text('use riverpod always'), findsOneWidget);
  });

  testWidgets(
    'empty project shows "nessuna regola ancora" and a disabled Salva',
    (t) async {
      await t.pumpWidget(host());
      expect(find.text('nessuna regola ancora'), findsOneWidget);
      final save = t.widget<FilledButton>(find.byType(FilledButton));
      expect(save.onPressed, isNull, reason: 'nothing edited yet');
    },
  );

  testWidgets(
    'editing then Salva writes .brainiac/rules.md and updates badge',
    (t) async {
      await t.pumpWidget(host());

      await t.enterText(find.byType(TextField), 'API is on :8080');
      await t.pump();

      final save = find.widgetWithText(FilledButton, 'Salva');
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await t.pump();

      expect(
        File('${proj.path}/.brainiac/rules.md').readAsStringSync(),
        'API is on :8080',
      );
      expect(find.text('.brainiac/rules.md'), findsOneWidget);
      expect(find.text('Salvato'), findsOneWidget);
    },
  );

  group('the research button in a narrow window', () {
    Future<void> pumpAt(WidgetTester t, double width) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: 600,
                  child: ProjectRulesPanel(
                    initialView: RulesView.markdown,
                    projectPath: proj.path,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    double rowWidth(double panel) => panel - 24;

    testWidgets('at 240 px it is the icon alone, with «Approfondisci» as its '
        'tooltip, within its 60 % of the header', (t) async {
      await pumpAt(t, 240);
      expect(t.takeException(), isNull);
      final button = find.byType(ResearchButton);
      expect(
        find.descendant(of: button, matching: find.text('Approfondisci')),
        findsNothing,
      );
      expect(
        find.descendant(of: button, matching: findTooltip('Approfondisci')),
        findsOneWidget,
      );
      expect(t.getSize(button).width, lessThanOrEqualTo(rowWidth(240) * 0.6));
    });

    testWidgets('nothing overflows from 240 to 480 px, and at 480 the label '
        'is there', (t) async {
      for (var width = 240.0; width <= 480; width += 10) {
        await pumpAt(t, width);
        expect(t.takeException(), isNull, reason: 'at $width');
        expect(
          t.getSize(find.byType(ResearchButton)).width,
          lessThanOrEqualTo(rowWidth(width) * 0.6),
          reason: 'at $width',
        );
      }
      expect(
        find.descendant(
          of: find.byType(ResearchButton),
          matching: find.text('Approfondisci'),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('wears the shared chrome: a Lucide icon, the hint and the '
      'research button and the source badge in the header', (t) async {
    await t.pumpWidget(host());

    final header = find.byKey(const ValueKey('panel-header'));
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.decisions)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: header,
        matching: find.text(
          'Entrano in ogni chat e run del progetto. '
          'Salvate in .brainiac/rules.md.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.byType(ResearchButton)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('nessuna regola ancora')),
      findsOneWidget,
      reason: 'the source badge is the header\'s trailing widget',
    );
    expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
  });

  testWidgets('a failed write names the file and keeps Salva enabled', (
    t,
  ) async {
    // A FILE where the .brainiac directory should be: the write fails.
    File('${proj.path}/.brainiac').writeAsStringSync('in the way');
    await t.pumpWidget(host());

    await t.enterText(find.byType(TextField), 'x');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Salva'));
    await t.pump();

    expect(
      find.text('Non sono riuscito a scrivere .brainiac/rules.md'),
      findsOneWidget,
    );
    expect(find.text('Salvato'), findsNothing);
    expect(
      t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  group('«Salva» follows the text, not the caret', () {
    Future<void> ctrlS(WidgetTester t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }

    bool canSave(WidgetTester t) =>
        t
            .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
            .onPressed !=
        null;

    testWidgets('tapping into the field leaves Salva off and Ctrl+S inert; '
        'typing turns it on; typing it back turns it off', (t) async {
      await t.pumpWidget(host());
      final file = File('${proj.path}/.brainiac/rules.md');

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(canSave(t), isFalse, reason: 'focus and caret are not edits');
      await ctrlS(t);
      expect(file.existsSync(), isFalse);

      await t.enterText(find.byType(TextField), 'API is on :8080');
      await t.pump();
      expect(canSave(t), isTrue);

      await t.enterText(find.byType(TextField), '');
      await t.pump();
      expect(canSave(t), isFalse, reason: 'typed and put back: the same text');
    });

    testWidgets('adopted rules are clean until they are edited', (t) async {
      File('${proj.path}/CLAUDE.md').writeAsStringSync('use riverpod always');
      await t.pumpWidget(host());

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(canSave(t), isFalse);
    });

    testWidgets('Ctrl+S saves the edit; afterwards a tap into the field keeps '
        '«Salvato» and the shortcut inert', (t) async {
      await t.pumpWidget(host());
      final file = File('${proj.path}/.brainiac/rules.md');

      await t.enterText(find.byType(TextField), 'API is on :8080');
      await t.pump();
      await ctrlS(t);
      expect(file.readAsStringSync(), 'API is on :8080');
      expect(find.text('Salvato'), findsOneWidget);

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(find.text('Salvato'), findsOneWidget);
      expect(canSave(t), isFalse);
      file.deleteSync();
      await ctrlS(t);
      expect(file.existsSync(), isFalse);
    });

    testWidgets('a failed save keeps the edit to save, and a tap does not '
        'undo that', (t) async {
      File('${proj.path}/.brainiac').writeAsStringSync('in the way');
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      await ctrlS(t);
      expect(
        find.textContaining('Non sono riuscito a scrivere'),
        findsOneWidget,
      );

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(canSave(t), isTrue);
    });
  });

  group('onSaved', () {
    late int saved;
    setUp(() => saved = 0);

    Future<void> pumpPanel(WidgetTester t) => t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectRulesPanel(
              initialView: RulesView.markdown,
              projectPath: proj.path,
              onSaved: () => saved++,
            ),
          ),
        ),
      ),
    );

    testWidgets('is called once by a save that reached the disk', (t) async {
      await pumpPanel(t);
      expect(saved, 0);
      await t.enterText(find.byType(TextField), 'API is on :8080');
      await t.pump();
      expect(saved, 0, reason: 'typing is not saving');
      await t.tap(find.widgetWithText(FilledButton, 'Salva'));
      await t.pump();
      expect(saved, 1);
    });

    testWidgets('is not called by a save that failed', (t) async {
      await pumpPanel(t);
      // A folder where rules.md should be: the write fails.
      Directory('${proj.path}/.brainiac/rules.md').createSync(recursive: true);
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Salva'));
      await t.pump();
      expect(find.textContaining('Non sono riuscito'), findsOneWidget);
      expect(saved, 0);
    });

    testWidgets('is called when a proposal is accepted: the file changed', (
      t,
    ) async {
      File('${proj.path}/.brainiac/rules.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      const ProjectProposalsService().save(
        proj.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.rules,
          origin: ProposalOrigin.research,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '- a',
          content: '- a\n- b',
          rationale: 'Aggiunge b',
          sourceIds: const [],
        ),
      );
      await pumpPanel(t);
      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('proposal-accept')));
      await t.pumpAndSettle();
      expect(saved, 1);
    });
  });

  group('proposals the agent files while it works', () {
    void agentProposes() => const ProjectProposalsService().save(
      proj.path,
      ContextProposal(
        id: 'prop-1',
        field: ContextField.rules,
        origin: ProposalOrigin.agent,
        createdAt: DateTime(2026, 10, 18),
        baseContent: '',
        content: '- sempre i test',
        rationale: 'Emerso dal lavoro',
        sourceIds: const [],
      ),
    );

    /// A queue whose one task proposes, as `propose_update` does, and ends
    /// when [done] completes.
    BackgroundAgentQueue queueProposing(Completer<void> done) =>
        BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                agentProposes();
                await done.future;
                return const AgentRunResult(
                  steps: [],
                  completed: true,
                  iterations: 0,
                );
              },
        );

    Future<void> untilIdle(WidgetTester t, BackgroundAgentQueue q) async {
      for (var i = 0; i < 20 && q.state.activeCount > 0; i++) {
        await t.pump();
      }
      expect(q.state.activeCount, 0);
    }

    testWidgets('a chat run that ends brings its proposal into the banner', (
      t,
    ) async {
      await t.pumpWidget(host());
      final c = ProviderScope.containerOf(
        t.element(find.byType(ProjectRulesPanel)),
      );
      c.read(chatTasksInFlightProvider.notifier).state = 1;
      await t.pump();
      agentProposes();
      await t.pump();

      c.read(chatTasksInFlightProvider.notifier).state = 0;
      await t.pump();

      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a background task of this project that completes brings its '
        'proposal into the banner', (t) async {
      final done = Completer<void>();
      final queue = queueProposing(done);
      await t.pumpWidget(
        host(
          overrides: [backgroundAgentQueueProvider.overrideWith((_) => queue)],
        ),
      );
      queue.enqueue('scrivi le regole', projectPath: proj.path);
      await t.pump();
      await t.pump();
      expect(
        find.byKey(const Key('proposal-review')),
        findsNothing,
        reason: 'still working: the banner has not been told anything',
      );

      done.complete();
      await untilIdle(t, queue);
      await t.pump();

      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a task of another project that completes does not make this '
        'panel read its folder', (t) async {
      final done = Completer<void>();
      final queue = queueProposing(done);
      await t.pumpWidget(
        host(
          overrides: [backgroundAgentQueueProvider.overrideWith((_) => queue)],
        ),
      );
      queue.enqueue('altro', projectPath: '/somewhere/else');
      await t.pump();
      await t.pump();

      done.complete();
      await untilIdle(t, queue);
      await t.pump();

      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });
  });

  group('proposals', () {
    ContextProposal propose({String content = '- a\n- b'}) {
      final p = ContextProposal(
        id: 'prop-1',
        field: ContextField.rules,
        origin: ProposalOrigin.research,
        createdAt: DateTime(2026, 10, 3),
        baseContent: '- a',
        content: content,
        rationale: 'Aggiunge b',
        sourceIds: const [],
      );
      const ProjectProposalsService().save(proj.path, p);
      return p;
    }

    File proposalFile() => File('${proj.path}/.brainiac/proposals/prop-1.json');
    File rules() => File('${proj.path}/.brainiac/rules.md');

    Future<void> review(WidgetTester t, String button) async {
      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key(button)));
      await t.pumpAndSettle();
    }

    testWidgets('no proposal, no banner', (t) async {
      await t.pumpWidget(host());
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });

    testWidgets('accepting shows the new rules in the editor, already '
        'saved', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      expect(find.textContaining('Proposta'), findsOneWidget);

      await review(t, 'proposal-accept');

      expect(find.text('- a\n- b'), findsOneWidget);
      expect(rules().readAsStringSync(), '- a\n- b');
      expect(proposalFile().existsSync(), isFalse);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
        reason: 'nothing left to save',
      );
    });

    testWidgets('discarding leaves what the user is typing alone', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), '- a\n- mia');
      await t.pump();

      await review(t, 'proposal-discard');

      expect(proposalFile().existsSync(), isFalse);
      expect(find.text('- a\n- mia'), findsOneWidget);
      expect(rules().readAsStringSync(), '- a');
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Salva'))
            .onPressed,
        isNotNull,
        reason: 'the typed text is still unsaved',
      );
    });

    testWidgets('Modifica puts the text in the editor; saving it settles '
        'the proposal', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());

      await review(t, 'proposal-edit');

      expect(find.text('- a\n- b'), findsOneWidget);
      expect(rules().readAsStringSync(), '- a', reason: 'not written yet');
      expect(proposalFile().existsSync(), isTrue);

      await t.enterText(find.byType(TextField), '- a\n- b\n- c');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Salva'));
      await t.pumpAndSettle();

      expect(rules().readAsStringSync(), '- a\n- b\n- c');
      expect(proposalFile().existsSync(), isFalse);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });

    const draftKept = Key('proposal-draft-kept');

    testWidgets('accepting keeps the text the user was typing, says the file '
        'moved on, and Salva stays on', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), '- a\n- mia');
      await t.pump();
      expect(find.byKey(draftKept), findsNothing);

      await review(t, 'proposal-accept');

      expect(find.text('- a\n- mia'), findsOneWidget, reason: 'the draft');
      expect(find.byKey(draftKept), findsOneWidget);
      expect(
        find.text(
          "Il file è stato aggiornato con la proposta: le tue modifiche non "
          "salvate sono ancora nell'editor",
        ),
        findsOneWidget,
      );
      expect(rules().readAsStringSync(), '- a\n- b', reason: 'the proposal');
      expect(proposalFile().existsSync(), isFalse);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Salva'))
            .onPressed,
        isNotNull,
      );

      // Saving is the user's call, and settles the line.
      await t.tap(find.widgetWithText(FilledButton, 'Salva'));
      await t.pump();
      expect(rules().readAsStringSync(), '- a\n- mia');
      expect(find.byKey(draftKept), findsNothing);
    });

    testWidgets('the kept-draft notice goes once the editor says what the '
        'file says', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), '- a\n- mia');
      await t.pump();
      await review(t, 'proposal-accept');
      expect(find.byKey(draftKept), findsOneWidget);

      await t.enterText(find.byType(TextField), '- a\n- b');
      await t.pump();
      expect(find.byKey(draftKept), findsNothing);
      // A new edit is one against the file as it is: no notice.
      await t.enterText(find.byType(TextField), '- a\n- b\n- c');
      await t.pump();
      expect(find.byKey(draftKept), findsNothing);
    });

    testWidgets('a draft the proposal made redundant is not "kept"', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), '- a\n- b');
      await t.pump();

      await review(t, 'proposal-accept');

      // The editor and the file are the same text: nothing to be kept.
      expect(find.byKey(draftKept), findsNothing);
      expect(find.text('- a\n- b'), findsOneWidget);
    });

    testWidgets('Modifica over unsaved text asks first: Annulla keeps the '
        'draft', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), '- a\n- mia');
      await t.pump();

      await review(t, 'proposal-edit');
      expect(
        find.text('Sostituire il testo non salvato con la proposta?'),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();

      expect(find.text('- a\n- mia'), findsOneWidget);
      expect(find.text('- a\n- b'), findsNothing);
      expect(proposalFile().existsSync(), isTrue);
    });

    testWidgets('Modifica over unsaved text: Sostituisci puts the proposal '
        'in the editor', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), '- a\n- mia');
      await t.pump();

      await review(t, 'proposal-edit');
      await t.tap(find.text('Sostituisci'));
      await t.pumpAndSettle();

      expect(find.text('- a\n- b'), findsOneWidget);
      expect(find.text('- a\n- mia'), findsNothing);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Salva'))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('Modifica with nothing typed does not ask', (t) async {
      rules()
        ..createSync(recursive: true)
        ..writeAsStringSync('- a');
      propose();
      await t.pumpWidget(host());

      await review(t, 'proposal-edit');

      expect(
        find.text('Sostituire il testo non salvato con la proposta?'),
        findsNothing,
      );
      expect(find.text('- a\n- b'), findsOneWidget);
    });

    testWidgets('a save that fails keeps the proposal', (t) async {
      propose();
      await t.pumpWidget(host());
      await review(t, 'proposal-edit');
      // A folder where rules.md should be: the write fails.
      Directory('${proj.path}/.brainiac/rules.md').createSync();

      await t.tap(find.widgetWithText(FilledButton, 'Salva'));
      await t.pump();

      expect(find.textContaining('Non sono riuscito'), findsOneWidget);
      expect(proposalFile().existsSync(), isTrue);
    });
  });

  group('research', () {
    File rules() => File('${proj.path}/.brainiac/rules.md');

    void write(String text) => rules()
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    void start(WidgetTester t) => containerOf(t, ProjectRulesPanel)
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(projectPath: proj.path, field: ContextField.rules),
        );

    testWidgets('«Approfondisci» sits in the header', (t) async {
      await t.pumpWidget(host(overrides: [fakeResearch()]));
      expect(find.byKey(const Key('research-open')), findsOneWidget);
      expect(find.text('Approfondisci'), findsOneWidget);
    });

    testWidgets('a research that ends shows its proposal and its outcome', (
      t,
    ) async {
      write('- a');
      await t.pumpWidget(host(overrides: [fakeResearch()]));
      expect(find.byKey(const Key('proposal-review')), findsNothing);

      start(t);
      await t.pump();
      await t.pump();

      expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
      expect(find.textContaining('da ricerca'), findsOneWidget);
      expect(rules().readAsStringSync(), '- a', reason: 'nothing written');

      await t.tap(find.byKey(const Key('research-dismiss')));
      await t.pump();
      expect(find.text('Proposta pronta: 1 fonte'), findsNothing);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a research ending leaves the unsaved text alone', (t) async {
      write('- a');
      await t.pumpWidget(host(overrides: [fakeResearch()]));
      await t.enterText(find.byType(TextField), '- a\n- mia');
      await t.pump();

      start(t);
      await t.pump();
      await t.pump();

      expect(find.text('- a\n- mia'), findsOneWidget);
      expect(find.byKey(const Key('proposal-draft-kept')), findsNothing);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Salva'))
            .onPressed,
        isNotNull,
        reason: 'the typed text is still unsaved',
      );
      expect(rules().readAsStringSync(), '- a');
    });

    testWidgets('accepting a proposal whose review was open while a research '
        'ended still brings it into the editor', (t) async {
      write('- a');
      const ProjectProposalsService().save(
        proj.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.rules,
          origin: ProposalOrigin.research,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '- a',
          content: '- a\n- b',
          rationale: 'Aggiunge b',
          sourceIds: const [],
        ),
      );
      await t.pumpWidget(host(overrides: [fakeResearch()]));
      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();

      // The research ends behind the open review.
      start(t);
      await t.pump();
      await t.pump();
      expect(
        containerOf(
          t,
          ProjectRulesPanel,
        ).read(researchControllerProvider).generation,
        1,
      );

      await t.tap(find.byKey(const Key('proposal-accept')));
      await t.pumpAndSettle();

      expect(rules().readAsStringSync(), '- a\n- b');
      expect(find.text('- a\n- b'), findsOneWidget, reason: 'the editor');
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
        reason: 'nothing left to save',
      );
    });
  });

  group('the dirty notifier, for the screen', () {
    late ValueNotifier<bool> dirty;
    late List<bool> seen;
    setUp(() {
      dirty = ValueNotifier(false);
      seen = [];
      dirty.addListener(() => seen.add(dirty.value));
    });
    tearDown(() => dirty.dispose());

    Future<void> mount(WidgetTester t) => t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectRulesPanel(
              initialView: RulesView.markdown,
              projectPath: proj.path,
              dirty: dirty,
            ),
          ),
        ),
      ),
    );

    testWidgets('flips on the first edit, once per change, and back on the '
        'save; focus alone does not move it', (t) async {
      await mount(t);
      expect(dirty.value, isFalse);

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(seen, isEmpty, reason: 'focus and caret are not edits');

      await t.enterText(find.byType(TextField), 'Ri');
      await t.pump();
      await t.enterText(find.byType(TextField), 'Rispondi in italiano');
      await t.pump();
      expect(seen, [true], reason: 'told once, not on every keystroke');

      await t.tap(find.byKey(const ValueKey('panel-save')));
      await t.pump();
      expect(seen, [true, false]);
      expect(File('${proj.path}/.brainiac/rules.md').existsSync(), isTrue);
    });

    testWidgets('adopted rules are clean until edited; typed and put back is '
        'clean again', (t) async {
      File('${proj.path}/CLAUDE.md').writeAsStringSync('use riverpod');
      await mount(t);
      expect(dirty.value, isFalse);
      await t.enterText(find.byType(TextField), 'use riverpod!');
      await t.pump();
      expect(dirty.value, isTrue);
      await t.enterText(find.byType(TextField), 'use riverpod');
      await t.pump();
      expect(dirty.value, isFalse);
    });

    testWidgets('is told in the edit itself: no frame between the keystroke '
        'and the close, nor between the save and the next close', (t) async {
      await mount(t);
      await t.enterText(find.byType(TextField), 'x');
      expect(dirty.value, isTrue);

      await t.pump();
      await t.tap(find.byKey(const ValueKey('panel-save')));
      expect(dirty.value, isFalse);
    });
  });
}
