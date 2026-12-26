import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_creation.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_wizard.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_plan.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/materials_field.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_card.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_words.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Call {
  final String intent;
  final List<Recipe>? recipes;
  final AppType? pinned;
  final CancelToken? cancel;
  _Call(this.intent, this.recipes, this.pinned, this.cancel);
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;

  late List<_Call> calls;
  late Future<ProposeOutcome> Function(_Call) answer;

  setUp(() {
    calls = [];
    answer = (_) async => throw StateError('proposer not expected');
  });

  Future<ProposeOutcome> proposer(
    String intent, {
    List<Recipe>? recipes,
    AppType? pinned,
    CancelToken? cancel,
  }) {
    final c = _Call(intent, recipes, pinned, cancel);
    calls.add(c);
    return answer(c);
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
    Map<ProjectKind, ToolCheck> missing = const {},
    LastCreation? last,
    List<String>? roots,
    ProjectCreationController? creation,
    bool resume = false,
    bool aiUp = true,
    ProjectOutcome? outcome,
    List<String> materials = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          missingKindsProvider.overrideWith((ref) async => missing),
          buildableRecipesProvider.overrideWith(
            (ref) async => [
              for (final r in offeredRecipes)
                if (!missing.containsKey(r.kind)) r,
            ],
          ),
          llmClientProvider.overrideWithValue(
            OllamaService(
              baseUrl: 'http://127.0.0.1:8081',
              model: 'qwen3.8-27b',
            ),
          ),
          modelBusyProvider.overrideWithValue(false),
          lastCreationProvider.overrideWith((ref) async => last),
          creationRootsProvider.overrideWithValue(
            roots ?? [last?.root ?? '/nonexistent-root'],
          ),
          if (creation != null)
            projectCreationProvider.overrideWith((ref) => creation),
          suggestedPortProvider.overrideWith((ref) async => 5101),
          llmAvailabilityProvider.overrideWith((ref) async => aiUp),
          recipeToolsProvider.overrideWith((ref, id) async => const []),
          materialsPickerProvider.overrideWithValue(() async => materials),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => NewProjectWizard.show(
                    context,
                    proposer: proposer,
                    outcome: outcome,
                    resume: resume,
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  String fieldText(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

  /// «Altre opzioni»: folder, type, stack, the agent's instructions.
  Future<void> openOptions(WidgetTester tester) async {
    final toggle = find.byKey(const ValueKey('np.options'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
  }

  /// The stack row drawn as selected (its icon is the check).
  String? selectedStack(WidgetTester tester) {
    for (final r in recipeCatalogue) {
      final row = find.byKey(ValueKey('np.stack.${r.id}'));
      if (row.evaluate().isEmpty) continue;
      final check = find.descendant(
        of: row,
        matching: find.byIcon(AppIcons.check),
      );
      if (check.evaluate().isNotEmpty) return r.id;
    }
    return null;
  }

  /// The gallery is long: scroll a card in before tapping it.
  Future<void> tapCard(WidgetTester tester, String outcome) async {
    await tester.pumpAndSettle();
    final card = find.byKey(ValueKey('np.outcome.$outcome'));
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('np.idea')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(tester.element(card), alignment: 0.5);
    await tester.pump();
    await tester.tap(card);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const ValueKey('np.intent')), text);
    await tester.pump();
  }

  IconButton primary(WidgetTester tester) =>
      tester.widget<IconButton>(find.byKey(const ValueKey('np.primary')));

  Future<void> goOn(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
  }

  /// The first card shown: what Enter picks.
  OutcomeCard firstCard(WidgetTester tester) =>
      tester.widget<OutcomeCard>(find.byType(OutcomeCard).first);

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
  }

  Future<void> ctrlEnter(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  /// Real files on disk: their futures end outside the fake clock, and what
  /// waits for them runs inside it.
  Future<void> finished(
    WidgetTester tester,
    ProjectCreationController creation,
  ) async {
    for (var i = 0; i < 500 && creation.state.isRunning; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  for (final size in const [Size(400, 800), Size(900, 700), Size(1400, 900)]) {
    testWidgets('both screens open clean at '
        '${size.width.toInt()}×${size.height.toInt()}', (tester) async {
      await open(tester, size: size);
      expect(tester.takeException(), isNull);
      expect(find.text('Cosa vuoi creare?'), findsOneWidget);
      // Nothing written yet: the way on is a card.
      expect(primary(tester).onPressed, isNull);

      await type(
        tester,
        'un backend per le prenotazioni del ristorante sotto casa',
      );
      expect(tester.takeException(), isNull);
      await tapCard(tester, 'phone-app');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
      expect(
        fieldText(tester, 'np.description'),
        'un backend per le prenotazioni del ristorante sotto casa',
      );
      await openOptions(tester);
      expect(tester.takeException(), isNull);
    });
  }

  group('the gallery', () {
    testWidgets('every kind of thing is there, and every kind of project '
        'has a card', (tester) async {
      await open(tester);
      final scroll = find
          .descendant(
            of: find.byKey(const ValueKey('np.idea')),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final o in projectOutcomes) {
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('np.outcome.${o.id}')),
          200,
          scrollable: scroll,
        );
      }
      expect({
        for (final o in projectOutcomes) o.type,
      }, AppType.values.where((t) => defaultRecipeFor(t) != null).toSet());
    });

    testWidgets('a chip leaves one shelf', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('np.group.bots')));
      await tester.pumpAndSettle();
      expect(
        {
          for (final c in tester.widgetList<OutcomeCard>(
            find.byType(OutcomeCard),
          ))
            c.outcome.group,
        },
        {OutcomeGroup.bots},
      );
      await tester.tap(find.byKey(const ValueKey('np.group.all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('np.outcome.reel')), findsOneWidget);
    });

    testWidgets('a card is one button, named and described', (tester) async {
      await open(tester);
      final node = tester.getSemantics(
        find.byKey(const ValueKey('np.outcome.reel')),
      );
      expect(node.label, 'Reel o storia. Un video verticale per i social.');
      expect(node.flagsCollection.isButton, isTrue);
    });
  });

  group('the words', () {
    testWidgets('bring the cards that answer them on top, the best one lit', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'un sito per la mia pasticceria');
      expect(find.byKey(const ValueKey('np.matches')), findsOneWidget);
      expect(firstCard(tester).outcome.id, 'site');
      expect(firstCard(tester).lit, isTrue);
      // Once, not also on its own shelf.
      expect(find.byKey(const ValueKey('np.outcome.site')), findsOneWidget);

      await type(tester, '');
      expect(find.byKey(const ValueKey('np.matches')), findsNothing);
      expect(firstCard(tester).lit, isFalse);
    });

    for (final (how, go) in [
      (
        'Enter',
        (WidgetTester t) => t.testTextInput.receiveAction(TextInputAction.go),
      ),
      ('Ctrl+Enter', ctrlEnter),
      ('the arrow', goOn),
    ]) {
      testWidgets('$how goes on with the best card, no model asked', (
        tester,
      ) async {
        await open(tester);
        await type(tester, 'un reel su come faccio il pane in casa');
        await go(tester);
        await tester.pumpAndSettle();
        expect(calls, isEmpty);
        expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
        expect(find.text('Reel o storia'), findsOneWidget);
        expect(
          fieldText(tester, 'np.description'),
          'un reel su come faccio il pane in casa',
        );
        expect(fieldText(tester, 'np.name'), 'Pane in casa');
      });
    }

    testWidgets('that point to no card: the assistant chooses, among what '
        'can be built here', (tester) async {
      final api = recipeById('api.fastapi')!;
      answer = (_) async => ProposeOutcome.ok(
        ProjectProposal(
          name: 'turni_api',
          type: AppType.api,
          recipe: api,
          recipeWasDefaulted: false,
          description: 'Gestisce i turni',
          features: const ['Elenco turni', 'Scambio turno'],
        ),
      );
      await open(
        tester,
        missing: {
          ProjectKind.flutter: const ToolCheck(
            'flutter',
            ToolState.missing,
            installHint: '',
          ),
        },
      );
      await type(tester, 'i turni del gruppo');
      expect(find.byKey(const ValueKey('np.noMatch')), findsOneWidget);
      await goOn(tester);

      final call = calls.single;
      expect(call.intent, 'i turni del gruppo');
      expect(call.pinned, isNull);
      expect(
        call.recipes!.map((r) => r.kind),
        isNot(contains(ProjectKind.flutter)),
      );
      expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
      expect(fieldText(tester, 'np.name'), 'turni_api');
      expect(fieldText(tester, 'np.feature.1'), 'Scambio turno');
    });

    testWidgets('«Nessuna di queste?» asks the assistant too', (tester) async {
      answer = (_) async =>
          const ProposeOutcome.failed(ProposeFailure.unreadable);
      await open(tester);
      await type(tester, 'un sito per i turni');
      await tester.tap(find.byKey(const ValueKey('np.propose')));
      await tester.pumpAndSettle();
      expect(calls.single.intent, 'un sito per i turni');
      expect(find.byKey(const ValueKey('np.error')), findsOneWidget);
    });

    testWidgets('no answer names the real backend, and the cards still work', (
      tester,
    ) async {
      answer = (_) async =>
          const ProposeOutcome.failed(ProposeFailure.noAnswer);
      await open(tester);
      await type(tester, 'xyz');
      await goOn(tester);
      final label = LocalAiPresets.labelForUrl('http://127.0.0.1:8081');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('np.error'))).data,
        contains('($label · 127.0.0.1:8081)'),
      );
      await tapCard(tester, 'blank');
      expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    });

    testWidgets('while the assistant thinks: the model, the clock, and '
        '«Annulla» that cancels quietly', (tester) async {
      answer = (c) {
        final done = Completer<ProposeOutcome>();
        c.cancel!.whenCancel.then(
          (_) => done.complete(
            const ProposeOutcome.failed(ProposeFailure.cancelled),
          ),
        );
        return done.future;
      };
      await open(tester);
      await type(tester, 'xyz');
      await tester.tap(find.byKey(const ValueKey('np.primary')));
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.textContaining('Penso al piano con qwen3.8-27b'),
        findsOneWidget,
      );
      expect(find.textContaining('0:02'), findsOneWidget);
      expect(primary(tester).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('np.cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('np.thinking')), findsNothing);
      expect(find.byKey(const ValueKey('np.error')), findsNothing);
      expect(primary(tester).onPressed, isNotNull);
    });

    testWidgets('a card tapped while the assistant thinks wins', (
      tester,
    ) async {
      final done = Completer<ProposeOutcome>();
      answer = (_) => done.future;
      await open(tester);
      await type(tester, 'xyz');
      await tester.tap(find.byKey(const ValueKey('np.primary')));
      await tester.pump(const Duration(seconds: 1));
      final card = find.byKey(const ValueKey('np.outcome.reel'));
      await tester.ensureVisible(card);
      await tester.pump();
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(calls.single.cancel!.isCancelled, isTrue);
      done.complete(const ProposeOutcome.failed(ProposeFailure.cancelled));
      await tester.pumpAndSettle();
      expect(find.text('Reel o storia'), findsOneWidget);
    });

    testWidgets('the engine is down: the step says so, and the words still '
        'lead somewhere', (tester) async {
      await open(tester, aiUp: false);
      await type(tester, 'xyz');
      expect(find.byKey(const ValueKey('np.modelDown')), findsOneWidget);
      expect(find.byKey(const ValueKey('np.propose')), findsNothing);
      await goOn(tester);
      expect(calls, isEmpty);
      expect(fieldText(tester, 'np.description'), 'xyz');
    });
  });

  testWidgets('«Come l\'ultima volta» carries what, stack and folder', (
    tester,
  ) async {
    final api = recipeById('api.fastapi')!;
    await open(
      tester,
      last: LastCreation(api, '/srv/progetti', outcome: 'api'),
    );
    expect(
      find.text(
        'Come l\'ultima volta: ${outcomeById('api')!.label} in /srv/progetti',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('np.last')));
    await tester.pumpAndSettle();
    await openOptions(tester);
    expect(selectedStack(tester), api.id);
    expect(find.byKey(const ValueKey('np.rootMissing')), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('opened on a card chosen elsewhere: straight to the second '
      'screen, and the cards are one step back', (tester) async {
    await open(tester, outcome: outcomeById('logo'));
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('np.preview')),
        matching: find.text('Logo e marchio'),
      ),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('np.change')));
    await tester.pumpAndSettle();
    expect(find.text('Cosa vuoi creare?'), findsOneWidget);
  });

  testWidgets('end to end: a card, «Crea progetto» — the project exists, '
      'with its brief, its material and what it is', (tester) async {
    final root = Directory.systemTemp.createTempSync('wizard');
    addTearDown(() => root.deleteSync(recursive: true));
    final photo = File('${root.path}/foto.png')..writeAsBytesSync([1, 2, 3]);
    final creation = ProjectCreationController(
      probe: ToolchainProbe(env: {'PATH': '/usr/bin:/bin'}),
      shell: (_) async =>
          const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
    );
    await open(
      tester,
      roots: [root.path],
      creation: creation,
      materials: [photo.path],
    );
    await tapCard(tester, 'reel');
    await tester.enterText(
      find.byKey(const ValueKey('np.description')),
      'Come faccio il pane in casa',
    );
    await tester.tap(find.byKey(const ValueKey('np.choice.format.4x5')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('np.materialsPick')));
    await tester.tap(find.byKey(const ValueKey('np.materialsPick')));
    await tester.pumpAndSettle();
    expect(find.text('foto.png'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('np.create')));
    await finished(tester, creation);
    await tester.pumpAndSettle();

    expect(
      creation.state.phase,
      CreationPhase.done,
      reason: creation.state.message,
    );
    expect(find.text('Creato.'), findsOneWidget);
    final project = '${root.path}/pane_in_casa';
    expect(
      jsonDecode(
        File('$project/.brainiac/project.json').readAsStringSync(),
      )['outcome'],
      'reel',
    );
    expect(File('$project/inbox/foto.png').readAsBytesSync(), [1, 2, 3]);
    final brief = File('$project/brief.md').readAsStringSync();
    expect(brief, contains('Come faccio il pane in casa'));
    expect(brief, contains('4:5'));
    expect(brief, contains('inbox/foto.png'));

    // «Pronto», then the project opens through the dashboard by itself.
    final container = ProviderScope.containerOf(
      tester.element(find.text('apri')),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('np.creation')), findsNothing);
    expect(container.read(projectOpenRequestProvider), project);
    expect(container.read(newProjectWizardOpenProvider), isFalse);
  });

  // ─── The second screen keeps what the user typed ─────────────────────

  /// The proposer answers with an equal proposal every time, as a new
  /// object: the model asked twice.
  void proposeTurniApi() {
    answer = (_) async => ProposeOutcome.ok(
      ProjectProposal(
        name: 'turni_api',
        type: AppType.api,
        recipe: recipeById('api.fastapi')!,
        recipeWasDefaulted: false,
        description: 'Gestisce i turni',
        features: const ['Elenco turni', 'Scambio turno'],
      ),
    );
  }

  /// Words no card answers → the assistant → the plan it proposes.
  Future<void> proposePlan(WidgetTester tester, String intent) async {
    await type(tester, intent);
    await tester.tap(find.byKey(const ValueKey('np.propose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
  }

  /// Edits the name, the description, a point and — last, since the others
  /// recompose it — the agent's instructions.
  Future<void> editPlan(WidgetTester tester) async {
    await tester.enterText(find.byKey(const ValueKey('np.name')), 'turni_team');
    await tester.enterText(
      find.byKey(const ValueKey('np.description')),
      'I turni del team, per davvero',
    );
    await tester.enterText(
      find.byKey(const ValueKey('np.feature.1')),
      'Scambio e cambio turno',
    );
    await openOptions(tester);
    await tester.enterText(
      find.byKey(const ValueKey('np.brief')),
      'Le mie istruzioni',
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
  }

  Future<void> expectEditedPlan(WidgetTester tester) async {
    expect(fieldText(tester, 'np.name'), 'turni_team');
    expect(
      fieldText(tester, 'np.description'),
      'I turni del team, per davvero',
    );
    expect(fieldText(tester, 'np.feature.0'), 'Elenco turni');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio e cambio turno');
    await openOptions(tester);
    expect(fieldText(tester, 'np.brief'), 'Le mie istruzioni');
  }

  bool nameFocused(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('np.name')),
          matching: find.byType(EditableText),
        ),
      )
      .focusNode
      .hasFocus;

  testWidgets('back to the cards and on again keeps everything, and asks no '
      'one again', (tester) async {
    proposeTurniApi();
    await open(tester);
    await proposePlan(tester, 'i turni del gruppo');
    await editPlan(tester);

    await back(tester);
    // The words on the first screen are the ones as they are now.
    expect(fieldText(tester, 'np.intent'), 'I turni del team, per davvero');
    expect(firstCard(tester).outcome.id, 'api');
    await goOn(tester);

    expect(calls, hasLength(1));
    await expectEditedPlan(tester);
  });

  testWidgets('another card keeps the words, the name written by hand and '
      'the material; the rest is its own', (tester) async {
    await open(tester, materials: const ['/x/logo.svg']);
    await tapCard(tester, 'site');
    await tester.enterText(
      find.byKey(const ValueKey('np.description')),
      'la mia pasticceria',
    );
    await tester.enterText(
      find.byKey(const ValueKey('np.name')),
      'Dolci di Ada',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('np.materialsPick')));
    await tester.tap(find.byKey(const ValueKey('np.materialsPick')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('np.change')));
    await tester.pumpAndSettle();
    await tapCard(tester, 'reel');

    expect(find.text('Reel o storia'), findsOneWidget);
    expect(fieldText(tester, 'np.description'), 'la mia pasticceria');
    expect(fieldText(tester, 'np.name'), 'Dolci di Ada');
    expect(find.text('logo.svg'), findsOneWidget);
    expect(find.byKey(const ValueKey('np.choice.format.9x16')), findsOneWidget);
  });

  testWidgets('«Cambia nome e riprova» lands on the same plan, on the name', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('wizard');
    addTearDown(() => root.deleteSync(recursive: true));
    // No toolchain on this PATH: the environment check fails the run.
    final creation = ProjectCreationController(
      probe: ToolchainProbe(env: {'PATH': '/nonexistent-bin'}),
    );
    proposeTurniApi();
    await open(tester, roots: [root.path], creation: creation);
    await proposePlan(tester, 'i turni del gruppo');
    await editPlan(tester);

    await tester.tap(find.byKey(const ValueKey('np.create')));
    await finished(tester, creation);
    await tester.pumpAndSettle();
    expect(creation.state.phase, CreationPhase.failed);

    await tester.tap(find.byKey(const ValueKey('np.retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expect(nameFocused(tester), isTrue);
    await expectEditedPlan(tester);
    expect(selectedStack(tester), 'api.fastapi');
  });

  testWidgets('a wizard reopened after a failure retries with the last '
      'request — what it was, its stack, its points on their chips', (
    tester,
  ) async {
    final api = recipeById('api.fastapi')!;
    final creation = ProjectCreationController(
      probe: ToolchainProbe(env: {'PATH': '/nonexistent-bin'}),
    );
    final ready = outcomeById('api')!.pointsIn(italianL10n);
    // The first wizard is long closed: only the controller remembers.
    await tester.runAsync(
      () => creation.start(
        CreationRequest(
          recipe: api,
          name: 'turni_api',
          root: '/nonexistent-root',
          description: 'Gestisce i turni',
          features: [ready[1], 'Scambio turno'],
          agentBrief: 'Costruisci i turni, una funzione alla volta',
          outcome: 'api',
        ),
      ),
    );
    expect(creation.state.phase, CreationPhase.failed);

    await open(tester, creation: creation, resume: true);
    expect(find.byKey(const ValueKey('np.creation')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('np.retry')));
    await tester.pumpAndSettle();

    expect(nameFocused(tester), isTrue);
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(fieldText(tester, 'np.description'), 'Gestisce i turni');
    expect(
      tester
          .widget<FilterChip>(find.byKey(const ValueKey('np.point.1')))
          .selected,
      isTrue,
    );
    expect(fieldText(tester, 'np.feature.0'), 'Scambio turno');
    await openOptions(tester);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(ValueKey('np.planType.${AppType.api.name}')),
          )
          .selected,
      isTrue,
    );
    // Folded: the chosen type alone, the others not offered until asked.
    expect(
      find.byKey(ValueKey('np.planType.${AppType.other.name}')),
      findsNothing,
    );
    expect(selectedStack(tester), api.id);
    expect(
      fieldText(tester, 'np.brief'),
      'Costruisci i turni, una funzione alla volta',
    );
  });

  test('LastCreation round-trips and drops unknown recipes', () {
    final api = recipeById('api.fastapi')!;
    final back = LastCreation.tryParse(LastCreation(api, '/x').encode())!;
    expect(back.recipe, api);
    expect(back.root, '/x');
    expect(back.outcome, isNull);
    expect(
      LastCreation.tryParse(
        LastCreation(api, '/x', outcome: 'api').encode(),
      )!.outcome,
      'api',
    );
    expect(LastCreation.tryParse('{"recipe":"nope","root":"/x"}'), isNull);
    expect(
      LastCreation.tryParse('{"recipe":"legacy.flutter","root":"/x"}'),
      isNull,
    );
    expect(LastCreation.tryParse('not json'), isNull);
  });

  test('tildePath shortens only the home folder', () {
    expect(tildePath('/home/u/sviluppo', home: '/home/u'), '~/sviluppo');
    expect(tildePath('/home/u2/x', home: '/home/u'), '/home/u2/x');
  });
}
