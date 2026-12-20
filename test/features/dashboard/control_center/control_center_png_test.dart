// The control center drawn to PNG, so a reviewer can look at what the
// tests assert.
//
//   mkdir -p /abs/folder && CONTROL_CENTER_PNG=/abs/folder \
//     flutter test test/features/dashboard/control_center/control_center_png_test.dart
//
// Without CONTROL_CENTER_PNG the group is skipped. `flutter test` draws
// with Skia in software: these are not the app's pixels.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_panel.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'control_center_fixtures.dart';

/// Real fonts: Ubuntu on the workstation, DejaVu where it is missing, and
/// the icon fonts of the app's manifest.
Future<void> _loadFonts() async {
  const candidates = [
    [
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-L.ttf',
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-R.ttf',
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-M.ttf',
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-B.ttf',
    ],
    [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    ],
  ];
  final files = candidates.firstWhere(
    (set) => set.every((f) => File(f).existsSync()),
    orElse: () => const [],
  );
  for (final family in ['Roboto', 'Ubuntu', 'FlutterTest']) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
  }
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

void main() {
  final dir = Platform.environment['CONTROL_CENTER_PNG'];

  group('control center PNG', skip: dir == null, () {
    setUpAll(_loadFonts);

    for (final (name, pulse) in [
      ('busy', busyPulse()),
      ('quiet', quietPulse()),
    ]) {
      testWidgets(name, (tester) async {
        const frame = ValueKey('control-center.png');
        const scale = 2.0;
        tester.view.physicalSize = kControlCenterWindowSize * scale;
        tester.view.devicePixelRatio = scale;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(useMaterial3: true),
              locale: const Locale('it'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              // What the desktop shows around the transparent window.
              home: ColoredBox(
                color: const Color(0xFF2B2B33),
                child: ControlCenterPanel(
                  pulse: pulse,
                  now: () => fixtureNow,
                  onClose: () {},
                  onOpenApp: () {},
                  onOpenRoute: (_) {},
                  onOpenProject: (_) {},
                  onCancelTask: (_) {},
                  onQuit: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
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
          final image = await boundary.toImage(pixelRatio: scale);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(dir!, 'control-center-$name.png'),
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      });
    }
  });
}
