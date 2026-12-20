import 'dart:io';

import 'package:brainiac_plus/core/platform/app_icon_lookup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('parseDesktopEntry', () {
    test('name (Italian first), icon, hidden, only the main group', () {
      final e = parseDesktopEntry(
        '[Desktop Entry]\n'
        'Name=Files\n'
        'Name[it]=File\n'
        'Icon=org.gnome.Nautilus\n'
        'NoDisplay=false\n'
        '[Desktop Action new]\n'
        'Name=Evil\n'
        'Icon=/bin/evil\n',
      )!;
      expect(e.name, 'File');
      expect(e.icon, 'org.gnome.Nautilus');
      expect(e.hidden, isFalse);
    });

    test('NoDisplay or Hidden makes it hidden; no main group is null', () {
      expect(
        parseDesktopEntry('[Desktop Entry]\nName=X\nNoDisplay=true\n')!.hidden,
        isTrue,
      );
      expect(
        parseDesktopEntry('[Desktop Entry]\nName=X\nHidden=true\n')!.hidden,
        isTrue,
      );
      expect(parseDesktopEntry('[Other]\nName=X\n'), isNull);
    });
  });

  group('IconResolver', () {
    late Directory root;

    File put(String rel) => File(p.join(root.path, rel))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');

    setUp(() async => root = await Directory.systemTemp.createTemp('icons-'));
    tearDown(() => root.delete(recursive: true));

    IconResolver resolver() => IconResolver(
      themeRoots: [
        p.join(root.path, 'icons/Yaru'),
        p.join(root.path, 'icons/hicolor'),
      ],
      pixmaps: [p.join(root.path, 'pixmaps')],
    );

    test('the biggest PNG of the first theme that has it', () {
      put('icons/hicolor/48x48/apps/gimp.png');
      final big = put('icons/hicolor/256x256/apps/gimp.png');
      expect(resolver().resolve('gimp'), big.path);
    });

    test('an SVG when there is no PNG; a theme before the next', () {
      final svg = put('icons/Yaru/scalable/apps/firefox.svg');
      put('icons/hicolor/128x128/apps/firefox.png');
      expect(resolver().resolve('firefox'), svg.path);
    });

    test('pixmaps last; an absolute path as it is; nothing is null', () {
      final pix = put('pixmaps/htop.png');
      expect(resolver().resolve('htop'), pix.path);
      final abs = put('snap/blender/icon.png');
      expect(resolver().resolve(abs.path), abs.path);
      expect(resolver().resolve('/nowhere/x.png'), isNull);
      expect(resolver().resolve('nothing'), isNull);
      // A name is a name: no path tricks.
      expect(resolver().resolve('../../etc/passwd'), isNull);
    });

    test('an icon name with its extension still resolves', () {
      final png = put('icons/hicolor/64x64/apps/vlc.png');
      expect(resolver().resolve('vlc.png'), png.path);
    });
  });
}
