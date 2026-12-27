// The project console as pictures, to look at what the tests say:
//
//   mkdir -p /abs/folder && CONSOLE_PNG=/abs/folder \
//     flutter test test/features/dashboard/console/console_png_test.dart
//
// Without CONSOLE_PNG the group is skipped. The project is invented.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/console/console_dock.dart';
import 'package:brainiac_plus/features/dashboard/console/console_inventory.dart';
import 'package:brainiac_plus/features/dashboard/console/console_log.dart';
import 'package:brainiac_plus/features/dashboard/console/project_console.dart';
import 'package:brainiac_plus/features/dashboard/console/project_packages.dart';
import 'package:brainiac_plus/features/dashboard/console/project_sdks.dart';
import 'package:brainiac_plus/features/dashboard/console/project_toolbox.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/png_fonts.dart';

const _esc = '\u001b';

class _Run extends ProjectRunController {
  _Run(ProjectRunState shown) {
    state = shown;
  }
}

class _Tasks extends ProjectConsoleController {
  _Tasks(super.path, List<ConsoleTask> tasks) {
    state = ProjectConsoleState(tasks);
  }
}

class _Inventory extends ConsoleInventoryController {
  _Inventory(super.path, ConsoleInventory shown, {required super.console})
    : super(toolbox: ProjectToolbox(probe: ToolchainProbe())) {
    state = shown;
  }
  @override
  Future<void> readPackages() async {}
  @override
  Future<void> readSdks() async {}
}

ProjectRunState _state(
  String output, {
  RunOutcome outcome = RunOutcome.running,
  int? exitCode,
}) {
  final log = ConsoleLogBuffer()..append(output);
  return ProjectRunState(
    output: output,
    log: log.snapshot(),
    facts: log.facts,
    running: outcome == RunOutcome.running,
    outcome: outcome,
    exitCode: exitCode,
    command: 'npm run dev',
    startedAt: DateTime.now().subtract(const Duration(minutes: 12, seconds: 7)),
  );
}

void main() {
  final out = Platform.environment['CONSOLE_PNG'];

  group('console PNG', skip: out == null, () {
    late Directory dir;
    setUpAll(() async {
      await loadPngFonts();
      const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
      if (File(mono).existsSync()) {
        await (FontLoader('JetBrains Mono')..addFont(
              Future.value(ByteData.sublistView(File(mono).readAsBytesSync())),
            ))
            .load();
      }
      dir = Directory.systemTemp.createTempSync('console_png');
      File('${dir.path}/package.json').writeAsStringSync(
        '{"scripts":{"dev":"vite"},"devDependencies":{"vite":"^7.1.0"}}',
      );
    });
    tearDownAll(() => dir.deleteSync(recursive: true));

    Future<void> shoot(
      WidgetTester tester,
      String name,
      ProjectRunState Function() run, {
      List<ConsoleTask> Function()? tasks,
      ConsoleInventory inventory = const ConsoleInventory(),
      ConsoleTab tab = ConsoleTab.output,
      double width = 1280,
      double height = 330,
      bool open = true,
    }) async {
      tester.view.physicalSize = Size(width * 2, (height + 60) * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final service = run();
      final list = tasks?.call() ?? const <ConsoleTask>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            projectRunProvider.overrideWith((ref, _) => _Run(service)),
            projectConsoleProvider.overrideWith((ref, p) => _Tasks(p, list)),
            consoleInventoryProvider.overrideWith(
              (ref, p) => _Inventory(
                p,
                inventory,
                console: ref.watch(projectConsoleProvider(p).notifier),
              ),
            ),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                backgroundColor: const Color(0xFF0B0717),
                body: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ConsoleDock(
                      projectPath: dir.path,
                      open: open,
                      height: height,
                      onToggle: () {},
                      onOpen: () {},
                      onResize: (_) {},
                      onResolve: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      if (tab != ConsoleTab.output) {
        await tester.tap(find.byKey(ValueKey('console.tab.${tab.name}')));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await box.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
    }

    const vite =
        '\n> demo-web@1.4.0 dev\n> vite --port 5104\n\n'
        '  $_esc[32mVITE$_esc[39m v7.1.2  ready in 412 ms\n\n'
        '  ➜  Local:   http://localhost:5104/\n'
        '  ➜  Network: use --host to expose\n'
        '10:41:07 [vite] hmr update /src/pages/Home.tsx\n'
        '10:41:19 [vite] hmr update /src/pages/Rooms.tsx, /src/index.css\n'
        '10:42:02 [vite] warning: "size" is not a known CSS property\n'
        '10:42:30 [vite] hmr update /src/pages/Rooms.tsx\n';

    testWidgets('service', (t) => shoot(t, '1-servizio', () => _state(vite)));

    testWidgets('everything in one place', (t) {
      return shoot(
        t,
        '2-tutto',
        () => _state(vite),
        tasks: () => [
          ConsoleTask(
            id: 1,
            title: 'Installa tutto',
            source: ConsoleSource.packages,
            run: _state(
              '\$ npm install --no-audit --no-fund\n'
              'npm warn deprecated glob@7.2.3: no longer supported\n'
              'added 214 packages in 6s\n',
              outcome: RunOutcome.succeeded,
            ),
          ),
          ConsoleTask(
            id: 2,
            title: 'npm test',
            source: ConsoleSource.command,
            run: _state(
              '\$ npm test\n ✓ src/price.test.ts (6 tests) 14ms\n'
              ' ✕ src/rooms.test.ts > counts the beds\n'
              'AssertionError: expected 3 to be 4\n',
              outcome: RunOutcome.failed,
              exitCode: 1,
            ),
          ),
          ConsoleTask(
            id: 3,
            title: 'ls src',
            source: ConsoleSource.agent,
            run: _state(
              '\$ ls src\nindex.css  main.tsx  pages\n',
              outcome: RunOutcome.succeeded,
            ),
          ),
        ],
      );
    });

    testWidgets('missing packages', (t) {
      return shoot(
        t,
        '3-mancano-pacchetti',
        () => _state(
          '\n> demo-web@1.4.0 dev\n> vite --port 5104\n\n'
          'Error [ERR_MODULE_NOT_FOUND]: Cannot find package '
          "'@vitejs/plugin-react' imported from vite.config.ts\n"
          '    at packageResolve (node:internal/modules/esm/resolve:873:9)\n'
          '    at moduleResolve (node:internal/modules/esm/resolve:946:18)\n'
          '\nProcess exited with code: 1\n',
          outcome: RunOutcome.failed,
          exitCode: 1,
        ),
      );
    });

    const packages = PackagesReading(
      manager: PackageManager.npm,
      packages: [
        ProjectPackage(
          'react',
          wanted: '^19.0.0',
          installed: '19.1.0',
          latest: '19.2.3',
        ),
        ProjectPackage('zod', wanted: '^4.0.0'),
        ProjectPackage(
          'vite',
          wanted: '^7.1.0',
          installed: '7.1.2',
          latest: '8.0.1',
          dev: true,
        ),
        ProjectPackage(
          'react-dom',
          wanted: '^19.0.0',
          installed: '19.1.0',
          latest: '19.1.0',
        ),
        ProjectPackage(
          'typescript',
          wanted: '~5.9.0',
          installed: '5.9.2',
          dev: true,
        ),
      ],
    );

    testWidgets('packages', (t) {
      return shoot(
        t,
        '4-pacchetti',
        () => _state(vite),
        tab: ConsoleTab.packages,
        inventory: const ConsoleInventory(
          packages: packages,
          packageCheck: UpdateCheck.done,
        ),
      );
    });

    testWidgets('sdks', (t) {
      return shoot(
        t,
        '5-sdk',
        () => _state(vite),
        tab: ConsoleTab.sdk,
        inventory: const ConsoleInventory(
          packages: packages,
          sdkCheck: UpdateCheck.done,
          sdks: [
            SdkStatus(
              SdkNeed(
                'node',
                'Node.js',
                range: '>=22.12',
                saidBy: 'package.json',
              ),
              path: '/usr/bin/node',
              version: '20.19.0',
              latest: '24.12.0',
            ),
            SdkStatus(
              SdkNeed('npm', 'npm'),
              path: '/usr/bin/npm',
              version: '10.9.3',
            ),
            SdkStatus(SdkNeed('docker', 'Docker')),
          ],
        ),
      );
    });

    testWidgets('narrow', (t) {
      return shoot(t, '6-stretta', () => _state(vite), width: 460, height: 260);
    });
    testWidgets('closed', (t) {
      return shoot(t, '7-chiusa', () => _state(vite), open: false, height: 0);
    });
  });
}
