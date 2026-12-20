import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_hub_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/nullmotion_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  late Directory elsewhere;

  setUp(() {
    project = Directory.systemTemp.createTempSync('brand_hub');
    elsewhere = Directory.systemTemp.createTempSync('brand_hub_src');
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    elsewhere.deleteSync(recursive: true);
  });

  void touch(String rel) {
    File('${project.path}/.brainiac/$rel')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(const [0]);
  }

  String outside(String name, [List<int> bytes = const [4, 5]]) =>
      (File('${elsewhere.path}/$name')..writeAsBytesSync(bytes)).path;

  NullMotionService nm() => NullMotionService(
    repoPath: '${project.path}/no-repo',
    probe: (exe, args) async => null,
  );

  /// The scan is real file IO: let it finish outside the fake clock. Not
  /// pumpAndSettle: the loading bar keeps drawing until the scan lands.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 50; i++) {
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump();
  }

  Future<void> pump(
    WidgetTester tester, {
    ProjectIdentity? identity,
    BrandFilePick? pickFile,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: BrandHubPanel(
              projectPath: project.path,
              identity: identity,
              nullMotion: nm(),
              pickFile: pickFile,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  ProjectIdentity identityNamed() => ProjectIdentity.defaults(
    name: 'Palestra Pro',
    primary: BrandColor('#6366F1'),
  );

  testWidgets('with no brand files it says so, and offers no fake logo', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('Nessun logo'), findsOneWidget);
    expect(find.textContaining('Nessuna grafica'), findsOneWidget);
    expect(find.textContaining('Nessun file di font caricato'), findsOneWidget);
  });

  testWidgets('lists the logo, the variants, the graphics and the fonts, with '
      'the folder under each name', (tester) async {
    touch('identity/logo.png');
    touch('identity/logos/mono.svg');
    touch('identity/graphics/banner.webp');
    touch('identity/fonts/Inter.woff2');
    await pump(tester);

    expect(find.text('logo.png'), findsOneWidget);
    expect(find.text('mono.svg'), findsOneWidget);
    expect(find.text('banner.webp'), findsOneWidget);
    expect(find.text('Inter.woff2'), findsOneWidget);
    expect(find.text('identity/logos'), findsOneWidget);
    expect(find.text('PRINCIPALE'), findsOneWidget);
  });

  testWidgets('without an identity the site button is off', (tester) async {
    await pump(tester);
    final button = find.widgetWithText(FilledButton, 'Crea sito locale');
    expect(button, findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
  });

  testWidgets('with an identity, the site is written and its path shown', (
    tester,
  ) async {
    await pump(tester, identity: identityNamed());
    final site = find.widgetWithText(FilledButton, 'Crea sito locale');
    await tester.ensureVisible(site);
    await tester.tap(site);
    await settle(tester);
    expect(File('${project.path}/site/index.html').existsSync(), isTrue);
    expect(find.textContaining('site/index.html'), findsOneWidget);
  });

  testWidgets('a variant can be made the primary logo from its menu', (
    tester,
  ) async {
    touch('identity/logos/mono.png');
    await pump(tester);
    expect(find.text('PRINCIPALE'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('asset.menu.identity/logos/mono.png')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Imposta come logo principale'));
    await settle(tester);

    expect(
      File('${project.path}/.brainiac/identity/logo.png').existsSync(),
      isTrue,
    );
    expect(find.text('PRINCIPALE'), findsOneWidget);
  });

  testWidgets('delete asks first; «Elimina» removes the file', (tester) async {
    touch('identity/graphics/banner.webp');
    await pump(tester);

    await tester.tap(
      find.byKey(const ValueKey('asset.menu.identity/graphics/banner.webp')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elimina…'));
    await tester.pumpAndSettle();
    expect(find.text('Eliminare banner.webp?'), findsOneWidget);
    expect(
      File(
        '${project.path}/.brainiac/identity/graphics/banner.webp',
      ).existsSync(),
      isTrue,
      reason: 'nothing is removed before the answer',
    );

    await tester.tap(find.byKey(const ValueKey('brand.delete.confirm')));
    await settle(tester);
    expect(
      File(
        '${project.path}/.brainiac/identity/graphics/banner.webp',
      ).existsSync(),
      isFalse,
    );
    expect(find.textContaining('Eliminato banner.webp'), findsOneWidget);
  });

  testWidgets('«Aggiungi grafica» copies the picked file into the brand', (
    tester,
  ) async {
    final picked = outside('post.png');
    await pump(
      tester,
      pickFile: (kind) async {
        expect(kind, BrandAssetKind.graphic);
        return picked;
      },
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Aggiungi grafica'));
    await settle(tester);

    expect(
      File(
        '${project.path}/.brainiac/identity/graphics/post.png',
      ).readAsBytesSync(),
      [4, 5],
    );
    expect(find.text('post.png'), findsOneWidget);
    expect(
      find.textContaining('Aggiunto identity/graphics/post.png'),
      findsOneWidget,
    );
  });

  testWidgets('a cancelled pick changes nothing', (tester) async {
    await pump(tester, pickFile: (kind) async => null);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Aggiungi logo'));
    await settle(tester);
    expect(
      Directory('${project.path}/.brainiac/identity').existsSync(),
      isFalse,
    );
  });

  testWidgets('a refused file says why, in the note, and writes nothing', (
    tester,
  ) async {
    final wrong = outside('notes.txt');
    await pump(tester, pickFile: (kind) async => wrong);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Aggiungi grafica'));
    await settle(tester);
    expect(find.textContaining('Non riesco'), findsOneWidget);
    expect(
      Directory('${project.path}/.brainiac/identity').existsSync(),
      isFalse,
    );
  });

  testWidgets('a font role shows its family from the kit, and its source can '
      'be set to Google, the system, or an uploaded file', (tester) async {
    final kit = identityNamed().copyWith(
      fonts: const IdentityFonts(display: 'Inter'),
    );
    await pump(tester, identity: kit);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('role.row.display')),
        matching: find.textContaining('Titoli'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Inter'), findsWidgets);

    await tester.ensureVisible(find.byKey(const ValueKey('role.display')));
    await tester.tap(find.byKey(const ValueKey('role.display')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Google Fonts'));
    await settle(tester);

    final saved = File(
      '${project.path}/.brainiac/identity/fonts.json',
    ).readAsStringSync();
    expect(saved, contains('"source": "google"'));
    expect(saved, contains('"family": "Inter"'));
  });

  testWidgets('a font role can be set to the system font, and cleared', (
    tester,
  ) async {
    final kit = identityNamed().copyWith(
      fonts: const IdentityFonts(body: 'DejaVu Sans'),
    );
    await pump(tester, identity: kit);

    await tester.ensureVisible(find.byKey(const ValueKey('role.body')));
    await tester.tap(find.byKey(const ValueKey('role.body')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sistema'));
    await settle(tester);
    expect(
      File('${project.path}/.brainiac/identity/fonts.json').readAsStringSync(),
      contains('"source": "system"'),
    );

    await tester.ensureVisible(find.byKey(const ValueKey('role.body')));
    await tester.tap(find.byKey(const ValueKey('role.body')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Togli'));
    await settle(tester);
    expect(
      File('${project.path}/.brainiac/identity/fonts.json').readAsStringSync(),
      isNot(contains('"body"')),
    );
  });

  testWidgets('tapping a logo opens its detail, and «Imposta come logo '
      'principale» there makes it primary', (tester) async {
    touch('identity/logos/mono.png');
    await pump(tester);

    await tester.tap(find.text('mono.png'));
    await tester.pumpAndSettle();
    expect(find.text('identity/logos/mono.png'), findsWidgets);
    await tester.tap(find.text('Imposta come logo principale'));
    await settle(tester);

    expect(
      File('${project.path}/.brainiac/identity/logo.png').existsSync(),
      isTrue,
    );
    expect(find.text('PRINCIPALE'), findsOneWidget);
  });

  testWidgets('a raster file has a thumbnail in its row; an SVG has an icon', (
    tester,
  ) async {
    touch('identity/logos/mono.svg');
    touch('identity/graphics/banner.png');
    await pump(tester);
    expect(
      find.byKey(const ValueKey('asset.thumb.identity/graphics/banner.png')),
      findsOneWidget,
    );
    final svg = find.byKey(
      const ValueKey('asset.thumb.identity/logos/mono.svg'),
    );
    expect(svg, findsOneWidget);
    expect(
      find.descendant(of: svg, matching: find.byType(Image)),
      findsNothing,
      reason: 'an SVG is an icon: the image widget cannot draw it',
    );
  });

  testWidgets(
    'the hub reads the Kit\'s own identity folder, .brainiac/identity, '
    'so the primary logo it shows is the one the Kit uses',
    (tester) async {
      File('${project.path}/.brainiac/identity/logo.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const [0]);
      await pump(tester);
      expect(find.text('logo.png'), findsOneWidget);
      expect(find.text('PRINCIPALE'), findsOneWidget);
    },
  );

  testWidgets('a folder at identity/ outside .brainiac is not the brand: it is '
      'not read', (tester) async {
    File('${project.path}/identity/logo.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(const [0]);
    await pump(tester);
    expect(find.textContaining('Nessun logo'), findsOneWidget);
    expect(find.text('PRINCIPALE'), findsNothing);
  });

  testWidgets('a broken identity file is said in the hub, which still works', (
    tester,
  ) async {
    File('${project.path}/.brainiac/identity.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{x');
    await pump(tester);
    expect(find.textContaining('identity.json non si legge'), findsOneWidget);
    expect(find.textContaining('Nessun logo'), findsOneWidget);
  });

  testWidgets('a project with no identity yet is told where to make it', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('Nessuna identità salvata'), findsOneWidget);
    expect(find.byKey(const ValueKey('brand.identity.state')), findsOneWidget);
  });

  testWidgets('a .brainiac that is a link is refused, and said so', (
    tester,
  ) async {
    final elsewhere = Directory.systemTemp.createTempSync('brand_linked');
    addTearDown(() => elsewhere.deleteSync(recursive: true));
    Link('${project.path}/.brainiac').createSync(elsewhere.path);
    await pump(tester);
    expect(find.textContaining('collegamento simbolico'), findsOneWidget);
  });

  testWidgets('the NullMotion panel sits inside the hub', (tester) async {
    await pump(tester);
    expect(find.byType(NullMotionPanel), findsOneWidget);
  });

  testWidgets('the primary logo offers no «Sostituisci» in the hub: it changes '
      'from the identity editor, which keeps its record', (tester) async {
    File('${project.path}/.brainiac/identity/logo.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(const [1, 1]);
    await pump(tester);

    await tester.tap(find.text('logo.png'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('brandAsset.replace')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('brandAsset.close')));
    await tester.pumpAndSettle();

    expect(
      File('${project.path}/.brainiac/identity/logo.png').readAsBytesSync(),
      const [1, 1],
    );
  });

  testWidgets('«Sostituisci» on a variant asks first, then swaps the file and '
      'keeps the rest', (tester) async {
    touch('identity/logos/vecchio.png');
    await pump(tester, pickFile: (kind) async => outside('nuovo.png'));

    await tester.tap(find.text('vecchio.png'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('brandAsset.replace')));
    await tester.pumpAndSettle();
    expect(find.text('Sostituire vecchio.png?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brand.replace.confirm')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('Sostituito vecchio.png con nuovo.png'),
      ),
      findsOneWidget,
    );

    expect(
      File('${project.path}/.brainiac/identity/logos/vecchio.png').existsSync(),
      isFalse,
    );
    expect(
      File('${project.path}/.brainiac/identity/logos/nuovo.png').existsSync(),
      isTrue,
    );
  });

  testWidgets(
    'a replacement that fails says so where the eye and Orca find it',
    (tester) async {
      touch('identity/logos/vecchio.png');
      await pump(
        tester,
        pickFile: (kind) async => '${elsewhere.path}/manca.png',
      );

      await tester.tap(find.text('vecchio.png'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('brandAsset.replace')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('brand.replace.confirm')));
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('Non riesco'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('«Sostituisci» cancelled at the question changes nothing', (
    tester,
  ) async {
    touch('identity/logos/vecchio.png');
    await pump(tester, pickFile: (kind) async => outside('nuovo.png'));

    await tester.tap(find.text('vecchio.png'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('brandAsset.replace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('replace-cancel')));
    await settle(tester);

    expect(
      File('${project.path}/.brainiac/identity/logos/vecchio.png').existsSync(),
      isTrue,
    );
    expect(
      File('${project.path}/.brainiac/identity/logos/nuovo.png').existsSync(),
      isFalse,
    );
  });
}
