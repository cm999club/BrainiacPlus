// Le PNG della galleria dei modelli: le tre misure, una scheda col fuoco da
// tastiera, una col mouse sopra, le prove strette e col testo al doppio, e
// due modelli già fra le tue automazioni.
// Senza AUTOMATIONS_PNG=<cartella> si saltano.
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_templates_gallery.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_page.dart'
    show MachineSection;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../automation_png.dart';
import '../automation_test_harness.dart';

/// La galleria come la mette la pagina: nella colonna di 1080 sul fondo
/// notte, sotto la sua sezione «Parti da un modello» (la stessa
/// [MachineSection] della pagina), con i margini della pagina. Il testo a
/// [textScale].
Widget _page({double textScale = 1}) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: Scaffold(
      backgroundColor: HudTheme.background,
      body: LayoutBuilder(
        builder: (context, c) {
          final gutter = c.maxWidth < 600 ? 16.0 : 24.0;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: MachineSection(
                  title: 'Parti da un modello',
                  child: AutomationTemplatesGallery(onUse: (_) {}),
                ),
              ),
            ),
          );
        },
      ),
    ),
  ),
);

void main() {
  setUpAll(loadDashboardPngFonts);

  late AutomationTestBench bench;
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  for (final size in automationPngSizes) {
    testWidgets('galleria a ${size.width.toInt()}×${size.height.toInt()}', (
      tester,
    ) async {
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'gallery',
        size: size,
        home: _page(),
      );
    }, skip: automationPngDir == null);
  }

  // Due colonne strette (il pulsante sotto il chip) e il telefono.
  for (final size in const [Size(760, 900), Size(375, 812)]) {
    testWidgets(
      'galleria stretta a ${size.width.toInt()}×${size.height.toInt()}',
      (tester) async {
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'gallery-narrow',
          size: size,
          home: _page(),
        );
      },
      skip: automationPngDir == null,
    );
  }

  // Due automazioni coi nomi di due modelli, come nella pagina di una
  // settimana vera: le loro schede dicono «Già tra le tue».
  testWidgets('due modelli già fra le tue', (tester) async {
    await bench.seed([
      automation('a1', name: AutomationTemplates.runnable[0].name),
      automation(
        'a2',
        name: AutomationTemplates.runnable[1].name,
        cron: '0 20 * * *',
      ),
    ]);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'gallery-in-use',
      size: automationPngSizes.first,
      home: _page(),
    );
  }, skip: automationPngDir == null);

  testWidgets('col testo al doppio', (tester) async {
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'gallery-text2x',
      size: const Size(560, 900),
      home: _page(textScale: 2),
    );
  }, skip: automationPngDir == null);

  testWidgets('una scheda col fuoco da tastiera', (tester) async {
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'gallery-focus',
      size: automationPngSizes.first,
      home: _page(),
      prepare: (tester) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      },
    );
  }, skip: automationPngDir == null);

  testWidgets(
    'una scheda col mouse sopra',
    (tester) async {
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'gallery-hover',
        size: automationPngSizes.first,
        home: _page(),
        prepare: (tester) async {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(
            tester.getCenter(
              find.byKey(const ValueKey('auto.template.tmpl_disk_watch')),
            ),
          );
        },
      );
    },
    // Su Linux, come l'app: lì il passaggio del mouse si mostra; sulla
    // piattaforma di base dei test (Android, al tocco) no.
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: automationPngDir == null,
  );
}
