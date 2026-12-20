// Il pannello «App creative» staccato, disegnato in PNG per chi rivede:
// la griglia delle app collegate, i file, e la barra della selezione nel
// piede con «Apri con».
//
//   mkdir -p /abs/folder && CRAFT_PNG=/abs/folder \
//     flutter test test/features/craft_apps/craft_png_test.dart
//
// Senza CRAFT_PNG il gruppo si salta.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/providers/craft_selection_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_file_tile.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_card.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_png.dart' show loadDashboardPngFonts;
import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

void main() {
  final pngDir = Platform.environment['CRAFT_PNG'];

  group('PNG del pannello App creative', () {
    setUpAll(loadDashboardPngFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    for (final scene in ['nessuna-selezione', 'selezione-mista']) {
      testWidgets(scene, (tester) async {
        final project = Directory.systemTemp.createTempSync('craft_png_');
        addTearDown(() => project.deleteSync(recursive: true));
        final files = [
          for (final name in [
            'assets/photocraft/banner.png',
            'assets/photocraft/hero.png',
            'assets/gridcraft/conti.xlsx',
            'docs/brief.pdf',
          ])
            '${project.path}/$name',
        ];
        for (final f in files) {
          File(f)
            ..createSync(recursive: true)
            ..writeAsBytesSync([0]);
        }
        const ProjectCraftLinkStore().write(
          project.path,
          const ProjectCraftLink(apps: ['photocraft', 'gridcraft']),
        );
        final service = FakeCraftSuiteService()
          ..installs = const {
            'photocraft': CraftInstall(version: '1.4.0', installation: 'user'),
            'pdfcraft': CraftInstall(version: '0.3.1', installation: 'user'),
          };
        final container = ProviderContainer(
          overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
        );
        addTearDown(container.dispose);
        if (scene == 'selezione-mista') {
          container.read(craftSelectionProvider(project.path).notifier).setAll([
            files[0],
            files[1],
            files[2],
          ], true);
        }

        tester.view.physicalSize = const Size(880, 1120);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final key = GlobalKey();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(),
              home: RepaintBoundary(
                key: key,
                child: Scaffold(
                  backgroundColor: HudTheme.background,
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ProjectCraftCard(
                                projectPath: project.path,
                                selectable: false,
                              ),
                              const SizedBox(height: 12),
                              ProjectCraftPanel(
                                projectPath: project.path,
                                showSelectionBar: false,
                              ),
                            ],
                          ),
                        ),
                      ),
                      CraftSelectionBar(
                        projectPath: project.path,
                        docked: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => container.read(craftSuiteProvider.notifier).refresh(),
        );
        await tester.pumpAndSettle();
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data!.buffer.asUint8List();
        });
        File('$pngDir/craft-$scene.png').writeAsBytesSync(bytes!);
      });
    }
  }, skip: pngDir == null ? 'set CRAFT_PNG=<folder> to draw them' : null);
}
