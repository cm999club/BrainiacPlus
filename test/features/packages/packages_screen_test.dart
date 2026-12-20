import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_launcher_panel.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
import 'package:brainiac_plus/features/packages/packages_screen.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Né apt né snap: qui conta l'intestazione, non l'elenco.
class _EmptyPackages extends PackageService {
  @override
  String? get unavailableReason => null;

  @override
  Future<List<PackageInfo>> listAptPackages() async => [];

  @override
  Future<List<PackageInfo>> listSnapPackages() async => [];
}

/// apt che non risponde mai: la rotella dei pacchetti gira per sempre.
class _HangingPackages extends PackageService {
  @override
  String? get unavailableReason => null;

  @override
  Future<List<PackageInfo>> listAptPackages() =>
      Completer<List<PackageInfo>>().future;

  @override
  Future<List<PackageInfo>> listSnapPackages() async => [];
}

/// Nessun `flatpak list` vero su questa macchina.
class _NoCraftApps extends CraftSuiteService {
  @override
  String? get unavailableReason => null;

  @override
  Future<Map<String, CraftInstall>> installed() async => const {};
}

/// I Roboto che Flutter porta con sé (`flutter precache`), o null. Il
/// carattere di prova di flutter_test, Ahem, fa ogni lettera larga quanto
/// il corpo: con lui «Package Manager» non entra in nessun telefono e una
/// misura di larghezze non dice niente.
List<File>? _robotoFiles() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return null;
  final files = [
    for (final weight in const ['Regular', 'Medium', 'Bold'])
      File('$root/bin/cache/artifacts/material_fonts/Roboto-$weight.ttf'),
  ];
  return files.every((f) => f.existsSync()) ? files : null;
}

final List<File>? _roboto = _robotoFiles();

/// Senza i Roboto di Flutter (FLUTTER_ROOT) le larghezze non sono vere: i
/// test si saltano invece di misurare Ahem.
final bool _skip = _roboto == null;

/// La schermata come nell'app: spinta sopra una pagina (c'è «Indietro» nel
/// grappolo di sinistra), non da sola come `home`. Da sola l'intestazione
/// ha 48 px in più e le misure mentono.
Future<void> _pumpPackages(
  WidgetTester tester, {
  Size size = const Size(800, 600),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        packageProvider.overrideWith(
          (ref) => PackageController(packageService: _EmptyPackages()),
        ),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        // Segnaposto, come nel test della sidebar: conta che la
        // navigazione parta, non cosa c'è dall'altra parte.
        routes: {
          '/': (_) => const Scaffold(body: Text('casa')),
          AppRoutes.packages: (_) => const PackagesScreen(),
          AppRoutes.craftApps: (_) =>
              const Scaffold(body: Text('pagina app creative')),
        },
        initialRoute: AppRoutes.packages,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Le righe in cui l'intestazione ha spezzato «Package Manager», una per
/// riga, come stringhe: «Package » e «Manager» se ha spezzato fra le
/// parole, «Packag» e «e » se a metà.
List<String> _titleLines(WidgetTester tester) {
  const title = 'Package Manager';
  final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
  final byTop = <double, StringBuffer>{};
  for (var i = 0; i < title.length; i++) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    if (boxes.isEmpty) continue;
    byTop.putIfAbsent(boxes.first.top, () => StringBuffer()).write(title[i]);
  }
  return [for (final line in byTop.values) line.toString()];
}

void main() {
  setUpAll(() async {
    final files = _roboto;
    if (files == null) return;
    final loader = FontLoader('Roboto');
    for (final file in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  testWidgets(
    'dall\'intestazione dei Pacchetti si arriva alle app creative: '
    'è la loro porta, perché nella sidebar a 722 px con i caratteri a '
    '1.15 una riga in più non entra',
    skip: _skip,
    (tester) async {
      await _pumpPackages(tester);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('App creative'));
      await tester.pumpAndSettle();

      expect(find.text('pagina app creative'), findsOneWidget);
    },
  );

  testWidgets('la quarta scheda «Craft» mostra gli aggiornamenti della '
      'suite al posto dell\'elenco, e la rotella di apt e snap non la copre', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageProvider.overrideWith(
            (ref) => PackageController(packageService: _HangingPackages()),
          ),
          craftSuiteServiceProvider.overrideWithValue(_NoCraftApps()),
        ],
        child: const MaterialApp(home: PackagesScreen()),
      ),
    );
    // Niente pumpAndSettle: la rotella di apt gira per sempre.
    await tester.pump();

    for (final tab in const [
      'Tutti',
      'Debian',
      'Snap',
      'Flatpak',
      'ArtCraft',
    ]) {
      expect(find.text(tab), findsOneWidget, reason: tab);
    }
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(CraftLauncherTab), findsNothing);

    await tester.tap(find.text('ArtCraft'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(CraftLauncherTab), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // Gli aggiornamenti li fa il Launcher: qui il suo pannello.
    expect(find.text('Controlla ora'), findsOneWidget);

    await tester.tap(find.text('Tutti'));
    await tester.pump();

    expect(find.byType(CraftLauncherTab), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('la ricerca resta su ogni scheda, anche ArtCraft, e lì filtra '
      'le app della suite', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageProvider.overrideWith(
            (ref) => PackageController(packageService: _EmptyPackages()),
          ),
          craftSuiteServiceProvider.overrideWithValue(_NoCraftApps()),
        ],
        child: const MaterialApp(home: PackagesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('packages-search'));
    expect(search, findsOneWidget);

    await tester.tap(find.text('ArtCraft'));
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
    expect(find.byKey(const ValueKey('craft-tile-photocraft')), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'vector');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('craft-tile-vectorcraft')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('craft-tile-photocraft')), findsNothing);
  });

  group('l\'intestazione sui telefoni, con i caratteri veri', () {
    // Le misure dell'intestazione senza la porta (Task 4): a 320 px con i
    // caratteri a 2.0 deborda già lei, quindi non è fra queste.
    for (final (width, scale) in const [
      (320.0, 1.0),
      (320.0, 1.15),
      (360.0, 1.0),
      (360.0, 1.15),
      (360.0, 1.5),
      (360.0, 2.0),
      (412.0, 1.0),
      (412.0, 1.15),
    ]) {
      testWidgets(
        'a $width px con i caratteri a $scale non deborda: la porta delle app '
        'creative non toglie posto al titolo',
        skip: _skip,
        (tester) async {
          await _pumpPackages(tester, size: Size(width, 800), textScale: scale);

          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final scale in const [1.0, 1.15]) {
      testWidgets(
        'a 412 px con i caratteri a $scale il titolo va a capo fra le parole, '
        'non a metà («Packag/e»)',
        skip: _skip,
        (tester) async {
          await _pumpPackages(
            tester,
            size: const Size(412, 800),
            textScale: scale,
          );

          expect(
            [for (final line in _titleLines(tester)) line.trim()],
            everyElement(isIn(const ['Package', 'Manager', 'Package Manager'])),
          );
        },
      );
    }

    testWidgets(
      'a 320 px la porta delle app creative si raggiunge ancora dal menu',
      skip: _skip,
      (tester) async {
        await _pumpPackages(tester, size: const Size(320, 800));

        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('App creative'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('pagina app creative'), findsOneWidget);
      },
    );
  });
}
