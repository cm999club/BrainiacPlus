// The harness behind dashboard_png_test.dart: real fonts, a window size, a
// scenario, and the dashboard shell rendered into a PNG file.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/bar/rail_frame.dart';
import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:brainiac_plus/routes/route_generator.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'dashboard_fakes.dart';

/// The window sizes a reviewer looks at: a desktop, a laptop, a narrow
/// desktop window, a tablet and a phone.
const dashboardPngSizes = [
  Size(1440, 900),
  Size(1280, 720),
  Size(1100, 760),
  Size(800, 600),
  Size(560, 900),
  Size(375, 812),
];

/// One picture to draw. [overrides] go after [dashboardShellOverrides], so
/// they win; [prepare] runs once the shell is on screen and settled, and the
/// harness settles it again before drawing.
typedef PngScenario = ({
  String name,
  List<Override> overrides,
  Future<void> Function(WidgetTester tester, ProviderContainer container)?
  prepare,
});

/// Real fonts: Ubuntu where the app asks for Roboto (Linux has no Roboto),
/// DejaVu Mono for `monospace`, and every icon font of the app's manifest
/// (MaterialIcons and Lucide).
Future<void> loadDashboardPngFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
  }

  const ubuntu = '/usr/share/fonts/truetype/ubuntu';
  for (final family in ['Roboto', 'Ubuntu', 'FlutterTest']) {
    await load(family, [
      for (final w in ['L', 'R', 'M', 'B']) '$ubuntu/Ubuntu-$w.ttf',
    ]);
  }
  const dejavu = '/usr/share/fonts/truetype/dejavu';
  await load('monospace', [
    '$dejavu/DejaVuSansMono.ttf',
    '$dejavu/DejaVuSansMono-Bold.ttf',
  ]);
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

/// Draws the dashboard under [scenario] at [size] into
/// `<dir>/dashboard-<scenario.name>-<w>x<h>.png`. [dir] must exist.
Future<void> drawDashboardPng(
  WidgetTester tester, {
  required PngScenario scenario,
  required Size size,
  required String dir,
}) async {
  const frame = ValueKey('dashboard.png');
  // DASHBOARD_PNG_SCALE=2 for pictures a person will look at.
  final scale =
      double.tryParse(Platform.environment['DASHBOARD_PNG_SCALE'] ?? '') ?? 1;
  tester.view.physicalSize = size * scale;
  tester.view.devicePixelRatio = scale;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [...dashboardShellOverrides(), ...scenario.overrides],
  );

  // The window as the runner says it is: the app draws − ◾ × itself.
  final window = WindowChrome.instance;
  WindowChrome.instance = WindowChrome(platform: TargetPlatform.linux)
    ..state.value = const WindowChromeState(custom: true, maximized: false);
  addTearDown(() => WindowChrome.instance = window);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          // The Core and its threads stop on a legible phase: the same
          // picture every run.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: size.width < 800 ? child! : BarHost(child: child!),
          ),
          onGenerateRoute: RouteGenerator.generateRoute,
          home: const DashboardScreen(),
        ),
      ),
    ),
  );

  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  await settle();
  final prepare = scenario.prepare;
  if (prepare != null) {
    await prepare(tester, container);
    await settle();
  }
  // Image.memory / Image.asset decode on a real thread: without this the
  // brand mark is missing from the first PNG.
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pump();
  expect(tester.takeException(), isNull);

  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frame),
    );
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(
      p.join(
        dir,
        'dashboard-${scenario.name}-${size.width.toInt()}x'
        '${size.height.toInt()}.png',
      ),
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
    image.dispose();
  });

  // Drain what the shell left running: its timers and tickers.
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}
