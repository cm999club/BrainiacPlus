// The new-project wizard drawn to PNG, one file per step and window size,
// so a reviewer can look at what the wizard tests assert.
//
//   mkdir -p /abs/folder && NEW_PROJECT_PNG=/abs/folder \
//     flutter test test/features/dashboard/new_project_png_test.dart
//
// Without NEW_PROJECT_PNG the group is skipped, as the other PNG groups are.
// Files are named `new-project-<scene>-<w>x<h>.png`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_creation.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_wizard.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_plan.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../support/precache_images.dart';
import 'dashboard_png.dart';

const _sizes = [Size(1440, 900), Size(1100, 760), Size(480, 860)];

/// A creation frozen half way, for the third step.
class _Frozen extends ProjectCreationController {
  _Frozen(CreationState s)
    : super(probe: ToolchainProbe(env: const {'PATH': ''})) {
    state = s;
  }

  @override
  void reset() {}
}

Future<ProposeOutcome> _proposer(
  String intent, {
  List<Recipe>? recipes,
  AppType? pinned,
  CancelToken? cancel,
}) async => throw StateError('no model in the pictures');

void main() {
  final dir = Platform.environment['NEW_PROJECT_PNG'];

  group('new project PNG', skip: dir == null, () {
    setUpAll(loadDashboardPngFonts);

    Future<void> draw(
      WidgetTester tester, {
      required String scene,
      required Size size,
      CreationState? creation,
      Future<void> Function(WidgetTester)? prepare,
    }) async {
      const frame = ValueKey('np.png');
      // The glow of a card as the app draws it, not the solid block tests
      // put in its place. Back before the test ends: the binding checks it.
      debugDisableShadows = false;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            missingKindsProvider.overrideWith((ref) async => const {}),
            buildableRecipesProvider.overrideWith(
              (ref) async => offeredRecipes,
            ),
            llmClientProvider.overrideWithValue(
              OllamaService(
                baseUrl: 'http://127.0.0.1:8081',
                model: 'qwen3.8-27b',
              ),
            ),
            modelBusyProvider.overrideWithValue(false),
            lastCreationProvider.overrideWith((ref) async => null),
            creationRootsProvider.overrideWithValue(const [
              '/home/nebula/sviluppo',
            ]),
            if (creation != null)
              projectCreationProvider.overrideWith((ref) => _Frozen(creation)),
            suggestedPortProvider.overrideWith((ref) async => 5101),
            llmAvailabilityProvider.overrideWith((ref) async => true),
            recipeToolsProvider.overrideWith((ref, id) async => const []),
          ],
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => NewProjectWizard.show(
                        context,
                        proposer: _proposer,
                        resume: creation != null,
                      ),
                      child: const Text('apri'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      // A running creation ticks its clock every second: never settles.
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.tap(find.text('apri'));
      await settle();
      if (prepare != null) {
        await prepare(tester);
        await settle();
      }
      final thrown = tester.takeException();
      if (thrown != null) debugDisableShadows = true;
      expect(thrown, isNull);
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(
            dir!,
            'new-project-$scene-${size.width.toInt()}x'
            '${size.height.toInt()}.png',
          ),
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      debugDisableShadows = true;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }

    for (final size in _sizes) {
      testWidgets('idea ${size.width.toInt()}', (tester) async {
        await draw(tester, scene: 'idea', size: size);
      });

      testWidgets('idea typed ${size.width.toInt()}', (tester) async {
        await draw(
          tester,
          scene: 'idea-typed',
          size: size,
          prepare: (tester) async {
            await tester.enterText(
              find.byKey(const ValueKey('np.intent')),
              'Un sito per la mia pasticceria con il menu e le prenotazioni',
            );
          },
        );
      });

      // A card, then a line about it: nothing else is needed.
      testWidgets('plan ${size.width.toInt()}', (tester) async {
        await draw(
          tester,
          scene: 'plan',
          size: size,
          prepare: (tester) async {
            await tester.tap(find.byKey(const ValueKey('np.outcome.reel')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            await tester.enterText(
              find.byKey(const ValueKey('np.description')),
              'come faccio il pane in casa, in tre passaggi',
            );
          },
        );
      });

      // «Cambia» on the squad: who is in, who else could help.
      testWidgets('plan team ${size.width.toInt()}', (tester) async {
        await draw(
          tester,
          scene: 'plan-team',
          size: size,
          prepare: (tester) async {
            await tester.tap(find.byKey(const ValueKey('np.outcome.reel')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            final change = find.byKey(const ValueKey('np.teamChange'));
            await tester.ensureVisible(change);
            await tester.pump();
            await tester.tap(change);
            await tester.pump();
            await tester.ensureVisible(change);
          },
        );
      });

      testWidgets('plan app ${size.width.toInt()}', (tester) async {
        await draw(
          tester,
          scene: 'plan-app',
          size: size,
          prepare: (tester) async {
            await tester.enterText(
              find.byKey(const ValueKey('np.intent')),
              'un bot Telegram che mi ricorda le bollette',
            );
            await tester.pump();
            await tester.tap(find.byKey(const ValueKey('np.primary')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            await tester.tap(find.byKey(const ValueKey('np.point.0')));
            await tester.tap(find.byKey(const ValueKey('np.point.2')));
          },
        );
      });

      // Blood, chosen among the technologies: the command, the MCP server, the
      // API.
      for (final (outcome, stack) in const [
        ('terminal-tool', 'cli.blood'),
        ('terminal-tool', 'cli.blood-mcp'),
        ('api', 'api.blood'),
      ]) {
        testWidgets('plan $stack ${size.width.toInt()}', (tester) async {
          await draw(
            tester,
            scene: 'plan-$stack',
            size: size,
            prepare: (tester) async {
              final tool = find.byKey(ValueKey('np.outcome.$outcome'));
              await tester.scrollUntilVisible(
                tool,
                200,
                scrollable: find
                    .descendant(
                      of: find.byKey(const ValueKey('np.idea')),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              );
              await Scrollable.ensureVisible(
                tester.element(tool),
                alignment: .5,
              );
              await tester.pump();
              await tester.tap(tool);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 300));
              await tester.enterText(
                find.byKey(const ValueKey('np.description')),
                'rinomina le foto con la data in cui le ho fatte',
              );
              // Both are built only when they come near the window.
              Future<void> tapBelow(String key) async {
                final it = find.byKey(ValueKey(key));
                for (
                  var n = 0;
                  n < 40 && it.hitTestable().evaluate().isEmpty;
                  n++
                ) {
                  await tester.dragFrom(
                    Offset(size.width * .6, size.height * .6),
                    const Offset(0, -100),
                  );
                  await tester.pump(const Duration(milliseconds: 100));
                }
                await tester.tap(it);
                await tester.pump(const Duration(milliseconds: 400));
              }

              await tapBelow('np.options');
              await tapBelow('np.stack.$stack');
              await precacheShownImages(tester);
            },
          );
        });
      }

      testWidgets('creation ${size.width.toInt()}', (tester) async {
        await draw(
          tester,
          scene: 'creation',
          size: size,
          creation: CreationState(
            phase: CreationPhase.running,
            projectName: 'Pasticceria',
            startedAt: DateTime.now().subtract(const Duration(seconds: 12)),
            stages: const [
              CreationStage(
                'Controllo l\'ambiente',
                StageState.done,
                Duration(seconds: 1),
              ),
              CreationStage('Preparo la cartella', StageState.done),
              CreationStage('Installo le dipendenze', StageState.running),
              CreationStage('Scrivo i file del progetto'),
            ],
            log: const ['npm install', 'added 212 packages in 8s'],
          ),
        );
      });
    }
  });
}
