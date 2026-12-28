import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_use_section.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_identity_panel.dart';
import 'package:brainiac_plus/features/dashboard/models/workspace_layout.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_hub_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/project_brand_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/delete_temp_folder.dart';

// The Brand page (2026-12-28): seven sections, edits that save by
// themselves, one «Applica».

void main() {
  late Directory project;

  setUp(() => project = Directory.systemTemp.createTempSync('brand_panel'));
  tearDown(() => deleteTempFolder(project));

  void saveIdentity() => expect(
    const ProjectIdentityStore().save(
      project.path,
      ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor('#6366F1'),
      ),
    ),
    isTrue,
  );

  late ValueNotifier<BrandSection> section;
  setUp(() => section = ValueNotifier(BrandSection.overview));
  tearDown(() => section.dispose());

  late ProviderContainer container;
  late ValueNotifier<bool> dirty;

  Future<void> pump(
    WidgetTester tester, {
    double width = 500,
    VoidCallback? onApply,
    VoidCallback? onAsked,
    BrandFilePick? pickFile,
    BrandZipPick? pickZip,
  }) async {
    tester.view.physicalSize = Size(width, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dirty = ValueNotifier(false);
    addTearDown(dirty.dispose);
    container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: ProjectBrandPanel(
              projectPath: project.path,
              section: section,
              dirty: dirty,
              onApply: onApply ?? () {},
              onAsked: onAsked,
              pickFile: pickFile,
              pickZip: pickZip,
              nullMotion: NullMotionService(
                repoPath: '${project.path}/no-repo',
                probe: (exe, args) async => null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> show(WidgetTester tester, BrandSection to) async {
    await tester.tap(find.byKey(ValueKey('brand.section.${to.name}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  ProjectIdentity? onDisk() => const ProjectIdentityStore().load(project.path);

  /// Real file work, then the frames that show it.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// A 600×600 PNG of one colour.
  Future<List<int>> png(WidgetTester tester, Color color) async =>
      (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(color, BlendMode.src);
        final image = await recorder.endRecording().toImage(600, 600);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      }))!;

  void put(String rel, List<int> bytes) =>
      File('${project.path}/.brainiac/$rel')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);

  testWidgets('a project with no brand is invited to make one, and the first '
      'edit saves it', (tester) async {
    await pump(tester);
    expect(find.text('Questo progetto non ha ancora un brand'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brand.create')));
    await tester.pump();
    expect(section.value, BrandSection.name);
    expect(onDisk(), isNull, reason: 'looking writes nothing');

    await tester.enterText(find.byKey(const Key('identity-name')), 'Aurora');
    await tester.pump(ProjectIdentityPanel.autosaveDelay);
    await settle(tester);
    expect(onDisk()?.name, 'Aurora');
    expect(find.text('Tutto salvato'), findsOneWidget);
  });

  testWidgets('the overview says what to do next and leads there', (
    tester,
  ) async {
    saveIdentity();
    await pump(tester);
    expect(find.byKey(const ValueKey('brand.hero')), findsOneWidget);
    expect(find.text('Aggiungi il logo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brand.next')));
    await tester.pump();
    expect(section.value, BrandSection.logo);
    expect(find.byKey(const Key('identity-pick-logo')), findsOneWidget);
  });

  testWidgets('every section opens, narrow and wide, with one «Applica»', (
    tester,
  ) async {
    saveIdentity();
    for (final width in [360.0, 500.0, 900.0, 1300.0]) {
      await pump(tester, width: width);
      for (final s in BrandSection.values) {
        await show(tester, s);
        expect(tester.takeException(), isNull, reason: '$s at $width');
        expect(
          find.byKey(const Key('identity-apply')).evaluate().length +
              find
                  .byKey(const ValueKey('brand.use.apply.go'))
                  .evaluate()
                  .length,
          1,
          reason: '$s at $width',
        );
      }
      section.value = BrandSection.overview;
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an edit saves by itself, and «Annulla» takes it back', (
    tester,
  ) async {
    saveIdentity();
    await pump(tester);
    await show(tester, BrandSection.name);
    expect(find.byKey(const ValueKey('brand.undo')), findsNothing);
    await tester.enterText(find.byKey(const Key('identity-tagline')), 'Vai');
    await tester.pump();
    expect(find.text('Salvo…'), findsOneWidget);
    expect(dirty.value, isFalse, reason: 'it saves without being asked');
    await tester.pump(ProjectIdentityPanel.autosaveDelay);
    await settle(tester);
    expect(onDisk()?.tagline, 'Vai');

    await tester.tap(find.byKey(const ValueKey('brand.undo')));
    await settle(tester);
    expect(onDisk()?.tagline, '');
    expect(find.byKey(const ValueKey('brand.undo')), findsNothing);
  });

  testWidgets('a name left empty is not saved, and closing would lose it', (
    tester,
  ) async {
    saveIdentity();
    await pump(tester);
    await show(tester, BrandSection.name);
    await tester.enterText(find.byKey(const Key('identity-name')), '');
    await tester.pump(ProjectIdentityPanel.autosaveDelay * 2);
    await settle(tester);
    expect(onDisk()?.name, 'Palestra Pro');
    expect(dirty.value, isTrue);
    expect(find.text('Da salvare'), findsOneWidget);
  });

  testWidgets('an edit made right before closing is saved', (tester) async {
    saveIdentity();
    await pump(tester);
    await show(tester, BrandSection.name);
    await tester.enterText(find.byKey(const Key('identity-name')), 'Aurora');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(onDisk()?.name, 'Aurora');
  });

  testWidgets('an edit survives a look at another section', (tester) async {
    saveIdentity();
    await pump(tester);
    await show(tester, BrandSection.name);
    await tester.enterText(find.byKey(const Key('identity-name')), 'Max');
    await tester.pump();
    await show(tester, BrandSection.graphics);
    await show(tester, BrandSection.name);
    expect(find.widgetWithText(TextField, 'Max'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('a variant made primary becomes the logo of the identity, and '
      'the one before stays among the variants', (tester) async {
    saveIdentity();
    final first = await png(tester, Colors.red);
    final second = await png(tester, Colors.blue);
    final picked = File('${project.path}/primo.png')..writeAsBytesSync(first);
    put('identity/logos/secondo.png', second);
    await pump(tester);
    await tester.runAsync(
      () => container
          .read(projectIdentityServiceProvider)
          .saveLogo(
            project.path,
            picked.readAsBytesSync(),
            fileName: 'primo.png',
          ),
    );
    container.read(projectIdentityProvider(project.path).notifier).reload();
    await tester.pump();
    await show(tester, BrandSection.logo);

    await tester.tap(
      find.byKey(const ValueKey('asset.menu.identity/logos/secondo.png')),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Imposta come logo principale'));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);

    final logo = File('${project.path}/.brainiac/identity/logo.png');
    expect(logo.readAsBytesSync(), second);
    expect(onDisk()?.logo?.png, 'identity/logo.png');
    expect(
      File(
        '${project.path}/.brainiac/identity/logos/logo.png',
      ).readAsBytesSync(),
      first,
    );
  });

  testWidgets('a pairing fills the three fonts', (tester) async {
    saveIdentity();
    await pump(tester);
    await show(tester, BrandSection.fonts);
    await tester.tap(find.byKey(const ValueKey('brand.pairing.elegant')));
    await tester.pump(ProjectIdentityPanel.autosaveDelay);
    await settle(tester);
    expect(onDisk()?.fonts.display, 'Playfair Display');
    expect(onDisk()?.fonts.body, 'Lora');
    expect(onDisk()?.fonts.mono, 'DM Mono');
  });

  testWidgets('the graphics filter by shape', (tester) async {
    saveIdentity();
    List<int> svg(int w, int h) =>
        '<svg xmlns="http://www.w3.org/2000/svg" width="$w" height="$h"/>'
            .codeUnits;
    put('identity/graphics/quadrata.svg', svg(100, 100));
    put('identity/graphics/storia.svg', svg(90, 160));
    await pump(tester);
    await show(tester, BrandSection.graphics);
    Finder thumb(String n) =>
        find.byKey(ValueKey('asset.thumb.identity/graphics/$n'));
    expect(thumb('storia.svg'), findsOneWidget);
    expect(find.byKey(const ValueKey('brand.shape.landscape')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('brand.shape.square')));
    await tester.pump();
    expect(thumb('quadrata.svg'), findsOneWidget);
    expect(thumb('storia.svg'), findsNothing);
  });

  testWidgets('the brand goes in a ZIP where the user says', (tester) async {
    saveIdentity();
    String? offered;
    final out = '${project.path}/uscita.zip';
    await pump(
      tester,
      pickZip: (name) async {
        offered = name;
        return out;
      },
    );
    await show(tester, BrandSection.use);
    await tester.tap(find.byKey(const ValueKey('brand.zip')));
    await settle(tester);
    expect(offered, 'palestra-pro-brand.zip');
    expect(File(out).readAsBytesSync().take(2), 'PK'.codeUnits);
    expect(find.textContaining('Salvato in'), findsOneWidget);
  });

  testWidgets('«Chiedi» writes in the chat and sends nothing', (tester) async {
    saveIdentity();
    var asked = 0;
    await pump(tester, onAsked: () => asked++);
    await show(tester, BrandSection.name);
    await tester.tap(find.byKey(const ValueKey('brand.ask.tagline')));
    await tester.pump();
    expect(container.read(composerPrefillProvider), contains('Palestra Pro'));
    expect(asked, 1);
  });

  testWidgets('«Applica» with an edit still to save saves it first', (
    tester,
  ) async {
    saveIdentity();
    String? applied;
    await pump(tester, onApply: () => applied = onDisk()?.name);
    await show(tester, BrandSection.name);
    await tester.enterText(find.byKey(const Key('identity-name')), 'Aurora');
    await tester.pump();
    await tester.tap(find.byKey(const Key('identity-apply')));
    await settle(tester);
    expect(applied, 'Aurora');
  });

  testWidgets('the page turns the section, and learns the one it is on', (
    tester,
  ) async {
    saveIdentity();
    await pump(tester);
    section.value = BrandSection.logo;
    await tester.pump();
    expect(find.byType(BrandHubPanel), findsOneWidget);
    await show(tester, BrandSection.colors);
    expect(section.value, BrandSection.colors);
  });

  testWidgets('without an identity the site says why and leads to the name', (
    tester,
  ) async {
    await pump(tester);
    await show(tester, BrandSection.use);
    expect(find.byKey(const ValueKey('brand.identity.state')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brand.identity.show')));
    await tester.pump();
    expect(find.byKey(const Key('identity-name')), findsOneWidget);
  });

  testWidgets('an identity file that does not read says why, and is never '
      'written over by itself', (tester) async {
    final file = File('${project.path}/.brainiac/identity.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{ non è json');
    await pump(tester);
    await show(tester, BrandSection.use);
    expect(find.textContaining('identity.json non si legge'), findsOneWidget);
    await show(tester, BrandSection.name);
    await tester.enterText(find.byKey(const Key('identity-name')), 'Aurora');
    await tester.pump(ProjectIdentityPanel.autosaveDelay * 2);
    expect(file.readAsStringSync(), '{ non è json');
    expect(dirty.value, isTrue);
    expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
  });

  group('a saved layout with the old «Hub del brand»', () {
    test('its window is the Brand panel\'s, where it was', () {
      final layout = WorkspaceLayout.fromJson({
        'floating': {
          'brand': {'x': 10, 'y': 20, 'w': 300, 'h': 400},
        },
        'closed': ['brand'],
      });
      expect(layout.floating.keys, ['identity']);
      expect(layout.floating['identity']?.toJson(), {
        'x': 10.0,
        'y': 20.0,
        'w': 300.0,
        'h': 400.0,
      });
      expect(layout.closed, isEmpty);
    });

    test('a Brand window already there keeps its place', () {
      final layout = WorkspaceLayout.fromJson({
        'floating': {
          'identity': {'x': 1, 'y': 2, 'w': 300, 'h': 400},
          'brand': {'x': 10, 'y': 20, 'w': 300, 'h': 400},
        },
      });
      expect(layout.floating.keys, ['identity']);
      expect(layout.floating['identity']?.toJson()['x'], 1.0);
    });
  });
}
