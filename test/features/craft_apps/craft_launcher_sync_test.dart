import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/craft_apps/craft_download.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_discovery.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_files.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_install.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Runner implements ProcessRunner {
  String stdout = '';
  bool fail = false;
  int calls = 0;
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls++;
    return fail
        ? const ProcessRunResult.failed('boom')
        : ProcessRunResult.ok(stdout);
  }
}

const _toml = '''
[[apps]]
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
  late _Runner runner;
  late List<(String, List<String>)> started;
  late CraftSuiteService service;
  late String figPath;

  File put(String rel, String content) {
    final f = File(p.join(home.path, rel))..createSync(recursive: true);
    f.writeAsStringSync(content);
    return f;
  }

  setUp(() async {
    home = await Directory.systemTemp.createTemp('craft-sync-');
    runner = _Runner()
      ..stdout =
          'ai.storyteller.photocraft\t0.20.0\tuser\n'
          'ai.storyteller.artcraft-launcher\t0.6.1\tuser\n';
    started = [];
    service = CraftSuiteService(
      runner: runner,
      isLinux: true,
      pathExists: (_) => true,
      startDetached: (exe, args) async => started.add((exe, args)),
    );
    put(
      '.cache/artcraft-launcher/launcher-catalog.json',
      jsonEncode({'catalog': _toml, 'signature': 's'}),
    );
    figPath = put(
      'Applications/figcraft-0.18.1-linux-x86_64.AppImage',
      'x',
    ).path;
    put(
      '.local/share/artcraft-launcher/installed.json',
      jsonEncode({
        'apps': {
          'figcraft': {
            'version': '0.18.1',
            'kind': 'AppImage',
            'path': figPath,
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
              'latest_release': {'version': '0.23.1'},
            },
            'figcraft': {
              'latest_release': {'version': '0.18.1'},
            },
          },
        },
      }),
    );
  });
  tearDown(() => home.delete(recursive: true));

  CraftSuiteController controller({
    Stream<void> Function(List<String> dirs)? watch,
    CraftFeedClient? feed,
    CraftLauncherInstaller? installer,
  }) {
    final c = CraftSuiteController(
      service,
      discovery: CraftLauncherDiscovery(home: home.path),
      watch: watch,
      feed: feed,
      installer: installer,
    );
    addTearDown(c.dispose);
    return c;
  }

  test(
    'one refresh: Launcher catalogue, Flatpaks and AppImages together',
    () async {
      final c = controller();
      await c.refresh();
      final s = c.state;
      expect(
        s.catalogue.map((a) => a.id),
        containsAll(['figcraft', 'solidcraft']),
      );
      expect(s.installed['photocraft']?.kind, CraftInstallKind.flatpak);
      expect(s.installed['figcraft']?.kind, CraftInstallKind.appImage);
      expect(s.installed['figcraft']?.path, figPath);
      expect(s.installed.containsKey('solidcraft'), isFalse);
    },
  );

  test('updates: installed older than what the Launcher knows', () async {
    final c = controller();
    await c.refresh();
    final photo = craftAppById('photocraft')!;
    expect(c.state.updateFor(photo), '0.23.1');
    expect(
      c.state.updateFor(craftAppById('figcraft', among: c.state.catalogue)!),
      isNull,
    );
    expect(c.state.updates.map((a) => a.id), ['photocraft']);
  });

  test('flatpak failing still shows the AppImages, and says why', () async {
    runner.fail = true;
    final c = controller();
    await c.refresh();
    expect(c.state.error, isNotNull);
    expect(c.state.installed.keys, contains('figcraft'));
  });

  test(
    'an AppImage app opens by running its file, with the file to open',
    () async {
      final doc = put('doc.fig', 'x').path;
      final c = controller();
      await c.refresh();
      final fig = craftAppById('figcraft', among: c.state.catalogue)!;
      final r = await c.launch(fig, file: doc);
      expect(r.ok, isTrue, reason: r.message);
      expect(started.single.$1, figPath);
      expect(started.single.$2, [doc]);
    },
  );

  test(
    'a launch before any read (the voice key at startup) reads first',
    () async {
      final c = controller();
      final fig = craftAppById(
        'figcraft',
        among: CraftLauncherDiscovery(home: home.path).read().catalogue,
      )!;
      final r = await c.launch(fig);
      expect(r.ok, isTrue, reason: r.message);
      expect(started.single.$1, figPath);
    },
  );

  test('the native Launcher wins over a stale Flatpak one', () async {
    final bin = put(
      'Downloads/artcraft-launcher-0.4.0-linux-x86_64.AppImage',
      'x',
    );
    put(
      '.local/share/applications/ai.storyteller.artcraft-launcher.desktop',
      '[Desktop Entry]\nExec="${bin.path}"\n',
    );
    put('.local/share/artcraft-launcher/self-update.txt', 'v0.19.2\n1\n');
    final c = controller();
    await c.refresh();
    expect(c.state.installed['artcraft-launcher']?.version, '0.19.2');
    final r = await c.launch(craftLauncher);
    expect(r.ok, isTrue, reason: r.message);
    expect(started.single.$1, bin.path);
  });

  test(
    'without a native one, the Flatpak Launcher opens with flatpak run',
    () async {
      final c = controller();
      await c.refresh();
      final r = await c.launch(craftLauncher);
      expect(r.ok, isTrue, reason: r.message);
      expect(started.single.$2, ['run', 'ai.storyteller.artcraft-launcher']);
    },
  );

  test('a change in a watched directory reads everything again', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    final c = controller(watch: (_) => events.stream);
    await c.refresh();
    final before = runner.calls;
    // The Launcher installs SolidCraft.
    final solid = put('Applications/solid.AppImage', 'x').path;
    put(
      '.local/share/artcraft-launcher/installed.json',
      jsonEncode({
        'apps': {
          'figcraft': {
            'version': '0.18.1',
            'kind': 'AppImage',
            'path': figPath,
          },
          'solidcraft': {
            'version': '0.42.0',
            'kind': 'AppImage',
            'path': solid,
          },
        },
      }),
    );
    events.add(null);
    events.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(runner.calls, before + 1, reason: 'a burst is one refresh');
    expect(c.state.installed.keys, contains('solidcraft'));
  });

  test('«Controlla ora» asks the ArtCraft feed once, then waits', () async {
    var calls = 0;
    final c = controller(
      feed: CraftFeedClient(
        getText: (_) async {
          calls++;
          return jsonEncode({
            'release_info': {
              'apps': {
                'figcraft': {
                  'latest_release': {'version': '0.19.0'},
                },
              },
            },
          });
        },
      ),
    );
    await c.refresh();
    await c.checkNow();
    expect(calls, 1);
    expect(
      c.state.updateFor(craftAppById('figcraft', among: c.state.catalogue)!),
      '0.19.0',
    );
    await c.checkNow();
    expect(calls, 1, reason: 'throttled');
    expect(c.state.checkError, isNull);
  });

  test('a failed check says why and keeps what was known', () async {
    final c = controller(
      feed: CraftFeedClient(
        getText: (_) async => throw const CraftNetworkException('giù'),
      ),
    );
    await c.refresh();
    await c.checkNow();
    expect(c.state.checkError, contains('giù'));
    expect(c.state.latest['photocraft'], '0.23.1');

    // Still true after a plain re-read of the same files…
    await c.refresh();
    expect(c.state.checkError, contains('giù'));
    // …and old news once the Launcher has read newer versions itself.
    File(
      p.join(home.path, '.cache/artcraft-launcher/feed.json'),
    ).setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    await c.refresh();
    expect(c.state.checkError, isNull);
  });

  test('installing the Launcher: progress, then found and opened', () async {
    final installer = _FakeInstaller(
      home.path,
      CraftLauncherDiscovery(home: home.path),
    );
    put(
      '.cache/artcraft-launcher/feed.json',
      jsonEncode({
        'release_info': {
          'apps': {
            'artcraft-launcher': {
              'latest_release': {'version': '0.19.2'},
            },
          },
        },
      }),
    );
    var fetched = 0;
    final c = controller(
      installer: installer,
      feed: CraftFeedClient(
        getText: (_) async {
          fetched++;
          return jsonEncode({
            'release_info': {
              'apps': {
                'artcraft-launcher': {
                  'latest_release': {'version': '0.19.2'},
                },
              },
            },
          });
        },
      ),
    );
    await c.refresh();
    final r = await c.installLauncher();
    // The live feed, not a cache that may be weeks old.
    expect(fetched, 1);
    expect(r.ok, isTrue, reason: r.message);
    expect(installer.calls, 1);
    expect(c.state.launcherInstall, isNull);
    expect(c.state.launcher?.version, '0.19.2');
    expect(started.last.$1, installer.path);
  });
}

class _FakeInstaller extends CraftLauncherInstaller {
  _FakeInstaller(this.home, CraftLauncherDiscovery discovery)
    : super(discovery: discovery);
  final String home;
  int calls = 0;
  String get path => p.join(
    home,
    'Applications/artcraft-launcher-0.19.2-linux-x86_64.AppImage',
  );

  @override
  Future<CraftLauncherInstallResult> install(
    CraftLatest latest, {
    void Function(double? fraction)? onProgress,
  }) async {
    calls++;
    onProgress?.call(0.5);
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    return CraftLauncherInstallResult.ok('ok', path);
  }
}
