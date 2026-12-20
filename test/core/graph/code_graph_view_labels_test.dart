import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real sources of this repository (`graph_lod_stats --dump`).
final SourceGraph _brainiac = SourceGraph.fromJson(
  jsonDecode(
        File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
      )
      as Map<String, Object?>,
);

/// The system's monospace font as the app draws with it (DejaVu Sans Mono
/// on this workstation), loaded as `monospace`; null when there is none.
Future<String?> _loadMonospace() async {
  for (final path in const [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf',
    '/usr/share/fonts/TTF/DejaVuSansMono.ttf',
  ]) {
    if (!File(path).existsSync()) continue;
    final loader = FontLoader('monospace')
      ..addFont(
        Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
      );
    await loader.load();
    return path;
  }
  return null;
}

void main() {
  testWidgets('with the real monospace font, no name of the code graph is '
      'cut by the scene at its 180 px, so the names stay apart on the map', (
    tester,
  ) async {
    if (await _loadMonospace() == null) {
      markTestSkipped('no DejaVu Sans Mono on this machine');
      return;
    }
    // Da Flutter 3.50 caricare un font avvisa del cambio dei font di sistema e
    // chiede un frame (in modo asincrono): lo si lascia arrivare e passare, o
    // resta appeso alla fine del test.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    for (final level in CodeLevel.values) {
      for (final on in [false, true]) {
        final v = CodeGraphView.build(
          _brainiac,
          CodeViewState(level: level),
          tests: on,
          docs: on,
          libraries: on,
        );
        final drawn = <String>{};
        for (var u = 0; u < v.unitCount; u++) {
          final painter = GraphScene.labelPainter(v.labelOf(u), alpha: 1);
          expect(painter.didExceedMaxLines, isFalse, reason: v.labelOf(u));
          expect(painter.width, lessThanOrEqualTo(GraphScene.labelMaxWidth));
          painter.dispose();
          expect(
            drawn.add('${v.kindOf(u).name}:${v.labelOf(u)}'),
            isTrue,
            reason: v.keys[u],
          );
        }
      }
    }
  });
}
