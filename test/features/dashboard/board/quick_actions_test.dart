// «Azioni rapide» (spec 2026-10-26-dashboard-board §6.3): the frequent actions
// the user picks, each calling the entry point that already exists and
// showing the key from the help sheet, so the widget and the sheet cannot
// disagree; shelved tabs are never offered.
import 'dart:async';

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/board_packing.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/quick_actions.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/quick_actions_tile.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_health_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart'
    show newProjectWizardOpenProvider;
import 'package:brainiac_plus/features/dashboard/widgets/hud/docked_composer.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/dashboard_shortcuts.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/project_roots_sheet.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_wizard.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';

/// The default five, in the order they show.
const _defaults = [
  'Nuovo progetto',
  'Scrivi al Core',
  'Agenti in background',
  'Personalizza plancia',
  'Scorciatoie',
];

BoardTile _tile([Map<String, Object?> config = const {}]) => BoardTile(
  id: 'quickActions',
  type: 'quickActions',
  span: const TileSpan(1, 4),
  config: config,
);

/// The tile alone in a [width]×[height] box, over [boardOverrides] and then
/// [overrides]; [above] sits over it in a column.
Future<ProviderContainer> _pumpTile(
  WidgetTester tester, {
  double width = 260,
  double height = 420,
  Map<String, Object?> config = const {},
  List<Override> overrides = const [],
  Map<String, WidgetBuilder> routes = const {},
  Widget? above,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [...boardOverrides(), ...overrides],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        routes: routes,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ?above,
                SizedBox(
                  width: width,
                  height: height,
                  child: QuickActionsTile(tile: _tile(config)),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return container;
}

/// Lets a route that was just popped leave: its animation runs in one frame
/// and the route is removed in the next.
Future<void> _pumpOut(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

/// Takes the tile down and lets its timers run out.
Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

QuickAction _action(String id) => kQuickActions.firstWhere((a) => a.id == id);

/// The size of a [w]×[h] tile on the board of a [window] px wide window:
/// the lanes the board makes there, as `BoardGrid` makes them.
Size _tileSize(double window, int w, int h) {
  final board = window - 2 * kBoardSidePadding;
  final lanes = lanesFor(board);
  final rect = cellRect(0, 0, w, h, laneWidthFor(board, lanes));
  return Size(rect.width, rect.height);
}

/// The button of the action [id], and the chip with its keys.
Finder _button(String id) => find.byKey(ValueKey('quickActions.action.$id'));
Finder _keys(String id) => find.byKey(ValueKey('quickActions.keys.$id'));

void main() {
  test('every key shown comes from the help sheet', () {
    // The sheet with every area on: an action is offered only while its tab
    // is on, and then the sheet lists its key (Ctrl+J for «Automazioni»
    // exists only with the area). Checked against the flag-free list, so
    // the test says the same thing whatever kAutomationsEnabled says.
    final sheet = dashboardShortcutEntries(automations: true);
    for (final action in kQuickActions) {
      final help = action.helpAction;
      if (help == null) continue;
      expect(
        sheet.any((e) => e.action == help),
        isTrue,
        reason: '${action.id}: «$help» is not in the help sheet',
      );
    }

    expect(shortcutFor(_action('newProject').helpAction), 'Ctrl+N');
    expect(shortcutFor(_action('askCore').helpAction), 'Ctrl+K');
    expect(shortcutFor(_action('agents').helpAction), 'Ctrl+Shift+A');
    expect(shortcutFor(_action('customize').helpAction), 'Ctrl+Shift+P');
    expect(shortcutFor(_action('shortcuts').helpAction), 'Ctrl+/');
    // No shortcut, no key; and a help action the sheet does not list.
    expect(shortcutFor(_action('projectRoots').helpAction), isNull);
    expect(shortcutFor(null), isNull);
    expect(shortcutFor('Una scorciatoia che non esiste'), isNull);
  });

  test('«Automazioni» shows Ctrl+J only while the sheet promises it: the key '
      'chip comes and goes with the area', () {
    final automations = _action('automations');
    expect(automations.helpAction, 'Automazioni');
    expect(
      shortcutFor(
        automations.helpAction,
        entries: dashboardShortcutEntries(automations: true),
      ),
      'Ctrl+J',
    );
    expect(
      shortcutFor(
        automations.helpAction,
        entries: dashboardShortcutEntries(automations: false),
      ),
      isNull,
    );
  });

  test('the catalogue has unique ids and the defaults are in it', () {
    final ids = [for (final a in kQuickActions) a.id];
    expect(ids.toSet(), hasLength(ids.length));
    expect(ids.toSet().containsAll(kDefaultQuickActionIds), isTrue);
    expect(kDefaultQuickActionIds, [
      'newProject',
      'askCore',
      'agents',
      'customize',
      'shortcuts',
    ]);
  });

  test('shelved tabs are not offered', () {
    // Every tab shelved, whatever the flags say today.
    final offered = [
      for (final a in availableQuickActions(tabEnabled: (_) => false)) a.id,
    ];

    expect(offered, isNot(contains('terminal')));
    expect(offered, isNot(contains('files')));
    expect(offered, isNot(contains('automations')));
    // Everything else is: the shelf only takes what depends on a tab.
    expect(offered, [
      for (final a in kQuickActions)
        if (a.tab == null) a.id,
    ]);
    expect(offered, containsAll(kDefaultQuickActionIds));
  });

  test('an area that is on is offered, in its place in the catalogue', () {
    final offered = [
      for (final a in availableQuickActions(
        tabEnabled: (tab) => tab == NavigationService.tabAutomation,
      ))
        a.id,
    ];

    expect(offered, contains('automations'));
    expect(offered, isNot(contains('terminal')));
    expect(offered, isNot(contains('files')));
    expect(offered.last, 'automations');
  });

  test('an action with a shortcut has the name the help sheet gives it', () {
    // Spec §4.6: one name per action. «Scorciatoie» is the exception: the
    // help sheet calls itself «Queste scorciatoie».
    for (final action in kQuickActions) {
      if (action.helpAction == null || action.id == 'shortcuts') continue;
      expect(action.label, action.helpAction, reason: action.id);
    }
  });

  testWidgets('the defaults are Nuovo progetto, Scrivi al Core, Agenti in '
      'background, Personalizza plancia, Scorciatoie', (tester) async {
    final container = await _pumpTile(tester);

    final tops = [
      for (final label in _defaults) tester.getTopLeft(find.text(label)).dy,
    ];
    expect([...tops]..sort(), tops, reason: 'in this order, top to bottom');
    expect(tops.toSet(), hasLength(_defaults.length));
    // What is not a default is not there.
    expect(find.text('Monitor di sistema'), findsNothing);
    expect(find.text('Cartelle dei progetti'), findsNothing);
    // The keys of the help sheet sit beside the labels.
    for (final keys in ['Ctrl+N', 'Ctrl+K', 'Ctrl+Shift+A', 'Ctrl+Shift+P']) {
      expect(find.text(keys), findsOneWidget, reason: keys);
    }
    expect(find.text('Ctrl+/'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _drain(tester, container);
  });

  testWidgets('narrow in a column, wide in a grid', (tester) async {
    var container = await _pumpTile(tester, width: 260);
    Finder inside(Key key) => find.ancestor(
      of: find.text('Nuovo progetto'),
      matching: find.byKey(key),
    );

    expect(inside(QuickActionsTile.columnKey), findsOneWidget);
    expect(inside(QuickActionsTile.gridKey), findsNothing);
    await _drain(tester, container);

    container = await _pumpTile(tester, width: 692);
    expect(inside(QuickActionsTile.gridKey), findsOneWidget);
    expect(inside(QuickActionsTile.columnKey), findsNothing);
    expect(tester.takeException(), isNull);
    await _drain(tester, container);
  });

  testWidgets('in a lane of 1280×720 every row is one line, its keys on the '
      'right edge', (tester) async {
    final size = _tileSize(1280, 1, 4);
    expect(size.width, closeTo(298, 0.5));
    final container = await _pumpTile(
      tester,
      width: size.width,
      height: size.height,
    );

    final heights = {
      for (final id in kDefaultQuickActionIds)
        tester.getSize(_button(id)).height,
    };
    expect(heights, hasLength(1), reason: 'every row the same height');

    final rights = {
      for (final id in kDefaultQuickActionIds) tester.getTopRight(_keys(id)).dx,
    };
    expect(rights, hasLength(1), reason: 'the keys end on one edge');

    // The keys sit on the line of the name, never under it.
    for (final id in kDefaultQuickActionIds) {
      expect(
        tester.getCenter(_keys(id)).dy,
        closeTo(tester.getCenter(_button(id)).dy, 0.5),
        reason: id,
      );
    }
    expect(tester.takeException(), isNull);

    await _drain(tester, container);
  });

  testWidgets('a column below two lanes, a grid from two lanes', (
    tester,
  ) async {
    // Two of the narrowest lanes and the gap between them.
    expect(QuickActionsTile.gridFrom, 2 * kLaneMinWidth + kBoardGap);

    var container = await _pumpTile(
      tester,
      width: QuickActionsTile.gridFrom - 1,
    );
    expect(find.byKey(QuickActionsTile.columnKey), findsOneWidget);
    await _drain(tester, container);

    container = await _pumpTile(tester, width: QuickActionsTile.gridFrom);
    expect(find.byKey(QuickActionsTile.gridKey), findsOneWidget);
    await _drain(tester, container);
  });

  testWidgets('stretched over three lanes at 1100×760 the cards fill the '
      'tile', (tester) async {
    final size = _tileSize(1100, 3, 4);
    expect(size.width, closeTo(1060, 0.5));
    final container = await _pumpTile(
      tester,
      width: size.width,
      height: size.height,
    );
    expect(tester.takeException(), isNull);

    final grid = find.byKey(QuickActionsTile.gridKey);
    expect(grid, findsOneWidget);
    expect(tester.getSize(grid).height, greaterThan(size.height / 2));

    // Three columns: the first three on a line, the other two under them,
    // every card the same size, the catalogue read left to right.
    final corners = [
      for (final id in kDefaultQuickActionIds) tester.getTopLeft(_button(id)),
    ];
    expect({for (final c in corners.take(3)) c.dy}, hasLength(1));
    expect({for (final c in corners.skip(3)) c.dy}, hasLength(1));
    expect(corners[3].dy, greaterThan(corners[0].dy));
    expect(corners[0].dx, lessThan(corners[1].dx));
    expect(corners[1].dx, lessThan(corners[2].dx));
    expect(corners[3].dx, corners[0].dx);
    expect({
      for (final id in kDefaultQuickActionIds) tester.getSize(_button(id)),
    }, hasLength(1));

    await _drain(tester, container);
  });

  testWidgets('on two lanes at 1440×900 the grid has two columns', (
    tester,
  ) async {
    final size = _tileSize(1440, 2, 4);
    expect(size.width, closeTo(692, 0.5));
    final container = await _pumpTile(
      tester,
      width: size.width,
      height: size.height,
    );
    expect(tester.takeException(), isNull);

    final grid = find.byKey(QuickActionsTile.gridKey);
    expect(tester.getSize(grid).height, greaterThan(size.height / 2));
    final tops = [
      for (final id in kDefaultQuickActionIds)
        tester.getTopLeft(_button(id)).dy,
    ];
    expect(tops[0], tops[1]);
    expect(tops[2], tops[3]);
    expect(tops.toSet(), hasLength(3));

    await _drain(tester, container);
  });

  testWidgets('nothing overflows, from the narrowest lane to three lanes '
      'stretched', (tester) async {
    // (window, w, h): the default 1×4, the smallest 1×2, the largest 2×4,
    // and the tile stretched over three lanes, in the windows the board
    // knows.
    const sizes = [
      (375.0, 1, 4),
      (560.0, 1, 2),
      (1100.0, 3, 2),
      (1100.0, 3, 4),
      (1280.0, 1, 2),
      (1280.0, 1, 4),
      (1280.0, 2, 4),
      (1440.0, 1, 4),
      (1440.0, 2, 2),
      (1440.0, 2, 4),
      (2560.0, 1, 4),
      (2560.0, 2, 4),
    ];
    for (final (window, w, h) in sizes) {
      for (final config in [
        const <String, Object?>{},
        {
          'actions': [for (final a in availableQuickActions()) a.id],
        },
      ]) {
        final size = _tileSize(window, w, h);
        final container = await _pumpTile(
          tester,
          width: size.width,
          height: size.height,
          config: config,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '$w×$h at $window: ${config.isEmpty ? 'defaults' : 'all'}',
        );
        await _drain(tester, container);
      }
    }
  });

  testWidgets('it scrolls when the list does not fit', (tester) async {
    final container = await _pumpTile(
      tester,
      height: 150,
      config: {
        'actions': [for (final a in availableQuickActions()) a.id],
      },
    );

    expect(tester.takeException(), isNull);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(QuickActionsTile),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    await _drain(tester, container);
  });

  testWidgets('unknown and shelved ids are ignored; none left says what to '
      'do', (tester) async {
    var container = await _pumpTile(
      tester,
      config: {
        'actions': ['weather', 'terminal', 'shortcuts', 7, null],
      },
    );
    expect(find.text('Scorciatoie'), findsOneWidget);
    expect(find.text('Terminale'), findsNothing);
    expect(find.text('Nuovo progetto'), findsNothing);
    expect(tester.takeException(), isNull);
    await _drain(tester, container);

    // A choice of nothing shows nothing, and says where to choose.
    container = await _pumpTile(tester, config: {'actions': <String>[]});
    expect(find.text('Nuovo progetto'), findsNothing);
    expect(
      find.text(
        'Nessuna azione scelta: scegline dalle Impostazioni del widget, in '
        'modifica (menu ⋯).',
      ),
      findsOneWidget,
    );
    await _drain(tester, container);

    // A config that is not a list is no choice: the defaults.
    container = await _pumpTile(tester, config: {'actions': 'tutte'});
    expect(find.text('Nuovo progetto'), findsOneWidget);
    await _drain(tester, container);
  });

  testWidgets('Scrivi al Core puts the cursor in the docked composer', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    final container = await _pumpTile(
      tester,
      overrides: [dockedComposerFocusProvider.overrideWithValue(node)],
      above: TextField(focusNode: node),
    );
    expect(node.hasFocus, isFalse);

    await tester.tap(find.text('Scrivi al Core'));
    await tester.pump();

    expect(node.hasFocus, isTrue);

    await _drain(tester, container);
  });

  testWidgets('Personalizza plancia enters edit mode', (tester) async {
    final container = await _pumpTile(tester);
    expect(container.read(boardEditModeProvider), isFalse);

    await tester.tap(find.text('Personalizza plancia'));
    await tester.pump();

    expect(container.read(boardEditModeProvider), isTrue);

    await _drain(tester, container);
  });

  testWidgets('Agenti in background shows how many run', (tester) async {
    final container = await _pumpTile(
      tester,
      overrides: [
        // A run that never completes: whatever is enqueued stays active.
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
    // Nothing at work: no chip, not a «0».
    expect(find.text('0'), findsNothing);

    final queue = container.read(backgroundAgentQueueProvider.notifier);
    await agentQueueRestored(queue);
    queue.enqueue('uno');
    queue.enqueue('due');
    await tester.pump();

    // The clock of memAgentQueue moves on by a microsecond per read, so the
    // two tasks have two ids; one runs and the other waits.
    expect(
      container
          .read(backgroundAgentQueueProvider)
          .tasks
          .map((t) => t.id)
          .toSet()
          .length,
      2,
    );
    expect(find.text('2'), findsOneWidget);
    // The count takes the place of the keys: on the line of the name, at
    // the edge where the other keys end.
    expect(_keys('agents'), findsNothing);
    expect(
      tester.getCenter(find.text('2')).dy,
      closeTo(tester.getCenter(_button('agents')).dy, 0.5),
    );
    expect(
      tester.getTopRight(find.text('2')).dx + 6,
      closeTo(tester.getTopRight(_keys('newProject')).dx, 0.5),
    );
    expect(tester.takeException(), isNull);

    await _drain(tester, container);
  });

  testWidgets('the entry points open: agents, shortcuts, the folders, the '
      'new project, the runs', (tester) async {
    final container = await _pumpTile(
      tester,
      width: 692,
      config: {
        'actions': [
          'newProject',
          'agents',
          'projectRoots',
          'shortcuts',
          'agentRuns',
        ],
      },
      routes: {AppRoutes.agentRuns: (_) => const Text('pagina delle run')},
    );

    await tester.tap(find.text('Agenti in background'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
    Navigator.of(tester.element(find.byType(BackgroundAgentsPanel))).pop();
    await _pumpOut(tester);
    expect(find.byType(BackgroundAgentsPanel), findsNothing);

    await tester.tap(find.text('Scorciatoie'));
    await tester.pump();
    expect(find.text('Scorciatoie da tastiera'), findsOneWidget);
    await tester.tap(find.text('Chiudi'));
    await _pumpOut(tester);
    expect(find.text('Scorciatoie da tastiera'), findsNothing);

    await tester.tap(find.text('Cartelle dei progetti'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ProjectRootsSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(ProjectRootsSheet))).pop();
    await _pumpOut(tester);
    expect(find.byType(ProjectRootsSheet), findsNothing);

    await tester.tap(find.text('Nuovo progetto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(NewProjectWizard), findsOneWidget);
    expect(container.read(newProjectWizardOpenProvider), isTrue);
    Navigator.of(tester.element(find.byType(NewProjectWizard))).pop();
    await _pumpOut(tester);
    expect(container.read(newProjectWizardOpenProvider), isFalse);

    await tester.tap(find.text('Esecuzioni degli agenti'));
    await _pumpOut(tester);
    expect(find.text('pagina delle run'), findsOneWidget);

    await _drain(tester, container);
  });

  group('Monitor di sistema', () {
    const channel = MethodChannel('mixin.one/flutter_multi_window');

    /// The multi-window plugin answering [onCall]; every call is recorded.
    List<MethodCall> mockWindows(
      WidgetTester tester,
      Future<Object?> Function(MethodCall call) onCall,
    ) {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) {
        calls.add(call);
        return onCall(call);
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      return calls;
    }

    testWidgets('opens the monitor in its own window', (tester) async {
      final calls = mockWindows(tester, (call) async => 7);
      final container = await _pumpTile(
        tester,
        config: {
          'actions': ['systemMonitor'],
        },
      );

      await tester.tap(find.text('Monitor di sistema'));
      await tester.pump();
      await tester.pump();

      final create = calls.firstWhere((c) => c.method == 'createWindow');
      expect('${create.arguments}', contains('monitor'));
      expect(find.byType(SnackBar), findsNothing);

      await _drain(tester, container);
    });

    testWidgets('says why when the window does not open', (tester) async {
      mockWindows(
        tester,
        (call) async =>
            throw PlatformException(code: 'no-window', message: 'niente'),
      );
      final container = await _pumpTile(
        tester,
        config: {
          'actions': ['systemMonitor'],
        },
      );

      await tester.tap(find.text('Monitor di sistema'));
      await tester.pump();
      await tester.pump();

      expect(
        find.textContaining(
          'Non ho potuto aprire la finestra: PlatformException(no-window, '
          'niente',
        ),
        findsOneWidget,
      );

      await _drain(tester, container);
    });
  });

  testWidgets('in edit mode the ⋯ menu opens the settings and «Applica» '
      'changes the tile', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        ...boardOverrides(registry: registryOf({'quickActions'})),
        systemHealthWatchProvider.overrideWith((ref) {}),
      ],
    );
    container.read(boardEditModeProvider.notifier).state = true;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();
    expect(find.text('Monitor di sistema'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('board.menu.quickActions')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Impostazioni…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Monitor di sistema'));
    await tester.pump();

    // The dialog shows the draft; the board waits for «Applica».
    expect(
      container.read(boardControllerProvider).byId('quickActions')!.config,
      isEmpty,
    );
    await tester.tap(find.text('Applica'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      container.read(boardControllerProvider).byId('quickActions')!.config,
      {
        'actions': [
          'newProject',
          'askCore',
          'agents',
          'customize',
          'shortcuts',
          'systemMonitor',
        ],
      },
    );
    expect(find.text('Monitor di sistema'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('under the light theme the settings dialog still draws an '
      'unchecked box that shows on its night surface', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        ...boardOverrides(registry: registryOf({'quickActions'})),
        systemHealthWatchProvider.overrideWith((ref) {}),
      ],
    );
    container.read(boardEditModeProvider.notifier).state = true;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: JarvisDashboard()),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('board.menu.quickActions')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Impostazioni…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final unchecked = find.byWidgetPredicate(
      (w) => w is Checkbox && w.value == false,
    );
    expect(unchecked, findsWidgets);
    for (final element in unchecked.evaluate()) {
      final box = element.widget as Checkbox;
      final theme = Theme.of(element);
      // What an unchecked, enabled box paints its border with.
      final border =
          box.side?.color ??
          theme.checkboxTheme.side?.color ??
          theme.colorScheme.onSurfaceVariant;
      expect(
        contrastRatio(
          Color.alphaBlend(border, HudTheme.background),
          HudTheme.background,
        ),
        greaterThanOrEqualTo(3),
        reason: 'border $border',
      );
    }

    await _drain(tester, container);
  });

  testWidgets('the settings choose what shows', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final type = builtInTileTypes.firstWhere((t) => t.id == 'quickActions');
    final received = <Map<String, Object?>>[];
    var config = <String, Object?>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => type.settingsBuilder!(
                context,
                _tile(config),
                (next) => setState(() {
                  received.add(next);
                  config = next;
                }),
              ),
            ),
          ),
        ),
      ),
    );

    // One line per available action, the defaults ticked, with the key.
    final tiles = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(tiles, hasLength(availableQuickActions().length));
    expect(
      {for (final t in tiles) ((t.title! as Text).data!): t.value},
      {
        for (final a in availableQuickActions())
          a.label: kDefaultQuickActionIds.contains(a.id),
      },
    );
    expect(find.text('Ctrl+Shift+P'), findsOneWidget);
    expect(find.text('Terminale'), findsNothing);

    await tester.tap(find.text('Monitor di sistema'));
    await tester.pump();
    expect(received.single, {
      'actions': [
        'newProject',
        'askCore',
        'agents',
        'customize',
        'shortcuts',
        'systemMonitor',
      ],
    });

    // Unticking takes one away; the rest keep the catalogue's order.
    await tester.tap(find.text('Scrivi al Core'));
    await tester.pump();
    expect(received.last, {
      'actions': [
        'newProject',
        'agents',
        'customize',
        'shortcuts',
        'systemMonitor',
      ],
    });
    // A new map each time: the one in the layout is immutable.
    expect(identical(received.first, received.last), isFalse);
  });

  testWidgets('the settings keep the ids they do not offer now', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // «Terminale» is on a shelved tab, «meteo» comes from a newer version:
    // neither is offered, both stay for when they are.
    expect(
      availableQuickActions().map((a) => a.id),
      isNot(contains('terminal')),
    );

    final type = builtInTileTypes.firstWhere((t) => t.id == 'quickActions');
    final received = <Map<String, Object?>>[];
    var config = <String, Object?>{
      'actions': ['terminal', 'newProject', 'meteo'],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => type.settingsBuilder!(
                context,
                _tile(config),
                (next) => setState(() {
                  received.add(next);
                  config = next;
                }),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Monitor di sistema'));
    await tester.pump();
    expect(received.last['actions'], [
      'newProject',
      'systemMonitor',
      'terminal',
      'meteo',
    ]);

    await tester.tap(find.text('Nuovo progetto'));
    await tester.pump();
    expect(received.last['actions'], ['systemMonitor', 'terminal', 'meteo']);
  });
}
