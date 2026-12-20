// Le PNG delle automazioni: font veri, una misura di finestra, una schermata
// sul banco dei test, e il risultato in un file da guardare.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'automation_test_harness.dart';

export '../dashboard/dashboard_png.dart' show loadDashboardPngFonts;

/// Dove scrivere le PNG, o null: senza `AUTOMATIONS_PNG=<cartella>` i test
/// che disegnano si saltano, e la suite resta veloce.
String? get automationPngDir {
  final dir = Platform.environment['AUTOMATIONS_PNG'];
  return dir == null || dir.isEmpty ? null : dir;
}

/// Le misure che si guardano: un desktop, una finestra stretta da portatile
/// e una da telefono.
const automationPngSizes = [Size(1440, 900), Size(1100, 760), Size(560, 900)];

/// Disegna [home] sul banco [bench] a [size] in
/// `<dir>/automation-<name>-<w>x<h>.png`; [dir] è di solito la cartella di
/// `AUTOMATIONS_PNG`.
///
/// [prepare] gira con la schermata già a posto (aprire un dialogo,
/// scrivere in un campo), poi si aspetta di nuovo prima di disegnare. Il
/// tema è quello scuro dell'app, con le animazioni spente come nel banco
/// della plancia: la stessa immagine a ogni giro.
///
/// Si disegna come su Linux, dove l'app gira davvero: con la piattaforma di
/// base dei test (Android) i pulsanti di Material venivano più alti di
/// quelli veri (la densità standard e lo spazio per il dito, invece della
/// densità compatta del desktop). La piattaforma torna com'era alla fine,
/// anche se il disegno fallisce: il banco dei test controlla che nessuno la
/// lasci cambiata.
///
/// Anche i temi dell'app (`AppTheme.darkTheme`, `AppTheme.lightTheme`),
/// non solo quelli della MaterialApp: l'editor, lo storico e la pagina se li
/// rimettono intorno, e un tema nato su Android in un test di prima, lì
/// dentro, disegnava Android. Tornano com'erano nello stesso momento della
/// piattaforma.
///
/// E con le ombre vere: il banco dei test disegna l'elevazione come un filo
/// nero, largo il doppio dell'elevazione (`debugDisableShadows`), mentre
/// le PNG da guardare mostrano l'alone dell'app. Quelle disegnate senza il
/// `_draw` della lista (i toast, il menu di «Su quale progetto») sembravano
/// cerchiate a pennarello, e una domanda sulle ombre era nata da lì. Non
/// sono immagini di confronto: l'alone vero cambia un poco da una macchina
/// all'altra. Alla fine torna il filo: il banco controlla, finito ogni
/// test, che sia rimasto acceso.
Future<void> drawAutomationPng(
  WidgetTester tester, {
  required AutomationTestBench bench,
  required String name,
  required Size size,
  required Widget home,
  Future<void> Function(WidgetTester tester)? prepare,
  AutomationGate gate = AutomationGate.open,
  List<Override> extra = const [],
  String? dir,
}) async {
  final out = dir ?? automationPngDir;
  if (out == null) return;
  Directory(out).createSync(recursive: true);
  const frame = ValueKey('automation.png');
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final platform = debugDefaultTargetPlatformOverride;
  final dark = AppTheme.darkTheme;
  final light = AppTheme.lightTheme;
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  AppTheme.darkTheme = _onLinux(dark);
  AppTheme.lightTheme = _onLinux(light);
  try {
    debugDisableShadows = false;
    await tester.pumpWidget(
      bench.scope(
        gate: gate,
        extra: extra,
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: home,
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
    if (prepare != null) {
      await prepare(tester);
      await settle();
    }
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
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        p.join(
          out,
          'automation-$name-${size.width.toInt()}x${size.height.toInt()}.png',
        ),
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  } finally {
    debugDefaultTargetPlatformOverride = platform;
    AppTheme.darkTheme = dark;
    AppTheme.lightTheme = light;
    debugDisableShadows = true;
  }
}

/// [theme] come lo costruisce `ThemeData` su Linux. I temi dell'app si
/// calcolano una volta sola, al primo uso, con la piattaforma di quel
/// momento: se un test del file li ha letti prima da Android, portano la
/// densità standard, lo spazio per il dito e l'inchiostro di Android. Qui si
/// rimettono i valori che `ThemeData` sceglie da sé per Linux; un tema già
/// nato su Linux resta com'è.
ThemeData _onLinux(ThemeData theme) => theme.platform == TargetPlatform.linux
    ? theme
    : theme.copyWith(
        platform: TargetPlatform.linux,
        visualDensity: VisualDensity.defaultDensityForPlatform(
          TargetPlatform.linux,
        ),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        splashFactory: InkRipple.splashFactory,
      );
