// The grid of the board: it waits for the saved layout instead of sliding
// tiles in, puts every tile where the packing says, never animates a lane
// change, keeps the mic level inside the Core, and keeps a tile it cannot
// draw instead of losing it.
import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_health_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';

/// A saved v2 layout holding [tiles] as `(id, type, w, h)`, written by this
/// build: it knows every built-in type, so none is added on load.
Map<String, Object> _savedV2(List<(String, String, int, int)> tiles) => {
  BoardController.storageKey: jsonEncode({
    'version': 2,
    'known': _knownToday,
    'tiles': [
      for (final (id, type, w, h) in tiles)
        {
          'id': id,
          'type': type,
          'span': {'w': w, 'h': h},
        },
    ],
  }),
};

/// Every built-in tile type: the `known` of a board this build wrote.
final List<String> _knownToday = [for (final t in builtInTileTypes) t.id];

/// The dashboard at [size], over [prefs], with [boardOverrides] and then
/// [overrides]; one `pump()` lets the layout load. The health watch is a
/// no-op unless a test overrides it: its real metrics poll the machine.
Future<ProviderContainer> _pumpBoard(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  Map<String, Object> prefs = const {},
  List<Override> board = const [],
  List<Override> overrides = const [],
  bool settle = true,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      ...(board.isEmpty ? boardOverrides() : board),
      sphereCoreSettings(),
      systemHealthWatchProvider.overrideWith((ref) {}),
      ...overrides,
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
    ),
  );
  if (settle) await tester.pump();
  return container;
}

/// Takes the board down and lets its timers and tickers run out.
Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

Finder _tile(String id) => find.byKey(ValueKey('tile.$id'));

void main() {
  testWidgets('the board fits at 320, 560, 768, 1079, 1100, 1280×720 and '
      '1440×900', (tester) async {
    const sizes = [
      Size(320, 900),
      Size(560, 900),
      Size(768, 900),
      Size(1079, 900),
      Size(1100, 900),
      Size(1280, 720),
      Size(1440, 900),
    ];
    for (final size in sizes) {
      final container = await _pumpBoard(tester, size: size);
      expect(tester.takeException(), isNull, reason: '$size');
      expect(_tile('core'), findsOneWidget, reason: '$size');
      await _drain(tester, container);
    }
  });

  testWidgets('tiles stand where the packing puts them at 1440×900', (
    tester,
  ) async {
    final container = await _pumpBoard(
      tester,
      board: boardOverrides(
        registry: registryOf({...kBaseTileIds, 'lastProject', 'quickActions'}),
      ),
    );

    // The first row is four rows tall and full: Ultimo progetto 2×4, the
    // Core 1×4 and Azioni rapide 1×4 beside it.
    expect(tester.getTopLeft(_tile('lastProject')), const Offset(20, 8));
    expect(tester.getSize(_tile('lastProject')), const Size(692, 304));
    expect(tester.getTopLeft(_tile('core')), const Offset(728, 8));
    expect(tester.getTopLeft(_tile('quickActions')), const Offset(1082, 8));
    expect(tester.getSize(_tile('quickActions')), const Size(338, 304));
    expect(tester.getTopLeft(_tile('projects')), const Offset(20, 328));
    expect(tester.getTopLeft(_tile('autonomy')), const Offset(20, 728));
    expect(tester.getTopLeft(_tile('recap')), const Offset(374, 728));
    expect(tester.getSize(_tile('core')), const Size(338, 304));

    await _drain(tester, container);
  });

  testWidgets('nothing is drawn before the layout is read, then the saved '
      'layout at once', (tester) async {
    final container = await _pumpBoard(
      tester,
      prefs: _savedV2([('projects', 'projects', 4, 5), ('core', 'core', 1, 3)]),
      settle: false,
    );

    // Not the default board sliding into the saved one: nothing at all.
    expect(_tile('core'), findsNothing);
    expect(_tile('projects'), findsNothing);

    await tester.pump();
    expect(tester.getTopLeft(_tile('projects')), const Offset(20, 8));
    expect(tester.getTopLeft(_tile('core')), const Offset(20, 408));

    await _drain(tester, container);
  });

  testWidgets('a lane change does not animate', (tester) async {
    final container = await _pumpBoard(tester);

    void expectStill() {
      final positioned = tester.widgetList<AnimatedPositioned>(
        find.byType(AnimatedPositioned),
      );
      expect(positioned, isNotEmpty);
      for (final p in positioned) {
        expect(p.duration, Duration.zero, reason: '${p.key}');
      }
    }

    expectStill();
    tester.view.physicalSize = const Size(1100, 900);
    await tester.pump();
    expectStill();

    await _drain(tester, container);
  });

  testWidgets('a level tick rebuilds only the Core', (tester) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);

    final builds = <String, int>{};
    TileType counting(String id) {
      final real = builtInTileTypes.firstWhere((t) => t.id == id);
      return TileType(
        id: id,
        label: real.label,
        icon: real.icon,
        defaultSpan: real.defaultSpan,
        minSpan: real.minSpan,
        maxSpan: real.maxSpan,
        builder: (_, _) {
          builds[id] = (builds[id] ?? 0) + 1;
          return const SizedBox();
        },
      );
    }

    final container = await _pumpBoard(
      tester,
      board: boardOverrides(
        level: levels.stream,
        registry: TileRegistry([
          builtInTileTypes.firstWhere((t) => t.id == 'core'),
          counting('autonomy'),
          counting('recap'),
          counting('projects'),
        ]),
      ),
    );

    final afterFirstFrame = {...builds};
    expect(
      afterFirstFrame.keys,
      containsAll(['autonomy', 'recap', 'projects']),
    );

    levels.add(0.3);
    await tester.pump();
    levels.add(0.8);
    await tester.pump();

    expect(builds, afterFirstFrame);
    expect(tester.widget<JarvisCore>(find.byType(JarvisCore)).level, 0.8);

    await _drain(tester, container);
  });

  testWidgets('removing the Core keeps the health watch', (tester) async {
    var watched = 0;
    final container = await _pumpBoard(
      tester,
      prefs: _savedV2([
        ('projects', 'projects', 4, 5),
        ('recap', 'recap', 2, 2),
      ]),
      overrides: [
        systemHealthWatchProvider.overrideWith((ref) {
          watched++;
        }),
      ],
    );

    expect(watched, 1);
    expect(find.byType(JarvisCore), findsNothing);
    expect(_tile('projects'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('an unknown type shows «Widget non disponibile» and stays in '
      'the layout', (tester) async {
    final container = await _pumpBoard(
      tester,
      prefs: _savedV2([('core', 'core', 1, 3), ('weather-1', 'weather', 2, 3)]),
    );

    expect(
      find.descendant(
        of: _tile('weather-1'),
        matching: find.text('Widget non disponibile'),
      ),
      findsOneWidget,
    );
    expect(
      container.read(boardControllerProvider).byId('weather-1')?.type,
      'weather',
    );

    await _drain(tester, container);
  });

  testWidgets('keyboard order is list order', (tester) async {
    final container = await _pumpBoard(tester);

    final tiles = container.read(boardControllerProvider).tiles;
    expect(tiles, isNotEmpty);
    final orders = [
      for (final t in tiles)
        (tester
                    .widget<FocusTraversalOrder>(
                      find
                          .descendant(
                            of: _tile(t.id),
                            matching: find.byType(FocusTraversalOrder),
                          )
                          .first,
                    )
                    .order
                as NumericFocusOrder)
            .order,
    ];
    expect(orders, [for (var i = 0; i < tiles.length; i++) i.toDouble()]);

    await _drain(tester, container);
  });

  testWidgets('an empty board says what to do', (tester) async {
    final container = await _pumpBoard(
      tester,
      prefs: {
        BoardController.storageKey: jsonEncode({
          'version': 2,
          'known': _knownToday,
          'tiles': [],
        }),
      },
    );

    expect(
      find.text('La plancia è vuota: aggiungi un widget.'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(OutlinedButton, 'Personalizza plancia'),
      findsOneWidget,
    );
    expect(container.read(boardControllerProvider), const BoardLayout([]));

    await _drain(tester, container);
  });
}
