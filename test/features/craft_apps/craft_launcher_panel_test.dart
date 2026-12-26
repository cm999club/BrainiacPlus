import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_download.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_discovery.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_files.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_install.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_launcher_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

var _flatpakFails = false;

class _Runner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => _flatpakFails
      ? const ProcessRunResult.failed('flatpak giù')
      : const ProcessRunResult.ok('ai.storyteller.photocraft\t0.20.0\tuser\n');
}

class _Installer extends CraftLauncherInstaller {
  _Installer(this.target, CraftLauncherDiscovery d) : super(discovery: d);
  final String target;
  int calls = 0;
  @override
  Future<CraftLauncherInstallResult> install(
    CraftLatest latest, {
    void Function(double? fraction)? onProgress,
  }) async {
    calls++;
    File(target)
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    return CraftLauncherInstallResult.ok('ok', target);
  }
}

void main() {
  late Directory home;
  late List<(String, List<String>)> started;

  File put(String rel, String content) {
    final f = File(p.join(home.path, rel))..createSync(recursive: true);
    f.writeAsStringSync(content);
    return f;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _flatpakFails = false;
    home = await Directory.systemTemp.createTemp('craft-panel-');
    started = [];
    put(
      '.cache/artcraft-launcher/feed.json',
      jsonEncode({
        'release_info': {
          'apps': {
            'photocraft': {
              'latest_release': {'version': '0.23.1'},
            },
            'artcraft-launcher': {
              'latest_release': {'version': '0.19.2'},
            },
          },
        },
      }),
    );
  });
  tearDown(() => home.delete(recursive: true));

  Future<_Installer> pump(WidgetTester tester, {CraftFeedClient? feed}) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final discovery = CraftLauncherDiscovery(home: home.path);
    final installer = _Installer(
      p.join(
        home.path,
        'Applications/artcraft-launcher-0.19.2-linux-x86_64.AppImage',
      ),
      discovery,
    );
    final service = CraftSuiteService(
      runner: _Runner(),
      isLinux: true,
      pathExists: (_) => true,
      startDetached: (exe, args) async => started.add((exe, args)),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          craftSuiteServiceProvider.overrideWithValue(service),
          craftSuiteProvider.overrideWith(
            (ref) => CraftSuiteController(
              service,
              discovery: discovery,
              installer: installer,
              feed: feed,
              onActivity: (e) => ref.read(activityLogProvider.notifier).log(e),
            ),
          ),
        ],
        child: const MaterialApp(home: CraftAppsScreen()),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    return installer;
  }

  testWidgets('an app with a newer version says so and sends to the Launcher', (
    tester,
  ) async {
    final bin = put('Downloads/artcraft-launcher.AppImage', 'x');
    put(
      '.local/share/applications/ai.storyteller.artcraft-launcher.desktop',
      '[Desktop Entry]\nExec="${bin.path}"\n',
    );
    await pump(tester);

    expect(
      find.byKey(const ValueKey('craft-update-photocraft')),
      findsOneWidget,
    );
    expect(find.text('Un aggiornamento: PhotoCraft.'), findsOneWidget);
    expect(find.text('Aggiorna nel Launcher'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('craft-launcher-open')));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(started.single.$1, bin.path);
  });

  for (final cached in [true, false]) {
    testWidgets('a failed check never says «tutte aggiornate» '
        '(${cached ? 'with' : 'without'} a cached feed)', (tester) async {
      final bin = put('Downloads/artcraft-launcher.AppImage', 'x');
      put(
        '.local/share/applications/ai.storyteller.artcraft-launcher.desktop',
        '[Desktop Entry]\nExec="${bin.path}"\n',
      );
      put(
        '.cache/artcraft-launcher/feed.json',
        cached
            ? jsonEncode({
                'catalog':
                    '[[apps]]\nid = "photocraft"\n'
                    '[apps.releases.stable]\nversion = "0.20.0"\n',
              })
            : '{}',
      );
      await pump(
        tester,
        feed: CraftFeedClient(
          getText: (_) async =>
              throw const CraftNetworkException('ha risposto 404.'),
        ),
      );
      expect(
        find.text('Tutte le app sono aggiornate.'),
        cached ? findsOneWidget : findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('craft-check-now')));
      await tester.pumpAndSettle();
      expect(find.text('ha risposto 404.'), findsOneWidget);
      expect(find.text('Tutte le app sono aggiornate.'), findsNothing);
      expect(
        find.textContaining(
          cached
              ? 'nell\'ultimo elenco letto non c\'erano aggiornamenti'
              : 'non so se ci sono aggiornamenti',
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('no Launcher: «Installa il Launcher» asks, installs, opens it', (
    tester,
  ) async {
    final installer = await pump(tester);

    expect(find.byKey(const ValueKey('craft-launcher-open')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('craft-launcher-install')));
    await tester.pumpAndSettle();
    expect(find.text('Installare l\'ArtCraft Launcher?'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('craft-launcher-install-confirm')),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();

    expect(installer.calls, 1);
    expect(started.single.$1, installer.target);
    expect(find.byKey(const ValueKey('craft-launcher-open')), findsOneWidget);
  });

  testWidgets('flatpak failing on the first read: the Flatpak apps are '
      'unknown, not «non installata», even with an AppImage installed', (
    tester,
  ) async {
    _flatpakFails = true;
    final fig = put('Applications/figcraft.AppImage', 'x');
    put(
      '.local/share/artcraft-launcher/installed.json',
      jsonEncode({
        'apps': {
          'figcraft': {
            'version': '0.18.1',
            'kind': 'AppImage',
            'path': fig.path,
          },
        },
      }),
    );
    put(
      '.cache/artcraft-launcher/launcher-catalog.json',
      jsonEncode({
        'catalog':
            '[[apps]]\nid = "figcraft"\nname = "FigCraft"\n'
            'repo = "storytold/figcraft"\n',
      }),
    );
    await pump(tester);

    expect(find.text('non installata'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('craft-card-photocraft')),
        matching: find.text('stato sconosciuto'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('craft-card-figcraft')),
        matching: find.text('v0.18.1'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('cancelling the question installs nothing', (tester) async {
    final installer = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('craft-launcher-install')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('craft-launcher-install-cancel')),
    );
    await tester.pumpAndSettle();
    expect(installer.calls, 0);
  });

  test('craftAgo speaks Italian', () {
    final now = DateTime(2026, 11, 16, 12);
    expect(craftAgo(now, now: now), 'poco fa');
    expect(
      craftAgo(now.subtract(const Duration(minutes: 5)), now: now),
      '5 min fa',
    );
    expect(
      craftAgo(now.subtract(const Duration(hours: 3)), now: now),
      '3 h fa',
    );
  });
}
