import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/agent_sandbox_store.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show runSandboxProvider;
import 'package:brainiac_plus/features/ai_assistant/providers/agent_sandbox_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_sandbox_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory home;
  late Directory project;
  late AgentSandboxStore store;

  setUp(() {
    home = Directory.systemTemp.createTempSync('bp-sbp-home');
    project = Directory.systemTemp.createTempSync('bp-sbp-proj');
    store = AgentSandboxStore(home: home.path);
  });
  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester tester, {SandboxState? sandboxState}) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          agentSandboxStoreProvider.overrideWithValue(store),
          if (sandboxState != null)
            runSandboxReadyProvider.overrideWith(
              (ref, path) async => sandboxState,
            ),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProjectSandboxPanel(projectPath: project.path)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the switch is off and the warning says Docker equals root', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text("L'agente può usare Docker"), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('sandbox-docker')))
          .value,
      isFalse,
    );
    final warning = tester.widget<Text>(
      find.byKey(const ValueKey('sandbox-docker-warning')),
    );
    expect(warning.data, contains('ogni file del computer'));
    expect(warning.data, contains('token'));
  });

  testWidgets('turning it on is saved, and the panel reads it back', (
    tester,
  ) async {
    await pump(tester);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sandbox-docker')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(store.dockerAllowed(project.path), isTrue);

    await pump(tester);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('sandbox-docker')))
          .value,
      isTrue,
    );

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sandbox-docker')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(store.dockerAllowed(project.path), isFalse);
  });

  testWidgets('a write that fails leaves the switch off and says so', (
    tester,
  ) async {
    final blocker = File('${home.path}/blocker')..writeAsStringSync('x');
    store = AgentSandboxStore(home: blocker.path);
    await pump(tester);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sandbox-docker')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('sandbox-docker')))
          .value,
      isFalse,
    );
    expect(find.textContaining('Non sono riuscito'), findsOneWidget);
  });

  testWidgets(
    'without bubblewrap the panel says only the lexical rule is left',
    (tester) async {
      await pump(tester, sandboxState: const SandboxUnavailable());
      expect(
        find.text(
          'Su questo computer bubblewrap non parte: `run` è difeso solo dalla '
          'regola che rifiuta i comandi che nominano le cartelle dei token.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('with a working sandbox the panel does not say that', (
    tester,
  ) async {
    await pump(tester, sandboxState: const SandboxReady());
    expect(find.textContaining('bubblewrap non parte'), findsNothing);
  });

  testWidgets('the panel says whether the kernel adds Landlock', (
    tester,
  ) async {
    await pump(tester, sandboxState: const SandboxReady(landlockAbi: 12));
    expect(find.textContaining('Landlock, ABI 12'), findsOneWidget);
  });

  testWidgets(
    'without Landlock the panel says the sandbox is bubblewrap only',
    (tester) async {
      await pump(tester, sandboxState: const SandboxReady());
      expect(find.textContaining('solo bubblewrap'), findsOneWidget);
    },
  );

  testWidgets('while it is not known yet the panel says nothing', (
    tester,
  ) async {
    final never = Completer<SandboxState>();
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          agentSandboxStoreProvider.overrideWithValue(store),
          runSandboxReadyProvider.overrideWith((ref, path) => never.future),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProjectSandboxPanel(projectPath: project.path)),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('bubblewrap non parte'), findsNothing);
    expect(find.textContaining('girano in una sandbox'), findsNothing);
  });

  testWidgets('an error while checking shows the notice, and the hint '
      'no longer claims a sandbox', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          agentSandboxStoreProvider.overrideWithValue(store),
          runSandboxReadyProvider.overrideWith(
            (ref, path) => Future<SandboxState>.error(StateError('boom')),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProjectSandboxPanel(projectPath: project.path)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('bubblewrap non parte'), findsOneWidget);
    expect(find.textContaining('girano in una sandbox'), findsNothing);
  });

  testWidgets('the provider follows the RunSandbox it is given', (
    tester,
  ) async {
    final c1 = ProviderContainer(
      overrides: [
        runSandboxProvider.overrideWithValue(
          RunSandbox(home: home.path, bwrap: '/nonexistent/bwrap', log: (_) {}),
        ),
      ],
    );
    addTearDown(c1.dispose);
    expect(
      await tester.runAsync(
        () => c1.read(runSandboxReadyProvider(project.path).future),
      ),
      isA<SandboxUnavailable>(),
    );

    // No sandbox object: tests and other platforms count as ready. Read in
    // real time: an autoDispose provider schedules its own disposal.
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    expect(
      await tester.runAsync(
        () => c2.read(runSandboxReadyProvider(project.path).future),
      ),
      isA<SandboxReady>(),
    );
  });

  testWidgets('a refusing sandbox says why, in its own notice', (tester) async {
    await pump(
      tester,
      sandboxState: const SandboxRefusing(
        '/home/x/.brainiac non è una cartella vera: rimettila come cartella '
        'vera e riprova',
      ),
    );
    expect(
      find.text(
        'I comandi `run` sono rifiutati: /home/x/.brainiac non è una cartella '
        'vera: rimettila come cartella vera e riprova.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('bubblewrap non parte'), findsNothing);
    expect(find.textContaining('girano in una sandbox'), findsNothing);
  });

  testWidgets('the hint says Docker is hidden only while the switch is off', (
    tester,
  ) async {
    await pump(tester, sandboxState: const SandboxReady());
    expect(find.textContaining('LXD e Docker sono nascosti'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sandbox-docker')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(store.dockerAllowed(project.path), isTrue);
    expect(find.textContaining('LXD e Docker sono nascosti'), findsNothing);
    expect(find.textContaining('Docker è raggiungibile'), findsOneWidget);
  });

  testWidgets('a ready sandbox shows no notice at all', (tester) async {
    await pump(tester, sandboxState: const SandboxReady());
    expect(find.textContaining('rifiutati'), findsNothing);
    expect(find.textContaining('bubblewrap non parte'), findsNothing);
    expect(find.textContaining('girano in una sandbox'), findsOneWidget);
  });

  group('each project is judged on its own', () {
    late Directory other;
    setUp(() => other = Directory.systemTemp.createTempSync('bp-sbp-other'));
    tearDown(() => other.deleteSync(recursive: true));

    Widget panelFor(String path, List<Override> overrides) => ProviderScope(
      overrides: [
        agentSandboxStoreProvider.overrideWithValue(store),
        ...overrides,
      ],
      child: MaterialApp(
        home: Scaffold(body: ProjectSandboxPanel(projectPath: path)),
      ),
    );

    testWidgets('the panel asks about its own project', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final asked = <String>[];
      final overrides = [
        runSandboxReadyProvider.overrideWith((ref, path) async {
          asked.add(path);
          return path == project.path
              ? const SandboxRefusing('~/.gcm punta qui: toglilo')
              : const SandboxReady();
        }),
      ];
      await tester.pumpWidget(panelFor(project.path, overrides));
      await tester.pumpAndSettle();
      expect(find.textContaining('~/.gcm punta qui'), findsOneWidget);

      await tester.pumpWidget(panelFor(other.path, overrides));
      await tester.pumpAndSettle();
      expect(find.textContaining('rifiutati'), findsNothing);
      expect(find.textContaining('girano in una sandbox'), findsOneWidget);
      expect(asked, containsAll([project.path, other.path]));
    });

    testWidgets('opening the panel again asks again', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          agentSandboxStoreProvider.overrideWithValue(store),
          runSandboxReadyProvider.overrideWith((ref, path) async {
            calls++;
            return calls == 1
                ? const SandboxReady()
                : const SandboxRefusing('cambiato');
          }),
        ],
      );
      addTearDown(container.dispose);
      Widget app(bool open) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: open
                ? ProjectSandboxPanel(projectPath: project.path)
                : const SizedBox(),
          ),
        ),
      );
      await tester.pumpWidget(app(true));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.textContaining('rifiutati'), findsNothing);

      await tester.pumpWidget(app(false)); // the panel is closed
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(true)); // and opened again
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.textContaining('cambiato'), findsOneWidget);
    });

    testWidgets('the provider gives the sandbox the project path', (
      tester,
    ) async {
      // A bwrap that always starts, and `~/.gcm` linked to the folder that
      // holds the project: refusing there, ready elsewhere.
      final fake = File('${home.path}/fake-bwrap')
        ..writeAsStringSync('#!/bin/sh\nexit 0\n');
      Process.runSync('chmod', ['+x', fake.path]);
      final parent = project.parent.createTempSync('bp-sbp-projects');
      addTearDown(() => parent.deleteSync(recursive: true));
      final inner = Directory('${parent.path}/app')..createSync();
      Link('${home.path}/.gcm').createSync(parent.path);
      final c = ProviderContainer(
        overrides: [
          runSandboxProvider.overrideWithValue(
            RunSandbox(
              home: home.path,
              bwrap: fake.path,
              log: (_) {},
              runUserDir: '${home.path}/no-run-user',
              listeningSockets: () => const [],
              dockerSockets: const [],
              lxdSockets: const [],
              hiddenDirs: const [],
              sshAuthSock: '',
              sshAgentTmp: '${home.path}/no-tmp',
              tmpDir: '',
              ghConfigDir: '',
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      final here = await tester.runAsync(
        () => c.read(runSandboxReadyProvider(inner.path).future),
      );
      expect(here, isA<SandboxRefusing>());
      expect((here as SandboxRefusing).reason, contains('~/.gcm'));
      expect(
        await tester.runAsync(
          () => c.read(runSandboxReadyProvider(other.path).future),
        ),
        isA<SandboxReady>(),
      );
    });
  });
}
