import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_words.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_creation.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/free_project_name.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/plan_draft.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_plan.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../craft_apps/craft_suite_provider_test.dart'
    show FakeCraftSuiteService;

/// Downloads nothing: remembers what was asked.
class _Downloads extends ToolDownloadInstaller {
  _Downloads() : super(home: '/home/x', arm: false);
  final asked = <String>[];

  @override
  Future<PackageActionResult> install(
    Iterable<String> ids, {
    void Function(double? done)? onProgress,
    SetupCancel? cancel,
  }) async {
    asked.addAll(ids);
    return const PackageActionResult(ok: true, message: 'Installati.');
  }
}

class _BrewRunner implements ProcessRunner {
  final calls = <List<String>>[];
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    return const ProcessRunResult.ok('ok');
  }
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;

  late Directory root;
  late List<CreationRequest> created;

  // What the fake probe says about each tool (absent = ok). A test changes it
  // mid-way, the way an install changes the machine.
  late Map<String, ToolState> probe;
  // The package lists the wizard handed to the installer.
  late List<List<String>> installs;

  setUp(() {
    root = Directory.systemTemp.createTempSync('plan');
    created = [];
    probe = {};
    installs = [];
  });
  tearDown(() => root.deleteSync(recursive: true));

  final fastapi = recipeById('api.fastapi')!;
  final vite = recipeById('web.vite-react')!;

  ProjectProposal proposal({
    List<String> features = const ['Elenco bollette', 'Promemoria'],
  }) => ProjectProposal(
    name: 'bollette',
    type: AppType.api,
    recipe: fastapi,
    recipeWasDefaulted: false,
    description: 'Tiene le bollette',
    features: features,
  );

  Future<void> pump(
    WidgetTester tester,
    IdeaResult idea, {
    Size size = const Size(1400, 900),
    Set<String> missingTools = const {},
    bool aiUp = true,
    List<String>? roots,
    bool docker = true,
    Future<PackageActionResult> Function(List<String>)? installer,
    List<Override> extraOverrides = const [],
    PlanDraft? draft,
    ValueChanged<PlanDraft>? onDraftChanged,
    bool focusName = false,
    // Replaces the fake probe: a test that holds it open or makes it fail.
    Future<List<ToolCheck>> Function(String recipeId)? toolsFor,
    // A probe held open keeps a spinner turning for good: only one frame.
    bool settle = true,
    // What «Creala» calls to make the folder; the real one by default.
    void Function(String path)? createFolder,
    // The folders as the app computes them (configured, last creation, last
    // pick) instead of the fixed list: for the tests of that memory.
    bool realRoots = false,
    // What flatpak says about the ArtCraft suite: never the real one.
    FakeCraftSuiteService? craftSuite,
    // «Altre opzioni» opened: folder, type, stack, instructions, summary.
    bool options = true,
    Proposer? proposer,
  }) async {
    probe = {for (final t in missingTools) t: ToolState.missing};
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (!realRoots)
            creationRootsProvider.overrideWithValue(roots ?? [root.path]),
          suggestedPortProvider.overrideWith((ref) async => 5101),
          llmAvailabilityProvider.overrideWith((ref) async => aiUp),
          dockerCheckProvider.overrideWith(
            (ref) async => ToolCheck(
              'docker',
              docker ? ToolState.ok : ToolState.missing,
              installHint: 'installa docker',
            ),
          ),
          recipeToolsProvider.overrideWith(
            (ref, id) =>
                toolsFor?.call(id) ??
                Future.value([
                  for (final r in recipeById(id)!.requires)
                    ToolCheck(
                      r.tool,
                      probe[r.tool] ?? ToolState.ok,
                      found: probe[r.tool] == ToolState.tooOld
                          ? '3.10'
                          : r.min == null
                          ? null
                          : '99.0',
                      need: probe[r.tool] == ToolState.tooOld ? '3.20' : r.min,
                      installHint: 'installa ${r.tool}',
                    ),
                ]),
          ),
          craftSuiteServiceProvider.overrideWithValue(
            craftSuite ?? FakeCraftSuiteService(),
          ),
          // Nothing in a test ever reaches apt or polkit: the installer is
          // always this fake.
          ...extraOverrides,
          packageInstallerProvider.overrideWithValue((names) {
            installs.add(names);
            return (installer ??
                (_) async => const PackageActionResult(
                  ok: true,
                  message: 'Installati.',
                ))(names);
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: StepPlan(
              idea: idea,
              draft: draft,
              onDraftChanged: onDraftChanged,
              focusName: focusName,
              createFolder: createFolder,
              proposer: proposer,
              onBack: () {},
              onCreate: created.add,
            ),
          ),
        ),
      ),
    );
    Future<void> frame() => settle ? tester.pumpAndSettle() : tester.pump();
    await frame();
    if (!options) return;
    final toggle = find.byKey(const ValueKey('np.options'));
    await tester.ensureVisible(toggle);
    await frame();
    await tester.tap(toggle);
    await frame();
    // Back to the top, where the step opens.
    await tester.ensureVisible(find.byKey(const ValueKey('np.description')));
    await frame();
  }

  FilledButton createButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('np.create')));

  /// The step closed, then opened again with a different idea: a new
  /// state, as when the wizard moves on. (Pumping over it would keep the
  /// old one.)
  Future<void> reopen(
    WidgetTester tester,
    IdeaResult idea, {
    PlanDraft? draft,
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await pump(tester, idea, draft: draft);
  }

  /// Every type as a chip: the plan shows the chosen one until asked.
  Future<void> showTypes(WidgetTester tester) async {
    final more = find.byKey(const ValueKey('np.typeChange'));
    if (more.evaluate().isEmpty) return;
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  group('the name writes itself', () {
    TextField nameField(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(const ValueKey('np.name')));
    String nameText(WidgetTester tester) => nameField(tester).controller!.text;
    final auto = find.byKey(const ValueKey('np.nameAuto'));

    testWidgets('from the words, and it follows them until it is edited', (
      tester,
    ) async {
      await pump(
        tester,
        const IdeaResult(intent: 'Un sito per la mia pasticceria'),
        options: false,
      );
      expect(nameText(tester), 'Pasticceria');
      expect(auto, findsOneWidget);
      // The words come first: the cursor is there.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('np.description')))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      await tester.enterText(
        find.byKey(const ValueKey('np.description')),
        'un sito per il mio studio di tatuaggi',
      );
      await tester.pump();
      expect(nameText(tester), 'Studio di tatuaggi');

      await tester.enterText(find.byKey(const ValueKey('np.name')), 'Aghi');
      await tester.enterText(
        find.byKey(const ValueKey('np.description')),
        'un sito per la mia palestra',
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(nameText(tester), 'Aghi');
      expect(auto, findsNothing);
    });

    testWidgets('the assistant\'s name stays as it wrote it', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'bollette di casa', proposal: proposal()),
        options: false,
      );
      expect(nameText(tester), 'bollette');
      expect(auto, findsNothing);
    });

    testWidgets('no words: what it is, so «Crea progetto» is ready at once', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(outcome: outcomeById('reel')),
        options: false,
      );
      expect(nameText(tester), 'Reel');
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('never a folder that is already there', (tester) async {
      Directory('${root.path}/reel').createSync();
      Directory('${root.path}/pane_in_casa').createSync();
      await pump(
        tester,
        IdeaResult(outcome: outcomeById('reel')),
        options: false,
      );
      expect(nameText(tester), 'Reel 2');
      await tester.enterText(
        find.byKey(const ValueKey('np.description')),
        'come faccio il pane in casa',
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(nameText(tester), 'Pane in casa 2');
      expect(find.byKey(const ValueKey('np.nameIssue')), findsNothing);
      expect(createButton(tester).onPressed, isNotNull);
    });
  });

  group('the second screen asks only what matters', () {
    testWidgets('folder, type, stack, instructions and summary wait under '
        '«Altre opzioni»', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        options: false,
      );
      const folded = [
        'np.rootPick',
        'np.planType.api',
        'np.stack.api.fastapi',
        'np.postgres',
        'np.brief',
        'np.summary',
      ];
      for (final key in folded) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
      }
      await tapVisible(tester, find.byKey(const ValueKey('np.options')));
      for (final key in folded) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      await tapVisible(tester, find.byKey(const ValueKey('np.options')));
      expect(find.byKey(const ValueKey('np.summary')), findsNothing);
    });

    testWidgets('a missing tool is not hidden there: its row is in sight', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        missingTools: {'uv'},
        options: false,
      );
      expect(
        find.byKey(const ValueKey('np.stack.api.fastapi')),
        findsOneWidget,
      );
      expect(find.text('Manca uv. installa uv'), findsOneWidget);
    });

    testWidgets('the choices of a reel, one tap each, shape the preview, the '
        'brief and the request', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'il pane', outcome: outcomeById('reel')),
        options: false,
      );
      Finder choice(String of) => find.byKey(ValueKey('np.choice.$of'));
      expect(tester.widget<ChoiceChip>(choice('format.9x16')).selected, isTrue);
      await tapVisible(tester, choice('format.4x5'));
      await tapVisible(tester, choice('tone.fun'));
      expect(
        tester.widget<ChoiceChip>(choice('format.9x16')).selected,
        isFalse,
      );
      // What a reel usually has is already in: one is taken away.
      final points = outcomeById('reel')!.pointsIn(italianL10n);
      await tapVisible(tester, find.byKey(const ValueKey('np.point.0')));
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));

      final r = created.single;
      expect(r.outcome, 'reel');
      expect(r.choices, containsPair('format', '4x5'));
      expect(r.choices, containsPair('tone', 'fun'));
      expect(r.features, points.skip(1));
      expect(r.brief, contains('4:5'));
      expect(r.brief, contains('Divertente'));
      expect(r.brief, isNot(contains(points.first)));
      // Files only: nothing starts on its own.
      expect(r.agentBrief, isEmpty);
    });

    testWidgets('software starts on its own once it is told what to do, and '
        'the switch turns it off', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'le bollette', outcome: outcomeById('telegram-bot')),
        options: false,
      );
      SwitchListTile build() =>
          tester.widget<SwitchListTile>(find.byKey(const ValueKey('np.build')));
      expect(build().value, isFalse);
      await tapVisible(tester, find.byKey(const ValueKey('np.point.0')));
      expect(build().value, isTrue);
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      final first = outcomeById('telegram-bot')!.pointsIn(italianL10n).first;
      expect(created.last.agentBrief, contains(first));

      await tapVisible(tester, find.byKey(const ValueKey('np.build')));
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.last.agentBrief, isEmpty);
      expect(created.last.features, [first]);
    });

    testWidgets('«Fatti aiutare»: the assistant adds, what was written stays', (
      tester,
    ) async {
      AppType? asked;
      await pump(
        tester,
        IdeaResult(
          intent: 'le bollette di casa',
          outcome: outcomeById('telegram-bot'),
        ),
        options: false,
        extraOverrides: [
          buildableRecipesProvider.overrideWith((ref) async => offeredRecipes),
        ],
        proposer: (intent, {recipes, pinned, cancel}) async {
          asked = pinned;
          return ProposeOutcome.ok(
            ProjectProposal(
              name: 'bollette_bot',
              type: AppType.bot,
              recipe: defaultRecipeFor(AppType.bot)!,
              recipeWasDefaulted: true,
              description: 'altro',
              features: const ['Avvisa tre giorni prima', 'mia funzione'],
            ),
          );
        },
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.addFeatures')));
      await tester.enterText(
        find.byKey(const ValueKey('np.feature.0')),
        'Mia funzione',
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.ask')));

      String text(String key) =>
          tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;
      expect(asked, AppType.bot);
      expect(text('np.description'), 'le bollette di casa');
      expect(text('np.feature.0'), 'Mia funzione');
      // Said twice, once with another case: only the new one is added.
      expect(text('np.feature.1'), 'Avvisa tre giorni prima');
      expect(find.byKey(const ValueKey('np.feature.2')), findsNothing);
      expect(text('np.name'), 'bollette_bot');
    });

    testWidgets(
      'no engine: no «Fatti aiutare», and nothing starts on its own',
      (tester) async {
        await pump(
          tester,
          IdeaResult(
            intent: 'le bollette',
            outcome: outcomeById('telegram-bot'),
          ),
          aiUp: false,
          options: false,
        );
        expect(find.byKey(const ValueKey('np.ask')), findsNothing);
        await tapVisible(tester, find.byKey(const ValueKey('np.point.0')));
        expect(
          tester
              .widget<SwitchListTile>(find.byKey(const ValueKey('np.build')))
              .value,
          isFalse,
        );
      },
    );

    testWidgets('another type is another thing: its own points, the words '
        'and the name stay', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'le bollette', outcome: outcomeById('telegram-bot')),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.point.0')));
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.cli')));
      expect(
        tester
            .widget<FilterChip>(find.byKey(const ValueKey('np.point.0')))
            .selected,
        isFalse,
      );
      expect(
        find.text(outcomeById('terminal-tool')!.pointsIn(italianL10n).first),
        findsOneWidget,
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.outcome, 'terminal-tool');
      expect(created.single.name, 'Bollette');
    });
  });

  testWidgets('the types fold to the chosen one until «Cambia tipo»', (
    tester,
  ) async {
    await pump(tester, const IdeaResult(type: AppType.api));
    expect(find.byKey(const ValueKey('np.planType.api')), findsOneWidget);
    expect(find.byKey(const ValueKey('np.planType.web')), findsNothing);
    await showTypes(tester);
    expect(find.byKey(const ValueKey('np.planType.web')), findsOneWidget);
    expect(find.byKey(const ValueKey('np.typeChange')), findsNothing);
  });

  for (final size in const [Size(400, 800), Size(900, 700), Size(1400, 900)]) {
    testWidgets('lays out at ${size.width.toInt()}×${size.height.toInt()}', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(
          intent: 'bollette',
          proposal: proposal(
            features: [
              for (var i = 0; i < 6; i++) 'Una funzione piuttosto lunga $i',
            ],
          ),
        ),
        size: size,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('np.summary')), findsOneWidget);
      expect(createButton(tester).onPressed, isNotNull);
    });
  }

  testWidgets('the proposal fills the form and the brief is composed from '
      'it; the summary shows what will run and be written', (tester) async {
    await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('np.name')))
          .controller!
          .text,
      'bollette',
    );
    expect(
      find.text('Cartella: ${tildePath('${root.path}/bollette')}'),
      findsOneWidget,
    );
    final brief = tester
        .widget<TextField>(find.byKey(const ValueKey('np.brief')))
        .controller!
        .text;
    expect(
      brief,
      composeBuildBrief(
        features: ['Elenco bollette', 'Promemoria'],
        recipe: fastapi,
        description: 'Tiene le bollette',
      ),
    );
    expect(find.text('Porta 5101 · libera'), findsOneWidget);
    expect(find.text('Porta 5101 · solo 127.0.0.1'), findsOneWidget);
    expect(find.textContaining('uv init'), findsOneWidget);
    expect(find.text('.brainiac/plan.md'), findsOneWidget);
  });

  testWidgets('Crea hands over exactly what the user sees', (tester) async {
    await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
    await tester.enterText(
      find.byKey(const ValueKey('np.feature.1')),
      'Promemoria via email',
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    final r = created.single;
    expect(r.recipe, fastapi);
    expect(r.name, 'bollette');
    expect(r.root, root.path);
    expect(r.features, ['Elenco bollette', 'Promemoria via email']);
    expect(r.agentBrief, contains('2. Promemoria via email'));
  });

  testWidgets('the team is there from the start and can be changed; another '
      'stack brings its own', (tester) async {
    final drafts = <PlanDraft>[];
    await pump(
      tester,
      IdeaResult(intent: 'pane', outcome: outcomeById('reel')),
      onDraftChanged: drafts.add,
    );
    Finder says(String names) => find.textContaining(names, findRichText: true);
    expect(
      says('Sceneggiatura · Grafica · Montaggio · Controllo finale'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('np.team.montaggio')), findsNothing);
    expect(find.text('.brainiac/agents/montaggio.md'), findsOneWidget);

    Future<void> tapKey(String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    await tapKey('np.teamChange');
    await tapKey('np.team.grafica');
    await tapKey('np.team.audio');
    expect(
      says('Sceneggiatura · Montaggio · Controllo finale · Audio'),
      findsOneWidget,
    );
    expect(drafts.last.team, [
      'sceneggiatura',
      'montaggio',
      'controllo-finale',
      'audio',
    ]);
    expect(find.text('.brainiac/agents/grafica.md'), findsNothing);

    await tapKey('np.row.creative.photo');
    expect(says('Fotografia · Controllo finale'), findsOneWidget);
    expect(drafts.last.team, isNull);
  });

  testWidgets('a taken name says so and offers a free one', (tester) async {
    Directory('${root.path}/bollette').createSync();
    await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
    expect(find.text('Esiste già'), findsOneWidget);
    expect(createButton(tester).onPressed, isNull);

    await tapVisible(tester, find.byKey(const ValueKey('np.nameFix')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('np.name')))
          .controller!
          .text,
      'bollette 2',
    );
    expect(createButton(tester).onPressed, isNotNull);
  });

  testWidgets('a name with no letters is refused', (tester) async {
    await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
    await tester.enterText(find.byKey(const ValueKey('np.name')), '!!!');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Serve almeno una lettera'), findsOneWidget);
    expect(createButton(tester).onPressed, isNull);
  });

  testWidgets('a stack whose tools are missing is greyed and says how to '
      'install them', (tester) async {
    await pump(
      tester,
      IdeaResult(intent: 'x', proposal: proposal()),
      missingTools: {'uv'},
    );
    expect(find.text('Manca uv. installa uv'), findsOneWidget);
    expect(createButton(tester).onPressed, isNull);
  });

  testWidgets('a hand-edited brief is never rewritten silently', (
    tester,
  ) async {
    await pump(
      tester,
      IdeaResult(
        intent: 'x',
        proposal: ProjectProposal(
          name: 'spesa',
          type: AppType.web,
          recipe: vite,
          recipeWasDefaulted: false,
          description: 'Lista della spesa',
          features: const ['Elenco'],
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('np.brief')),
      'Le mie istruzioni',
    );
    await tester.pumpAndSettle();
    // Editing a feature no longer touches it.
    await tester.enterText(find.byKey(const ValueKey('np.feature.0')), 'Lista');
    await tester.pumpAndSettle();
    String brief() => tester
        .widget<TextField>(find.byKey(const ValueKey('np.brief')))
        .controller!
        .text;
    expect(brief(), 'Le mie istruzioni');

    // Changing the stack asks; «Tieni le mie» keeps them.
    await showTypes(tester);
    await tapVisible(tester, find.byKey(const ValueKey('np.planType.api')));
    expect(find.text('Ricompongo le istruzioni?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('np.keepBrief')));
    await tester.pumpAndSettle();
    expect(brief(), 'Le mie istruzioni');

    // Asked again, «Ricomponi» writes the brief for the new stack.
    await showTypes(tester);
    await tapVisible(tester, find.byKey(const ValueKey('np.planType.web')));
    await tester.tap(find.byKey(const ValueKey('np.recompose')));
    await tester.pumpAndSettle();
    expect(brief(), contains(vite.agentNotes));
  });

  testWidgets('from a card: features start collapsed and the agent is off', (
    tester,
  ) async {
    await pump(tester, const IdeaResult(type: AppType.other));
    expect(find.byKey(const ValueKey('np.addFeatures')), findsOneWidget);
    expect(find.byKey(const ValueKey('np.brief')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('np.name')), 'Note');
    await tester.pump(const Duration(milliseconds: 250));
    await tapVisible(tester, find.byKey(const ValueKey('np.create')));
    expect(created.single.recipe.type, AppType.other);
    expect(created.single.agentBrief, isEmpty);
  });

  testWidgets('a missing folder can be created from the wizard', (
    tester,
  ) async {
    final missing = '${root.path}/nuova';
    await pump(
      tester,
      IdeaResult(intent: 'x', proposal: proposal()),
      roots: [missing],
    );
    expect(
      find.text('Questa cartella non c\'è ancora: la creo insieme al progetto'),
      findsOneWidget,
    );
    await tapVisible(tester, find.byKey(const ValueKey('np.rootCreate')));
    expect(Directory(missing).existsSync(), isTrue);
    expect(find.byKey(const ValueKey('np.rootMissing')), findsNothing);
  });

  testWidgets('«Crea progetto» makes a missing folder of projects first', (
    tester,
  ) async {
    final missing = '${root.path}/nuova/progetti';
    await pump(
      tester,
      IdeaResult(intent: 'x', proposal: proposal()),
      roots: [missing],
    );
    expect(createButton(tester).onPressed, isNotNull);
    await tapVisible(tester, find.byKey(const ValueKey('np.create')));
    expect(Directory(missing).existsSync(), isTrue);
    expect(created.single.root, missing);
  });

  testWidgets('an API can ask for PostgreSQL: the summary names its files and '
      'the request carries it', (tester) async {
    await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
    expect(find.text('compose.yaml'), findsNothing);
    await tapVisible(tester, find.byKey(const ValueKey('np.postgres')));
    expect(find.text('compose.yaml'), findsOneWidget);
    expect(find.text('.env (mai committato)'), findsOneWidget);
    expect(find.text('PostgreSQL · solo 127.0.0.1'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('np.create')));
    expect(created.single.postgres, isTrue);
  });

  testWidgets('without Docker the option says so and stays off', (
    tester,
  ) async {
    await pump(
      tester,
      IdeaResult(intent: 'x', proposal: proposal()),
      docker: false,
    );
    expect(find.text('Serve Docker. installa docker'), findsOneWidget);
    final sw = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('np.postgres')),
    );
    expect(sw.onChanged, isNull);
  });

  testWidgets('no database option for things that do not serve', (
    tester,
  ) async {
    await pump(tester, const IdeaResult(type: AppType.other));
    expect(find.byKey(const ValueKey('np.postgres')), findsNothing);
  });

  group('why «Crea progetto» is off', () {
    final blocked = find.byKey(const ValueKey('np.create-blocked'));
    String blockedText(WidgetTester tester) =>
        tester.widget<Text>(blocked).data!;

    testWidgets('a missing tool: said under the disabled button', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        missingTools: {'uv'},
      );
      expect(createButton(tester).onPressed, isNull);
      expect(
        blockedText(tester),
        'Manca uv: installalo o scegli un altro stack',
      );
      // Under the button, not somewhere else on the screen.
      expect(
        tester.getTopLeft(blocked).dy,
        greaterThanOrEqualTo(
          tester.getBottomLeft(find.byKey(const ValueKey('np.create'))).dy,
        ),
      );
    });

    testWidgets('a tool that is too old says so, not «manca»', (tester) async {
      // The probe finds python3, but older than the stack needs.
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        toolsFor: (id) async => [
          for (final r in recipeById(id)!.requires)
            ToolCheck(
              r.tool,
              r.tool == 'python3' ? ToolState.tooOld : ToolState.ok,
              found: r.tool == 'python3' ? '3.10' : null,
              need: r.tool == 'python3' ? '3.20' : null,
            ),
        ],
      );
      expect(
        blockedText(tester),
        'python3 3.10 è troppo vecchio (serve 3.20): aggiornalo o scegli un '
        'altro stack',
      );
    });

    testWidgets('a folder that does not exist is no reason to wait', (
      tester,
    ) async {
      final missing = '${root.path}/nuova';
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        roots: [missing],
      );
      expect(blocked, findsNothing);
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('«Creala» that the disk refuses: the reason is named under '
        'the chip, nothing escapes, and the next try works', (tester) async {
      final missing = '${root.path}/nuova';
      var refuse = true;
      final asked = <String>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        roots: [missing],
        createFolder: (path) {
          asked.add(path);
          if (refuse) {
            throw FileSystemException(
              'Creation failed',
              path,
              const OSError('Permission denied', 13),
            );
          }
          Directory(path).createSync(recursive: true);
        },
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootCreate')));
      expect(tester.takeException(), isNull);
      expect(asked, [missing]);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.rootCreateError')))
            .data,
        'Non riesco a creare ${tildePath(missing)}: Permission denied',
      );
      // The folder is still missing: the way to try again stays, and
      // «Crea progetto» tries too, and starts nothing while the disk says no.
      expect(find.byKey(const ValueKey('np.rootCreate')), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(asked, [missing, missing]);
      expect(created, isEmpty);
      expect(find.byKey(const ValueKey('np.rootCreateError')), findsOneWidget);

      refuse = false;
      await tapVisible(tester, find.byKey(const ValueKey('np.rootCreate')));
      expect(find.byKey(const ValueKey('np.rootCreateError')), findsNothing);
      expect(find.byKey(const ValueKey('np.rootMissing')), findsNothing);
      expect(Directory(missing).existsSync(), isTrue);
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('«Creala» with no reason from the OS still says what failed', (
      tester,
    ) async {
      final missing = '${root.path}/nuova';
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        roots: [missing],
        createFolder: (path) =>
            throw FileSystemException('Creation failed', path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootCreate')));
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.rootCreateError')))
            .data,
        'Non riesco a creare ${tildePath(missing)}: Creation failed',
      );
    });

    testWidgets('the refusal belongs to that folder: another one clears it', (
      tester,
    ) async {
      final missing = '${root.path}/nuova';
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        roots: [missing, root.path],
        createFolder: (path) => throw FileSystemException(
          'Creation failed',
          path,
          const OSError('Permission denied', 13),
        ),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.root.0')));
      await tapVisible(tester, find.byKey(const ValueKey('np.rootCreate')));
      expect(find.byKey(const ValueKey('np.rootCreateError')), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('np.root.1')));
      expect(find.byKey(const ValueKey('np.rootCreateError')), findsNothing);
    });

    testWidgets('a name that is still being checked, then free', (
      tester,
    ) async {
      await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
      await tester.enterText(find.byKey(const ValueKey('np.name')), 'casa');
      // Before the debounce has looked at the disk.
      await tester.pump();
      expect(createButton(tester).onPressed, isNull);
      expect(blockedText(tester), 'Controllo il nome…');
      await tester.pump(const Duration(milliseconds: 250));
      expect(blocked, findsNothing);
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('a name already taken: the folder is named', (tester) async {
      Directory('${root.path}/bollette').createSync();
      await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
      expect(blockedText(tester), 'Esiste già una cartella bollette');
    });

    testWidgets('no name yet: asks for one rather than «preparo il piano»', (
      tester,
    ) async {
      await pump(tester, const IdeaResult(type: AppType.other));
      // The one that was there, taken away by hand.
      await tester.enterText(find.byKey(const ValueKey('np.name')), '');
      await tester.pump(const Duration(milliseconds: 250));
      expect(createButton(tester).onPressed, isNull);
      expect(blockedText(tester), 'Scrivi il nome del progetto');
      await tester.enterText(find.byKey(const ValueKey('np.name')), 'Note');
      await tester.pump(const Duration(milliseconds: 250));
      expect(blocked, findsNothing);
    });

    testWidgets('a server with no free port to give: says so', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: [
          suggestedPortProvider.overrideWith((ref) async => null),
        ],
      );
      expect(createButton(tester).onPressed, isNull);
      expect(blockedText(tester), 'Serve una porta libera');
    });

    testWidgets('a long reason wraps at phone width without overflowing', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        size: const Size(400, 800),
        missingTools: {'uv', 'python3'},
      );
      expect(tester.takeException(), isNull);
      expect(
        blockedText(tester),
        'Mancano uv e python3: installali o scegli un altro stack',
      );
      // Still inside the screen, under the button.
      final rect = tester.getRect(blocked);
      expect(rect.right, lessThanOrEqualTo(400));
      expect(rect.bottom, lessThanOrEqualTo(800));
    });

    testWidgets('nothing in the way: nothing is said', (tester) async {
      await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
      expect(createButton(tester).onPressed, isNotNull);
      expect(blocked, findsNothing);
    });
  });

  group('changing the type never picks a stack it cannot build', () {
    final webIdea = IdeaResult(
      intent: 'x',
      proposal: ProjectProposal(
        name: 'spesa',
        type: AppType.web,
        recipe: vite,
        recipeWasDefaulted: false,
        description: 'Lista della spesa',
        features: const ['Elenco'],
      ),
    );

    Finder selectedRow(String id) => find.descendant(
      of: find.byKey(ValueKey('np.stack.$id')),
      matching: find.byIcon(AppIcons.check),
    );

    List<ToolCheck> okTools(String id) => [
      for (final r in recipeById(id)!.requires)
        ToolCheck(r.tool, ToolState.ok, installHint: 'installa ${r.tool}'),
    ];

    testWidgets('opening on a type whose recommended stack cannot be built '
        'starts on the first stack that can, without a click', (tester) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(type: AppType.api),
        missingTools: {'uv'},
        onDraftChanged: drafts.add,
      );

      expect(selectedRow('api.fastapi'), findsNothing);
      expect(selectedRow('api.go'), findsOneWidget);
      expect(drafts.last.recipeId, 'api.go');
    });

    // The model named no stack, or one outside the offer: the proposal fell
    // back on [id] by itself (parseProposal), nobody chose it.
    IdeaResult defaultedTo(String id) {
      final r = recipeById(id)!;
      return IdeaResult(
        intent: 'tiene le bollette',
        proposal: ProjectProposal(
          name: 'bollette',
          type: r.type,
          recipe: r,
          recipeWasDefaulted: true,
          description: 'Tiene le bollette',
          features: const [],
        ),
      );
    }

    String? banner(WidgetTester tester) {
      final f = find.byKey(const ValueKey('np.defaulted'));
      return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
    }

    // Past tense on purpose: «Installa (apt)» or «Ricontrolla» can make a
    // stack above it buildable later, and the banner must stay true.
    const settledBanner =
        "Ho scelto io lo stack: all'apertura era il primo costruibile su "
        'questa macchina.';

    testWidgets('a proposal that only fell back on the recommended stack is '
        'settled like a plain type: it opens on the first stack that can be '
        'built, and the banner no longer claims the recommended one', (
      tester,
    ) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        defaultedTo('api.fastapi'),
        missingTools: {'uv'},
        onDraftChanged: drafts.add,
      );

      expect(selectedRow('api.fastapi'), findsNothing);
      expect(selectedRow('api.go'), findsOneWidget);
      expect(drafts.last.recipeId, 'api.go');
      expect(createButton(tester).onPressed, isNotNull);
      expect(banner(tester), settledBanner);
    });

    testWidgets('after «Indietro» and on again the moved stack keeps its '
        'banner: the draft remembers the wizard moved it', (tester) async {
      final idea = defaultedTo('api.fastapi');
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        idea,
        missingTools: {'uv'},
        onDraftChanged: drafts.add,
      );
      expect(banner(tester), settledBanner);

      // The wizard hands the same idea back with the draft it kept.
      await tester.pumpWidget(const SizedBox.shrink());
      await pump(tester, idea, missingTools: {'uv'}, draft: drafts.last);

      expect(selectedRow('api.go'), findsOneWidget);
      expect(banner(tester), settledBanner);
    });

    testWidgets('a stack picked by hand is the user\'s: the banner claims '
        'nothing about it, before or after «Indietro»', (tester) async {
      final idea = defaultedTo('api.fastapi');
      final drafts = <PlanDraft>[];
      await pump(tester, idea, onDraftChanged: drafts.add);
      await tapVisible(tester, find.byKey(const ValueKey('np.stack.api.go')));
      expect(drafts.last.recipeId, 'api.go');
      expect(banner(tester), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await pump(tester, idea, draft: drafts.last);

      expect(selectedRow('api.go'), findsOneWidget);
      expect(banner(tester), isNull);
    });

    testWidgets('after the wizard moved the stack, a stack picked by hand '
        'is not called the first this machine can build', (tester) async {
      await pump(tester, defaultedTo('api.fastapi'), missingTools: {'uv'});
      expect(banner(tester), settledBanner);

      await tapVisible(tester, find.byKey(const ValueKey('np.stack.api.axum')));

      expect(selectedRow('api.axum'), findsOneWidget);
      expect(banner(tester), isNull);
    });

    testWidgets('after the wizard moved the stack, a type change that lands '
        'on a stack nobody can build here claims nothing about it', (
      tester,
    ) async {
      await pump(
        tester,
        defaultedTo('api.fastapi'),
        missingTools: {'uv', 'cargo'},
      );
      expect(selectedRow('api.go'), findsOneWidget);
      expect(banner(tester), settledBanner);

      // No CLI stack can be built: the type change lands on cli.python,
      // with its missing uv.
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.cli')));

      expect(selectedRow('cli.python'), findsOneWidget);
      expect(createButton(tester).onPressed, isNull);
      expect(banner(tester), isNull);
    });

    testWidgets('a proposal that fell back on a stack other than the '
        'recommended one, the first this machine can build, never calls it '
        'the recommended one, before or after «Indietro»', (tester) async {
      // python3 is missing, so FastAPI was not in the offer and the
      // proposal fell back on api.go: the one the wizard would pick anyway.
      final idea = defaultedTo('api.go');
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        idea,
        missingTools: {'python3'},
        onDraftChanged: drafts.add,
      );

      expect(selectedRow('api.go'), findsOneWidget);
      expect(banner(tester), settledBanner);

      await tester.pumpWidget(const SizedBox.shrink());
      await pump(tester, idea, missingTools: {'python3'}, draft: drafts.last);

      expect(selectedRow('api.go'), findsOneWidget);
      expect(banner(tester), settledBanner);
    });

    testWidgets('a proposal that fell back on a stack it can build stays '
        'there, and the banner says the recommended one', (tester) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        defaultedTo('api.fastapi'),
        onDraftChanged: drafts.add,
      );

      expect(selectedRow('api.fastapi'), findsOneWidget);
      expect(drafts, isEmpty);
      expect(banner(tester), 'Ho scelto io lo stack consigliato.');
    });

    testWidgets('a proposal that fell back on a stack of a type none of whose '
        'stacks can be built stays where it opened, and claims no move', (
      tester,
    ) async {
      // FastAPI was not in the offer, so the fallback was the next stack.
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        defaultedTo('api.go'),
        missingTools: {'uv', 'go', 'cargo', 'java'},
        onDraftChanged: drafts.add,
      );

      expect(selectedRow('api.go'), findsOneWidget);
      expect(selectedRow('api.fastapi'), findsNothing);
      expect(drafts, isEmpty);
      // api.go is neither the recommended stack nor one this machine can
      // build: the banner says only who chose it.
      expect(banner(tester), 'Ho scelto io lo stack.');
    });

    testWidgets('a stack the model really named is never moved, even one this '
        'machine cannot build', (tester) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        missingTools: {'uv'},
        onDraftChanged: drafts.add,
      );

      expect(selectedRow('api.fastapi'), findsOneWidget);
      expect(selectedRow('api.go'), findsNothing);
      expect(drafts, isEmpty);
      expect(createButton(tester).onPressed, isNull);
      expect(banner(tester), isNull);
    });

    testWidgets('the recommended stack, when its tools are there', (
      tester,
    ) async {
      final drafts = <PlanDraft>[];
      await pump(tester, webIdea, onDraftChanged: drafts.add);
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.api')));
      expect(selectedRow('api.fastapi'), findsOneWidget);
      expect(drafts.last.recipeId, 'api.fastapi');
    });

    testWidgets('the recommended one is missing a tool: the first stack of '
        'the type that has all of them', (tester) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        webIdea,
        missingTools: {'uv'},
        onDraftChanged: drafts.add,
      );
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.api')));

      expect(selectedRow('api.fastapi'), findsNothing);
      expect(selectedRow('api.go'), findsOneWidget);
      expect(drafts.last.type, AppType.api);
      expect(drafts.last.recipeId, 'api.go');
      // And the button has nothing to complain about.
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('on a Mac the missing tool installs with Homebrew, and the '
        'hint is a brew line, never apt', (tester) async {
      final runner = _BrewRunner();
      await pump(
        tester,
        webIdea,
        missingTools: {'python3', 'node'},
        extraOverrides: [
          hostOsProvider.overrideWithValue(HostOs.macos),
          systemInstallerProvider.overrideWithValue(
            SystemInstaller(
              os: HostOs.macos,
              runner: runner,
              environment: const {},
              isFile: (p) => p == '/opt/homebrew/bin/brew',
            ),
          ),
        ],
      );
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.site')));

      final row = find.byKey(const ValueKey('np.stack.site.static'));
      expect(
        find.descendant(of: row, matching: find.text('Installa con Homebrew')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining('brew install python@3.13'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('apt'), findsNothing);
      await tapVisible(
        tester,
        find.descendant(
          of: row,
          matching: find.byKey(const ValueKey('np.install-apt')),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('np.install-confirm')));
      await tester.pumpAndSettle();
      expect(runner.calls, [
        ['/opt/homebrew/bin/brew', 'install', 'python@3.13'],
      ]);
      expect(installs, isEmpty);
    });

    testWidgets('none of them can be built: the recommended one, with the '
        'way to get its tools', (tester) async {
      await pump(tester, webIdea, missingTools: {'python3', 'node'});
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.site')));

      expect(selectedRow('site.static'), findsOneWidget);
      // python3 comes from apt, node from its official site: each row
      // offers its own.
      Finder inRow(String id, Finder what) => find.descendant(
        of: find.byKey(ValueKey('np.stack.$id')),
        matching: what,
      );
      expect(inRow('site.static', find.text('Installa (apt)')), findsOneWidget);
      expect(inRow('site.astro', find.text('Installa')), findsOneWidget);
      expect(createButton(tester).onPressed, isNull);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.create-blocked')))
            .data,
        'Manca python3: installalo o scegli un altro stack',
      );
    });

    testWidgets('none of them can be built and the tool has no apt: the app '
        'downloads it', (tester) async {
      await pump(tester, webIdea, missingTools: {'uv', 'cargo'});
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.cli')));

      expect(selectedRow('cli.python'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np.stack.cli.python')),
          matching: find.text('Installa'),
        ),
        findsOneWidget,
      );
      expect(find.text('Manca uv. installa uv'), findsOneWidget);
    });

    testWidgets('an experimental stack is never picked by itself, not even '
        'when it is the only one that can be built', (tester) async {
      await pump(tester, webIdea, missingTools: {'uv', 'cargo'});
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.cli')));

      expect(find.byKey(const ValueKey('np.stack.cli.blood')), findsOneWidget);
      expect(selectedRow('cli.blood'), findsNothing);
    });

    testWidgets('a draft\'s own stack wins over the auto-pick, even unusable', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        missingTools: {'uv'},
        draft: PlanDraft(
          type: AppType.api,
          recipeId: 'api.fastapi',
          name: 'bollette',
          root: root.path,
          description: '',
          features: const [],
          brief: '',
          build: false,
          postgres: false,
        ),
      );
      expect(selectedRow('api.fastapi'), findsOneWidget);
      expect(selectedRow('api.go'), findsNothing);
      expect(createButton(tester).onPressed, isNull);
    });

    testWidgets('while the new type is being checked the plan is not ready: '
        'the old stack is not offered for creation', (tester) async {
      final gate = Completer<List<ToolCheck>>();
      await pump(
        tester,
        webIdea,
        toolsFor: (id) =>
            id.startsWith('api.') ? gate.future : Future.value(okTools(id)),
      );
      expect(createButton(tester).onPressed, isNotNull);

      await showTypes(tester);
      await tester.tap(find.byKey(const ValueKey('np.planType.api')));
      await tester.pump();
      await tester.pump();
      expect(createButton(tester).onPressed, isNull);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.create-blocked')))
            .data,
        'Sto preparando il piano…',
      );

      gate.complete(okTools('api.fastapi'));
      await tester.pumpAndSettle();
      expect(selectedRow('api.fastapi'), findsOneWidget);
      expect(find.byKey(const ValueKey('np.create-blocked')), findsNothing);
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('a second change while the first is still checking wins', (
      tester,
    ) async {
      final gate = Completer<List<ToolCheck>>();
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        webIdea,
        onDraftChanged: drafts.add,
        toolsFor: (id) =>
            id.startsWith('api.') ? gate.future : Future.value(okTools(id)),
      );
      await showTypes(tester);
      await tester.tap(find.byKey(const ValueKey('np.planType.api')));
      await tester.pump();
      await showTypes(tester);
      await tester.tap(find.byKey(const ValueKey('np.planType.site')));
      await tester.pumpAndSettle();
      expect(selectedRow('site.static'), findsOneWidget);

      // The api check answers late: it must not take the choice back.
      gate.complete(okTools('api.fastapi'));
      await tester.pumpAndSettle();
      expect(selectedRow('site.static'), findsOneWidget);
      expect(drafts.last.type, AppType.site);
      expect(drafts.last.recipeId, 'site.static');
      expect(createButton(tester).onPressed, isNotNull);
    });
  });

  group('the toolchain probe is visible', () {
    final spinners = find.byKey(const ValueKey('np.stack-probing'));
    final apiRows = recipesFor(AppType.api);

    List<ToolCheck> okTools(String id) => [
      for (final r in recipeById(id)!.requires)
        ToolCheck(r.tool, ToolState.ok, installHint: 'installa ${r.tool}'),
    ];

    testWidgets('while it runs: a spinner in every row, no row to tap, and '
        'the rest of the step still works', (tester) async {
      final gate = Completer<List<ToolCheck>>();
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        toolsFor: (_) => gate.future,
        settle: false,
        onDraftChanged: drafts.add,
      );

      expect(spinners, findsNWidgets(apiRows.length));
      for (final r in apiRows) {
        expect(
          tester
              .widget<InkWell>(find.byKey(ValueKey('np.stack.${r.id}')))
              .onTap,
          isNull,
          reason: r.id,
        );
      }
      // The button says what it waits for.
      expect(createButton(tester).onPressed, isNull);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.create-blocked')))
            .data,
        'Controllo gli strumenti…',
      );
      // Never the whole step: the name can be typed meanwhile.
      await tester.enterText(find.byKey(const ValueKey('np.name')), 'casa');
      await tester.pump();
      expect(drafts.last.name, 'casa');

      gate.complete([const ToolCheck('uv', ToolState.ok)]);
      await tester.pumpAndSettle();
      expect(spinners, findsNothing);
      for (final r in apiRows) {
        expect(
          tester
              .widget<InkWell>(find.byKey(ValueKey('np.stack.${r.id}')))
              .onTap,
          isNotNull,
          reason: r.id,
        );
      }
      expect(createButton(tester).onPressed, isNotNull);
    });

    testWidgets('a probe that fails: says so in the row, with «Ricontrolla», '
        'and does not block the step', (tester) async {
      var failing = true;
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        toolsFor: (id) async {
          if (failing) throw StateError('no PATH');
          return okTools(id);
        },
      );

      for (final r in apiRows) {
        expect(
          find.byKey(ValueKey('np.probe-error.${r.id}')),
          findsOneWidget,
          reason: r.id,
        );
        expect(
          tester
              .widget<Text>(find.byKey(ValueKey('np.probe-error.${r.id}')))
              .data,
          'Non riesco a controllare gli strumenti',
        );
        expect(
          find.byKey(ValueKey('np.recheck.${r.id}')),
          findsOneWidget,
          reason: r.id,
        );
        expect(
          tester
              .widget<InkWell>(find.byKey(ValueKey('np.stack.${r.id}')))
              .onTap,
          isNull,
        );
      }
      expect(spinners, findsNothing);
      expect(createButton(tester).onPressed, isNull);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.create-blocked')))
            .data,
        'Non riesco a controllare gli strumenti',
      );
      // The form is all there.
      expect(find.byKey(const ValueKey('np.name')), findsOneWidget);

      failing = false;
      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.recheck.api.fastapi')),
      );
      expect(
        find.byKey(const ValueKey('np.probe-error.api.fastapi')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('np.create-blocked')), findsNothing);
      expect(createButton(tester).onPressed, isNotNull);
    });
  });

  group('«Installa (apt)»', () {
    final native = IdeaResult(
      type: AppType.native,
      recipe: recipeById('native.cmake'),
    );
    final installKey = find.byKey(const ValueKey('np.install-apt'));
    final noteKey = find.byKey(const ValueKey('np.install-note.native.cmake'));

    ButtonStyleButton installButton(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(installKey);

    Override linuxInstaller(_Downloads downloads, {bool apt = true}) =>
        systemInstallerProvider.overrideWithValue(
          SystemInstaller(
            os: HostOs.linux,
            runner: _BrewRunner(),
            environment: const {},
            isFile: (p) => apt && p == '/usr/bin/apt-get',
            downloads: downloads,
          ),
        );

    Future<void> confirm(WidgetTester tester) async {
      await tapVisible(tester, installKey);
      await tester.tap(find.byKey(const ValueKey('np.install-confirm')));
    }

    testWidgets('every missing tool has apt packages: the row offers the '
        'install, the dialog lists the packages, «Installa» runs exactly '
        'those', (tester) async {
      await pump(tester, native, missingTools: {'cmake', 'ninja'});
      expect(installKey, findsOneWidget);
      expect(find.text('Installa (apt)'), findsOneWidget);

      await tapVisible(tester, installKey);
      // Nothing runs on the first tap: the dialog says what and asks.
      expect(installs, isEmpty);
      expect(find.text('• cmake'), findsOneWidget);
      expect(find.text('• ninja-build'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('np.install-confirm')));
      await tester.pumpAndSettle();

      // cmake brings ninja-build too: each package once, in order.
      expect(installs, [
        ['cmake', 'ninja-build'],
      ]);
    });

    testWidgets('an install already running elsewhere disables the button: '
        'one apt at a time', (tester) async {
      await pump(
        tester,
        native,
        missingTools: {'cmake'},
        extraOverrides: [aptInstallRunningProvider.overrideWith((ref) => true)],
      );
      expect(installKey, findsOneWidget);
      expect(installButton(tester).onPressed, isNull);
    });

    testWidgets('«Annulla» in the dialog installs nothing', (tester) async {
      await pump(tester, native, missingTools: {'cmake'});
      await tapVisible(tester, installKey);
      await tester.tap(find.byKey(const ValueKey('np.install-cancel')));
      await tester.pumpAndSettle();
      expect(installs, isEmpty);
      expect(find.byKey(const ValueKey('np.install-dialog')), findsNothing);
      expect(installButton(tester).onPressed, isNotNull);
    });

    testWidgets('while it installs: a spinner and the button disabled', (
      tester,
    ) async {
      final done = Completer<PackageActionResult>();
      await pump(
        tester,
        native,
        missingTools: {'cmake'},
        installer: (_) => done.future,
      );
      await confirm(tester);
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('np.installing')), findsOneWidget);
      expect(installButton(tester).onPressed, isNull);

      probe.clear();
      done.complete(
        const PackageActionResult(ok: true, message: 'Installati.'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('np.installing')), findsNothing);
    });

    testWidgets('installed and the next probe finds it: the stack is '
        'selectable and nothing says «Manca»', (tester) async {
      await pump(
        tester,
        native,
        missingTools: {'cmake'},
        installer: (_) async {
          probe.clear();
          return const PackageActionResult(ok: true, message: 'Installati.');
        },
      );
      // The row says «Manca»; the button under the form says it too, so the
      // row is looked at on its own.
      final rowManca = find.descendant(
        of: find.byKey(const ValueKey('np.stack.native.cmake')),
        matching: find.textContaining('Manca'),
      );
      expect(rowManca, findsOneWidget);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('np.stack.native.cmake')),
            )
            .onTap,
        isNull,
      );

      await confirm(tester);
      await tester.pumpAndSettle();

      expect(rowManca, findsNothing);
      expect(find.textContaining('Manca'), findsNothing);
      expect(installKey, findsNothing);
      expect(noteKey, findsNothing);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('np.stack.native.cmake')),
            )
            .onTap,
        isNotNull,
      );
    });

    testWidgets('installed but the probe still misses it: says so and points '
        'at «Ricontrolla»', (tester) async {
      await pump(tester, native, missingTools: {'cmake'});
      await confirm(tester);
      await tester.pumpAndSettle();

      expect(installs, hasLength(1));
      expect(
        tester.widget<Text>(noteKey).data,
        'Installato, ma cmake non risulta ancora: Ricontrolla',
      );
      // Still missing, so the button is back for another try.
      expect(installButton(tester).onPressed, isNotNull);
    });

    testWidgets('installed but too old: says what was found and what is '
        'needed', (tester) async {
      await pump(
        tester,
        native,
        missingTools: {'cmake'},
        installer: (_) async {
          probe['cmake'] = ToolState.tooOld;
          return const PackageActionResult(ok: true, message: 'Installati.');
        },
      );
      await confirm(tester);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(noteKey).data,
        'Installato cmake 3.10, ma serve ≥ 3.20',
      );
    });

    testWidgets('the user closes the polkit dialog: «Installazione '
        'annullata», and the button is back', (tester) async {
      await pump(
        tester,
        native,
        missingTools: {'cmake'},
        installer: (_) async => const PackageActionResult(
          ok: false,
          cancelled: true,
          message: 'Autenticazione annullata: non ho fatto niente.',
        ),
      );
      await confirm(tester);
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(noteKey).data, 'Installazione annullata');
      expect(find.byKey(const ValueKey('np.installing')), findsNothing);
      expect(installButton(tester).onPressed, isNotNull);
    });

    testWidgets('apt fails: the reason is shown, the button is back', (
      tester,
    ) async {
      await pump(
        tester,
        native,
        missingTools: {'cmake'},
        installer: (_) async => const PackageActionResult(
          ok: false,
          message: 'Installazione di cmake, ninja-build non riuscita: E: rete',
        ),
      );
      await confirm(tester);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(noteKey).data,
        'Installazione di cmake, ninja-build non riuscita: E: rete',
      );
      expect(installButton(tester).onPressed, isNotNull);
    });

    testWidgets('a tool apt cannot give (node): the app downloads it, and '
        'says from where', (tester) async {
      final downloads = _Downloads();
      await pump(
        tester,
        IdeaResult(
          intent: 'x',
          proposal: ProjectProposal(
            name: 'spesa',
            type: AppType.web,
            recipe: vite,
            recipeWasDefaulted: false,
            description: 'Lista della spesa',
            features: const ['Elenco'],
          ),
        ),
        missingTools: {'node'},
        extraOverrides: [linuxInstaller(downloads)],
      );
      expect(find.text('Copia comando'), findsOneWidget);
      expect(find.text('Ricontrolla'), findsOneWidget);
      await tapVisible(tester, installKey);
      expect(find.textContaining('nodejs.org'), findsWidgets);
      expect(downloads.asked, isEmpty);
      await tester.tap(find.byKey(const ValueKey('np.install-confirm')));
      await tester.pumpAndSettle();
      expect(downloads.asked, ['node']);
      expect(installs, isEmpty);
    });

    testWidgets('two tools from two places: one click brings both', (
      tester,
    ) async {
      final downloads = _Downloads();
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        missingTools: {'uv', 'python3'},
        extraOverrides: [linuxInstaller(downloads)],
      );
      expect(find.textContaining('Manca uv'), findsOneWidget);
      await confirm(tester);
      await tester.pumpAndSettle();
      expect(downloads.asked, ['uv']);
      expect(installs, hasLength(1));
      expect(installs.single, contains('python3'));
    });

    testWidgets('one of the two cannot come here: no half install', (
      tester,
    ) async {
      final downloads = _Downloads();
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        missingTools: {'uv', 'python3'},
        extraOverrides: [linuxInstaller(downloads, apt: false)],
      );
      expect(find.textContaining('Manca uv'), findsOneWidget);
      expect(installKey, findsNothing);
    });
  });

  group('the plan keeps the user\'s edits', () {
    String text(WidgetTester tester, String key) =>
        tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

    testWidgets('nothing is handed over until the user edits something', (
      tester,
    ) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        onDraftChanged: drafts.add,
      );
      expect(drafts, isEmpty);
    });

    testWidgets('every edit reaches onDraftChanged: text, stack, folder, '
        'options', (tester) async {
      final other = Directory('${root.path}/altra')..createSync();
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        roots: [root.path, other.path],
        onDraftChanged: drafts.add,
      );

      await tester.enterText(find.byKey(const ValueKey('np.name')), 'casa');
      expect(drafts.last.name, 'casa');
      await tester.enterText(
        find.byKey(const ValueKey('np.description')),
        'Le bollette di casa',
      );
      expect(drafts.last.description, 'Le bollette di casa');
      await tester.enterText(
        find.byKey(const ValueKey('np.feature.1')),
        'Promemoria via email',
      );
      expect(drafts.last.features, ['Elenco bollette', 'Promemoria via email']);
      // The composed brief follows the form...
      expect(drafts.last.brief, contains('2. Promemoria via email'));
      await tester.enterText(
        find.byKey(const ValueKey('np.brief')),
        'Le mie istruzioni',
      );
      expect(drafts.last.brief, 'Le mie istruzioni');
      await tester.pumpAndSettle();

      await tapVisible(tester, find.byKey(const ValueKey('np.root.1')));
      expect(drafts.last.root, other.path);
      await tapVisible(tester, find.byKey(const ValueKey('np.postgres')));
      expect(drafts.last.postgres, isTrue);
      await tapVisible(tester, find.byKey(const ValueKey('np.addFeatures')));
      expect(drafts.last.features, hasLength(3));
      // ...and the stack, with its type.
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.web')));
      await tester.tap(find.byKey(const ValueKey('np.keepBrief')));
      await tester.pumpAndSettle();
      expect(drafts.last.type, AppType.web);
      expect(drafts.last.recipeId, defaultRecipeFor(AppType.web)!.id);
      expect(drafts.last.brief, 'Le mie istruzioni');

      await tapVisible(tester, find.byKey(const ValueKey('np.build')));
      expect(drafts.last.build, isFalse);

      final last = drafts.last;
      expect(last.name, 'casa');
      expect(last.description, 'Le bollette di casa');
      expect(last.root, other.path);
    });

    testWidgets('a draft wins over the idea: every field comes back, an '
        'edited brief stays edited', (tester) async {
      final other = Directory('${root.path}/altra')..createSync();
      await pump(
        tester,
        // The idea says something else entirely.
        IdeaResult(intent: 'altro', proposal: proposal()),
        roots: [root.path, other.path],
        draft: PlanDraft(
          type: AppType.web,
          recipeId: vite.id,
          name: 'spesa',
          root: other.path,
          description: 'Lista della spesa',
          features: const ['Elenco', ''],
          brief: 'Le mie istruzioni',
          build: true,
          postgres: false,
        ),
      );
      expect(text(tester, 'np.name'), 'spesa');
      expect(text(tester, 'np.description'), 'Lista della spesa');
      expect(text(tester, 'np.feature.0'), 'Elenco');
      expect(text(tester, 'np.feature.1'), isEmpty);
      expect(text(tester, 'np.brief'), 'Le mie istruzioni');
      expect(
        find.text('Modificate da te: non le riscrivo da solo.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('np.planType.web')))
            .selected,
        isTrue,
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey('np.stack.${vite.id}')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('np.root.1')))
            .selected,
        isTrue,
      );
      expect(
        find.text('Cartella: ${tildePath('${other.path}/spesa')}'),
        findsOneWidget,
      );
    });

    testWidgets('a brief that was only composed is not marked as edited, and '
        'follows the form again', (tester) async {
      await pump(
        tester,
        const IdeaResult(type: AppType.api),
        draft: PlanDraft(
          type: AppType.api,
          recipeId: fastapi.id,
          name: 'bollette',
          root: root.path,
          description: 'Tiene le bollette',
          features: const ['Elenco bollette'],
          brief: composeBuildBrief(
            features: const ['Elenco bollette'],
            recipe: fastapi,
            description: 'Tiene le bollette',
          ),
          build: null,
          postgres: true,
        ),
      );
      expect(
        find.text('È esattamente ciò che verrà messo in coda.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const ValueKey('np.postgres')))
            .value,
        isTrue,
      );
      await tester.enterText(
        find.byKey(const ValueKey('np.feature.0')),
        'Elenco e scadenze',
      );
      await tester.pumpAndSettle();
      expect(text(tester, 'np.brief'), contains('1. Elenco e scadenze'));
    });

    testWidgets('a draft with no brief writes one, and the build switch '
        'it chose off stays off', (tester) async {
      await pump(
        tester,
        const IdeaResult(type: AppType.api),
        draft: PlanDraft(
          type: AppType.api,
          recipeId: fastapi.id,
          name: 'bollette',
          root: root.path,
          description: 'Tiene le bollette',
          features: const ['Elenco bollette'],
          brief: '',
          build: false,
          postgres: false,
        ),
      );
      expect(find.byKey(const ValueKey('np.brief')), findsNothing);
      await tapVisible(tester, find.byKey(const ValueKey('np.build')));
      expect(text(tester, 'np.brief'), contains('1. Elenco bollette'));
    });

    testWidgets('a draft whose stack left the catalogue falls back to the '
        'type\'s default, keeping the rest', (tester) async {
      await pump(
        tester,
        const IdeaResult(),
        draft: PlanDraft(
          type: AppType.web,
          recipeId: 'web.gone',
          name: 'spesa',
          root: root.path,
          description: '',
          features: const [],
          brief: '',
          build: null,
          postgres: false,
        ),
      );
      expect(text(tester, 'np.name'), 'spesa');
      expect(
        find.descendant(
          of: find.byKey(
            ValueKey('np.stack.${defaultRecipeFor(AppType.web)!.id}'),
          ),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
    });

    testWidgets('focusName puts the cursor on the name', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        focusName: true,
      );
      final editable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('np.name')),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable.focusNode.hasFocus, isTrue);
    });

    test('PlanDraft.fromRequest keeps what the request carried', () {
      final r = CreationRequest(
        recipe: fastapi,
        name: 'bollette',
        root: '/srv/p',
        description: 'Tiene le bollette',
        features: const ['Elenco', 'Promemoria'],
        agentBrief: 'Costruisci',
        postgres: true,
      );
      final d = PlanDraft.fromRequest(r, type: AppType.api);
      expect(d.type, AppType.api);
      expect(d.recipeId, fastapi.id);
      expect(d.name, 'bollette');
      expect(d.root, '/srv/p');
      expect(d.description, 'Tiene le bollette');
      expect(d.features, ['Elenco', 'Promemoria']);
      expect(d.brief, 'Costruisci');
      expect(d.build, isTrue);
      expect(d.postgres, isTrue);
      // An explicit brief wins.
      expect(
        PlanDraft.fromRequest(r, type: AppType.api, brief: 'Altro').brief,
        'Altro',
      );

      // Features but no brief: the user had the agent off.
      final off = PlanDraft.fromRequest(
        CreationRequest(
          recipe: fastapi,
          name: 'x',
          root: '/r',
          features: const ['Elenco'],
        ),
        type: AppType.api,
      );
      expect(off.build, isFalse);
      // Nothing to build: the switch stays on its default.
      final bare = PlanDraft.fromRequest(
        CreationRequest(recipe: fastapi, name: 'x', root: '/r'),
        type: AppType.api,
      );
      expect(bare.build, isNull);
      expect(bare.brief, isEmpty);
    });
  });

  group('«Altra cartella…»: any folder can be the root', () {
    late Directory other;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      other = Directory('${root.path}/altra')..createSync();
    });

    List<Override> picks(Future<String?> Function() picker) => [
      rootPickerProvider.overrideWithValue(picker),
    ];

    ChoiceChip rootChip(WidgetTester tester, int i) =>
        tester.widget<ChoiceChip>(find.byKey(ValueKey('np.root.$i')));

    Future<LastCreation?> remembered() async => LastCreation.tryParse(
      (await SharedPreferences.getInstance()).getString(LastCreation.prefsKey),
    );

    testWidgets('the chosen folder becomes a chip, selected, and the plan '
        'follows it', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      expect(find.byKey(const ValueKey('np.root.1')), findsNothing);
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));

      expect(rootChip(tester, 1).selected, isTrue);
      expect(rootChip(tester, 0).selected, isFalse);
      expect(
        find.text('Cartella: ${tildePath('${other.path}/bollette')}'),
        findsOneWidget,
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.root, other.path);
    });

    // What the wizard's first step shows from the app's real memory.
    ProviderContainer ideaContainer() => ProviderContainer(
      overrides: [
        missingKindsProvider.overrideWith((ref) async => const {}),
        buildableRecipesProvider.overrideWith((ref) async => offeredRecipes),
        llmClientProvider.overrideWithValue(
          OllamaService(baseUrl: 'http://127.0.0.1:8081', model: 'qwen3.8-27b'),
        ),
        modelBusyProvider.overrideWithValue(false),
      ],
    );

    Future<void> showIdea(WidgetTester tester, ProviderContainer c) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Scaffold(body: StepIdea(onNext: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(StepPlan)));

    Future<String?> pickedRemembered() async =>
        (await SharedPreferences.getInstance()).getString(
          LastPickedRoot.prefsKey,
        );

    testWidgets('a pick is kept in its own preference and never written as '
        'a creation', (tester) async {
      await tester.runAsync(() async {
        // The last project made was a Vite one, somewhere else.
        await LastCreation(vite, '/old/place').save();
      });
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));

      expect(rootChip(tester, 1).selected, isTrue);
      expect(await tester.runAsync(pickedRemembered), other.path);
      // «Come l'ultima volta» is a creation's memory: untouched.
      final last = await tester.runAsync(remembered);
      expect(last!.root, '/old/place');
      expect(last.recipe.id, vite.id);
    });

    testWidgets('with no creation ever made, a pick still invents none', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      expect(await tester.runAsync(pickedRemembered), other.path);
      expect(await tester.runAsync(remembered), isNull);
    });

    testWidgets('an abandoned wizard: next time the folder is offered as a '
        'chip, and «Come l\'ultima volta» is still the real last one', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await LastCreation(vite, '/old/place').save();
      });
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      // Closed without creating anything.
      await tester.pumpWidget(const SizedBox.shrink());

      // A new app run: nothing cached, only the preferences.
      final next = ideaContainer();
      addTearDown(next.dispose);
      await tester.runAsync(() async {
        await next.read(lastPickedRootProvider.future);
        await next.read(lastCreationProvider.future);
      });
      final roots = next.read(creationRootsProvider);
      expect(roots.last, other.path);
      expect(roots.where((r) => r == other.path), hasLength(1));
      // The configured ones come first.
      expect(roots.first, endsWith('/sviluppo'));
      expect(roots, contains('/old/place'));

      await showIdea(tester, next);
      expect(
        find.text(
          'Come l\'ultima volta: ${outcomeForRecipe(vite)!.label} in '
          '/old/place',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(tildePath(other.path)), findsNothing);
    });

    testWidgets('and with no creation at all, the first step offers no «Come '
        'l\'ultima volta» for a bare pick', (tester) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      await tester.pumpWidget(const SizedBox.shrink());

      final next = ideaContainer();
      addTearDown(next.dispose);
      await tester.runAsync(() => next.read(lastPickedRootProvider.future));
      await showIdea(tester, next);
      expect(find.byKey(const ValueKey('np.last')), findsNothing);
    });

    testWidgets('the same app run offers it again without a restart', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      final container = containerOf(tester);
      // The memory was read (empty) before the pick: it must not stay so.
      expect(
        await tester.runAsync(
          () => container.read(lastPickedRootProvider.future),
        ),
        isNull,
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(
        await tester.runAsync(
          () => container.read(lastPickedRootProvider.future),
        ),
        other.path,
      );
    });

    testWidgets('pick, create: only the creation makes «Come l\'ultima '
        'volta», with that stack in that folder', (tester) async {
      final blank = recipeById('other.blank')!;
      await pump(
        tester,
        IdeaResult(intent: 'x', type: AppType.other, recipe: blank),
        extraOverrides: picks(() async => other.path),
      );
      await tester.enterText(find.byKey(const ValueKey('np.name')), 'demo');
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      final request = created.single;
      expect(request.root, other.path);
      // Nothing to build, so nothing for the creation to hand to an agent:
      // this test must never start one.
      expect(request.agentBrief, isEmpty);
      expect(await tester.runAsync(remembered), isNull);

      // The app's own creation, end to end: a recipe with no steps, in a
      // temp folder (the same write a real creation does, no fake of it).
      final container = ideaContainer();
      addTearDown(container.dispose);
      await tester.runAsync(
        () => container.read(projectCreationProvider.notifier).start(request),
      );
      final done = container.read(projectCreationProvider);
      expect(done.phase, CreationPhase.done, reason: done.message);

      final last = await tester.runAsync(remembered);
      expect(last!.recipe.id, blank.id);
      expect(last.root, other.path);
      await tester.runAsync(() => container.read(lastCreationProvider.future));
      await showIdea(tester, container);
      expect(
        find.text(
          'Come l\'ultima volta: ${outcomeForRecipe(blank)!.label} in '
          '${tildePath(other.path)}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('picked chips keep their place, in the order picked, when '
        'the memory catches up', (tester) async {
      final third = Directory('${root.path}/terza')..createSync();
      final answers = [other.path, third.path];
      SharedPreferences.setMockInitialValues({});
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        realRoots: true,
        extraOverrides: picks(() async => answers.removeAt(0)),
      );
      List<String> labels() => [
        for (
          var i = 0;
          find.byKey(ValueKey('np.root.$i')).evaluate().isNotEmpty;
          i++
        )
          ((rootChip(tester, i).label) as Text).data!,
      ];
      final before = labels();

      for (final _ in answers.toList()) {
        await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
        // Let the preference be written and the roots recomputed.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }

      expect(labels(), [
        ...before,
        tildePath(other.path),
        tildePath(third.path),
      ]);
      expect(
        [
          for (var i = 0; i < before.length + 2; i++)
            rootChip(tester, i).selected,
        ],
        [...List.filled(before.length + 1, false), true],
      );
      // The next run offers only the last of them.
      expect(await tester.runAsync(pickedRemembered), third.path);
    });

    testWidgets('cancelling the dialog changes nothing', (tester) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        onDraftChanged: drafts.add,
        extraOverrides: picks(() async => null),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));

      expect(find.byKey(const ValueKey('np.root.1')), findsNothing);
      expect(rootChip(tester, 0).selected, isTrue);
      expect(drafts, isEmpty);
      expect(await tester.runAsync(remembered), isNull);
      expect(find.byKey(const ValueKey('np.rootPickError')), findsNothing);
    });

    testWidgets('a folder that is already a chip is selected where it is, '
        'not added twice', (tester) async {
      final third = Directory('${root.path}/terza')..createSync();
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        roots: [root.path, other.path, third.path],
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      expect(find.byKey(const ValueKey('np.root.3')), findsNothing);
      expect(rootChip(tester, 1).selected, isTrue);
      expect(rootChip(tester, 2).selected, isFalse);
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('np.root.2')))
            .label,
        isA<Text>().having((t) => t.data, 'data', tildePath(third.path)),
      );
    });

    testWidgets('it stays a chip when another folder is chosen after it', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      await tapVisible(tester, find.byKey(const ValueKey('np.root.0')));
      expect(rootChip(tester, 0).selected, isTrue);
      expect(rootChip(tester, 1).selected, isFalse);
      await tapVisible(tester, find.byKey(const ValueKey('np.root.1')));
      expect(rootChip(tester, 1).selected, isTrue);
    });

    testWidgets('a second pick adds a second chip', (tester) async {
      final third = Directory('${root.path}/terza')..createSync();
      final answers = [other.path, third.path];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => answers.removeAt(0)),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      expect(rootChip(tester, 1).selected, isFalse);
      expect(rootChip(tester, 2).selected, isTrue);
    });

    testWidgets('the pick reaches the draft, and a restored draft shows its '
        'folder as the selected chip', (tester) async {
      final drafts = <PlanDraft>[];
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        onDraftChanged: drafts.add,
        extraOverrides: picks(() async => other.path),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      expect(drafts.last.root, other.path);

      // Back to the step with that draft: the folder is not among the
      // configured roots any more, yet it must still be the chosen chip.
      await reopen(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        draft: drafts.last,
      );
      expect(rootChip(tester, 1).selected, isTrue);
      expect(
        find.text('Cartella: ${tildePath('${other.path}/bollette')}'),
        findsOneWidget,
      );
    });

    testWidgets('a dialog that cannot open says so and changes nothing', (
      tester,
    ) async {
      await pump(
        tester,
        IdeaResult(intent: 'x', proposal: proposal()),
        extraOverrides: picks(() async => throw Exception('niente zenity')),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.rootPick')));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('np.rootPickError')), findsOneWidget);
      // Plain words, not the exception's own text.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('np.rootPickError')))
            .data,
        'Non riesco ad aprire il selettore di cartelle: niente zenity',
      );
      expect(find.byKey(const ValueKey('np.root.1')), findsNothing);
      // Choosing a folder clears it.
      await tapVisible(tester, find.byKey(const ValueKey('np.root.0')));
      expect(find.byKey(const ValueKey('np.rootPickError')), findsNothing);
    });
  });

  group('the summary tags tell the truth', () {
    testWidgets('«Telemetria spenta» only where the recipe turns it off', (
      tester,
    ) async {
      await pump(tester, IdeaResult(intent: 'x', proposal: proposal()));
      expect(fastapi.telemetryOff, isFalse);
      expect(find.text('Telemetria spenta in creazione'), findsNothing);
      // Git is the wizard's own doing, for every recipe.
      expect(find.text('Git'), findsOneWidget);

      final next = recipeById('fullstack.next')!;
      await reopen(
        tester,
        IdeaResult(intent: 'x', type: AppType.fullstack, recipe: next),
      );
      expect(next.telemetryOff, isTrue);
      expect(find.text('Telemetria spenta in creazione'), findsOneWidget);
      expect(find.text('Git'), findsOneWidget);
    });

    testWidgets('every visible recipe shows it exactly when it says so', (
      tester,
    ) async {
      for (final r in recipeCatalogue.where((r) => !r.hidden)) {
        await reopen(tester, IdeaResult(intent: 'x', type: r.type, recipe: r));
        expect(
          find.text('Telemetria spenta in creazione'),
          r.telemetryOff ? findsOneWidget : findsNothing,
          reason: r.id,
        );
      }
    });

    testWidgets('changing the stack changes the tag', (tester) async {
      final next = recipeById('fullstack.next')!;
      await pump(
        tester,
        IdeaResult(intent: 'x', type: AppType.fullstack, recipe: next),
      );
      expect(find.text('Telemetria spenta in creazione'), findsOneWidget);
      await showTypes(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.planType.api')));
      expect(find.text('Telemetria spenta in creazione'), findsNothing);
    });
  });

  test('freeSlug skips taken folders', () {
    Directory('${root.path}/a').createSync();
    Directory('${root.path}/a_2').createSync();
    expect(freeSlug(root.path, 'a'), 'a_3');
    expect(freeSlug(root.path, 'b'), 'b');
  });

  group('App ArtCraft', () {
    late FakeCraftSuiteService suite;
    setUp(() {
      suite = FakeCraftSuiteService()
        ..installs = const {
          'filmcraft': CraftInstall(version: '1.0.0', installation: 'user'),
          'effectcraft': CraftInstall(version: '1.0.0', installation: 'user'),
          'vectorcraft': CraftInstall(version: '1.0.0', installation: 'user'),
        };
    });

    Future<void> pumpCraft(WidgetTester tester, IdeaResult idea) async {
      await pump(tester, idea, craftSuite: suite);
      // The picker reads flatpak once, on its first frame.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    FilterChip chip(WidgetTester tester, String id) =>
        tester.widget<FilterChip>(find.byKey(ValueKey('np.craft.$id')));

    Future<void> name(WidgetTester tester) async {
      await tester.enterText(find.byKey(const ValueKey('np.name')), 'bar');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    testWidgets('a creative recipe preselects its apps, and the request '
        'carries what is ticked', (tester) async {
      await pumpCraft(
        tester,
        IdeaResult(intent: 'un video', recipe: recipeById('creative.video')),
      );
      expect(find.text('APP DEL PROGETTO'), findsOneWidget);
      expect(chip(tester, 'filmcraft').selected, isTrue);
      expect(chip(tester, 'soundcraft').selected, isTrue);
      expect(chip(tester, 'effectcraft').selected, isTrue);
      expect(chip(tester, 'photocraft').selected, isFalse);
      // Every app of the suite, never the launcher.
      for (final app in craftSuite.where((a) => a.kind == CraftAppKind.app)) {
        expect(find.byKey(ValueKey('np.craft.${app.id}')), findsOneWidget);
      }
      expect(
        find.byKey(const ValueKey('np.craft.artcraft-launcher')),
        findsNothing,
      );

      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.craft.soundcraft')),
      );
      await name(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.craftApps, ['filmcraft', 'effectcraft']);
    });

    testWidgets('an app that is not installed says so and can still be '
        'chosen', (tester) async {
      await pumpCraft(
        tester,
        IdeaResult(intent: 'un video', recipe: recipeById('creative.video')),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np.craft.soundcraft')),
          matching: find.textContaining('non installata'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np.craft.filmcraft')),
          matching: find.textContaining('non installata'),
        ),
        findsNothing,
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.craft.cadcraft')));
      expect(chip(tester, 'cadcraft').selected, isTrue);
      await name(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.craftApps, [
        'filmcraft',
        'soundcraft',
        'effectcraft',
        'cadcraft',
      ]);
    });

    testWidgets('changing recipe resets a preset left alone', (tester) async {
      await pumpCraft(
        tester,
        IdeaResult(intent: 'un video', recipe: recipeById('creative.video')),
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.stack.creative.photo')),
      );
      expect(chip(tester, 'lightcraft').selected, isTrue);
      expect(chip(tester, 'photocraft').selected, isTrue);
      expect(chip(tester, 'filmcraft').selected, isFalse);
      expect(chip(tester, 'soundcraft').selected, isFalse);
    });

    testWidgets('apps ticked by hand survive a change of stack', (
      tester,
    ) async {
      await pumpCraft(
        tester,
        IdeaResult(intent: 'un sito', recipe: recipeById('site.static')),
      );
      await tapVisible(tester, find.byKey(const ValueKey('np.craftOpen')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.craft.vectorcraft')),
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.stack.site.astro')),
      );
      expect(chip(tester, 'vectorcraft').selected, isTrue);

      // A creative preset touched by hand is kept too.
      await showTypes(tester);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.planType.creative')),
      );
      expect(chip(tester, 'vectorcraft').selected, isTrue);
    });

    testWidgets('creative.custom starts with no app chosen', (tester) async {
      await pumpCraft(
        tester,
        IdeaResult(intent: 'x', recipe: recipeById('creative.custom')),
      );
      for (final app in craftSuite.where((a) => a.kind == CraftAppKind.app)) {
        expect(chip(tester, app.id).selected, isFalse, reason: app.id);
      }
      await name(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.craftApps, isEmpty);
    });

    testWidgets('any other recipe can link apps too, behind a button that '
        'reads flatpak only when pressed', (tester) async {
      await pumpCraft(
        tester,
        IdeaResult(intent: 'un sito', recipe: recipeById('site.static')),
      );
      expect(find.text('APP ARTCRAFT'), findsOneWidget);
      expect(find.byKey(const ValueKey('np.craft.vectorcraft')), findsNothing);
      expect(suite.installedCalls, 0);

      await tapVisible(tester, find.byKey(const ValueKey('np.craftOpen')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(suite.installedCalls, 1);
      expect(
        find.text(
          'Collega le app che userai: la chat e l\'agente le conosceranno.',
        ),
        findsOneWidget,
      );
      expect(chip(tester, 'vectorcraft').selected, isFalse);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('np.craft.vectorcraft')),
      );
      await name(tester);
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.recipe.id, 'site.static');
      expect(created.single.craftApps, ['vectorcraft']);
    });

    testWidgets('a non-creative recipe untouched links nothing', (
      tester,
    ) async {
      await pumpCraft(tester, IdeaResult(intent: 'x', proposal: proposal()));
      await tapVisible(tester, find.byKey(const ValueKey('np.create')));
      expect(created.single.craftApps, isEmpty);
    });
  });
}
