// The brand hub drawn to PNG, to look at it at 1440×900 and 1000×700.
//
//   mkdir -p /abs/folder && BRAND_PNG=/abs/folder \
//     flutter test test/features/dashboard/brand_hub_png_test.dart
//
// Without BRAND_PNG the group is skipped. Files: brand_hub_1440.png,
// brand_hub_1000.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_hub_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_background.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'dashboard_png.dart' show loadDashboardPngFonts;

void main() {
  final dir = Platform.environment['BRAND_PNG'];

  void touch(String root, String rel) {
    File('$root/.brainiac/$rel')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(const [0]);
  }

  Future<void> draw(
    WidgetTester t,
    String folder,
    String name,
    Size size,
    String projectPath,
  ) async {
    const frame = ValueKey('brand.png');
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final identity = ProjectIdentity.defaults(
      name: 'Palestra Pro',
      primary: BrandColor('#6366F1'),
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: HudBackground(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: 440,
                  child: BrandHubPanel(
                    projectPath: projectPath,
                    identity: identity,
                    nullMotion: NullMotionService(
                      repoPath: '$projectPath/no-repo',
                      probe: (exe, args) async => null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The scan is real file IO: let it land, then draw. pumpAndSettle would
    // spin on the loading bar until then.
    for (var i = 0; i < 50; i++) {
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$folder/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('the brand hub at 1440×900 and 1000×700', skip: dir == null, (
    tester,
  ) async {
    await loadDashboardPngFonts();
    final project = Directory.systemTemp.createTempSync('brand_png');
    addTearDown(() => project.deleteSync(recursive: true));
    touch(project.path, 'identity/logo.png');
    touch(project.path, 'identity/logos/mono.svg');
    touch(project.path, 'identity/graphics/banner.webp');
    touch(project.path, 'identity/graphics/post.png');
    touch(project.path, 'identity/fonts/Inter.woff2');
    File('${project.path}/.brainiac/identity/fonts.json').writeAsStringSync(
      '{"display": {"family": "Inter", "source": "google"}, "body": {"family": "DejaVu Sans", "source": "system"}}',
    );

    await draw(
      tester,
      dir!,
      'brand_hub_1440',
      const Size(1440, 900),
      project.path,
    );
    await draw(
      tester,
      dir,
      'brand_hub_1000',
      const Size(1000, 700),
      project.path,
    );
  });
}
