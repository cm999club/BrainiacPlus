import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// Drawing the vault's buttons with the system's fonts, for a look at them
// (F6 spec, «PNG render with real fonts»): what the card's and the sheet's
// tests do, in one place for the buttons' tests. Linux's typography here is
// Ubuntu (this machine has no Roboto), DejaVu for what Ubuntu lacks, and
// Lucide for the icons. flutter_tester draws a style with no family at all
// (a primary button's label) with its own boxes: that one cannot be
// replaced.

/// Loads the fonts; once per test file, in `setUpAll`.
Future<void> loadVaultPngFonts() async {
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
  for (final family in ['Roboto', 'Ubuntu']) {
    await load(family, [
      for (final w in ['L', 'R', 'M', 'B']) '$ubuntu/Ubuntu-$w.ttf',
    ]);
  }
  const dejavu = '/usr/share/fonts/truetype/dejavu';
  await load('DejaVu Sans', [
    '$dejavu/DejaVuSans.ttf',
    '$dejavu/DejaVuSans-Bold.ttf',
  ]);
  await load('monospace', [
    '$dejavu/DejaVuSansMono.ttf',
    '$dejavu/DejaVuSansMono-Bold.ttf',
  ]);
  final config =
      jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
          as Map<String, dynamic>;
  final lucide = (config['packages'] as List).cast<Map>().firstWhere(
    (x) => x['name'] == 'lucide_icons_flutter',
  );
  final lucideRoot = Uri.parse(lucide['rootUri'] as String).toFilePath();
  await load('packages/lucide_icons_flutter/Lucide', [
    p.join(lucideRoot, 'assets', 'lucide.ttf'),
  ]);
}

/// Saves what the [RepaintBoundary] at [boundary] draws as [path].
Future<void> saveVaultPng(
  WidgetTester tester,
  Finder boundary,
  String path,
) async {
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(boundary);
    final image = await render.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}
