// The Brand page drawn to PNG, every section, wide and narrow.
//
//   mkdir -p /abs/folder && BRAND_PNG=/abs/folder \
//     flutter test test/features/dashboard/brand_hub_png_test.dart
//
// Without BRAND_PNG the test is skipped.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/project_brand_panel.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/brand_sample.dart';
import 'dashboard_png.dart' show loadDashboardPngFonts;

void main() {
  final dir = Platform.environment['BRAND_PNG'];

  /// The Brand page of [project] on [section], drawn at [size].
  Future<void> draw(
    WidgetTester t,
    String name,
    Size size,
    Directory project,
    BrandSection section, {
    double scroll = 0,
  }) async {
    const frame = ValueKey('brand.png');
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final notifier = ValueNotifier(section);
    addTearDown(notifier.dispose);
    await t.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: ProviderScope(
          key: UniqueKey(),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: ProjectBrandPanel(
                projectPath: project.path,
                section: notifier,
                onApply: () {},
                nullMotion: NullMotionService(
                  repoPath: '${project.path}/no-repo',
                  probe: (exe, args) async => null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Images and fonts are real file IO.
    for (var i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    if (scroll > 0) {
      await t.drag(
        find.byType(SingleChildScrollView).first,
        Offset(0, -scroll),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('the Brand page, every section', skip: dir == null, (t) async {
    await loadDashboardPngFonts();
    final project = Directory.systemTemp.createTempSync('brand_png');
    final empty = Directory.systemTemp.createTempSync('brand_png_empty');
    addTearDown(() {
      project.deleteSync(recursive: true);
      empty.deleteSync(recursive: true);
    });
    await t.runAsync(() => seedBrand(project));
    for (final s in BrandSection.values) {
      await draw(t, 'brand-largo-${s.name}', const Size(1240, 860), project, s);
      await draw(
        t,
        'brand-stretto-${s.name}',
        const Size(500, 1000),
        project,
        s,
      );
    }
    await draw(
      t,
      'brand-vuoto',
      const Size(960, 720),
      empty,
      BrandSection.overview,
    );
  });
}
