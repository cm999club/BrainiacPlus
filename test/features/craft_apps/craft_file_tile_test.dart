import 'dart:io';

import 'package:brainiac_plus/core/platform/file_transfer.dart';
import 'package:brainiac_plus/features/craft_apps/craft_previews.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/providers/craft_selection_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_app_logo.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_file_tile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

const _files = MethodChannel('brainiac/files');

const _project = '/p';

/// I due file della riga esistono davvero (in una cartella temporanea): la
/// barra conta e copia solo quelli che ci sono.
late String _logo;
late String _hero;

CraftApp _app(String id) => craftAppById(id)!;

void main() {
  late Directory dir;
  late FakeCraftSuiteService service;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('craft_tile_');
    _logo = '${dir.path}/assets/logo.svg';
    _hero = '${dir.path}/exports/hero.pdf';
    File(_logo)
      ..createSync(recursive: true)
      ..writeAsStringSync('<svg/>');
    File(_hero)
      ..createSync(recursive: true)
      ..writeAsBytesSync([0]);
    service = FakeCraftSuiteService();
    container = ProviderContainer(
      overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
    );
  });

  tearDown(() {
    container.dispose();
    dir.deleteSync(recursive: true);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger
      ..setMockMethodCallHandler(_files, null)
      ..setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpRows(WidgetTester tester, List<Widget> rows) {
    return tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: rows,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Una barra e due righe, come nel pannello: un SVG (VectorCraft) e un
  /// PDF (PdfCraft, senza app installata: il logo resta spento).
  List<Widget> rows() => [
    const CraftSelectionBar(projectPath: _project),
    CraftFileTile(
      projectPath: _project,
      path: _logo,
      app: _app('vectorcraft'),
      onOpen: () {},
    ),
    CraftFileTile(
      projectPath: _project,
      path: _hero,
      app: _app('pdfcraft'),
      onOpen: null,
    ),
  ];

  Finder checkbox(String path) =>
      find.byKey(ValueKey('craft.file.select.$path'));

  group('«Apri con»: la barra propone l\'app giusta per i file spuntati', () {
    late String a;
    late String b;

    setUp(() {
      a = '${dir.path}/assets/a.png';
      b = '${dir.path}/assets/b.png';
      for (final path in [a, b]) {
        File(path)
          ..createSync(recursive: true)
          ..writeAsBytesSync([0]);
      }
    });

    void select(List<String> paths) => container
        .read(craftSelectionProvider(_project).notifier)
        .setAll(paths, true);

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    testWidgets('un file solo: un clic lo apre nella sua app', (tester) async {
      select([_logo]);
      await pumpRows(tester, rows());
      final tile = find.byKey(const ValueKey('craft.openWith.vectorcraft'));
      expect(tile, findsOneWidget);
      expect(find.text('Apri in VectorCraft'), findsOneWidget);
      await tester.tap(tile);
      await settle(tester);
      expect(service.launches.single.app.id, 'vectorcraft');
      expect(service.launches.single.files, [_logo]);
    });

    testWidgets('più file: «Insieme» li apre in una finestra sola', (
      tester,
    ) async {
      select([a, b]);
      await pumpRows(tester, rows());
      await tester.tap(find.byKey(const ValueKey('craft.openWith.photocraft')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('craft.openWith.photocraft.together')),
      );
      await settle(tester);
      expect(service.launches.single.files, [a, b]);
    });

    testWidgets('più file: «Separati» apre una finestra per file', (
      tester,
    ) async {
      select([a, b]);
      await pumpRows(tester, rows());
      await tester.tap(find.byKey(const ValueKey('craft.openWith.photocraft')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('craft.openWith.photocraft.separately')),
      );
      await settle(tester);
      expect([for (final l in service.launches) l.file], [a, b]);
    });

    testWidgets('tipi diversi: la consigliata è quella con più file, e «Apri '
        'tutto» manda ognuno alla sua app', (tester) async {
      select([_logo, a, b]);
      await pumpRows(tester, rows());
      expect(find.text('Consigliata · 2 file'), findsOneWidget);
      final x = tester.getTopLeft(
        find.byKey(const ValueKey('craft.openWith.photocraft')),
      );
      final y = tester.getTopLeft(
        find.byKey(const ValueKey('craft.openWith.vectorcraft')),
      );
      expect(x.dx < y.dx || x.dy < y.dy, isTrue);
      await tester.tap(find.byKey(const ValueKey('craft.selection.openAll')));
      await settle(tester);
      expect(
        {for (final l in service.launches) l.app.id: l.files},
        {
          'photocraft': [a, b],
          'vectorcraft': [_logo],
        },
      );
    });

    testWidgets('un\'app che manca resta visibile, spenta, col rimando a '
        'Pacchetti', (tester) async {
      service.installs = const {
        'vectorcraft': CraftInstall(version: '1.0.0', installation: 'user'),
      };
      await tester.runAsync(
        () => container.read(craftSuiteProvider.notifier).refresh(),
      );
      select([_hero]);
      await pumpRows(tester, rows());
      expect(find.text('Installa da Pacchetti'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('craft.openWith.pdfcraft')));
      await settle(tester);
      expect(service.launches, isEmpty);
    });
  });

  group('spunte e barra di gruppo', () {
    testWidgets('spuntare una riga la seleziona; con almeno una compare la '
        'barra; «Deseleziona» toglie tutto', (tester) async {
      await pumpRows(tester, rows());
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);

      await tester.tap(checkbox(_logo));
      await tester.pump();
      expect(container.read(craftSelectionProvider(_project)), {_logo});
      expect(find.text('1 selezionato'), findsOneWidget);
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('craft.selection.copyFiles')),
        FileTransfer.nativeHere ? findsOneWidget : findsNothing,
      );

      await tester.tap(checkbox(_hero));
      await tester.pump();
      expect(find.text('2 selezionati'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('craft.selection.clear')));
      await tester.pump();
      expect(container.read(craftSelectionProvider(_project)), isEmpty);
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);
    });

    testWidgets('togliere la spunta a una riga la lascia deselezionata', (
      tester,
    ) async {
      await pumpRows(tester, rows());
      await tester.tap(checkbox(_logo));
      await tester.pump();
      await tester.tap(checkbox(_logo));
      await tester.pump();
      expect(container.read(craftSelectionProvider(_project)), isEmpty);
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);
    });

    testWidgets('«Copia percorsi» scrive i percorsi a capo, nell\'ordine di '
        'selezione', (tester) async {
      final clipboard = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
      await pumpRows(tester, rows());
      await tester.tap(checkbox(_hero));
      await tester.pump();
      await tester.tap(checkbox(_logo));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('craft.selection.copyPaths')));
      await tester.pumpAndSettle();

      expect(clipboard, ['$_hero\n$_logo']);
      expect(find.text('Percorsi copiati'), findsOneWidget);
    });

    testWidgets('«Copia file» passa i file spuntati al runner Linux', (
      tester,
    ) async {
      final sent = <List<String>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_files, (call) async {
            if (call.method == 'copyFileUris') {
              sent.add(
                ((call.arguments as Map)['paths'] as List).cast<String>(),
              );
            }
            return true;
          });
      await pumpRows(tester, rows());
      await tester.tap(checkbox(_logo));
      await tester.pump();
      await tester.tap(checkbox(_hero));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('craft.selection.copyFiles')));
      await tester.pumpAndSettle();

      expect(sent, [
        [_logo, _hero],
      ]);
      expect(find.text('File copiati negli appunti'), findsOneWidget);
    }, skip: !FileTransfer.nativeHere);

    testWidgets(
      'due progetti, due selezioni: spuntare in uno non tocca l\'altro',
      (tester) async {
        await pumpRows(tester, rows());
        await tester.tap(checkbox(_logo));
        await tester.pump();
        expect(container.read(craftSelectionProvider(_project)), {_logo});
        expect(container.read(craftSelectionProvider('/altro')), isEmpty);
      },
    );
  });

  group('il logo che apre l\'app', () {
    testWidgets('ha il suggerimento «Apri in <App>» e apre al clic', (
      tester,
    ) async {
      var opened = 0;
      await pumpRows(tester, [
        craftOpenAppButton(
          app: _app('photocraft'),
          key: const ValueKey('craft.open.photocraft'),
          onPressed: () => opened++,
        ),
      ]);
      expect(findTooltip('Apri in PhotoCraft'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('craft.open.photocraft')));
      await tester.pump();
      expect(opened, 1);
    });

    testWidgets('spento: il logo resta e il suggerimento dice perché', (
      tester,
    ) async {
      await pumpRows(tester, [
        craftOpenAppButton(
          app: _app('gridcraft'),
          key: const ValueKey('craft.open.gridcraft'),
          onPressed: null,
          tooltip: 'Installala da Pacchetti → App creative',
        ),
      ]);
      expect(
        findTooltip('Installala da Pacchetti → App creative'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('craft.open.gridcraft')),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.text('G'),
        findsOneWidget,
        reason: 'l\'iniziale, senza icona',
      );
    });

    testWidgets('senza icona sul disco la tessera ha l\'iniziale dell\'app', (
      tester,
    ) async {
      await pumpRows(tester, [CraftAppLogo(app: _app('deckcraft'), size: 40)]);
      expect(find.text('D'), findsOneWidget);
    });
  });

  group('la miniatura', () {
    testWidgets('un\'immagine si decodifica a 96 px di larghezza', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('craft_thumb_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final png = File('${dir.path}/foto.png')..writeAsBytesSync([0]);
      await pumpRows(tester, [
        CraftFileThumb(path: png.path, app: _app('photocraft')),
      ]);
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<ResizeImage>());
      expect((image.image as ResizeImage).width, 96);
    });

    testWidgets('un file che non è né immagine né video ha la tessera '
        'dell\'app', (tester) async {
      await pumpRows(tester, [
        CraftFileThumb(path: _logo, app: _app('vectorcraft')),
      ]);
      expect(find.byType(Image), findsNothing);
      expect(
        find.descendant(
          of: find.byType(CraftFileThumb),
          matching: find.text('V'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('un\'immagine oltre 30 MB non si legge: la tessera dell\'app', (
      tester,
    ) async {
      final big = File('${dir.path}/enorme.png');
      final raf = big.openSync(mode: FileMode.write);
      raf.truncateSync(kPreviewMaxImageBytes + 1);
      raf.closeSync();
      await pumpRows(tester, [
        CraftFileThumb(path: big.path, app: _app('vectorcraft')),
      ]);
      expect(find.byType(Image), findsNothing);
      expect(
        find.descendant(
          of: find.byType(CraftFileThumb),
          matching: find.text('V'),
        ),
        findsOneWidget,
      );
    });
  });

  group('il video, con un fotogramma finto', () {
    testWidgets('senza fotogramma (ffmpeg mancante) ha la tessera dell\'app', (
      tester,
    ) async {
      await pumpRows(tester, [
        CraftFileThumb(
          path: '${dir.path}/clip.mp4',
          app: _app('filmcraft'),
          frameOf: (_) async => null,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(
        find.descendant(
          of: find.byType(CraftFileThumb),
          matching: find.text('F'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('con un fotogramma lo mostra come immagine', (tester) async {
      final frame = File('${dir.path}/frame.png')..writeAsBytesSync([0]);
      await pumpRows(tester, [
        CraftFileThumb(
          path: '${dir.path}/clip.mp4',
          app: _app('filmcraft'),
          frameOf: (_) async => frame.path,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
    });

    test('il ramo video è quello che il tipo dice, senza toccare il disco', () {
      expect(previewKindFor('${dir.path}/clip.mp4'), CraftPreviewKind.video);
    });
  });

  group('la barra conta e copia solo i file che ci sono', () {
    testWidgets('un file sparito non entra nel conteggio', (tester) async {
      await pumpRows(tester, rows());
      final ghost = '${dir.path}/assets/sparito.svg';
      container.read(craftSelectionProvider(_project).notifier)
        ..setSelected(_logo, true)
        ..setSelected(ghost, true);
      await tester.pump();
      expect(find.text('1 selezionato'), findsOneWidget);
      expect(find.text('2 selezionati'), findsNothing);
    });

    testWidgets('«Copia percorsi» scrive solo i percorsi esistenti', (
      tester,
    ) async {
      final clipboard = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
      await pumpRows(tester, rows());
      final ghost = '${dir.path}/assets/sparito.svg';
      container.read(craftSelectionProvider(_project).notifier)
        ..setSelected(ghost, true)
        ..setSelected(_logo, true);
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('craft.selection.copyPaths')));
      await tester.pumpAndSettle();

      expect(clipboard, [_logo]);
      expect(find.text('Percorsi copiati'), findsOneWidget);
    });
  });

  group('la riga senza spunta (pop-out della card)', () {
    testWidgets('niente checkbox, la riga resta con miniatura e nome', (
      tester,
    ) async {
      await pumpRows(tester, [
        CraftFileTile(
          projectPath: _project,
          path: _logo,
          app: _app('vectorcraft'),
          onOpen: () {},
          selectable: false,
        ),
      ]);
      expect(find.byKey(ValueKey('craft.file.select.$_logo')), findsNothing);
      expect(find.text('logo.svg'), findsOneWidget);
    });
  });
}
