import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/project_roots_sheet.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:brainiac_plus/features/settings/widgets/tools/project_roots_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../../../support/find_tooltip.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

final _page = GlobalKey();

/// La sezione nella sua card, come la scheda Strumenti la disegna: nella
/// colonna leggibile e col margine della pagina, su una finestra larga
/// [width]. La casa è [home]: le predefinite partono da lì.
Future<void> _pump(
  WidgetTester tester, {
  required String home,
  List<String> roots = const [],
  double width = 1280,
  bool? dark,
}) async {
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(ExtendedAppSettings(projectRoots: roots)),
        ),
      ],
      child: MaterialApp(
        theme: dark == null ? null : AppTheme.lightTheme,
        darkTheme: dark == null ? null : AppTheme.darkTheme,
        themeMode: dark == null
            ? ThemeMode.system
            : (dark ? ThemeMode.dark : ThemeMode.light),
        home: Scaffold(
          body: RepaintBoundary(
            key: _page,
            child: Builder(
              builder: (context) => Container(
                decoration: AppTheme.backgroundGradient(
                  Theme.of(context).brightness == Brightness.dark,
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: SettingsSpacing.page,
                      children: [
                        CollapsibleSection(
                          collapsible: false,
                          icon: AppIcons.folder,
                          title: 'Cartelle dei progetti',
                          child: ProjectRootsSection(home: home),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Il testo della riga [i] dell'elenco.
Finder _row(int i) => find.byKey(ValueKey('projectRoots.$i'));

Finder _inRow(int i, String text) =>
    find.descendant(of: _row(i), matching: find.text(text));

void main() {
  late Directory home;
  late String agentWorkspace;
  late String sviluppo;

  setUp(() {
    home = Directory.systemTemp.createTempSync('roots_home');
    agentWorkspace = p.join(home.path, 'BrainiacPlus', 'agent_workspace');
    sviluppo = p.join(home.path, 'sviluppo');
    Directory(agentWorkspace).createSync(recursive: true);
    Directory(sviluppo).createSync();
  });
  tearDown(() => home.deleteSync(recursive: true));

  testWidgets('le due predefinite, poi quelle aggiunte, come le scandisce '
      'la plancia', (tester) async {
    final extra = Directory(p.join(home.path, 'lavoro'))..createSync();
    await _pump(tester, home: home.path, roots: [extra.path]);

    expect(_inRow(0, agentWorkspace), findsOneWidget);
    expect(_inRow(1, sviluppo), findsOneWidget);
    expect(_inRow(2, extra.path), findsOneWidget);
    expect(_row(3), findsNothing);
    // Le predefinite lo dicono; quella aggiunta no.
    expect(_inRow(0, 'predefinita'), findsOneWidget);
    expect(_inRow(1, 'predefinita'), findsOneWidget);
    expect(_inRow(2, 'predefinita'), findsNothing);
    // Tutte ci sono: nessuna dice di mancare.
    expect(find.text(ProjectRootsSection.missingText), findsNothing);
    expect(
      find.text(
        'Qualunque cartella qui dentro con un progetto riconoscibile compare '
        'nella plancia.',
      ),
      findsOneWidget,
    );
  });

  // effectiveProjectRoots: «~/» e un relativo partono dalla casa, lo slash
  // finale e i doppioni spariscono. Si legge quello che la scansione usa,
  // non quello che è stato scritto.
  testWidgets('assolute e senza doppioni, come la scansione', (tester) async {
    final lavoro = Directory(p.join(home.path, 'lavoro'))..createSync();
    await _pump(
      tester,
      home: home.path,
      roots: ['~/lavoro', 'sviluppo/', '${lavoro.path}/'],
    );

    expect(_inRow(2, lavoro.path), findsOneWidget);
    expect(_row(3), findsNothing);
    expect(find.text('~/lavoro'), findsNothing);
  });

  // La scansione salta in silenzio una cartella che non c'è: qui lo dice,
  // sotto la cartella, che sia aggiunta o predefinita.
  testWidgets('una cartella che sul disco non c\'è lo dice', (tester) async {
    const gone = '/non/esiste/di/sicuro';
    Directory(agentWorkspace).deleteSync();
    await _pump(tester, home: home.path, roots: const [gone]);

    expect(_inRow(2, gone), findsOneWidget);
    expect(_inRow(2, ProjectRootsSection.missingText), findsOneWidget);
    expect(
      find.descendant(of: _row(2), matching: find.byIcon(AppIcons.warning)),
      findsOneWidget,
    );
    // Anche una predefinita.
    expect(_inRow(0, ProjectRootsSection.missingText), findsOneWidget);
    // Quella che c'è no.
    expect(_inRow(1, ProjectRootsSection.missingText), findsNothing);
    expect(
      find.descendant(of: _row(1), matching: find.byIcon(AppIcons.folder)),
      findsOneWidget,
    );
  });

  // Una riga per cartella, per chi legge lo schermo: il percorso, e se è
  // predefinita o se manca.
  testWidgets('ogni cartella è una riga sola per il lettore di schermo', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    const gone = '/non/esiste/di/sicuro';
    await _pump(tester, home: home.path, roots: const [gone]);

    final fixed = tester.getSemantics(_inRow(0, agentWorkspace));
    expect(
      fixed.getSemanticsData().label,
      allOf(contains(agentWorkspace), contains('predefinita')),
    );
    final missing = tester.getSemantics(_inRow(2, gone));
    expect(
      missing.getSemanticsData().label,
      allOf(contains(gone), contains(ProjectRootsSection.missingText)),
    );
    semantics.dispose();
  });

  testWidgets('«Gestisci» apre il foglio della plancia', (tester) async {
    await _pump(tester, home: home.path);

    final manage = find.byKey(const ValueKey('projectRoots.manage'));
    expect(tester.widget<SettingsAction>(manage).label, 'Gestisci');
    await tester.tap(manage);
    await tester.pumpAndSettle();

    expect(find.byType(ProjectRootsSheet), findsOneWidget);
  });

  // Il foglio aggiunge la cartella nelle impostazioni: chiuso, l'elenco la
  // mostra, e il foglio non resta aperto.
  testWidgets('una cartella aggiunta nel foglio compare nell\'elenco', (
    tester,
  ) async {
    final added = Directory(p.join(home.path, 'progetti'))..createSync();
    await _pump(tester, home: home.path);
    expect(find.text(added.path), findsNothing);

    await tester.tap(find.byKey(const ValueKey('projectRoots.manage')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(ProjectRootsSheet),
        matching: find.byType(TextField),
      ),
      added.path,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Aggiungi'));
    await tester.pump();
    await tester.tap(findTooltip('Chiudi'));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectRootsSheet), findsNothing);
    expect(_inRow(2, added.path), findsOneWidget);
    expect(_inRow(2, ProjectRootsSection.missingText), findsNothing);
  });

  // Il disco si rilegge alla chiusura del foglio: una cartella creata
  // intanto non dice più di mancare.
  testWidgets('chiuso il foglio, rilegge il disco', (tester) async {
    final later = p.join(home.path, 'dopo');
    await _pump(tester, home: home.path, roots: [later]);
    expect(_inRow(2, ProjectRootsSection.missingText), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('projectRoots.manage')));
    await tester.pumpAndSettle();
    Directory(later).createSync();
    await tester.tap(findTooltip('Chiudi'));
    await tester.pumpAndSettle();

    expect(_inRow(2, later), findsOneWidget);
    expect(_inRow(2, ProjectRootsSection.missingText), findsNothing);
  });

  // Un percorso lungo, senza spazi dove andare a capo, a 800 px: resta
  // nella card, «predefinita» compresa.
  testWidgets('un percorso lungo a 800 px non esce dalla card', (tester) async {
    final deep = p.joinAll([
      home.path,
      for (var i = 0; i < 6; i++) 'una-cartella-dal-nome-molto-lungo-$i',
    ]);
    Directory(deep).createSync(recursive: true);
    await _pump(tester, home: home.path, roots: [deep], width: 800);

    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(CollapsibleSection));
    for (final text in [
      _inRow(2, deep),
      _inRow(0, 'predefinita'),
      _inRow(0, agentWorkspace),
    ]) {
      final r = tester.getRect(text);
      expect(r.right, lessThanOrEqualTo(card.right), reason: '$text');
      expect(r.left, greaterThanOrEqualTo(card.left), reason: '$text');
    }
    // Va a capo: più alto di una riga sola.
    final line = tester.getRect(_inRow(1, sviluppo)).height;
    expect(tester.getRect(_inRow(2, deep)).height, greaterThan(line));
  });

  // ---------------------------------------------------------------------------
  // Leggibile nei due temi, sotto il vetro della card.
  // ---------------------------------------------------------------------------

  for (final dark in [true, false]) {
    final theme = dark ? 'scuro' : 'chiaro';

    testWidgets('le parole si leggono sulla card — tema $theme', (
      tester,
    ) async {
      const gone = '/non/esiste/di/sicuro';
      await _pump(tester, home: home.path, roots: const [gone], dark: dark);
      late ByteData bytes;
      late int width;
      await tester.runAsync(() async {
        final image = await tester
            .renderObject<RenderRepaintBoundary>(find.byKey(_page))
            .toImage();
        width = image.width;
        bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        image.dispose();
      });
      Color at(Offset o) {
        final i = (o.dy.floor() * width + o.dx.floor()) * 4;
        return Color.fromARGB(
          255,
          bytes.getUint8(i),
          bytes.getUint8(i + 1),
          bytes.getUint8(i + 2),
        );
      }

      for (final text in [
        _inRow(0, agentWorkspace),
        _inRow(0, 'predefinita'),
        _inRow(2, gone),
        _inRow(2, ProjectRootsSection.missingText),
        find.textContaining('Qualunque cartella'),
      ]) {
        expect(text, findsOneWidget);
        final ink = tester
            .renderObject<RenderParagraph>(text)
            .text
            .style!
            .color!;
        final r = tester.getRect(text);
        final ground = at(Offset(r.left - 3, r.center.dy));
        final ratio = contrastRatio(Color.alphaBlend(ink, ground), ground);
        expect(
          ratio,
          greaterThanOrEqualTo(wcagAaRatio),
          reason:
              '${tester.widget<Text>(text).data}: ${ratio.toStringAsFixed(2)}:1',
        );
      }
    });
  }
}
