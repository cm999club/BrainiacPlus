import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_launcher_discovery.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _toml = '''
[[apps]]
color = [240, 90, 40]
id = "figcraft"
flatpak_id = "ai.storyteller.figcraft"
kind = "official"
name = "FigCraft"
repo = "storytold/figcraft"
tagline = "Interface design and prototyping"

[[apps]]
id = "solidcraft"
flatpak_id = "io.tangencylabs.solidcraft"
kind = "community"
name = "SolidCraft"
repo = "tangency-labs/solidcraft"
''';

void main() {
  late Directory home;

  File put(String rel, String content) {
    final f = File(p.join(home.path, rel))..createSync(recursive: true);
    f.writeAsStringSync(content);
    return f;
  }

  setUp(() async {
    home = await Directory.systemTemp.createTemp('craft-home-');
  });
  tearDown(() => home.delete(recursive: true));

  CraftLauncherDiscovery discovery() => CraftLauncherDiscovery(home: home.path);

  test('nothing on disk: the curated catalogue, no launcher, no news', () {
    final s = discovery().read();
    expect(s.catalogue.map((a) => a.id), [
      for (final a in craftCatalogue) a.id,
    ]);
    expect(s.appImages, isEmpty);
    expect(s.latest, isEmpty);
    expect(s.launcher, isNull);
  });

  test('reads the catalogue, the AppImages that exist, and the feed', () {
    put(
      '.cache/artcraft-launcher/launcher-catalog.json',
      jsonEncode({'catalog': _toml, 'signature': 's'}),
    );
    final fig = put('Applications/figcraft-0.18.1-linux-x86_64.AppImage', 'x');
    put(
      '.local/share/artcraft-launcher/installed.json',
      jsonEncode({
        'apps': {
          'figcraft': {
            'version': '0.18.1',
            'kind': 'AppImage',
            'path': fig.path,
          },
          'solidcraft': {
            'version': '0.42.0',
            'kind': 'AppImage',
            // Removed by hand: the launcher's record is stale.
            'path': p.join(home.path, 'Applications/gone.AppImage'),
          },
        },
      }),
    );
    put(
      '.cache/artcraft-launcher/feed.json',
      jsonEncode({
        'release_info': {
          'apps': {
            'photocraft': {
              'latest_release': {'version': '0.23.1', 'assets': []},
            },
          },
        },
      }),
    );
    put(
      '.cache/artcraft-launcher/releases.json',
      jsonEncode({
        'entries': {
          'storytold/figcraft': {
            'release': {'version': '0.19.0'},
          },
        },
      }),
    );
    final s = discovery().read();
    expect(
      s.catalogue.map((a) => a.id),
      containsAll(['figcraft', 'solidcraft']),
    );
    expect(s.appImages.keys, ['figcraft']);
    expect(s.latest, {'photocraft': '0.23.1', 'figcraft': '0.19.0'});
    expect(s.feedAt, isNotNull);
  });

  test('an unreadable feed has no date: its old GitHub cache is not news', () {
    put('.cache/artcraft-launcher/feed.json', '{"something": "else"}');
    put(
      '.cache/artcraft-launcher/releases.json',
      jsonEncode({
        'entries': {
          'storytold/photocraft': {
            'release': {'version': '0.19.0'},
          },
        },
      }),
    );
    final s = discovery().read();
    expect(s.latest, {'photocraft': '0.19.0'});
    expect(s.feedAt, isNull);
  });

  test(
    'the native launcher from its desktop entry, version from self-update',
    () {
      final bin = put(
        'Downloads/artcraft-launcher-0.4.0-linux-x86_64.AppImage',
        'x',
      );
      put(
        '.local/share/applications/ai.storyteller.artcraft-launcher.desktop',
        '[Desktop Entry]\nName=ArtCraft Launcher\nExec="${bin.path}"\n',
      );
      put(
        '.local/share/artcraft-launcher/self-update.txt',
        'v0.19.2\n1794780940\n',
      );
      final l = discovery().read().launcher!;
      expect(l.path, bin.path);
      expect(l.version, '0.19.2');
    },
  );

  test('a desktop entry pointing at nothing is no launcher; one in '
      '~/Applications is', () {
    put(
      '.local/share/applications/ai.storyteller.artcraft-launcher.desktop',
      '[Desktop Entry]\nExec=/nowhere/launcher\n',
    );
    expect(discovery().read().launcher, isNull);
    final a = put(
      'Applications/artcraft-launcher-0.9.0-linux-x86_64.AppImage',
      'x',
    );
    put('Applications/artcraft-launcher-0.19.2-linux-x86_64.AppImage', 'x');
    final l = discovery().read().launcher!;
    expect(l.version, '0.19.2');
    expect(l.path, isNot(a.path));
  });

  test('an entry that runs flatpak is not the native Launcher', () {
    put('usr/bin/flatpak', 'x');
    put(
      '.local/share/applications/ai.storyteller.artcraft-launcher.desktop',
      '[Desktop Entry]\nExec=${p.join(home.path, 'usr/bin/flatpak')} run '
          'ai.storyteller.artcraft-launcher\n',
    );
    expect(discovery().read().launcher, isNull);
  });

  test('icons: the user icon theme first, then the Flatpak exports', () {
    final user = put(
      '.local/share/icons/hicolor/128x128/apps/ai.storyteller.figcraft.png',
      'png',
    );
    final flat = put(
      '.local/share/flatpak/exports/share/icons/hicolor/128x128/apps/'
          'ai.storyteller.photocraft.png',
      'png',
    );
    put(
      '.cache/artcraft-launcher/launcher-catalog.json',
      jsonEncode({'catalog': _toml, 'signature': 's'}),
    );
    final icons = discovery().read().icons;
    expect(icons['figcraft'], user.path);
    expect(icons['photocraft'], flat.path);
    expect(icons.containsKey('vectorcraft'), isFalse);
  });

  test('the directories worth watching are the ones that exist', () {
    put('.local/share/applications/x.desktop', '');
    final dirs = discovery().watchDirs();
    expect(dirs, contains(p.join(home.path, '.local/share/applications')));
    expect(dirs.every((d) => Directory(d).existsSync()), isTrue);
  });
}
