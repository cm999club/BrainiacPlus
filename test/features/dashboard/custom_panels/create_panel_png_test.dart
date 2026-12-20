// «Crea un pannello» drawn to PNG, one scene per kind, to look at it.
//
//   mkdir -p /abs/folder && CREATE_PANEL_PNG=/abs/folder \
//     flutter test test/features/dashboard/custom_panels/create_panel_png_test.dart
//
// Without CREATE_PANEL_PNG the test is skipped. Files: cp-<scene>.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/custom_panels/create_panel_dialog.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../dashboard_png.dart' show loadDashboardPngFonts;

void main() {
  final dir = Platform.environment['CREATE_PANEL_PNG'];

  testWidgets('create panel PNG', skip: dir == null, (t) async {
    await t.runAsync(loadDashboardPngFonts);
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final root = Directory.systemTemp.createTempSync('cp_png');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final f in [
      'assets/logo.png',
      'assets/foto/copertina.jpg',
      'docs/roadmap.md',
      'web/report.html',
      'README.md',
    ]) {
      File('${root.path}/$f')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('x');
    }

    TileType tile(String id, String label, IconData icon) => TileType(
      id: id,
      label: label,
      icon: icon,
      defaultSpan: const TileSpan(1, 2),
      minSpan: const TileSpan(1, 2),
      maxSpan: const TileSpan(2, 4),
      builder: (_, _) => const SizedBox(),
    );

    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('cp.png'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showCreatePanelDialog(
                    context,
                    projectPath: root.path,
                    agentCanWrite: false,
                    tileTypes: [
                      tile('cpu', 'Processore', Icons.memory),
                      tile('gpu', 'Scheda grafica', Icons.developer_board),
                      tile('disk', 'Disco', Icons.storage),
                      tile('agents', 'Agenti', Icons.smart_toy_outlined),
                    ],
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();

    Future<void> shoot(String name) async {
      for (var i = 0; i < 4; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pumpAndSettle();
      await t.runAsync(() async {
        final boundary = t.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('cp.png')),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/cp-$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    Future<void> tap(String key) async {
      final k = find.byKey(ValueKey(key));
      await t.ensureVisible(k);
      await t.tap(k);
      await t.pumpAndSettle();
    }

    // Each kind empty, then filled the way a person would (when it has
    // something to fill): «Crea» on and the preview drawn.
    const fills = <String, List<String>>{
      'agent': ['cp.idea.0', 'cp.layout.chart', 'cp.look.minimal'],
      'note': ['cp.tpl.meeting'],
      'list': ['cp.tpl.launch'],
      'buttons': ['cp.btn.run', 'cp.btn.test', 'cp.phraseIdea.1'],
      'widget': ['cp.tile.gpu'],
      'document': ['cp.browse.README.md'],
      'folder': ['cp.browse.assets'],
      'web': ['cp.addr.1'],
    };
    for (final kind in const [
      'agent',
      'note',
      'list',
      'buttons',
      'widget',
      'document',
      'folder',
      'html',
      'web',
    ]) {
      await tap('cp.kind.$kind');
      await shoot(kind);
      final fill = fills[kind];
      if (fill == null) continue;
      for (final key in fill) {
        await tap(key);
      }
      await shoot('$kind-pieno');
    }
  });
}
