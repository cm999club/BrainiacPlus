// «Ultimo progetto» (spec 2026-10-26-dashboard-board §4.1, §4.4, §6.1): the
// project you were on, big, where you left off and one gesture back to it;
// every button checks the folder first, and the light means real work there.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_frame.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/last_project_tile.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/project_actions.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/recent_projects.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/project_roots_sheet.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show SemanticsAction, SemanticsData;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';

import '../../../support/find_tooltip.dart';

final WorkspaceProject _rete7 = kFakeProjects.first;
final WorkspaceProject _arborurbano = kFakeProjects.last;

/// Records every project page the tile asks for.
class _Pages {
  final opened = <({String path, RunTarget? autoRun, String? openFile})>[];

  void open(
    BuildContext context,
    WidgetRef ref,
    WorkspaceProject project, {
    RunTarget? autoRun,
    String? openFile,
  }) => opened.add((path: project.path, autoRun: autoRun, openFile: openFile));
}

/// The tile alone in a [box] (2×4 at 1440 px by default: wide enough for the
/// text buttons), over [boardOverrides] and then [overrides]. The first
/// pump draws the projects once read; the check behind «Avvia» and the logo
/// land in a Timer event after that, which the zero pump runs.
Future<ProviderContainer> _pumpTile(
  WidgetTester tester, {
  LastProject? last,
  List<WorkspaceProject> projects = kFakeProjects,
  List<WorkspaceProject> modified = const [],
  List<Override> overrides = const [],
  Size box = const Size(692, 304),
}) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      ...boardOverrides(projects: projects, modified: modified, last: last),
      ...overrides,
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(size: box, child: const LastProjectTile()),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(Duration.zero);
  return container;
}

/// Takes the tile down and lets its timers run out.
Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

/// Scrolls [target] into the body's view, taps it and lets the action run.
Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
}

/// Graph settings kept in memory: nothing written under a project folder.
class _MemoryGraphStore implements GraphViewSettingsStore {
  Map<String, Object?>? saved;

  @override
  Future<Map<String, Object?>?> read() async => saved;

  @override
  Future<void> write(Map<String, Object?> json) async => saved = json;
}

bool _lit(WidgetTester tester) =>
    tester.widget<TileFrame>(find.byType(TileFrame)).lit;

/// rete7 with the agent at work on «M9 gamepad» right now.
LastProject _working(TaskStatus status) => LastProject(
  project: _rete7,
  activity: ProjectActivity(
    path: _rete7.path,
    at: kBoardNow,
    kind: ActivityKind.agentTask,
    title: 'M9 gamepad',
    working: status == TaskStatus.queued || status == TaskStatus.running,
    taskStatus: status,
  ),
  working: true,
  lit: true,
  recents: const [],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('below 600 px the secondary buttons are icons', (tester) async {
    final container = await _pumpTile(
      tester,
      last: kLastRete7,
      box: const Size(536, 224),
    );

    expect(tester.takeException(), isNull);
    expect(findTooltip('Chat'), findsOneWidget);
    expect(find.text('Chat'), findsNothing);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Apri'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('name big, kind and when, where you left off', (tester) async {
    final container = await _pumpTile(tester, last: kLastRete7);

    expect(tester.widget<Text>(find.text('rete7')).style!.fontSize, 28);
    expect(find.text('Flutter · ieri alle 23:40'), findsOneWidget);
    expect(find.text('L\'agente ha finito «M9 gamepad»'), findsOneWidget);
    // The light is off: nothing new since the last look.
    expect(_lit(tester), isFalse);

    await _drain(tester, container);
  });

  testWidgets('Apri is the one filled button; Avvia only when the project '
      'can run', (tester) async {
    var container = await _pumpTile(tester, last: kLastRete7);

    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Apri'), findsOneWidget);
    expect(find.text('Avvia'), findsOneWidget);
    await _drain(tester, container);

    container = await _pumpTile(
      tester,
      last: kLastRete7,
      overrides: [projectCanRunCheckProvider.overrideWithValue((_) => false)],
    );
    expect(find.text('Avvia'), findsNothing);
    expect(find.text('Chat'), findsOneWidget);
    await _drain(tester, container);
  });

  testWidgets('Tab reaches «Apri» first: the frame is no focus stop and no '
      'unnamed button of its own', (tester) async {
    final semantics = tester.ensureSemantics();
    final container = await _pumpTile(tester, last: kLastRete7);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(
      find.ancestor(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.widgetWithText(FilledButton, 'Apri'),
      ),
      findsOneWidget,
      reason: 'the first stop is «Apri», not the whole tile',
    );

    // The frame's tap (the look that turns the light off) stays a pointer
    // gesture: no nameless tap action reaches a screen reader.
    final frameInk = find
        .descendant(of: find.byType(TileFrame), matching: find.byType(InkWell))
        .first;
    expect(
      tester
          .getSemantics(frameInk)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );

    semantics.dispose();
    await _drain(tester, container);
  });

  testWidgets('Avvia keeps its place while the check runs: nothing shifts '
      'when the answer lands', (tester) async {
    for (final (layout, box, chat) in [
      ('text', const Size(692, 304), find.text('Chat')),
      ('icon', const Size(536, 224), findTooltip('Chat')),
    ]) {
      final answer = Completer<bool>();
      final pages = _Pages();
      final container = await _pumpTile(
        tester,
        last: kLastRete7,
        box: box,
        overrides: [
          projectCanRunProvider.overrideWith((ref, path) => answer.future),
          projectPageOpenerProvider.overrideWithValue(pages.open),
        ],
      );
      final before = tester.getTopLeft(chat);

      // The slot is held, but unseen, untouchable and out of focus.
      final slot = find.byIcon(AppIcons.play);
      expect(slot, findsOneWidget, reason: layout);
      expect(slot.hitTestable(), findsNothing, reason: layout);
      expect(findTooltip('Avvia'), findsNothing, reason: layout);
      expect(
        Focus.maybeOf(
          tester.element(slot),
          createDependency: false,
        )?.canRequestFocus,
        isNot(isTrue),
        reason: layout,
      );
      await tester.tap(slot, warnIfMissed: false);
      await tester.pump();
      expect(pages.opened, isEmpty, reason: layout);

      answer.complete(true);
      await tester.pump();

      expect(tester.getTopLeft(chat), before, reason: layout);
      expect(slot.hitTestable(), findsOneWidget, reason: layout);
      expect(
        Focus.maybeOf(
          tester.element(slot),
          createDependency: false,
        )?.canRequestFocus,
        isTrue,
        reason: layout,
      );

      await _drain(tester, container);
    }
  });

  testWidgets('Apri opens the page; with the agent at work there, the agents '
      'sheet too', (tester) async {
    var pages = _Pages();
    var container = await _pumpTile(
      tester,
      last: kLastRete7,
      overrides: [projectPageOpenerProvider.overrideWithValue(pages.open)],
    );

    await _tap(tester, find.text('Apri'));
    expect(pages.opened, [(path: '/ws/rete7', autoRun: null, openFile: null)]);
    expect(find.byType(BackgroundAgentsPanel), findsNothing);
    await _drain(tester, container);

    pages = _Pages();
    container = await _pumpTile(
      tester,
      last: _working(TaskStatus.running),
      overrides: [projectPageOpenerProvider.overrideWithValue(pages.open)],
    );

    await _tap(tester, find.text('Apri'));
    expect(pages.opened.single.path, '/ws/rete7');
    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
    await _drain(tester, container);
  });

  testWidgets('Avvia opens the page with autoRun linux', (tester) async {
    final pages = _Pages();
    final container = await _pumpTile(
      tester,
      last: kLastRete7,
      overrides: [projectPageOpenerProvider.overrideWithValue(pages.open)],
    );

    await _tap(tester, find.text('Avvia'));
    expect(pages.opened, [
      (path: '/ws/rete7', autoRun: RunTarget.linux, openFile: null),
    ]);

    await _drain(tester, container);
  });

  testWidgets('a folder deleted meanwhile: no page, a rescan, a SnackBar', (
    tester,
  ) async {
    final pages = _Pages();
    var scans = 0;
    final container = await _pumpTile(
      tester,
      last: kLastRete7,
      overrides: [
        workspaceProjectsProvider.overrideWith((ref) async {
          scans++;
          return kFakeProjects;
        }),
        projectDirExistsProvider.overrideWithValue((_) async => false),
        projectPageOpenerProvider.overrideWithValue(pages.open),
      ],
    );
    expect(scans, 1);

    await _tap(tester, find.text('Apri'));
    await tester.pump();

    expect(pages.opened, isEmpty);
    expect(
      find.text('La cartella di «rete7» non c\'è più: ho riletto i progetti.'),
      findsOneWidget,
    );
    expect(scans, 2);

    await _drain(tester, container);
  });

  testWidgets('a folder deleted meanwhile: every project button rescans, says '
      'so and does nothing else', (tester) async {
    final pages = _Pages();
    final folders = <String>[];
    var scans = 0;
    final container = await _pumpTile(
      tester,
      // The agent at work there: «Apri» would bring the agents sheet too.
      last: _working(TaskStatus.running),
      overrides: [
        workspaceProjectsProvider.overrideWith((ref) async {
          scans++;
          return kFakeProjects;
        }),
        projectDirExistsProvider.overrideWithValue((_) async => false),
        projectPageOpenerProvider.overrideWithValue(pages.open),
        projectFolderOpenerProvider.overrideWithValue(folders.add),
        // Should «Grafo» get through, no isolate and no write to the folder.
        sourceGraphScannerProvider.overrideWithValue(
          const SourceGraphScanner(inIsolate: false),
        ),
        graphViewSettingsStoreProvider.overrideWith(
          (ref, scope) => _MemoryGraphStore(),
        ),
      ],
    );
    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await agentQueueRestored(queue);
    final scope = container.read(activeProjectProvider);
    final chatRequests = container.read(chatOverlayRequestProvider);
    final field = find.byKey(LastProjectTile.agentFieldKey);
    const gone = 'La cartella di «rete7» non c\'è più: ho riletto i progetti.';

    // Every button that reaches ProjectActions; «Agente» reaches it on
    // Enter, and goes last because its field stays open.
    final presses = <String, Future<void> Function()>{
      for (final button in ['Apri', 'Avvia', 'Chat', 'Cartella', 'Grafo'])
        button: () => _tap(tester, find.text(button)),
      'Agente': () async {
        await _tap(tester, find.text('Agente'));
        await tester.enterText(field, 'aggiungi i test');
        await tester.testTextInput.receiveAction(TextInputAction.done);
      },
    };

    expect(scans, 1);
    for (final MapEntry(key: button, value: press) in presses.entries) {
      final scansBefore = scans;
      await press();
      await tester.pump();

      expect(find.text(gone), findsOneWidget, reason: button);
      expect(scans, scansBefore + 1, reason: button);
      expect(pages.opened, isEmpty, reason: button);
      expect(find.byType(BackgroundAgentsPanel), findsNothing, reason: button);
      expect(find.byType(CodeGraphScreen), findsNothing, reason: button);
      expect(folders, isEmpty, reason: button);
      expect(container.read(activeProjectProvider), scope, reason: button);
      expect(
        container.read(chatOverlayRequestProvider),
        chatRequests,
        reason: button,
      );
      expect(queue.state.tasks, isEmpty, reason: button);

      ScaffoldMessenger.of(
        tester.element(find.byType(LastProjectTile)),
      ).removeCurrentSnackBar();
      await tester.pump();
      expect(find.text(gone), findsNothing, reason: button);
    }

    await _drain(tester, container);
  });

  testWidgets('Chat scopes the chat to the project and opens it', (
    tester,
  ) async {
    final container = await _pumpTile(tester, last: kLastRete7);
    final before = container.read(chatOverlayRequestProvider);

    await _tap(tester, find.text('Chat'));

    expect(container.read(activeProjectProvider), '/ws/rete7');
    expect(container.read(chatOverlayRequestProvider), before + 1);

    await _drain(tester, container);
  });

  testWidgets('Agente queues a background task for the project; an empty '
      'prompt does nothing', (tester) async {
    final container = await _pumpTile(tester, last: kLastRete7);
    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await agentQueueRestored(queue);
    final field = find.byKey(const ValueKey('lastProject.agentField'));

    await _tap(tester, find.text('Agente'));
    expect(field, findsOneWidget);
    expect(find.text('Cosa deve fare l\'agente in rete7?'), findsOneWidget);

    await tester.enterText(field, 'aggiungi i test');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    final task = queue.state.tasks.single;
    expect(task.projectPath, '/ws/rete7');
    expect(task.prompt, 'aggiungi i test');
    expect(find.text('Accodato per l\'agente: rete7'), findsOneWidget);
    expect(field, findsNothing);

    await _tap(tester, find.text('Agente'));
    await tester.enterText(field, '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(queue.state.tasks, hasLength(1));

    final element =
        tester.element(find.byType(LastProjectTile)) as ConsumerStatefulElement;
    expect(
      await ProjectActions.enqueueAgent(element, element, _rete7, '   '),
      isNull,
    );
    expect(queue.state.tasks, hasLength(1));

    // Esc closes the field and gives the buttons back.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(field, findsNothing);
    expect(find.text('Agente'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('the agent prompt belongs to its project: another project on '
      'the tile drops it', (tester) async {
    final arborurbano = LastProject(
      project: _arborurbano,
      working: false,
      lit: false,
      recents: [_rete7],
    );
    final shown = StateProvider<LastProject?>((ref) => kLastRete7);
    final container = await _pumpTile(
      tester,
      overrides: [lastProjectProvider.overrideWith((ref) => ref.watch(shown))],
    );
    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await agentQueueRestored(queue);
    final field = find.byKey(LastProjectTile.agentFieldKey);

    Future<void> show(LastProject last) async {
      container.read(shown.notifier).state = last;
      await tester.pump();
    }

    String typed() => tester.widget<TextField>(field).controller!.text;

    Future<void> enterOnTheField() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
    }

    // Typed for rete7, then arborurbano comes onto the tile: its own
    // field opens empty, and Enter there queues nothing.
    await _tap(tester, find.text('Agente'));
    await tester.enterText(field, 'aggiungi i test');
    await show(arborurbano);
    expect(field, findsNothing);
    await _tap(tester, find.text('Agente'));
    expect(
      find.text('Cosa deve fare l\'agente in arborurbano?'),
      findsOneWidget,
    );
    expect(typed(), isEmpty);
    await enterOnTheField();
    expect(queue.state.tasks, isEmpty);
    expect(find.textContaining('Accodato'), findsNothing);

    // Typed for rete7 again, then a round trip through arborurbano:
    // back on rete7 the buttons are back, and «Agente» opens empty.
    await show(kLastRete7);
    await _tap(tester, find.text('Agente'));
    await tester.enterText(field, 'aggiungi i test');
    await show(arborurbano);
    await show(kLastRete7);
    expect(field, findsNothing);
    await _tap(tester, find.text('Agente'));
    expect(typed(), isEmpty);
    await enterOnTheField();
    expect(queue.state.tasks, isEmpty);
    expect(find.textContaining('Accodato'), findsNothing);

    await _drain(tester, container);
  });

  testWidgets('Cartella opens the folder through the opener', (tester) async {
    final folders = <String>[];
    final container = await _pumpTile(
      tester,
      last: kLastRete7,
      overrides: [projectFolderOpenerProvider.overrideWithValue(folders.add)],
    );

    await _tap(tester, find.text('Cartella'));
    expect(folders, ['/ws/rete7']);

    await _drain(tester, container);
  });

  testWidgets('Grafo opens the code graph; the file it comes back with opens '
      'the page on it', (tester) async {
    final pages = _Pages();
    final container = await _pumpTile(
      tester,
      last: kLastRete7,
      overrides: [
        projectPageOpenerProvider.overrideWithValue(pages.open),
        // The sources are read on this isolate (fake time never answers an
        // isolate) and the graph's settings stay in memory.
        sourceGraphScannerProvider.overrideWithValue(
          const SourceGraphScanner(inIsolate: false),
        ),
        graphViewSettingsStoreProvider.overrideWith(
          (ref, scope) => _MemoryGraphStore(),
        ),
      ],
    );

    await _tap(tester, find.text('Grafo'));
    await tester.pump(const Duration(milliseconds: 500));
    final graph = find.byType(CodeGraphScreen);
    expect(graph, findsOneWidget);
    expect(tester.widget<CodeGraphScreen>(graph).projectPath, '/ws/rete7');
    expect(pages.opened, isEmpty);

    // «Apri nell'editor» pops the screen with the file it chose.
    Navigator.of(tester.element(graph)).pop('/ws/rete7/lib/main.dart');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(pages.opened, [
      (path: '/ws/rete7', autoRun: null, openFile: '/ws/rete7/lib/main.dart'),
    ]);

    await _drain(tester, container);
  });

  testWidgets('a recent chip makes that project the shown one', (tester) async {
    final container = await _pumpTile(tester, last: kLastRete7);

    await _tap(tester, find.text('arborurbano'));

    final first = container.read(recentProjectsProvider).first;
    expect(first.path, '/ws/arborurbano');
    expect(first.why, RecentWhy.picked);

    await _drain(tester, container);
  });

  testWidgets('lit after the agent finishes there; a tap turns it off', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      RecentProjectsController.storageKey: jsonEncode([
        RecentProject(
          path: _rete7.path,
          at: DateTime(2026, 10, 26, 8),
          why: RecentWhy.opened,
        ).toJson(),
      ]),
    });
    final done = BackgroundTask(
      id: 'bgtask:1',
      prompt: 'M9 gamepad',
      projectPath: _rete7.path,
      planMode: false,
      status: TaskStatus.completed,
      createdAt: DateTime(2026, 10, 26, 8, 30),
      startedAt: DateTime(2026, 10, 26, 8, 30),
      finishedAt: DateTime(2026, 10, 26, 9),
    );
    final semantics = tester.ensureSemantics();
    final container = await _pumpTile(
      tester,
      overrides: [
        backgroundAgentQueueProvider.overrideWith(
          (ref) => memAgentQueue(seed: [done]),
        ),
      ],
    );
    await tester.pump();
    SemanticsData title() =>
        tester.getSemantics(find.byKey(TileFrame.titleKey)).getSemanticsData();

    expect(find.text('rete7'), findsOneWidget);
    expect(_lit(tester), isTrue);
    // The light is not colour alone (WCAG 1.4.1): the title says it, and
    // a screen reader hears it change.
    expect(title().label, 'Ultimo progetto');
    expect(title().hint, 'Novità da guardare');
    expect(title().flagsCollection.isLiveRegion, isTrue);

    await tester.tap(find.text('rete7'));
    await tester.pump();

    expect(_lit(tester), isFalse);
    expect(container.read(recentProjectsProvider).first.why, RecentWhy.picked);
    expect(title().label, 'Ultimo progetto');
    expect(title().hint, isEmpty);
    expect(title().flagsCollection.isLiveRegion, isFalse);

    semantics.dispose();
    await _drain(tester, container);
  });

  testWidgets('a running task stays lit after a tap', (tester) async {
    final container = await _pumpTile(
      tester,
      overrides: [
        backgroundAgentQueueProvider.overrideWith(
          (ref) => memAgentQueue(
            run:
                (
                  task, {
                  required onStep,
                  required shouldContinue,
                  required signal,
                  required onTeamProgress,
                }) => Completer<AgentRunResult>().future,
          ),
        ),
      ],
    );
    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await agentQueueRestored(queue);
    queue.enqueue('M9 gamepad', projectPath: '/ws/rete7');
    await tester.pump();

    expect(_lit(tester), isTrue);
    final line = find.textContaining(RegExp('^L\'agente sta lavorando a'));
    expect(line, findsOneWidget);
    // Work in progress reads violetSoft, never violet.
    expect(tester.widget<Text>(line).style!.color, HudTheme.violetSoft);

    await tester.tap(find.text('rete7'));
    await tester.pump();
    expect(_lit(tester), isTrue);

    await _drain(tester, container);
  });

  testWidgets('empty: says what to do and offers recently modified projects', (
    tester,
  ) async {
    final container = await _pumpTile(tester, modified: [_arborurbano]);
    await tester.pump();

    expect(find.text('Apri un progetto e lo ritrovi qui'), findsOneWidget);
    expect(find.text('arborurbano'), findsOneWidget);
    expect(_lit(tester), isFalse);

    // A chip puts that project on the tile.
    await _tap(tester, find.text('arborurbano'));
    await tester.pump();
    expect(find.text('Apri un progetto e lo ritrovi qui'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Apri'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('empty with nothing changed lately: asks where to pick up and '
      'offers the projects of the folder', (tester) async {
    final container = await _pumpTile(tester);
    await tester.pump();

    expect(find.text('Da dove riprendiamo?'), findsOneWidget);
    expect(find.text('Apri un progetto e lo ritrovi qui'), findsOneWidget);
    expect(find.text('I tuoi progetti'), findsOneWidget);
    expect(find.text('Modificati di recente'), findsNothing);
    expect(find.text('rete7'), findsOneWidget);

    await _tap(tester, find.text('rete7'));
    await tester.pump();
    expect(find.text('Da dove riprendiamo?'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Apri'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('no projects: one large button, the keys, and what comes '
      'after', (tester) async {
    final container = await _pumpTile(tester, projects: const []);

    expect(find.text('Per cominciare'), findsOneWidget);
    expect(find.text('Crea il tuo primo progetto'), findsOneWidget);
    final button = tester.widget<NewProjectButton>(
      find.byType(NewProjectButton),
    );
    expect(button.large, isTrue);
    expect(find.text('Ctrl+N'), findsOneWidget);
    expect(find.textContaining('Trovi tutto nella cartella'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _drain(tester, container);
  });

  testWidgets('no projects, a narrow widget: the button whole, the steps only '
      'where they fit', (tester) async {
    final container = await _pumpTile(
      tester,
      projects: const [],
      box: const Size(330, 304),
    );

    final tile = tester.getRect(find.byType(TileFrame));
    final folder = tester.getRect(
      find.byKey(const ValueKey('firstProject.folder')),
    );
    expect(tile.contains(folder.bottomRight), isTrue);
    expect(find.textContaining('Trovi tutto nella cartella'), findsNothing);
    expect(tester.takeException(), isNull);

    await _drain(tester, container);
  });

  testWidgets('no projects, but some in another folder: the way to choose it', (
    tester,
  ) async {
    final container = await _pumpTile(tester, projects: const []);

    await tester.tap(find.byKey(const ValueKey('firstProject.folder')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ProjectRootsSheet), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('the first project is being made: how far it is, no second '
      'button', (tester) async {
    final container = await _pumpTile(
      tester,
      projects: const [],
      overrides: [
        projectCreationProvider.overrideWith((ref) => MakingProject()),
      ],
    );

    expect(find.byKey(const ValueKey('np.ghost')), findsOneWidget);
    expect(find.byType(NewProjectButton), findsNothing);

    await _drain(tester, container);
  });

  testWidgets('while the projects load: says so', (tester) async {
    final never = Completer<List<WorkspaceProject>>();
    final container = await _pumpTile(
      tester,
      overrides: [
        workspaceProjectsProvider.overrideWith((ref) => never.future),
      ],
    );

    expect(find.text('Leggo i progetti…'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('projects that cannot be read: says so, and Riprova reads '
      'them again', (tester) async {
    var scans = 0;
    final container = await _pumpTile(
      tester,
      overrides: [
        workspaceProjectsProvider.overrideWith((ref) async {
          scans++;
          throw const FileSystemException('denied');
        }),
      ],
    );

    expect(
      find.text('Non riesco a leggere le cartelle dei progetti.'),
      findsOneWidget,
    );
    expect(scans, 1);

    await _tap(tester, find.text('Riprova'));
    await tester.pump();
    expect(scans, 2);

    await _drain(tester, container);
  });

  test('recently modified: the three latest by folder, git index or HEAD '
      'log; a folder that is gone is skipped', () async {
    final root = Directory.systemTemp.createTempSync('recent_modified');
    addTearDown(() => root.deleteSync(recursive: true));
    final now = DateTime.now();

    WorkspaceProject project(String name) {
      Directory('${root.path}/$name').createSync();
      return WorkspaceProject(
        name: name,
        path: '${root.path}/$name',
        hasLib: true,
      );
    }

    void stamp(String path, Duration ahead) {
      File(path)
        ..createSync(recursive: true)
        ..setLastModifiedSync(now.add(ahead));
    }

    // a: only its folder, modified now. b: its git index an hour ahead.
    // c: its HEAD log two hours ahead (its index older). d: its index
    // three hours ahead. gone: listed, but no longer on disk.
    final a = project('a');
    final b = project('b');
    final c = project('c');
    final d = project('d');
    stamp('${b.path}/.git/index', const Duration(hours: 1));
    stamp('${c.path}/.git/index', const Duration(hours: -5));
    stamp('${c.path}/.git/logs/HEAD', const Duration(hours: 2));
    stamp('${d.path}/.git/index', const Duration(hours: 3));
    final gone = WorkspaceProject(
      name: 'gone',
      path: '${root.path}/gone',
      hasLib: true,
    );

    final container = ProviderContainer(
      overrides: [
        workspaceProjectsProvider.overrideWith(
          (ref) async => [gone, a, b, c, d],
        ),
      ],
    );
    addTearDown(container.dispose);

    final modified = await container.read(
      recentlyModifiedProjectsProvider.future,
    );
    expect([for (final p in modified) p.name], ['d', 'c', 'b']);
  });

  testWidgets('a project of files: its own name, nothing to start, no graph', (
    tester,
  ) async {
    const reel = WorkspaceProject(
      name: 'caffe_del_mattino',
      givenTitle: 'Caffè del mattino',
      path: '/ws/caffe_del_mattino',
      hasLib: false,
      kind: ProjectKind.generic,
      madeOfFiles: true,
    );
    await _pumpTile(
      tester,
      projects: const [reel],
      last: const LastProject(
        project: reel,
        working: false,
        lit: false,
        recents: [],
      ),
      overrides: [projectCanRunProvider.overrideWith((ref, path) => true)],
    );
    expect(find.text('Caffè del mattino'), findsOneWidget);
    expect(find.text('caffe_del_mattino'), findsNothing);
    expect(find.text('Apri'), findsOneWidget);
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Cartella'), findsOneWidget);
    expect(find.text('Avvia'), findsNothing);
    expect(find.text('Grafo'), findsNothing);
  });
}
