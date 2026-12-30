// I disegni della galleria per l'app di iPhone e iPad, che non ha il pittore
// di Flutter: `outcome-<id>.webp` in `mobile/brainiacplus_ios/…/Art/`.
//
// Il test controlla che ci sia un disegno per ogni cosa che si può creare.
// Dopo un cambio ai disegni si rifanno con:
//
//   IOS_COVERS=<cartella> flutter test test/core/widgets/outcomes/ios_covers_test.dart
//   for f in <cartella>/*.png; do cwebp -q 84 "$f" -o "${f%.png}.webp"; done
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/dashboard_png.dart';

const _art = 'mobile/brainiacplus_ios/Sources/BrainiacPlus/Art';

void main() {
  test('l\'app per iPhone e iPad ha il disegno di ogni cosa da creare', () {
    final missing = [
      for (final o in projectOutcomes)
        if (!File('$_art/outcome-${o.id}.webp').existsSync()) o.id,
    ];
    expect(missing, isEmpty);
  });

  test('l\'app per iPhone e iPad ha le stesse icone ufficiali di Google', () {
    for (final f in Directory(
      'assets/images/google_apps',
    ).listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      expect(
        File('$_art/app-$name').readAsBytesSync(),
        f.readAsBytesSync(),
        reason: name,
      );
    }
    for (final name in [
      'whatsapp',
      'instagram',
      'supabase',
      'github',
      'gitlab',
      'git',
    ]) {
      expect(File('$_art/app-$name.png').existsSync(), isTrue, reason: name);
    }
  });

  final out = Platform.environment['IOS_COVERS'];
  testWidgets('disegna le copertine', skip: out == null, (tester) async {
    await tester.runAsync(loadDashboardPngFonts);
    tester.view.physicalSize = const Size(720, 450);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    for (final o in projectOutcomes) {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
            key: key,
            child: OutcomeStage(outcome: o, height: 300),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/outcome-${o.id}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
