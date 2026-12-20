import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/connections/core_map.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// `CORE_MAP_PNG=<cartella> flutter test test/features/connections/core_map_png_test.dart`
void main() {
  final out = Platform.environment['CORE_MAP_PNG'];
  testWidgets('core map png', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(theme: ThemeData.dark(), home: const CoreMapPage()),
      ),
    );
    await tester.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/core_map.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }, skip: out == null);
}
