import 'package:brainiac_plus/core/platform/package_app_index.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Service extends PackageService {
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
  Future<List<PackageInfo>> listSnapPackages() async => [
    PackageInfo(
      name: 'blender',
      version: '5.3',
      isInstalled: true,
      source: 'snap',
    ),
  ];
}

class _Index extends PackageAppIndex {
  const _Index() : super(const {});
  @override
  PackageAppMeta? of(String source, String name) => switch ('$source:$name') {
    'apt:gimp' => const PackageAppMeta(
      title: 'GNU Image Manipulation Program',
      iconPath: '/i/gimp.png',
      isApp: true,
    ),
    'snap:blender' => const PackageAppMeta(
      title: 'Blender',
      iconPath: '/i/blender.svg',
      isApp: true,
    ),
    _ => null,
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<PackageController> controller() async {
    final c = PackageController(
      packageService: _Service(),
      listFlatpak: () async => parseFlatpakPackages(
        'md.obsidian.Obsidian\tObsidian\t1.14.4\tuser\tNotes\n',
      ),
      buildIndex: () async => const _Index(),
    );
    addTearDown(c.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return c;
  }

  test('apt, snap and Flatpak together, with names and icons', () async {
    final c = await controller();
    final names = c.state.packages.map((p) => '${p.source}:${p.name}');
    expect(
      names,
      containsAll(['apt:gimp', 'snap:blender', 'flatpak:md.obsidian.Obsidian']),
    );
    final gimp = c.state.packages.firstWhere((p) => p.name == 'gimp');
    expect(gimp.displayName, 'GNU Image Manipulation Program');
    expect(gimp.iconPath, '/i/gimp.png');
  });

  test('apps only by default; «tutto» shows libraries too', () async {
    final c = await controller();
    expect(
      c.state.filteredPackages.map((p) => p.name),
      isNot(contains('libfoo1')),
    );
    await c.setAppsOnly(false);
    expect(c.state.filteredPackages.map((p) => p.name), contains('libfoo1'));
  });

  test('the Flatpak tab; search matches the app name too', () async {
    final c = await controller();
    c.setSource('flatpak');
    expect(c.state.filteredPackages.single.name, 'md.obsidian.Obsidian');
    c.setSource('all');
    c.setFilter('image manip');
    expect(c.state.filteredPackages.single.name, 'gimp');
  });

  test('sorted by the name the person reads', () async {
    final c = await controller();
    expect(c.state.filteredPackages.map((p) => p.displayName).toList(), [
      'Blender',
      'GNU Image Manipulation Program',
      'Obsidian',
    ]);
  });

  test('grid or list, remembered', () async {
    final c = await controller();
    expect(c.state.view, PackageView.grid);
    await c.setView(PackageView.list);
    expect(c.state.view, PackageView.list);
    final again = await controller();
    expect(again.state.view, PackageView.list);
  });

  test('changing the view keeps the error on screen', () async {
    final c = await controller();
    c.state = c.state.copyWith(error: 'apt giù');
    await c.setView(PackageView.list);
    await c.setAppsOnly(false);
    expect(c.state.error, 'apt giù');
  });
}
