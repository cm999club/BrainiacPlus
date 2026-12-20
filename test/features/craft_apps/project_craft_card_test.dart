import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/providers/project_craft_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_card.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

import '../../support/find_tooltip.dart';

void main() {
  late Directory project;
  late FakeCraftSuiteService service;
  late List<String> enabled;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('craft_card_');
    service = FakeCraftSuiteService()
      ..installs = const {
        'photocraft': CraftInstall(version: '1.4.0', installation: 'user'),
        'vectorcraft': CraftInstall(version: '0.9.2', installation: 'user'),
      };
    enabled = [];
  });
  tearDown(() => project.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          craftSuiteServiceProvider.overrideWithValue(service),
          craftAgentEnablerProvider.overrideWithValue((id) async {
            enabled.add(id);
          }),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    // The card reads flatpak once, on its first frame.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  /// `.brainiac` as a FILE: craft.json cannot be written, even as root.
  void breakDisk() {
    final dir = Directory('${project.path}/.brainiac');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    File('${project.path}/.brainiac').writeAsStringSync('not a folder');
  }

  void link(List<String> apps) => const ProjectCraftLinkStore().write(
    project.path,
    ProjectCraftLink(apps: apps),
  );

  group('App creative card', () {
    testWidgets('empty: says what it is for, and offers «Aggiungi app»', (
      tester,
    ) async {
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      expect(find.text('App creative'), findsOneWidget);
      expect(
        find.text(
          'Nessuna app collegata. Le app ArtCraft aprono e modificano i file '
          'di questo progetto.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('craft.add')), findsOneWidget);
    });

    testWidgets('«Aggiungi app» propone prima le app per i file del '
        'progetto: un foglio Excel mette GridCraft in cima', (tester) async {
      File('${project.path}/conti.xlsx')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      await tester.tap(find.byKey(const ValueKey('craft.add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('craft.add.suggested')), findsOneWidget);
      expect(find.textContaining('apre 1 file'), findsOneWidget);
      final grid = tester.getTopLeft(
        find.byKey(const ValueKey('craft.add.gridcraft')),
      );
      final photo = tester.getTopLeft(
        find.byKey(const ValueKey('craft.add.photocraft')),
      );
      expect(grid.dy, lessThan(photo.dy));
    });

    testWidgets('«Aggiungi app» → PhotoCraft links it and turns on its '
        'server once', (tester) async {
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      await tester.tap(find.byKey(const ValueKey('craft.add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('craft.add.photocraft')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(const ProjectCraftLinkStore().read(project.path).apps, [
        'photocraft',
      ]);
      expect(enabled, ['photocraft']);
      expect(
        find.textContaining('PhotoCraft', findRichText: true),
        findsWidgets,
      );
    });

    testWidgets('«Aggiungi app» opens under the pill, at most '
        '$kCraftAddMenuMaxHeight px tall, with logo, name and purpose; the '
        'apps to install come last', (tester) async {
      // An app linked: the card reads flatpak, so «installed» is known.
      link(['gridcraft']);
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      final pill = tester.getRect(find.byKey(const ValueKey('craft.add')));
      await tester.tap(find.byKey(const ValueKey('craft.add')));
      await tester.pumpAndSettle();

      final photo = find.byKey(const ValueKey('craft.add.photocraft'));
      expect(tester.getRect(photo).top, greaterThanOrEqualTo(pill.bottom));
      final menu = find.ancestor(
        of: photo,
        matching: find.byType(SingleChildScrollView),
      );
      expect(
        tester.getSize(menu.first).height,
        lessThanOrEqualTo(kCraftAddMenuMaxHeight),
      );
      expect(find.text('Fotoritocco'), findsOneWidget);
      expect(find.text('Installa da Pacchetti'), findsWidgets);
      // Installed first, then a divider, then the ones to install.
      expect(find.byType(PopupMenuDivider), findsOneWidget);
      final film = find.byKey(const ValueKey('craft.add.filmcraft'));
      await tester.scrollUntilVisible(
        film,
        100,
        scrollable: find
            .descendant(of: menu.first, matching: find.byType(Scrollable))
            .first,
      );
      expect(tester.getRect(film).top, greaterThan(tester.getRect(photo).top));
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Aggiungi app» on a disk that refuses says so and adds no '
        'row', (tester) async {
      breakDisk();
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      await tester.tap(find.byKey(const ValueKey('craft.add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('craft.add.photocraft')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.text(kCraftLinkUnwritable), findsOneWidget);
      expect(find.byKey(const ValueKey('craft.open.photocraft')), findsNothing);
      expect(enabled, isEmpty);
    });

    testWidgets('a project file opens with its app\'s logo, «Apri in '
        'VectorCraft»', (tester) async {
      link(['vectorcraft']);
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      expect(find.text('logo.svg'), findsOneWidget);
      // Il logo della riga-file e quello della riga dell'app hanno lo stesso
      // suggerimento; ognuno ha la sua chiave.
      final fileOpen = find.byKey(
        ValueKey('craft.file.open.${project.path}/assets/logo.svg'),
      );
      expect(fileOpen, findsOneWidget);
      expect(findTooltip('Apri in VectorCraft'), findsNWidgets(2));
      await tester.tap(fileOpen);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(service.launches.single.app.id, 'vectorcraft');
      expect(service.launches.single.file, endsWith('assets/logo.svg'));
    });

    testWidgets('a linked app that is not installed says so, and cannot open', (
      tester,
    ) async {
      link(['gridcraft']);
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      expect(find.textContaining('non installata'), findsOneWidget);
      final open = tester.widget<TextButton>(
        find.byKey(const ValueKey('craft.open.gridcraft')),
      );
      expect(open.onPressed, isNull);
      expect(
        findTooltip('Installala da Pacchetti → App creative'),
        findsOneWidget,
      );
    });

    testWidgets('an id this version does not know shows as unknown', (
      tester,
    ) async {
      File('${project.path}/.brainiac/craft.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"schema":1,"apps":["futurecraft"]}');
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      expect(find.textContaining('app sconosciuta'), findsOneWidget);
    });

    testWidgets('a broken craft.json is no link, nothing crashes', (
      tester,
    ) async {
      File('${project.path}/.brainiac/craft.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"schema":1,"apps":"photocraft"}');
      await pump(tester, ProjectCraftCard(projectPath: project.path));
      expect(find.byKey(const ValueKey('craft.add')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('App creative panel', () {
    testWidgets('files grouped by app; «Togli dal progetto» unlinks', (
      tester,
    ) async {
      link(['photocraft', 'vectorcraft']);
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      File('${project.path}/exports/hero.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      expect(find.text('logo.svg'), findsOneWidget);
      expect(find.text('hero.png'), findsOneWidget);
      expect(findTooltip('Strumenti all\'agente'), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('craft.unlink.photocraft')));
      await tester.pumpAndSettle();
      expect(const ProjectCraftLinkStore().read(project.path).apps, [
        'vectorcraft',
      ]);
    });

    testWidgets('spuntare un file accende la barra «1 selezionato», '
        '«Deseleziona» la spegne', (tester) async {
      link(['vectorcraft']);
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);

      await tester.tap(
        find.byKey(
          ValueKey('craft.file.select.${project.path}/assets/logo.svg'),
        ),
      );
      await tester.pump();
      expect(find.text('1 selezionato'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('craft.selection.clear')));
      await tester.pump();
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);
    });

    testWidgets('ogni app è un gruppo che si chiude; la spunta del gruppo '
        'seleziona tutti i suoi file', (tester) async {
      link(['photocraft', 'vectorcraft']);
      for (final name in ['a.png', 'b.png']) {
        File('${project.path}/assets/$name')
          ..createSync(recursive: true)
          ..writeAsBytesSync([0]);
      }
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      expect(find.byType(ExpansionTile), findsNWidgets(2));
      final photoCount = find.byKey(
        const ValueKey('craft.group.count.photocraft'),
      );
      expect(
        find.descendant(of: photoCount, matching: find.text('2')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('craft.group.select.photocraft')),
      );
      await tester.pump();
      expect(find.text('2 selezionati'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('craft.group.select.vectorcraft')),
            )
            .value,
        isFalse,
      );

      // Una spunta tolta a mano: il gruppo va a metà (tristate).
      await tester.tap(
        find.byKey(ValueKey('craft.file.select.${project.path}/assets/a.png')),
      );
      await tester.pump();
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('craft.group.select.photocraft')),
            )
            .value,
        isNull,
      );

      // Chiuso, i file del gruppo non si vedono più.
      await tester.tap(find.text('PhotoCraft').last);
      await tester.pumpAndSettle();
      expect(find.text('a.png'), findsNothing);
      expect(find.text('logo.svg'), findsOneWidget);
    });

    testWidgets('un file spuntato sparito dal disco esce dalla selezione '
        'quando il pannello si ricostruisce', (tester) async {
      link(['vectorcraft', 'photocraft']);
      final logo = File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      final box = find.byKey(ValueKey('craft.file.select.${logo.path}'));
      await tester.tap(box);
      await tester.pump();
      expect(find.text('1 selezionato'), findsOneWidget);

      logo.deleteSync();
      // «Togli» di un'altra app cambia il collegamento e ricostruisce il
      // pannello: lì le spunte dei file spariti si tolgono.
      await tester.tap(find.byKey(const ValueKey('craft.unlink.photocraft')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);

      logo.writeAsStringSync('<svg/>');
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(box).value, isFalse);
    });
  });

  group('App creative card, selezione', () {
    testWidgets('nel rail la card ha le spunte e la barra', (tester) async {
      link(['vectorcraft']);
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      final box = find.byKey(
        ValueKey('craft.file.select.${project.path}/assets/logo.svg'),
      );

      await pump(tester, ProjectCraftCard(projectPath: project.path));
      expect(box, findsOneWidget);
      await tester.tap(box);
      await tester.pump();
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsOneWidget);
    });

    testWidgets('il pop-out (selectable: false) non ha spunte né barra; la '
        'riga del file resta', (tester) async {
      link(['vectorcraft']);
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');

      await pump(
        tester,
        ProjectCraftCard(projectPath: project.path, selectable: false),
      );
      expect(find.text('logo.svg'), findsOneWidget);
      expect(
        find.byKey(
          ValueKey('craft.file.select.${project.path}/assets/logo.svg'),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('craft.selection.bar')), findsNothing);
    });
  });

  group('App creative panel, disk that refuses', () {
    testWidgets('«Togli dal progetto» says so and the app stays', (
      tester,
    ) async {
      link(['photocraft']);
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      breakDisk();
      await tester.tap(find.byKey(const ValueKey('craft.unlink.photocraft')));
      await tester.pumpAndSettle();
      expect(find.text(kCraftLinkUnwritable), findsOneWidget);
      expect(
        find.byKey(const ValueKey('craft.unlink.photocraft')),
        findsOneWidget,
      );
    });
  });

  group('App creative panel, categorie', () {
    /// Tre file in due categorie (Immagini: svg e png; Documenti: pdf) e tre
    /// app collegate: le stesse tre, una per file.
    void seedMixed() {
      link(['photocraft', 'vectorcraft', 'pdfcraft']);
      File('${project.path}/assets/logo.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      File('${project.path}/exports/hero.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      File('${project.path}/exports/manuale.pdf')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
    }

    Finder chip(String name) => find.byKey(ValueKey('craft.filter.$name'));

    testWidgets('«Tutte» è il filtro di partenza: file e app di ogni '
        'categoria, il conto è quello dei file', (tester) async {
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      expect(find.text('logo.svg'), findsOneWidget);
      expect(find.text('hero.png'), findsOneWidget);
      expect(find.text('manuale.pdf'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('craft.unlink.pdfcraft')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chip('all'), matching: find.text('3')),
        findsOneWidget,
      );
    });

    testWidgets('una categoria vuota non ha chip: niente Video, niente 3D', (
      tester,
    ) async {
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      expect(chip('images'), findsOneWidget);
      expect(chip('documents'), findsOneWidget);
      expect(chip('videoAudio'), findsNothing);
      expect(chip('threeD'), findsNothing);
      expect(chip('design'), findsNothing);
      expect(chip('other'), findsNothing);
    });

    testWidgets('scegliere Immagini nasconde Documenti e le app di altre '
        'categorie', (tester) async {
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      await tester.tap(chip('images'));
      await tester.pumpAndSettle();
      expect(find.text('logo.svg'), findsOneWidget);
      expect(find.text('hero.png'), findsOneWidget);
      expect(find.text('manuale.pdf'), findsNothing);
      expect(find.byKey(const ValueKey('craft.group.documents')), findsNothing);
      expect(find.byKey(const ValueKey('craft.unlink.pdfcraft')), findsNothing);
      expect(
        find.byKey(const ValueKey('craft.unlink.photocraft')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('craft.unlink.vectorcraft')),
        findsOneWidget,
      );

      await tester.tap(chip('all'));
      await tester.pumpAndSettle();
      expect(find.text('manuale.pdf'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('craft.unlink.pdfcraft')),
        findsOneWidget,
      );
    });

    testWidgets('intestazioni e chip contano i file della loro categoria', (
      tester,
    ) async {
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      // Il conto della testata si legge dalla sua chiave: dentro la sezione
      // ogni app ha anche il conto del proprio gruppo, e il testo «1» (o «2»)
      // ricorre più volte.
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('craft.category.count.images')),
            )
            .data,
        '2',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('craft.category.count.documents')),
            )
            .data,
        '1',
      );
      expect(
        find.descendant(of: chip('images'), matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chip('documents'), matching: find.text('1')),
        findsOneWidget,
      );
    });

    testWidgets('dentro ogni categoria: le sue app e i gruppi dei suoi file, '
        'e nient\'altro; la barra di gruppo sta sopra le sezioni', (
      tester,
    ) async {
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      final images = find.byKey(const ValueKey('craft.group.images'));
      final documents = find.byKey(const ValueKey('craft.group.documents'));
      expect(
        find.descendant(
          of: images,
          matching: find.byKey(const ValueKey('craft.group.photocraft')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: images,
          matching: find.byKey(const ValueKey('craft.group.vectorcraft')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: images,
          matching: find.byKey(const ValueKey('craft.unlink.photocraft')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: images, matching: find.byType(ExpansionTile)),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: documents,
          matching: find.byKey(const ValueKey('craft.group.pdfcraft')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: documents,
          matching: find.byKey(const ValueKey('craft.unlink.pdfcraft')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: images,
          matching: find.byKey(const ValueKey('craft.group.pdfcraft')),
        ),
        findsNothing,
      );

      // La barra di gruppo non sta dentro una sezione: sta sopra tutte.
      await tester.tap(
        find.byKey(
          ValueKey('craft.file.select.${project.path}/assets/logo.svg'),
        ),
      );
      await tester.pump();
      final bar = find.byKey(const ValueKey('craft.selection.bar'));
      expect(bar, findsOneWidget);
      expect(tester.getTopLeft(bar).dy, lessThan(tester.getTopLeft(images).dy));
    });

    testWidgets('le righe-file tengono le chiavi di prima', (tester) async {
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      final logo = '${project.path}/assets/logo.svg';
      expect(find.byKey(ValueKey('craft.file.row.$logo')), findsOneWidget);
      expect(find.byKey(ValueKey('craft.file.select.$logo')), findsOneWidget);
      expect(find.byKey(ValueKey('craft.file.open.$logo')), findsOneWidget);
      expect(find.byKey(ValueKey('craft.file.menu.$logo')), findsOneWidget);
    });

    testWidgets('i filtri sono bottoni con etichetta in italiano', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      seedMixed();
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      expect(find.bySemanticsLabel('Tutte, 3 file'), findsOneWidget);
      expect(find.bySemanticsLabel('Immagini, 2 file'), findsOneWidget);
      expect(find.bySemanticsLabel('Documenti, 1 file'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Tutte, 3 file')),
        matchesSemantics(
          label: 'Tutte, 3 file',
          isButton: true,
          hasSelectedState: true,
          isSelected: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Immagini, 2 file')),
        matchesSemantics(
          label: 'Immagini, 2 file',
          isButton: true,
          hasSelectedState: true,
          isSelected: false,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('un filtro la cui categoria sparisce torna a «Tutte»', (
      tester,
    ) async {
      link(['cadcraft', 'photocraft']);
      File('${project.path}/exports/hero.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      await pump(tester, ProjectCraftPanel(projectPath: project.path));
      // Solo la app, senza file: la categoria 3D c'è lo stesso.
      await tester.tap(chip('threeD'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('craft.unlink.cadcraft')),
        findsOneWidget,
      );
      expect(find.text('hero.png'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('craft.unlink.cadcraft')));
      await tester.pumpAndSettle();
      expect(chip('threeD'), findsNothing);
      expect(find.text('hero.png'), findsOneWidget);
      expect(
        find.descendant(of: chip('all'), matching: find.text('1')),
        findsOneWidget,
      );
    });
  });

  group('craftFilesOf', () {
    test('assets and exports first, newest first, only Craft files', () {
      final old = File('${project.path}/assets/a.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg/>');
      old.setLastModifiedSync(DateTime(2020));
      File('${project.path}/exports/b.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      File('${project.path}/notes.unknownext').writeAsStringSync('x');
      File('${project.path}/node_modules/x/y.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      final files = craftFilesOf(project.path);
      expect(files.map((f) => f.path.split('/').last), ['b.png', 'a.svg']);
      expect(files.first.app, craftAppForFile('b.png'));
    });
  });
}
