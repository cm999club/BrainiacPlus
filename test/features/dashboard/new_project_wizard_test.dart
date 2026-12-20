import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_creation.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_wizard.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_plan.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/type_families.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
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
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => NewProjectWizard.show(
                    context,
                    proposer: proposer,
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

  /// The gallery grows with the catalogue: scroll a card in before tapping.
  Future<void> tapCard(WidgetTester tester, String type) async {
    // Typed words take the «Prova con» row away: let the page settle
    // first, or the scroll is still correcting when the tap lands.
    await tester.pumpAndSettle();
    final card = find.byKey(ValueKey('np.type.$type'));
    // Centred: scrolled flush to the edge, the tap missed the card.
    await Scrollable.ensureVisible(tester.element(card), alignment: 0.5);
    await tester.pump();
    await tester.tap(card);
  }

  FilledButton primary(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('np.primary')));

  /// The text on «Proponi un piano» / «Continua».
  String primaryLabel(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('np.primary')),
          matching: find.byType(Text),
        ),
      )
      .data!;

  Future<void> ctrlEnter(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  for (final size in const [Size(400, 800), Size(900, 700), Size(1400, 900)]) {
    testWidgets('opens clean at ${size.width.toInt()}×${size.height.toInt()}', (
      tester,
    ) async {
      await open(tester, size: size);
      expect(tester.takeException(), isNull);
      expect(find.text('Cosa costruiamo?'), findsOneWidget);
      expect(
        find.text(size.width < 600 ? 'PASSO 1 DI 3 · IDEA' : 'IDEA'),
        findsOneWidget,
      );
      for (final t in AppType.values) {
        expect(find.byKey(ValueKey('np.type.${t.name}')), findsOneWidget);
      }
      // Nothing to propose and no type yet.
      expect(primary(tester).onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('np.intent')),
        'un backend per le prenotazioni del ristorante sotto casa',
      );
      await tapCard(tester, 'mobile');
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('typing outlines the matching type; nothing is pinned for the '
      'user', (tester) async {
    await open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('np.intent')),
      'un backend per le prenotazioni',
    );
    await tester.pump();
    expect(find.text('Sembra: ${AppType.api.label}'), findsOneWidget);
    expect(find.byKey(const ValueKey('np.pin')), findsNothing);
    expect(find.text('Proponi un piano'), findsOneWidget);
  });

  group('the gallery follows what you type', () {
    // What fades, and by how much. The surface (and its border) and the
    // icon carry the attenuation; the blurb is text and keeps its own,
    // lighter one (see the contrast test below).
    double opacityOf(WidgetTester tester, AppType type, String part) => tester
        .widget<Opacity>(find.byKey(ValueKey('np.typeDim$part.${type.name}')))
        .opacity;
    double surfaceOf(WidgetTester tester, AppType type) =>
        opacityOf(tester, type, '');
    double iconOf(WidgetTester tester, AppType type) =>
        opacityOf(tester, type, 'Icon');
    double blurbOf(WidgetTester tester, AppType type) =>
        opacityOf(tester, type, 'Blurb');

    void expectClear(WidgetTester tester, AppType type) {
      expect(surfaceOf(tester, type), 1.0, reason: '${type.name} surface');
      expect(iconOf(tester, type), 1.0, reason: '${type.name} icon');
      expect(blurbOf(tester, type), 1.0, reason: '${type.name} blurb');
    }

    void expectFaded(WidgetTester tester, AppType type) {
      expect(surfaceOf(tester, type), 0.6, reason: '${type.name} surface');
      expect(iconOf(tester, type), 0.75, reason: '${type.name} icon');
      expect(blurbOf(tester, type), 0.75, reason: '${type.name} blurb');
    }

    /// Every Opacity above the card's title is clear: the title is the
    /// part that must stay readable.
    void expectTitleClear(WidgetTester tester, AppType type) {
      final above = tester.widgetList<Opacity>(
        find.ancestor(
          of: find.text(type.label),
          matching: find.byType(Opacity),
        ),
      );
      expect(above.map((o) => o.opacity), everyElement(1.0), reason: type.name);
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const ValueKey('np.intent')), text);
      await tester.pump();
    }

    testWidgets('«api in rust» fades every card but the matching one, and '
        'the faded ones are still tappable', (tester) async {
      await open(tester);
      await type(tester, 'api in rust');
      for (final t in AppType.values) {
        if (t == AppType.api) {
          expectClear(tester, t);
        } else {
          expectFaded(tester, t);
        }
      }
      // A faded card is a card: it pins its type.
      await tapCard(tester, 'mobile');
      await tester.pump();
      expect(find.text('Tipo: ${AppType.mobile.label}'), findsOneWidget);
    });

    testWidgets('a faded card keeps its title at full strength: only the '
        'surface and the blurb fade', (tester) async {
      await open(tester);
      await type(tester, 'api in rust');
      for (final t in AppType.values) {
        expect(find.text(t.label), findsWidgets, reason: t.name);
        expectTitleClear(tester, t);
      }
      // ...and so does the stack line under it.
      expect(
        tester.widgetList<Opacity>(
          find.ancestor(
            of: find.text(defaultRecipeFor(AppType.web)!.label),
            matching: find.byType(Opacity),
          ),
        ),
        everyElement(isA<Opacity>().having((o) => o.opacity, 'opacity', 1.0)),
      );
    });

    testWidgets('every type the words point to stays clear', (tester) async {
      await open(tester);
      await type(tester, 'un\'app per il telefono con un database');
      expectClear(tester, AppType.mobile);
      expectClear(tester, AppType.api);
      expectFaded(tester, AppType.web);
    });

    testWidgets('no text, or only blanks: nothing is faded', (tester) async {
      await open(tester);
      for (final t in AppType.values) {
        expectClear(tester, t);
      }
      await type(tester, '   ');
      for (final t in AppType.values) {
        expectClear(tester, t);
      }
    });

    testWidgets('words that point to no type fade nothing', (tester) async {
      await open(tester);
      await type(tester, 'boh');
      for (final t in AppType.values) {
        expectClear(tester, t);
      }
    });

    testWidgets('clearing the text clears the fade', (tester) async {
      await open(tester);
      await type(tester, 'api in rust');
      expectFaded(tester, AppType.web);
      await type(tester, '');
      expectClear(tester, AppType.web);
    });

    testWidgets('the type the user pinned is never faded, whatever the '
        'words say', (tester) async {
      await open(tester);
      await tapCard(tester, 'game');
      await type(tester, 'api in rust');
      expectClear(tester, AppType.game);
      expectClear(tester, AppType.api);
      expectFaded(tester, AppType.web);
    });

    // The cards are controls, so their text keeps the 4.5:1 of the rest of
    // the app (WCAG AA, small text) even when faded. Computed on what is
    // actually drawn: the blurb's own colour and opacity, over the card's
    // faded surface, over the two HUD backgrounds a dialog can sit on.
    testWidgets('a faded card\'s blurb stays readable on the HUD backgrounds', (
      tester,
    ) async {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance(), lb = b.computeLuminance();
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
      }

      await open(tester);
      await type(tester, 'api in rust');
      for (final t in AppType.values.where((t) => t != AppType.api)) {
        final ink = tester.widget<Text>(find.text(t.blurb)).style!.color!;
        final blurb = ink.withValues(alpha: ink.a * blurbOf(tester, t));
        final surface =
            (tester
                        .widget<DecoratedBox>(
                          find.descendant(
                            of: find.byKey(ValueKey('np.typeDim.${t.name}')),
                            matching: find.byType(DecoratedBox),
                          ),
                        )
                        .decoration
                    as ShapeDecoration)
                .color!;
        final faded = surface.withValues(
          alpha: surface.a * surfaceOf(tester, t),
        );
        for (final bg in [HudTheme.panel, HudTheme.background]) {
          for (final under in [bg, Color.alphaBlend(faded, bg)]) {
            expect(
              contrast(Color.alphaBlend(blurb, under), under),
              greaterThanOrEqualTo(4.5),
              reason: '${t.name} on $bg',
            );
          }
        }
      }
    });

    testWidgets('a card is a button named after its type, faded or not', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await type(tester, 'api in rust');
      for (final t in [AppType.api, AppType.mobile]) {
        expect(
          tester.getSemantics(find.byKey(ValueKey('np.typeCard.${t.name}'))),
          isSemantics(
            label: t.label,
            hint: t.blurb,
            isButton: true,
            hasTapAction: true,
            isSelected: false,
          ),
          reason: t.name,
        );
      }
      // Pinned, the card says so.
      await tapCard(tester, 'mobile');
      await tester.pump();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('np.typeCard.mobile'))),
        isSemantics(label: AppType.mobile.label, isSelected: true),
      );
      // Released here, not in a tear-down: the framework checks at the end
      // of the test body.
      handle.dispose();
    });

    testWidgets('«Sembra: X» is still there', (tester) async {
      await open(tester);
      await type(tester, 'api in rust');
      expect(find.text('Sembra: ${AppType.api.label}'), findsOneWidget);
    });
  });

  group('onboarding', () {
    test('every type sits on exactly one shelf', () {
      for (final t in AppType.values) {
        expect(
          TypeFamily.values.where((f) => f.types.contains(t)),
          hasLength(1),
          reason: t.name,
        );
      }
    });

    test('each example points to a type', () {
      for (final e in ideaExamples) {
        expect(rankTypes(e), isNotEmpty, reason: e);
      }
    });

    testWidgets('the cards stand on their family shelves', (tester) async {
      await open(tester, size: const Size(1400, 900));
      for (final f in TypeFamily.values) {
        final shelf = find.byKey(ValueKey('np.family.${f.name}'));
        expect(shelf, findsOneWidget);
        expect(
          find.descendant(
            of: shelf,
            matching: find.text(f.label.toUpperCase()),
          ),
          findsOneWidget,
        );
        for (final t in f.types) {
          expect(
            find.descendant(
              of: shelf,
              matching: find.byKey(ValueKey('np.type.${t.name}')),
            ),
            findsOneWidget,
          );
        }
      }
    });

    testWidgets('an example fills the box and does not ask the model; the '
        'examples leave once there are words', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('np.examples')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('np.example.2')));
      await tester.pump();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('np.intent')),
      );
      expect(field.controller!.text, ideaExamples[2]);
      expect(calls, isEmpty);
      expect(find.byKey(const ValueKey('np.examples')), findsNothing);
      expect(find.text('Sembra: ${AppType.bot.label}'), findsOneWidget);
      expect(primaryLabel(tester), 'Proponi un piano');
    });

    testWidgets('the stepper says where the user is, and lights the steps '
        'behind', (tester) async {
      await open(tester, size: const Size(1400, 900));
      expect(
        tester.getSemantics(find.byKey(const ValueKey('np.steps'))),
        matchesSemantics(label: 'Passo 1 di 3: Idea'),
      );
      await tapCard(tester, 'web');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('np.primary')));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('np.steps'))),
        matchesSemantics(label: 'Passo 2 di 3: Piano'),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np.step.idea')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('a card alone goes straight to Piano with no LLM, and back '
      'keeps the choice', (tester) async {
    await open(tester);
    await tapCard(tester, 'web');
    await tester.pump();
    expect(find.text('Tipo: ${AppType.web.label}'), findsOneWidget);
    expect(find.text('Continua'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expect(selectedStack(tester), defaultRecipeFor(AppType.web)!.id);

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    expect(find.text('Tipo: ${AppType.web.label}'), findsOneWidget);
  });

  testWidgets('Ctrl+Enter proposes: the pinned type is a constraint and only '
      'buildable stacks are offered', (tester) async {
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
    await tapCard(tester, 'api');
    await tester.enterText(
      find.byKey(const ValueKey('np.intent')),
      'i turni del team',
    );
    await ctrlEnter(tester);
    await tester.pumpAndSettle();

    final call = calls.single;
    expect(call.intent, 'i turni del team');
    expect(call.pinned, AppType.api);
    expect(
      call.recipes!.map((r) => r.kind),
      isNot(contains(ProjectKind.flutter)),
    );
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio turno');
  });

  testWidgets('no answer names the real backend and leaves the gallery '
      'usable', (tester) async {
    answer = (_) async => const ProposeOutcome.failed(ProposeFailure.noAnswer);
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('np.intent')), 'x');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    final label = LocalAiPresets.labelForUrl('http://127.0.0.1:8081');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('np.error'))).data,
      contains('($label · 127.0.0.1:8081)'),
    );
    // «Altro» è l'ultima card: con tredici tipi la galleria scorre.
    await tester.ensureVisible(find.byKey(const ValueKey('np.type.other')));
    await tester.pump();
    await tapCard(tester, 'other');
    await tester.pump();
    expect(find.text('Tipo: ${AppType.other.label}'), findsOneWidget);
  });

  testWidgets('thinking shows the model and «Annulla» cancels quietly', (
    tester,
  ) async {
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
    await tester.enterText(find.byKey(const ValueKey('np.intent')), 'x');
    await tester.pump();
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

  testWidgets('«Come l\'ultima volta» carries stack and folder', (
    tester,
  ) async {
    final api = recipeById('api.fastapi')!;
    await open(tester, last: LastCreation(api, '/srv/progetti'));
    expect(
      find.textContaining(
        'Come l\'ultima volta: ${AppType.api.label} · '
        '${api.label} in /srv/progetti',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('np.last')));
    await tester.pumpAndSettle();
    expect(selectedStack(tester), api.id);
    expect(find.byKey(const ValueKey('np.rootMissing')), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('the engine is down: the idea goes on without the assistant, '
      'and the step says so', (tester) async {
    await open(tester, aiUp: false);
    await tester.enterText(
      find.byKey(const ValueKey('np.intent')),
      'Un sito per la mia pasticceria',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('np.modelDown')), findsOneWidget);
    expect(find.text('Proponi un piano'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expect(fieldText(tester, 'np.name'), 'pasticceria');
  });

  testWidgets('end to end: a card, a name, Crea — the project exists', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('wizard');
    addTearDown(() => root.deleteSync(recursive: true));
    final creation = ProjectCreationController(
      probe: ToolchainProbe(env: {'PATH': '/usr/bin:/bin'}),
      shell: (_) async =>
          const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
    );
    await open(tester, roots: [root.path], creation: creation);
    // «Altro» è l'ultima card: con tredici tipi la galleria scorre.
    await tester.ensureVisible(find.byKey(const ValueKey('np.type.other')));
    await tester.pump();
    await tapCard(tester, 'other');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('np.name')),
      'Le mie note',
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('np.create')))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('np.create')));
    // Real files on disk: let the async work run outside the fake clock.
    await tester.runAsync(() async {
      while (creation.state.isRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();

    expect(
      creation.state.phase,
      CreationPhase.done,
      reason: creation.state.message,
    );
    expect(find.text('CREAZIONE'), findsOneWidget);
    expect(find.text('Creato.'), findsOneWidget);
    expect(
      File('${root.path}/le_mie_note/.brainiac/project.json').existsSync(),
      isTrue,
    );

    // «Pronto», then the project opens through the dashboard by itself.
    final container = ProviderScope.containerOf(
      tester.element(find.text('apri')),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('np.creation')), findsNothing);
    expect(
      container.read(projectOpenRequestProvider),
      '${root.path}/le_mie_note',
    );
    expect(container.read(newProjectWizardOpenProvider), isFalse);
  });

  // ─── The Plan keeps what the user typed ─────────────────────────────

  final turniApi = ProjectProposal(
    name: 'turni_api',
    type: AppType.api,
    recipe: recipeById('api.fastapi')!,
    recipeWasDefaulted: false,
    description: 'Gestisce i turni',
    features: const ['Elenco turni', 'Scambio turno'],
  );

  /// The proposer answers with an equal proposal every time, as a new
  /// object: the model asked twice.
  void proposeTurniApi() {
    answer = (_) async => ProposeOutcome.ok(
      ProjectProposal(
        name: turniApi.name,
        type: turniApi.type,
        recipe: turniApi.recipe,
        recipeWasDefaulted: turniApi.recipeWasDefaulted,
        description: turniApi.description,
        features: [...turniApi.features],
      ),
    );
  }

  /// Idea → «Proponi un piano» → Piano.
  Future<void> proposePlan(WidgetTester tester, String intent) async {
    await tester.enterText(find.byKey(const ValueKey('np.intent')), intent);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
  }

  /// Edits the name, the description, a feature and — last, since the
  /// others recompose it — the agent's instructions.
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
    await tester.enterText(
      find.byKey(const ValueKey('np.brief')),
      'Le mie istruzioni',
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
  }

  void expectEditedPlan(WidgetTester tester) {
    expect(fieldText(tester, 'np.name'), 'turni_team');
    expect(
      fieldText(tester, 'np.description'),
      'I turni del team, per davvero',
    );
    expect(fieldText(tester, 'np.feature.0'), 'Elenco turni');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio e cambio turno');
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

  testWidgets('Indietro then Continua keeps the name, description, features '
      'and brief the user typed', (tester) async {
    proposeTurniApi();
    await open(tester);
    await proposePlan(tester, 'i turni del team');
    await editPlan(tester);

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    expect(find.text('Cosa costruiamo?'), findsOneWidget);
    // The plan already exists for these words: nothing to ask again.
    expect(primaryLabel(tester), 'Continua');
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expectEditedPlan(tester);
  });

  testWidgets('Continua on the same words does not ask the model again; '
      'other words do, and the new proposal replaces the plan', (tester) async {
    final sito = ProjectProposal(
      name: 'sito_turni',
      type: AppType.web,
      recipe: recipeById('web.vite-react')!,
      recipeWasDefaulted: false,
      description: 'Un sito per i turni',
      features: const ['Pagina turni'],
    );
    answer = (c) async =>
        ProposeOutcome.ok(c.intent.contains('sito') ? sito : turniApi);
    await open(tester);
    await proposePlan(tester, 'i turni del team');
    await tester.enterText(find.byKey(const ValueKey('np.name')), 'turni_team');
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(fieldText(tester, 'np.name'), 'turni_team');

    // Other words: the label says it will ask, and it does.
    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('np.intent')),
      'un sito per i turni',
    );
    await tester.pump();
    expect(primaryLabel(tester), 'Proponi un piano');
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect(calls.last.intent, 'un sito per i turni');
    expect(fieldText(tester, 'np.name'), 'sito_turni');
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('np.planType.web')))
          .selected,
      isTrue,
    );
  });

  testWidgets('the same words with another pinned type ask again and replace '
      'the plan, whatever the model answers', (tester) async {
    proposeTurniApi();
    await open(tester);
    await proposePlan(tester, 'i turni del team');
    await editPlan(tester);

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    await tapCard(tester, 'web');
    await tester.pump();
    expect(primaryLabel(tester), 'Proponi un piano');
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(2));
    expect(calls.last.pinned, AppType.web);
    // The stub answers with the same api proposal: it is still a new ask.
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio turno');
  });

  testWidgets('«Come l\'ultima volta», edit, Indietro, Continua: the plan, '
      'its stack and folder stay', (tester) async {
    final root = Directory.systemTemp.createTempSync('wizard');
    addTearDown(() => root.deleteSync(recursive: true));
    final api = recipeById('api.fastapi')!;
    await open(tester, last: LastCreation(api, root.path));
    await tester.tap(find.byKey(const ValueKey('np.last')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('np.name')), 'mio_api');
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    expect(primaryLabel(tester), 'Continua');
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();

    expect(calls, isEmpty);
    expect(fieldText(tester, 'np.name'), 'mio_api');
    expect(selectedStack(tester), api.id);
  });

  testWidgets('a card chosen again after Indietro keeps the plan; another '
      'card replaces it', (tester) async {
    await open(tester);
    await tapCard(tester, 'web');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('np.name')),
      'Il mio sito',
    );
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();

    expect(fieldText(tester, 'np.name'), 'Il mio sito');
    expect(calls, isEmpty);

    // Another card is another idea: the plan starts again.
    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    await tapCard(tester, 'api');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'np.name'), isEmpty);
    expect(selectedStack(tester), defaultRecipeFor(AppType.api)!.id);
  });

  testWidgets('a new idea — other words, another type — replaces the plan', (
    tester,
  ) async {
    proposeTurniApi();
    await open(tester);
    await proposePlan(tester, 'i turni del team');
    await editPlan(tester);

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('np.intent')),
      'tutt\'altro: un bot per i turni',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(2));
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(fieldText(tester, 'np.description'), 'Gestisce i turni');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio turno');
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
    await proposePlan(tester, 'i turni del team');
    await editPlan(tester);

    await tester.tap(find.byKey(const ValueKey('np.create')));
    await tester.runAsync(() async {
      while (creation.state.isRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(creation.state.phase, CreationPhase.failed);

    await tester.tap(find.byKey(const ValueKey('np.retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expectEditedPlan(tester);
    expect(selectedStack(tester), 'api.fastapi');
    expect(nameFocused(tester), isTrue);
  });

  testWidgets('a retry with no edits to the plan leaves the Idea step as it '
      'was', (tester) async {
    final root = Directory.systemTemp.createTempSync('wizard');
    addTearDown(() => root.deleteSync(recursive: true));
    final creation = ProjectCreationController(
      probe: ToolchainProbe(env: {'PATH': '/nonexistent-bin'}),
    );
    proposeTurniApi();
    await open(tester, roots: [root.path], creation: creation);
    await proposePlan(tester, 'i turni del team');

    await tester.tap(find.byKey(const ValueKey('np.create')));
    await tester.runAsync(() async {
      while (creation.state.isRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(creation.state.phase, CreationPhase.failed);

    await tester.tap(find.byKey(const ValueKey('np.retry')));
    await tester.pumpAndSettle();
    // Seeded from the idea, as the plan the user never touched.
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(nameFocused(tester), isTrue);

    await tester.tap(find.byKey(const ValueKey('np.back')));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'np.intent'), 'i turni del team');
    expect(find.text('Tipo: ${AppType.api.label}'), findsOneWidget);

    // And on again: the proposal is still the one it was, no new ask.
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio turno');
  });

  testWidgets('a wizard reopened after a failure retries with the last '
      'request — its type and stack, not «Altro»', (tester) async {
    final api = recipeById('api.fastapi')!;
    final creation = ProjectCreationController(
      probe: ToolchainProbe(env: {'PATH': '/nonexistent-bin'}),
    );
    // The first wizard is long closed: only the controller remembers.
    await tester.runAsync(
      () => creation.start(
        CreationRequest(
          recipe: api,
          name: 'turni_api',
          root: '/nonexistent-root',
          description: 'Gestisce i turni',
          features: const ['Elenco turni', 'Scambio turno'],
          agentBrief: 'Costruisci i turni, una funzione alla volta',
        ),
      ),
    );
    expect(creation.state.phase, CreationPhase.failed);

    await open(tester, creation: creation, resume: true);
    expect(find.byKey(const ValueKey('np.creation')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('np.retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('np.plan')), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(ValueKey('np.planType.${AppType.api.name}')),
          )
          .selected,
      isTrue,
    );
    // Folded: the chosen type alone, «Altro» not even offered until asked.
    expect(
      find.byKey(ValueKey('np.planType.${AppType.other.name}')),
      findsNothing,
    );
    expect(selectedStack(tester), api.id);
    expect(fieldText(tester, 'np.name'), 'turni_api');
    expect(fieldText(tester, 'np.description'), 'Gestisce i turni');
    expect(fieldText(tester, 'np.feature.0'), 'Elenco turni');
    expect(fieldText(tester, 'np.feature.1'), 'Scambio turno');
    expect(
      fieldText(tester, 'np.brief'),
      'Costruisci i turni, una funzione alla volta',
    );
    expect(nameFocused(tester), isTrue);
  });

  test('LastCreation round-trips and drops unknown recipes', () {
    final api = recipeById('api.fastapi')!;
    final back = LastCreation.tryParse(LastCreation(api, '/x').encode())!;
    expect(back.recipe, api);
    expect(back.root, '/x');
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
