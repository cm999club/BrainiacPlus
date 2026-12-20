import 'dart:io';

import 'package:brainiac_plus/core/platform/app_icon_lookup.dart';
import 'package:brainiac_plus/core/platform/package_app_index.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Dpkg implements ProcessRunner {
  _Dpkg(this.out);
  final String out;
  List<String> args = const [];
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    this.args = args;
    return ProcessRunResult.ok(out);
  }
}

void main() {
  late Directory root;

  File put(String abs, [String content = 'x']) =>
      File(p.join(root.path, abs.substring(1)))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  setUp(() async => root = await Directory.systemTemp.createTemp('pkgidx-'));
  tearDown(() => root.delete(recursive: true));

  PackageAppIndexer indexer(String dpkgOut) => PackageAppIndexer(
    root: root.path,
    home: '/home/u',
    runner: _Dpkg(dpkgOut),
    icons: IconResolver.system(home: '/home/u', root: root.path),
  );

  test(
    'apt: menu name and theme icon of the package\'s desktop entry',
    () async {
      put(
        '/usr/share/applications/gimp.desktop',
        '[Desktop Entry]\nName=GNU Image Manipulation Program\nIcon=gimp\n',
      );
      put(
        '/usr/share/applications/gimp-hidden.desktop',
        '[Desktop Entry]\nName=Hidden\nNoDisplay=true\n',
      );
      final icon = put('/usr/share/icons/hicolor/256x256/apps/gimp.png');
      final index = await indexer(
        'gimp: /usr/share/applications/gimp.desktop\n'
        'gimp:amd64: /usr/share/applications/gimp-hidden.desktop\n'
        'diversion by x from: /usr/share/applications/y.desktop\n',
      ).build();
      final gimp = index.of('apt', 'gimp')!;
      expect(gimp.title, 'GNU Image Manipulation Program');
      expect(gimp.iconPath, icon.path);
      expect(gimp.isApp, isTrue);
    },
  );

  test(
    'apt without a desktop entry: the AppStream cached icon, not an app',
    () async {
      final cached = put(
        '/var/lib/swcatalog/icons/ubuntu-main/64x64/fonts-lato_lato.png',
      );
      final index = await indexer('').build();
      final lato = index.of('apt', 'fonts-lato')!;
      expect(lato.iconPath, cached.path);
      expect(lato.isApp, isFalse);
    },
  );

  test(
    'snap: its desktop entry, the icon by absolute path inside the snap',
    () async {
      final icon = put('/snap/blender/7998/meta/gui/icon.png');
      put(
        '/var/lib/snapd/desktop/applications/blender_blender.desktop',
        '[Desktop Entry]\nName=Blender\nIcon=/snap/blender/7998/meta/gui/icon.png\n',
      );
      final index = await indexer('').build();
      final blender = index.of('snap', 'blender')!;
      expect(blender.title, 'Blender');
      expect(blender.iconPath, icon.path);
      expect(blender.isApp, isTrue);
    },
  );

  test('flatpak: exported desktop entry and icon', () async {
    put(
      '/home/u/.local/share/flatpak/exports/share/applications/'
          'md.obsidian.Obsidian.desktop',
      '[Desktop Entry]\nName=Obsidian\nIcon=md.obsidian.Obsidian\n',
    );
    final icon = put(
      '/home/u/.local/share/flatpak/exports/share/icons/hicolor/scalable/'
      'apps/md.obsidian.Obsidian.svg',
    );
    final index = await indexer('').build();
    final o = index.of('flatpak', 'md.obsidian.Obsidian')!;
    expect(o.title, 'Obsidian');
    expect(o.iconPath, icon.path);
  });

  test('a dpkg name with its architecture finds its app; local diversions '
      'are not owners', () async {
    put(
      '/usr/share/applications/gimp.desktop',
      '[Desktop Entry]\nName=GIMP\nIcon=gimp\n',
    );
    final index = await indexer(
      'gimp: /usr/share/applications/gimp.desktop\n'
      'local diversion from: /usr/share/applications/gimp.desktop\n',
    ).build();
    expect(index.of('apt', 'gimp:amd64')?.title, 'GIMP');
    expect(index.of('apt', 'local diversion from'), isNull);
  });

  test('nothing on disk is an empty index, never a throw', () async {
    final index = await indexer('').build();
    expect(index.of('apt', 'gimp'), isNull);
  });

  group('parseFlatpakPackages', () {
    test('apps and runtimes, columns as flatpak prints them', () {
      final apps = parseFlatpakPackages(
        'md.obsidian.Obsidian\tObsidian\t1.14.4\tuser\tMarkdown notes\n'
        'bad line\n',
      );
      expect(apps.single.name, 'md.obsidian.Obsidian');
      expect(apps.single.title, 'Obsidian');
      expect(apps.single.version, '1.14.4');
      expect(apps.single.description, 'Markdown notes');
      expect(apps.single.source, 'flatpak');
      expect(apps.single.isApp, isTrue);
      final rt = parseFlatpakPackages(
        'org.freedesktop.Platform\tFreedesktop Platform\t25.08\tuser\t\n',
        runtime: true,
      ).single;
      expect(rt.isApp, isFalse);
    });
  });
}
