import 'dart:io';

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/core/local_services/local_services.dart';
import 'package:brainiac_plus/core/webview/embedded_web_view.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/connections/local_services/local_web_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeView implements EmbeddedWebView {
  Uri? opened;
  late bool Function(String) allows;
  late void Function(String) loaded;
  late void Function(String) failed;
  int reloads = 0;

  @override
  Widget get view => const SizedBox(key: ValueKey('fake.view'));

  @override
  Future<void> open(
    Uri url, {
    required bool Function(String url) allows,
    required void Function(String url) onLoaded,
    required void Function(String reason) onError,
  }) async {
    opened = url;
    this.allows = allows;
    loaded = onLoaded;
    failed = onError;
  }

  @override
  Future<void> openHtml(
    String html, {
    required void Function(String reason) onError,
  }) async {}

  @override
  Future<Object?> callAsync(
    String body,
    Map<String, Object?> arguments,
  ) async => null;

  @override
  Future<void> reload() async => reloads++;
}

Future<List<int>> _pumpSection(
  WidgetTester tester,
  Set<int> upPorts, {
  HostOs os = HostOs.linux,
  bool docker = true,
  SystemInstaller? installer,
  ServiceKitMachine? kit,
}) async {
  final asked = <int>[];
  tester.view.physicalSize = const Size(1000, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        hostOsProvider.overrideWithValue(os),
        dockerPresentProvider.overrideWithValue(docker),
        if (installer != null)
          systemInstallerProvider.overrideWithValue(installer),
        serviceKitMachineProvider.overrideWithValue(
          kit ??
              ServiceKitMachine(
                home: '/nonexistent-home',
                os: os,
                runner: _Recorder([]),
              ),
        ),
        localPortProbeProvider.overrideWithValue((port) async {
          asked.add(port);
          return upPorts.contains(port);
        }),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: LocalServicesSection()),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return asked;
}

class _Recorder implements ProcessRunner {
  _Recorder(this.calls);
  final List<List<String>> calls;
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    return const ProcessRunResult.ok('ok');
  }
}

void main() {
  testWidgets('on a Mac the systemd and script services say «Solo su '
      'Linux», the containers and the app\'s own doors do not', (tester) async {
    await _pumpSection(tester, const {}, os: HostOs.macos);
    Finder inRow(String id) => find.descendant(
      of: find.byKey(ValueKey('local.row.$id')),
      matching: find.textContaining('Solo su Linux'),
    );
    expect(inRow('ds4'), findsOneWidget);
    expect(inRow('qwen'), findsOneWidget);
    expect(inRow('comfyui'), findsNothing);
    expect(inRow('gateway'), findsNothing);
    // Ollama is the person's app there, not a Linux unit.
    expect(inRow('ollama'), findsNothing);
    expect(find.byKey(const ValueKey('local.row.mlx')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('local.row.llamacpp-docker')),
      findsNothing,
    );
  });

  testWidgets('a silent engine offers its install with the system\'s '
      'package manager', (tester) async {
    final calls = <List<String>>[];
    await _pumpSection(
      tester,
      const {},
      os: HostOs.macos,
      installer: SystemInstaller(
        os: HostOs.macos,
        runner: _Recorder(calls),
        isFile: (p) => p == '/opt/homebrew/bin/brew',
      ),
    );
    await tester.tap(find.byKey(const ValueKey('local.install.ollama')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('brew install --cask ollama-app'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.single, [
      '/opt/homebrew/bin/brew',
      'install',
      '--cask',
      'ollama-app',
    ]);
  });

  testWidgets('a service that answers offers no install', (tester) async {
    await _pumpSection(tester, {11434}, os: HostOs.macos);
    expect(find.byKey(const ValueKey('local.install.ollama')), findsNothing);
  });

  testWidgets('SearXNG down: «Prepara e avvia» writes the files and starts '
      'them with Docker', (tester) async {
    final home = Directory.systemTemp.createTempSync('kit-ui');
    addTearDown(() => home.deleteSync(recursive: true));
    final calls = <List<String>>[];
    final kit = ServiceKitMachine(
      home: home.path,
      os: HostOs.linux,
      runner: _Recorder(calls),
      exists: (f) => f == '/usr/bin/docker',
    );
    await _pumpSection(tester, const {}, kit: kit);
    final button = find.byKey(const ValueKey('local.kit.searxng'));
    expect(button, findsOneWidget);
    expect(find.byKey(const ValueKey('local.kit.n8n')), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(button);
      // Docker is the last step, after files and permissions are written: a
      // fixed wait was too short on a busy CI machine.
      final waited = Stopwatch()..start();
      while (!calls.any((c) => c.first == '/usr/bin/docker') &&
          waited.elapsed < const Duration(seconds: 15)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(File('${home.path}/ai/compose/search.yml').existsSync(), isTrue);
    expect(calls.last.first, '/usr/bin/docker');
    expect(calls.last.skip(1).take(2), ['compose', '-f']);
  });

  testWidgets('a start file of the person: no kit button, a note', (
    tester,
  ) async {
    final home = Directory.systemTemp.createTempSync('kit-ui2');
    addTearDown(() => home.deleteSync(recursive: true));
    File('${home.path}/ai/compose/n8n.yml')
      ..createSync(recursive: true)
      ..writeAsStringSync('services: {}\n');
    await _pumpSection(
      tester,
      const {},
      kit: ServiceKitMachine(
        home: home.path,
        os: HostOs.linux,
        runner: _Recorder([]),
      ),
    );
    expect(find.byKey(const ValueKey('local.kit.n8n')), findsNothing);
    expect(find.byKey(const ValueKey('local.kit.theirs.n8n')), findsOneWidget);
  });

  testWidgets('on Linux no row says «Solo su Linux»', (tester) async {
    await _pumpSection(tester, const {});
    expect(find.textContaining('Solo su Linux'), findsNothing);
    expect(find.byKey(const ValueKey('local.docker-missing')), findsNothing);
  });

  testWidgets('without Docker on Windows: the banner installs it with '
      'winget', (tester) async {
    final calls = <List<String>>[];
    const winget = r'C:\L\Microsoft\WindowsApps\winget.exe';
    await _pumpSection(
      tester,
      const {},
      os: HostOs.windows,
      docker: false,
      installer: SystemInstaller(
        os: HostOs.windows,
        runner: _Recorder(calls),
        environment: const {'LOCALAPPDATA': r'C:\L'},
        isFile: (p) => p == winget,
      ),
    );
    expect(find.byKey(const ValueKey('local.docker-missing')), findsOneWidget);
    await tester.tap(find.text('Installa con winget'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('winget install --id Docker.DockerDesktop -e'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.single[3], 'Docker.DockerDesktop');
  });

  testWidgets('without Docker on Linux: apt installs it, or the page', (
    tester,
  ) async {
    var installs = 0;
    // The rows keep an endless animation: no pumpAndSettle here.
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    SystemInstaller linux({required bool apt}) => SystemInstaller(
      os: HostOs.linux,
      runner: _Recorder([]),
      environment: const {},
      isFile: (f) => apt && f == '/usr/bin/apt-get',
      docker: () async {
        installs++;
        return const PackageActionResult(ok: false, message: 'esci e rientra');
      },
    );
    await _pumpSection(
      tester,
      const {},
      docker: false,
      installer: linux(apt: true),
    );
    await tester.tap(find.text('Installa con apt'));
    await settle();
    // What the docker group means is said before the click.
    expect(
      find.byKey(const ValueKey('sys-install.docker-group')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await settle();
    expect(installs, 1);
    expect(find.text('esci e rientra'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pumpSection(
      tester,
      const {},
      docker: false,
      installer: linux(apt: false),
    );
    expect(find.text('Apri la pagina di installazione'), findsOneWidget);
  });

  testWidgets('one row per service, each port asked once', (tester) async {
    final asked = await _pumpSection(tester, {8188});
    final listed = kLocalServices.where((s) => s.shownOn(HostOs.linux));
    for (final s in listed) {
      expect(find.byKey(ValueKey('local.row.${s.id}')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('local.row.mlx')), findsNothing);
    expect(asked.toSet(), listed.map((s) => s.port).toSet());
    expect(asked.length, listed.length);
  });

  testWidgets('«Apri qui» only for a page that answers', (tester) async {
    await _pumpSection(tester, {8188});
    TextButton open(String id) =>
        tester.widget<TextButton>(find.byKey(ValueKey('local.open.$id')));
    expect(open('comfyui').onPressed, isNotNull);
    expect(open('n8n').onPressed, isNull);
    expect(find.byKey(const ValueKey('local.open.ollama')), findsNothing);
    expect(find.byKey(const ValueKey('local.open.gateway')), findsNothing);
  });

  testWidgets('a log where the app has one', (tester) async {
    await _pumpSection(tester, {});
    expect(find.byKey(const ValueKey('local.log.comfyui')), findsOneWidget);
    expect(find.byKey(const ValueKey('local.log.ollama')), findsOneWidget);
    expect(find.byKey(const ValueKey('local.log.n8n')), findsNothing);
  });

  testWidgets('the workstation container is marked', (tester) async {
    await _pumpSection(tester, {});
    expect(
      find.byKey(const ValueKey('local.notOurs.llamacpp-docker')),
      findsOneWidget,
    );
  });

  testWidgets('the count for the hub', (tester) async {
    late int? count;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localPortProbeProvider.overrideWithValue(
            (port) async => port == 8188 || port == 5678,
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              count = ref.watch(localServicesUpCountProvider);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(count, isNull);
    await tester.pump();
    await tester.pump();
    expect(count, 2);
  });

  group('the page of a service', () {
    Future<(_FakeView, List<Uri>)> pumpPage(
      WidgetTester tester, {
      Uri? url,
    }) async {
      final v = _FakeView();
      final browser = <Uri>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localPageBrowserProvider.overrideWithValue((u) async {
              browser.add(u);
              return true;
            }),
          ],
          child: MaterialApp(
            home: LocalWebScreen(
              service: localServiceById('n8n')!,
              url: url,
              makeView: () => v,
            ),
          ),
        ),
      );
      await tester.pump();
      return (v, browser);
    }

    testWidgets('opens the service inside the app', (tester) async {
      final (v, _) = await pumpPage(tester);
      expect(v.opened.toString(), 'http://127.0.0.1:5678/');
      expect(find.byKey(const ValueKey('fake.view')), findsOneWidget);
      expect(find.text('n8n'), findsWidgets);
    });

    testWidgets('only its own address', (tester) async {
      final (v, _) = await pumpPage(tester);
      expect(v.allows('http://127.0.0.1:5678/workflow/1'), isTrue);
      expect(v.allows('http://127.0.0.1:2790/chats'), isFalse);
      expect(v.allows('https://n8n.io/'), isFalse);
    });

    testWidgets('«Apri nel browser» gives the page shown last', (tester) async {
      final (v, browser) = await pumpPage(tester);
      v.loaded('http://127.0.0.1:5678/workflow/7');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('localweb.browser')));
      await tester.pump();
      expect(browser.single.toString(), 'http://127.0.0.1:5678/workflow/7');
    });

    testWidgets('a failure is said, and reload clears it', (tester) async {
      final (v, _) = await pumpPage(tester);
      v.failed('Connection refused');
      await tester.pump();
      expect(find.byKey(const ValueKey('localweb.problem')), findsOneWidget);
      expect(find.textContaining('Connection refused'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('localweb.reload')));
      await tester.pump();
      expect(v.reloads, 1);
      expect(find.byKey(const ValueKey('localweb.problem')), findsNothing);
    });

    testWidgets('a deeper page of the same service', (tester) async {
      final (v, _) = await pumpPage(
        tester,
        url: Uri.parse('http://127.0.0.1:5678/home/workflows'),
      );
      expect(v.opened.toString(), 'http://127.0.0.1:5678/home/workflows');
    });
  });

  testWidgets('a page another service owns is not pushed', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await openLocalPage(
      ctx,
      localServiceById('n8n')!,
      url: Uri.parse('http://127.0.0.1:2790/chats'),
    );
    await tester.pump();
    expect(find.byType(LocalWebScreen), findsNothing);
  });
}
