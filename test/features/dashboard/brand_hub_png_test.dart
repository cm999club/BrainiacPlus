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
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/project_brand_panel.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'dashboard_png.dart' show loadDashboardPngFonts;

/// A mark, big enough for icons, on a transparent ground.
Future<List<int>> _mark(int w, int h, Color a, Color b) async {
  final recorder = ui.PictureRecorder();
  final size = Size(w.toDouble(), h.toDouble());
  final canvas = Canvas(recorder);
  final r = size.shortestSide * 0.42;
  final paint = Paint()
    ..shader = ui.Gradient.linear(Offset.zero, size.bottomRight(Offset.zero), [
      a,
      b,
    ]);
  canvas
    ..drawCircle(size.center(Offset(-r * 0.3, 0)), r * 0.7, paint)
    ..drawCircle(
      size.center(Offset(r * 0.35, 0)),
      r * 0.65,
      Paint()..color = b.withValues(alpha: 0.8),
    );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// A graphic: a full ground with two shapes.
Future<List<int>> _poster(int w, int h, Color a, Color b) async {
  final recorder = ui.PictureRecorder();
  final size = Size(w.toDouble(), h.toDouble());
  Canvas(recorder)
    ..drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          size.bottomRight(Offset.zero),
          [a, b],
        ),
    )
    ..drawCircle(
      Offset(size.width * 0.72, size.height * 0.3),
      size.shortestSide * 0.24,
      Paint()..color = const Color(0xCCFFFFFF),
    )
    ..drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          size.width * 0.1,
          size.height * 0.62,
          size.width * 0.5,
          size.height * 0.12,
        ),
        const Radius.circular(20),
      ),
      Paint()..color = const Color(0xFFFFFFFF),
    );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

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
    const coral = Color(0xFFF97316), violet = Color(0xFF7C3AED);
    const teal = Color(0xFF14B8A6), night = Color(0xFF1E1B4B);
    await t.runAsync(() async {
      void put(String rel, List<int> bytes) =>
          File('${project.path}/.brainiac/$rel')
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync(bytes);
      final logo = await _mark(1024, 1024, coral, violet);
      put('identity/logo.png', logo);
      put(
        'identity/logos/chiaro.png',
        await _mark(1024, 1024, Colors.white, const Color(0xFFD9D4FF)),
      );
      put('identity/logos/scuro.png', await _mark(800, 800, night, violet));
      put(
        'identity/logos/segno.svg',
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><circle cx="40" cy="50" r="30" fill="#F97316"/><rect x="50" y="30" width="38" height="38" rx="10" fill="#7C3AED"/></svg>'
            .codeUnits,
      );
      put(
        'identity/graphics/post-apertura.png',
        await _poster(800, 800, coral, violet),
      );
      put(
        'identity/graphics/storia-corso.png',
        await _poster(720, 1280, violet, night),
      );
      put(
        'identity/graphics/copertina.png',
        await _poster(1280, 640, teal, violet),
      );
      put(
        'identity/graphics/post-orari.png',
        await _poster(800, 800, night, coral),
      );
      final identity =
          ProjectIdentity.defaults(
            name: 'Palestra Pro',
            primary: BrandColor('#F97316'),
          ).copyWith(
            tagline: 'Allenati meglio, ogni giorno',
            secondary: BrandColor('#7C3AED'),
            accent: BrandColor('#14B8A6'),
            fonts: const IdentityFonts(display: 'Inter', body: 'Inter'),
            logo: const IdentityLogo(
              png: 'identity/logo.png',
              width: 1024,
              height: 1024,
            ),
          );
      const ProjectIdentityStore().save(project.path, identity);
      File('${project.path}/.brainiac/identity/fonts.json').writeAsStringSync(
        '{"display": {"family": "Inter", "source": "google"}, '
        '"body": {"family": "Inter", "source": "system"}}',
      );
    });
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
