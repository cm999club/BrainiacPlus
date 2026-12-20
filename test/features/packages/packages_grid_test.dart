import 'dart:async';

import 'package:brainiac_plus/core/platform/package_app_index.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/widgets/app_icon_image.dart';
import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
import 'package:brainiac_plus/features/packages/packages_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Packages extends PackageService {
  @override
  String? get unavailableReason => null;

  @override
  Future<List<PackageInfo>> listAptPackages() async => [
    PackageInfo(name: 'gimp', version: '3.0', isInstalled: true, source: 'apt'),
    PackageInfo(
      name: 'libfoo1',
      version: '1',
      isInstalled: true,
      source: 'apt',
    ),
  ];

  @override
  Future<List<PackageInfo>> listSnapPackages() async => [];
}

class _Index extends PackageAppIndex {
  const _Index() : super(const {});
  @override
  PackageAppMeta? of(String source, String name) => name == 'gimp'
      ? const PackageAppMeta(
          title: 'GNU Image Manipulation Program',
          iconPath: '/usr/share/icons/hicolor/256x256/apps/gimp.png',
          isApp: true,
        )
      : null;
}

class _Craft extends CraftSuiteService {
  _Craft({this.fail = false});
  final bool fail;
  int launches = 0;
  final gate = <Completer<CraftLaunchResult>>[];

  @override
  String? get unavailableReason => null;
  @override
  Future<Map<String, CraftInstall>> installed() async {
    if (fail) throw const CraftSuiteException('flatpak giù');
    return const {
      'photocraft': CraftInstall(version: '0.23.1', installation: 'user'),
    };
  }

  @override
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    List<String> files = const [],
    Map<String, CraftInstall>? installed,
  }) {
    launches++;
    final c = Completer<CraftLaunchResult>();
    gate.add(c);
    return c.future;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpPackages(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageProvider.overrideWith(
            (ref) => PackageController(
              packageService: _Packages(),
              listFlatpak: () async => parseFlatpakPackages(
                'md.obsidian.Obsidian\tObsidian\t1.14.4\tuser\tNotes\n',
              ),
              buildIndex: () async => const _Index(),
            ),
          ),
          craftSuiteServiceProvider.overrideWithValue(_Craft()),
        ],
        child: const MaterialApp(home: PackagesScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a grid of apps with their real icons and names', (tester) async {
    await pumpPackages(tester);
    expect(find.byKey(const ValueKey('packages-grid')), findsOneWidget);
    expect(find.text('GNU Image Manipulation Program'), findsOneWidget);
    expect(find.text('Obsidian'), findsOneWidget);
    // Libraries stay out while «Solo app» is on.
    expect(find.text('libfoo1'), findsNothing);
    final icon = tester.widget<AppIconImage>(
      find.descendant(
        of: find.byKey(const ValueKey('package-apt-gimp')),
        matching: find.byType(AppIconImage),
      ),
    );
    expect(icon.path, '/usr/share/icons/hicolor/256x256/apps/gimp.png');
  });

  testWidgets('list view, and «Solo app» off shows everything', (tester) async {
    await pumpPackages(tester);
    await tester.tap(find.byKey(const ValueKey('apps-view-list')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('packages-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('packages-grid')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('packages-apps-only')));
    await tester.pumpAndSettle();
    expect(find.text('libfoo1'), findsOneWidget);
  });

  testWidgets('the Flatpak tab and the search', (tester) async {
    await pumpPackages(tester);
    await tester.tap(find.byKey(const ValueKey('packages-tab-flatpak')));
    await tester.pumpAndSettle();
    expect(find.text('Obsidian'), findsOneWidget);
    expect(find.text('GNU Image Manipulation Program'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('packages-tab-all')));
    await tester.enterText(find.byType(TextField).first, 'gnu image');
    await tester.pumpAndSettle();
    expect(find.text('GNU Image Manipulation Program'), findsOneWidget);
    expect(find.text('Obsidian'), findsNothing);
  });

  group('ArtCraft page', () {
    Future<void> pumpCraft(WidgetTester tester, {_Craft? craft}) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            craftSuiteServiceProvider.overrideWithValue(craft ?? _Craft()),
          ],
          child: const MaterialApp(home: CraftAppsScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the search narrows the cards', (tester) async {
      await pumpCraft(tester);
      expect(
        find.byKey(const ValueKey('craft-card-gridcraft')),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('craft-search')),
          matching: find.byType(TextField),
        ),
        'fogli',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('craft-card-gridcraft')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('craft-card-photocraft')), findsNothing);
    });

    testWidgets('the list view: one row per app, installed first', (
      tester,
    ) async {
      await pumpCraft(tester);
      await tester.tap(find.byKey(const ValueKey('apps-view-list')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('craft-card-photocraft')), findsNothing);
      final photo = tester.getTopLeft(
        find.byKey(const ValueKey('craft-tile-photocraft')),
      );
      final grid = tester.getTopLeft(
        find.byKey(const ValueKey('craft-tile-gridcraft')),
      );
      expect(photo.dy, lessThan(grid.dy));
      expect(craftSuite.length, 12);
    });

    testWidgets('a list row keeps the agent switch and one launch at a time', (
      tester,
    ) async {
      final craft = _Craft();
      await pumpCraft(tester, craft: craft);
      await tester.tap(find.byKey(const ValueKey('apps-view-list')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('craft-agent-photocraft')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('craft-tile-photocraft')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('craft-tile-photocraft')));
      await tester.pump();
      expect(craft.launches, 1);
      craft.gate.single.complete(const CraftLaunchResult.ok('ok'));
      await tester.pumpAndSettle();
    });
  });

  testWidgets('Pacchetti → ArtCraft: flatpak unreadable is «stato sconosciuto» '
      'and a tap tries to open, never offers the Launcher', (tester) async {
    final craft = _Craft(fail: true);
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageProvider.overrideWith(
            (ref) => PackageController(packageService: _Packages()),
          ),
          craftSuiteServiceProvider.overrideWithValue(craft),
        ],
        child: const MaterialApp(home: PackagesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('packages-tab-craft')));
    await tester.pumpAndSettle();
    expect(find.text('non installata'), findsNothing);
    expect(find.text('stato sconosciuto'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('craft-tile-gridcraft')));
    await tester.pump();
    expect(craft.launches, 1);
    expect(find.text('Installare l\'ArtCraft Launcher?'), findsNothing);
    craft.gate.single.complete(const CraftLaunchResult.failed('no'));
    await tester.pumpAndSettle();
  });
}
