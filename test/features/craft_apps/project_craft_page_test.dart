import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/providers/project_craft_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

void main() {
  late Directory project;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('craft_page_');
    File('${project.path}/conti.xlsx').writeAsBytesSync([0]);
  });
  tearDown(() => project.deleteSync(recursive: true));

  List<String> linked() =>
      const ProjectCraftLinkStore().read(project.path).apps;

  Future<void> settle(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
  }

  Future<void> pump(WidgetTester t, {double width = 560}) async {
    t.view.physicalSize = Size(width, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          craftSuiteServiceProvider.overrideWithValue(
            FakeCraftSuiteService()
              ..installs = const {
                'gridcraft': CraftInstall(
                  version: '1.1.0',
                  installation: 'user',
                ),
              },
          ),
          craftAgentEnablerProvider.overrideWithValue((_) async {}),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProjectCraftPage(projectPath: project.path)),
        ),
      ),
    );
    await settle(t);
  }

  testWidgets('the app for the files already there is one click away, and a '
      'removed one comes back', (t) async {
    await pump(t);
    expect(find.text('Nessuna app collegata'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('craft.suggest.gridcraft')));
    await settle(t);
    expect(linked(), ['gridcraft']);
    expect(find.byKey(const ValueKey('craft.suggest.gridcraft')), findsNothing);

    await t.tap(find.byKey(const ValueKey('craft.unlink.gridcraft')));
    await settle(t);
    expect(linked(), isEmpty);
    expect(find.text('GridCraft tolta dal progetto'), findsOneWidget);
    await t.tap(find.text('Ripristina'));
    await settle(t);
    expect(linked(), ['gridcraft']);
  });

  testWidgets('«Aggiungi app» opens its menu from the glass button', (t) async {
    await pump(t, width: 320);
    await t.tap(find.byKey(const ValueKey('craft.add')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('craft.add.gridcraft')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
