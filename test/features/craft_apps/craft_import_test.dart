import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_import.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/providers/craft_import_provider.dart';
import 'package:brainiac_plus/features/craft_apps/providers/craft_selection_provider.dart';
import 'package:brainiac_plus/features/craft_apps/providers/project_craft_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

void main() {
  late Directory project;
  late Directory outside;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('craft_import_project_');
    outside = Directory.systemTemp.createTempSync('craft_import_src_');
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    outside.deleteSync(recursive: true);
  });

  String src(String name, [String body = 'x']) {
    final f = File(p.join(outside.path, name))
      ..createSync(recursive: true)
      ..writeAsStringSync(body);
    return f.path;
  }

  group('planCraftImport', () {
    test('each file goes to assets/<app>/; what no app opens stays out', () {
      final plan = planCraftImport(project.path, [
        src('hero.png'),
        src('logo.svg'),
        src('notes.xyz'),
      ]);
      expect(
        [for (final s in plan.steps) s.app.id],
        ['photocraft', 'vectorcraft'],
      );
      expect(
        plan.steps.first.dest,
        p.join(project.path, 'assets', 'photocraft', 'hero.png'),
      );
      expect(plan.unsupported.single, endsWith('notes.xyz'));
    });

    test('a taken name becomes «name (2).ext», also within one import', () {
      File(p.join(project.path, 'assets', 'photocraft', 'hero.png'))
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      final a = src('a/hero.png');
      final b = src('b/hero.png');
      final plan = planCraftImport(project.path, [a, b]);
      expect(
        [for (final s in plan.steps) p.basename(s.dest)],
        ['hero (2).png', 'hero (3).png'],
      );
    });
  });

  test('runCraftImport copies, never overwrites, and sums up', () async {
    final existing = File(
      p.join(project.path, 'assets', 'photocraft', 'hero.png'),
    )..createSync(recursive: true);
    existing.writeAsStringSync('old');
    final result = await runCraftImport(
      planCraftImport(project.path, [src('hero.png', 'new'), src('x.xyz')]),
    );
    expect(existing.readAsStringSync(), 'old');
    expect(File(result.copied.single).readAsStringSync(), 'new');
    expect(result.summary, '1 file importato · 1 non è di un\'app ArtCraft');
  });

  testWidgets('«Importa asset» brings several files in, already selected', (
    tester,
  ) async {
    const ProjectCraftLinkStore().write(
      project.path,
      const ProjectCraftLink(apps: ['photocraft']),
    );
    final picked = [src('one.png'), src('two.png'), src('three.svg')];
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        craftSuiteServiceProvider.overrideWithValue(FakeCraftSuiteService()),
        craftAgentEnablerProvider.overrideWithValue((id) async {}),
        craftAssetPickerProvider.overrideWithValue(() async => picked),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ProjectCraftPanel(projectPath: project.path),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('craft.import')));
    await tester.pump();
    // The copies are real file I/O: let them finish outside the fake clock.
    for (
      var i = 0;
      i < 100 && find.text('Importo…').evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text('3 file importati'), findsOneWidget);
    expect(find.text('one.png'), findsOneWidget);
    expect(find.text('three.svg'), findsOneWidget);
    expect(container.read(craftSelectionProvider(project.path)), hasLength(3));
    expect(find.text('3 selezionati'), findsOneWidget);
    expect(
      File(
        p.join(project.path, 'assets', 'vectorcraft', 'three.svg'),
      ).existsSync(),
      isTrue,
    );
  });
}
