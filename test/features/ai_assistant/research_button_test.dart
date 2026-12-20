import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_prompts.dart';
import 'package:brainiac_plus/features/ai_assistant/research/readable_page.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/research_button.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

const _questionsReply =
    '{"questions": ["Quale state management?"], '
    '"queries": ["flutter state management 2026"]}';

String _reply(String prompt) {
  if (prompt.contains('"queries"')) return _questionsReply;
  if (prompt.contains('IRRILEVANTE')) return '- Riverpod 3 è stabile';
  return '```content\n- Usa Riverpod 3\n```\n'
      'MOTIVAZIONE:\n- Riverpod 3 è stabile [1]';
}

/// A notebook that cannot be reached.
class _BrokenNotebook implements NotebookResearch {
  @override
  Future<List<SourceNote>> gather({
    required String projectPath,
    required List<String> questions,
    required String firstQuery,
    required bool deep,
    void Function(String message)? onStatus,
    CancellationSignal? signal,
  }) async => throw StateError('offline');
}

/// A controller that sits at a given state, to look at the line in steps the
/// real (fast) pipeline passes through in a blink.
class _FixedController extends ResearchController {
  _FixedController(super.ref, ResearchState at) {
    state = at;
  }
}

void main() {
  late Directory proj;
  late ResearchRequest? asked;

  /// Opens the first model call of the pipeline. Made inside each test (by
  /// [container]): a completer born in `setUp` lives outside the test's
  /// fake-async zone, and pumping would never run what it releases.
  late Completer<void> hold;

  setUp(() {
    proj = Directory.systemTemp.createTempSync('research_button');
    File('${proj.path}/.brainiac/rules.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('- Usa Provider');
    asked = null;
  });
  tearDown(() => proj.deleteSync(recursive: true));

  /// A pipeline whose first model call waits for [hold].
  ResearchPipeline pipeline({NotebookResearch? notebook}) => ResearchPipeline(
    paramsFor: ModelParamsSource.fixed().call,
    llm: (prompt, {required params, signal}) async {
      if (prompt.contains('"queries"')) await hold.future;
      return _reply(prompt);
    },
    search: (q) async => const [
      SearchResult(
        title: 'Riverpod',
        url: 'https://riverpod.dev/docs',
        provider: 'searxng',
      ),
    ],
    fetch: (url) async => ReadablePage(url: url, title: 'Page', text: 'Testo'),
    notebook: notebook,
  );

  ProviderContainer container({NotebookResearch? notebook}) {
    hold = Completer<void>();
    final c = ProviderContainer(
      overrides: [
        researchPipelineFactoryProvider.overrideWithValue((ref, r) {
          asked = r;
          return pipeline(notebook: notebook);
        }),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> pumpHost(
    WidgetTester t,
    ProviderContainer c, {
    ContextField field = ContextField.rules,
    String? skill,
    bool enabled = true,
    bool compact = false,
  }) => t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ResearchButton(
                projectPath: proj.path,
                field: field,
                skill: skill,
                enabled: enabled,
                compact: compact,
                disabledHint: 'Dai un nome',
              ),
              ResearchStatusLine(
                projectPath: proj.path,
                field: field,
                skill: skill,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// The dialog fades out; a research that runs keeps a bar moving, so
  /// settling would never end.
  Future<void> closeDialog(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> startFromDialog(WidgetTester t, {String focus = ''}) async {
    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    if (focus.isNotEmpty) {
      await t.enterText(find.byKey(const Key('research-focus')), focus);
    }
    await t.tap(find.byKey(const Key('research-start')));
    await closeDialog(t);
  }

  testWidgets('open, say what to look into, follow it, dismiss it', (t) async {
    final c = container();
    await pumpHost(t, c);
    expect(find.text('Approfondisci'), findsOneWidget);
    expect(find.byKey(const Key('research-dismiss')), findsNothing);

    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    expect(find.text('Approfondisci Regole'), findsOneWidget);
    expect(
      find.text(
        'Cerco sul web, leggo le fonti e ti propongo una versione migliorata, '
        'con le fonti citate. Niente cambia finché non accetti.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('research-focus')), findsOneWidget);
    // The project has no NotebookLM yet: nothing to choose.
    expect(find.byKey(const Key('research-use-notebook')), findsNothing);

    await t.enterText(find.byKey(const Key('research-focus')), 'sicurezza');
    await t.tap(find.byKey(const Key('research-start')));
    await closeDialog(t);

    // Asked what it asked, and the line follows the first step.
    expect(asked!.projectPath, proj.path);
    expect(asked!.field, ContextField.rules);
    expect(asked!.focus, 'sicurezza');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Domande'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('research-cancel')), findsOneWidget);
    // Another research cannot be started on top of it.
    expect(
      t.widget<TextButton>(find.byKey(const Key('research-open'))).onPressed,
      isNull,
    );

    hold.complete();
    await t.pump();
    await t.pump();
    expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
    expect(find.byKey(const Key('research-cancel')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    // It can be started again.
    expect(
      t.widget<TextButton>(find.byKey(const Key('research-open'))).onPressed,
      isNotNull,
    );

    await t.tap(find.byKey(const Key('research-dismiss')));
    await t.pump();
    expect(find.text('Proposta pronta: 1 fonte'), findsNothing);
    expect(find.byKey(const Key('research-dismiss')), findsNothing);
  });

  group('NotebookLM options in the dialog', () {
    void linkProject() => const ProjectResearchLinkService().save(
      proj.path,
      const ResearchLink(notebookId: 'nb-1', notebookTitle: 'Il mio'),
    );

    Future<void> openDialog(WidgetTester t, ProviderContainer c) async {
      await pumpHost(t, c);
      await t.tap(find.byKey(const Key('research-open')));
      await t.pumpAndSettle();
    }

    Future<void> finish(WidgetTester t) async {
      hold.complete();
      await t.pump();
      await t.pump();
    }

    bool? value(WidgetTester t, String key) =>
        t.widget<CheckboxListTile>(find.byKey(Key(key))).value;

    testWidgets(
      'a project linked to NotebookLM: both checkboxes, both off, and the '
      'request does not ask NotebookLM unless the user ticks it',
      (t) async {
        linkProject();
        final c = container();
        await openDialog(t, c);

        expect(find.text('Usa NotebookLM'), findsOneWidget);
        expect(find.text('Ricerca profonda (~5 min)'), findsOneWidget);
        expect(value(t, 'research-use-notebook'), isFalse);
        expect(value(t, 'research-deep'), isFalse);

        await t.tap(find.byKey(const Key('research-start')));
        await closeDialog(t);

        expect(asked!.useNotebook, isFalse);
        expect(asked!.deep, isFalse);
        await finish(t);
      },
    );

    testWidgets('the checkbox says NotebookLM adds sources to the notebook, '
        'a change on the Google account', (t) async {
      linkProject();
      final c = container();
      await openDialog(t, c);

      final subtitle =
          t
                  .widget<CheckboxListTile>(
                    find.byKey(const Key('research-use-notebook')),
                  )
                  .subtitle
              as Text;
      expect(subtitle.data, contains('aggiunge al notebook del progetto'));
      expect(subtitle.data, contains('fonti che trova'));
      expect(subtitle.data, contains('account Google'));
      await finish(t);
    });

    testWidgets('ticking NotebookLM reaches the request', (t) async {
      linkProject();
      final c = container();
      await openDialog(t, c);

      await t.tap(find.byKey(const Key('research-use-notebook')));
      await t.pump();
      expect(value(t, 'research-use-notebook'), isTrue);
      await t.tap(find.byKey(const Key('research-start')));
      await closeDialog(t);

      expect(asked!.useNotebook, isTrue);
      expect(asked!.deep, isFalse);
      await finish(t);
    });

    testWidgets('deep research ticked reaches the request', (t) async {
      linkProject();
      final c = container();
      await openDialog(t, c);

      await t.tap(find.byKey(const Key('research-use-notebook')));
      await t.pump();
      await t.tap(find.byKey(const Key('research-deep')));
      await t.pump();
      expect(value(t, 'research-deep'), isTrue);
      await t.tap(find.byKey(const Key('research-start')));
      await closeDialog(t);

      expect(asked!.useNotebook, isTrue);
      expect(asked!.deep, isTrue);
      await finish(t);
    });

    testWidgets('without NotebookLM, deep is off and cannot be chosen', (
      t,
    ) async {
      linkProject();
      final c = container();
      await openDialog(t, c);
      CheckboxListTile deep() =>
          t.widget<CheckboxListTile>(find.byKey(const Key('research-deep')));

      // Off from the start: nothing to choose yet.
      expect(deep().onChanged, isNull);
      await t.tap(find.byKey(const Key('research-deep')));
      await t.pump();
      expect(value(t, 'research-deep'), isFalse);

      // On, deep can be ticked; off again, it goes back with it.
      await t.tap(find.byKey(const Key('research-use-notebook')));
      await t.pump();
      expect(deep().onChanged, isNotNull);
      await t.tap(find.byKey(const Key('research-deep')));
      await t.pump();
      expect(value(t, 'research-deep'), isTrue);
      await t.tap(find.byKey(const Key('research-use-notebook')));
      await t.pump();
      expect(value(t, 'research-use-notebook'), isFalse);
      expect(value(t, 'research-deep'), isFalse);
      expect(deep().onChanged, isNull);

      await t.tap(find.byKey(const Key('research-start')));
      await closeDialog(t);

      expect(asked!.useNotebook, isFalse);
      expect(asked!.deep, isFalse);
      await finish(t);
    });

    testWidgets('a project that is not linked starts without NotebookLM', (
      t,
    ) async {
      final c = container();
      await openDialog(t, c);

      expect(find.byKey(const Key('research-use-notebook')), findsNothing);
      expect(find.byKey(const Key('research-deep')), findsNothing);
      await t.tap(find.byKey(const Key('research-start')));
      await closeDialog(t);

      expect(asked!.useNotebook, isFalse);
      expect(asked!.deep, isFalse);
      await finish(t);
    });

    testWidgets('the focus still goes with them', (t) async {
      linkProject();
      final c = container();
      await openDialog(t, c);
      await t.enterText(find.byKey(const Key('research-focus')), 'sicurezza');
      await t.tap(find.byKey(const Key('research-use-notebook')));
      await t.pump();

      await t.tap(find.byKey(const Key('research-start')));
      await closeDialog(t);

      expect(asked!.focus, 'sicurezza');
      expect(asked!.useNotebook, isTrue);
      await finish(t);
    });
  });

  testWidgets('no focus typed asks nothing in particular', (t) async {
    final c = container();
    await pumpHost(t, c);
    await startFromDialog(t);
    expect(asked!.focus, isNull);
    hold.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('Annulla in the dialog starts nothing', (t) async {
    final c = container();
    await pumpHost(t, c);
    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(asked, isNull);
    expect(c.read(researchControllerProvider).running, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Invio in the focus field starts it', (t) async {
    final c = container();
    await pumpHost(t, c);
    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('research-focus')), 'test');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await closeDialog(t);
    expect(asked!.focus, 'test');
    hold.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('while another research runs the button says so', (t) async {
    final c = container();
    await pumpHost(t, c);
    c
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(projectPath: '/x/other', field: ContextField.plan),
        );
    await t.pump();

    expect(
      t.widget<TextButton>(find.byKey(const Key('research-open'))).onPressed,
      isNull,
    );
    expect(findTooltip("C'è già una ricerca in corso"), findsOneWidget);
    // And its line is not ours.
    expect(find.byKey(const Key('research-cancel')), findsNothing);

    hold.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('one that cannot start is said in a snackbar', (t) async {
    final c = container();
    await pumpHost(t, c);
    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    // Meanwhile, from elsewhere, another research begins.
    c
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(projectPath: '/x/altro', field: ContextField.plan),
        );
    await t.tap(find.byKey(const Key('research-start')));
    await t.pumpAndSettle();

    expect(find.text("C'è già una ricerca in corso su altro"), findsOneWidget);
    expect(asked!.projectPath, '/x/altro', reason: 'only the first started');

    hold.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('the stop button ends it, and the line says so', (t) async {
    final c = container();
    await pumpHost(t, c);
    await startFromDialog(t);
    await t.tap(find.byKey(const Key('research-cancel')));
    await t.pump();
    await t.pump();
    hold.complete();
    await t.pump();
    await t.pump();
    expect(find.text('Ricerca annullata'), findsOneWidget);
    expect(find.byKey(const Key('research-dismiss')), findsOneWidget);
  });

  testWidgets('what went wrong without stopping it shows under the outcome', (
    t,
  ) async {
    final c = container(notebook: _BrokenNotebook());
    await pumpHost(t, c);
    c
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(
            projectPath: proj.path,
            field: ContextField.rules,
            useNotebook: true,
          ),
        );
    hold.complete();
    await t.pump();
    await t.pump();
    expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
    expect(
      find.text('NotebookLM non disponibile: Bad state: offline'),
      findsOneWidget,
    );
  });

  testWidgets('the line is only for its own field and project', (t) async {
    final c = container();
    await pumpHost(t, c, field: ContextField.description);
    c
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(projectPath: proj.path, field: ContextField.rules),
        );
    await t.pump();
    expect(find.byKey(const Key('research-cancel')), findsNothing);
    expect(find.text('Domande'), findsNothing);
    hold.complete();
    await t.pump();
    await t.pump();
    expect(find.text('Proposta pronta: 1 fonte'), findsNothing);
  });

  testWidgets('a skill is asked about by name', (t) async {
    final c = container();
    await pumpHost(t, c, field: ContextField.skill, skill: 'deploy-fly');
    await startFromDialog(t);
    expect(asked!.field, ContextField.skill);
    expect(asked!.skill, 'deploy-fly');
    expect(find.text('Domande'), findsOneWidget);
    hold.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('the dialog names the skill', (t) async {
    final c = container();
    await pumpHost(t, c, field: ContextField.skill, skill: 'deploy-fly');
    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    expect(find.text('Approfondisci Skill · deploy-fly'), findsOneWidget);
  });

  testWidgets('a button not enabled says why and does nothing', (t) async {
    final c = container();
    await pumpHost(t, c, field: ContextField.skill, enabled: false);
    expect(
      t.widget<TextButton>(find.byKey(const Key('research-open'))).onPressed,
      isNull,
    );
    expect(findTooltip('Dai un nome'), findsOneWidget);
  });

  testWidgets('compact is an icon with a tooltip', (t) async {
    final c = container();
    await pumpHost(t, c, compact: true);
    expect(find.text('Approfondisci'), findsNothing);
    expect(findTooltip('Approfondisci'), findsOneWidget);
    await t.tap(find.byKey(const Key('research-open')));
    await t.pumpAndSettle();
    expect(find.text('Approfondisci Regole'), findsOneWidget);
  });

  group('status line', () {
    Future<void> pumpAt(WidgetTester t, ResearchState at) async {
      final c = ProviderContainer(
        overrides: [
          researchControllerProvider.overrideWith(
            (ref) => _FixedController(ref, at),
          ),
        ],
      );
      addTearDown(c.dispose);
      await pumpHost(t, c);
    }

    ResearchState running(ResearchProgress p) => ResearchState(
      request: ResearchRequest(
        projectPath: proj.path,
        field: ContextField.rules,
      ),
      progress: p,
    );

    testWidgets('a count draws a filled bar, no count a moving one', (t) async {
      await pumpAt(
        t,
        running(
          const ResearchProgress(
            stage: ResearchStage.reading,
            done: 3,
            total: 6,
            message: 'Leggo 3/6',
          ),
        ),
      );
      expect(find.text('Leggo 3/6'), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
    });

    testWidgets('a step with no count moves without a value', (t) async {
      await pumpAt(
        t,
        running(
          const ResearchProgress(
            stage: ResearchStage.composing,
            message: 'Scrivo la proposta',
          ),
        ),
      );
      expect(find.text('Scrivo la proposta'), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
    });

    testWidgets('every way it can end has its words', (t) async {
      for (final kind in ResearchOutcomeKind.values) {
        await pumpAt(
          t,
          ResearchState(
            request: ResearchRequest(
              projectPath: proj.path,
              field: ContextField.rules,
            ),
            outcome: ResearchOutcome(kind: kind, message: 'esito ${kind.name}'),
          ),
        );
        expect(find.text('esito ${kind.name}'), findsOneWidget);
        expect(find.byKey(const Key('research-dismiss')), findsOneWidget);
      }
    });
  });
}
