// The wide board under the hand: a tile goes where it is dropped, sides and
// corner size it, Alt+arrows do the same from the keyboard, with the
// handles there outside edit mode too. What was saved before stays as it
// was until the first gesture.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/features/dashboard/board/board_canvas.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_gallery.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/custom_panel_tile.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_health_provider.dart';
import 'package:brainiac_plus/features/dashboard/layout/custom_panels.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(1440, 1000),
  bool edit = false,
  bool coreFloats = false,
  Map<String, Object> prefs = const {},
  Set<String> types = kBaseTileIds,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      ...boardOverrides(registry: registryOf(types)),
      systemHealthWatchProvider.overrideWith((ref) {}),
      coreFloatsProvider.overrideWithValue(coreFloats),
    ],
  );
  container.read(boardEditModeProvider.notifier).state = edit;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
    ),
  );
  await tester.pump();
  return container;
}

Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Finder _tile(String id) => find.byKey(ValueKey('tile.$id'));

BoardLayout _board(ProviderContainer c) => c.read(boardControllerProvider);

/// Where every tile really is, after the whole tree is laid out.
Map<String, Rect> _drawn(WidgetTester tester, ProviderContainer c) => {
  for (final t in _board(c).tiles)
    if (_tile(t.id).evaluate().isNotEmpty) t.id: tester.getRect(_tile(t.id)),
};

void _expectNoOverlap(Map<String, Rect> drawn) {
  final all = drawn.entries.toList();
  for (var i = 0; i < all.length; i++) {
    for (var j = i + 1; j < all.length; j++) {
      expect(
        all[i].value.overlaps(all[j].value),
        isFalse,
        reason: '${all[i].key} over ${all[j].key}',
      );
    }
  }
}

/// The mouse over [id]: the handles outside edit mode show only then.
Future<TestGesture> _hover(WidgetTester tester, String id) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(_tile(id)));
  await tester.pump();
  return mouse;
}

void main() {
  testWidgets('dragged by its header a tile lands where it was left, and the '
      'others make room', (tester) async {
    final c = await _pump(tester, edit: true);
    expect(_board(c).isPlaced, isFalse);

    final from = tester.getRect(_tile('projects'));
    final hand = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board.drag.recap'))),
    );
    await hand.moveBy(const Offset(0, -20));
    await tester.pump();
    // It follows the pointer, with its landing place drawn under it.
    expect(find.byKey(const ValueKey('board.landing')), findsOneWidget);
    await hand.moveTo(from.topCenter + const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 300));
    await hand.up();
    await _settle(tester);

    expect(find.byKey(const ValueKey('board.landing')), findsNothing);
    final drawn = _drawn(tester, c);
    expect(drawn['recap']!.top, lessThan(drawn['projects']!.top));
    _expectNoOverlap(drawn);
    expect(_board(c).isPlaced, isTrue);
    await _drain(tester, c);
  });

  testWidgets('an interrupted drag puts everything back', (tester) async {
    final c = await _pump(tester, edit: true);
    final before = _board(c);
    final hand = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board.drag.core'))),
    );
    await hand.moveBy(const Offset(300, 200));
    await tester.pump();
    await hand.cancel();
    await _settle(tester);
    expect(_board(c), before);
    await _drain(tester, c);
  });

  testWidgets('a side pulled sizes the tile finer than a lane', (tester) async {
    final c = await _pump(tester);
    final before = _drawn(tester, c);
    final mouse = await _hover(tester, 'projects');
    final side = find.byKey(const ValueKey('board.edge.projects.right'));
    expect(side, findsOneWidget);
    await mouse.moveTo(tester.getCenter(side));
    await tester.pump();
    await mouse.down(tester.getCenter(side));
    await mouse.moveBy(const Offset(-120, 0));
    await tester.pump();
    // The size, said while pulling.
    expect(find.textContaining('×'), findsWidgets);
    await mouse.up();
    await _settle(tester);

    final after = _drawn(tester, c);
    final column = cellColumnFor(1400);
    expect(
      before['projects']!.width - after['projects']!.width,
      closeTo((120 / column).round() * column, 0.5),
    );
    _expectNoOverlap(after);
    await _drain(tester, c);
  });

  testWidgets('outside edit mode the handles come with the mouse, move the '
      'tile and write at once', (tester) async {
    final c = await _pump(tester);
    final grip = find.byKey(const ValueKey('board.grip.autonomy'));
    expect(grip, findsNothing);
    final mouse = await _hover(tester, 'autonomy');
    expect(grip, findsOneWidget);

    await mouse.down(tester.getCenter(grip));
    await mouse.moveBy(const Offset(400, 0));
    await tester.pump();
    await mouse.up();
    await _settle(tester);

    expect(tester.getRect(_tile('autonomy')).left, greaterThan(20));
    final prefs = await SharedPreferences.getInstance();
    final saved = BoardLayout.tryFromJson(
      jsonDecode(prefs.getString(BoardController.storageKey)!),
    );
    expect(saved!.tiles, _board(c).tiles);
    await _drain(tester, c);
  });

  testWidgets('the ⋯ beside the grip opens the same menu', (tester) async {
    final c = await _pump(tester);
    final mouse = await _hover(tester, 'recap');
    final more = find.byKey(const ValueKey('board.more.recap'));
    await mouse.down(tester.getCenter(more));
    await mouse.up();
    await _settle(tester);
    await tester.tap(find.text('Rimuovi'));
    await _settle(tester);
    expect(_board(c).byId('recap'), isNull);
    await _drain(tester, c);
  });

  testWidgets('Alt+arrows move, Alt+Shift+arrows size', (tester) async {
    final c = await _pump(tester, edit: true);
    Focus.of(
      tester.element(find.byKey(const ValueKey('board.drag.autonomy'))),
    ).requestFocus();
    await tester.pump();
    Future<void> alt(LogicalKeyboardKey key, {bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
    }

    final h = _drawn(tester, c)['autonomy']!.height;
    await alt(LogicalKeyboardKey.arrowUp, shift: true);
    await _settle(tester);
    expect(_drawn(tester, c)['autonomy']!.height, closeTo(h - kCellRow, 0.5));

    final x = tester.getRect(_tile('autonomy')).left;
    await alt(LogicalKeyboardKey.arrowRight);
    await _settle(tester);
    expect(tester.getRect(_tile('autonomy')).left, greaterThan(x));
    _expectNoOverlap(_drawn(tester, c));
    await _drain(tester, c);
  });

  testWidgets('with the Core over the window the others move, and its tile '
      'is still on the board', (tester) async {
    final c = await _pump(tester, edit: true, coreFloats: true);
    expect(_tile('core'), findsNothing);
    final hand = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board.drag.recap'))),
    );
    await hand.moveTo(
      tester.getRect(_tile('projects')).topCenter + const Offset(0, 20),
    );
    await tester.pump();
    final shown = tester.getSize(_tile('autonomy'));
    await hand.up();
    await _settle(tester);

    expect(_board(c).byId('core')?.rect, isNotNull);
    expect(tester.getSize(_tile('autonomy')), shown);
    _expectNoOverlap(_drawn(tester, c));
    await _drain(tester, c);
  });

  testWidgets('with the Core over the window a widget added in a spot leaves '
      'the others as wide as they were', (tester) async {
    final c = await _pump(
      tester,
      edit: true,
      coreFloats: true,
      types: const {'lastProject', 'core', 'quickActions', 'projects', 'usage'},
    );
    c.read(boardControllerProvider.notifier).remove('usage');
    await _settle(tester);
    final before = tester.getSize(_tile('lastProject'));
    final slot = find.text('Aggiungi qui').last;
    await tester.ensureVisible(slot);
    await tester.pump();
    await tester.tap(slot);
    await _settle(tester);
    final card = find.byKey(const ValueKey('gallery.entry.usage'));
    await tester.tap(card);
    await tester.pump();
    await tester.tap(card);
    await _settle(tester);

    expect(_board(c).isPlaced, isTrue);
    expect(tester.getSize(_tile('lastProject')), before);
    expect(_board(c).byId('usage'), isNotNull);
    // One step, one undo.
    c.read(boardControllerProvider.notifier).undo();
    expect(_board(c).byId('usage'), isNull);
    expect(_board(c).isPlaced, isFalse);
    await _drain(tester, c);
  });

  testWidgets('a narrower window lists the tiles again, a wide one finds '
      'them where they were', (tester) async {
    final c = await _pump(tester, edit: true);
    c
        .read(boardControllerProvider.notifier)
        .apply((b) => BoardCanvas.of(b.tiles).moved('recap', 20, 0).applyTo(b));
    await _settle(tester);
    final wide = _drawn(tester, c);

    tester.view.physicalSize = const Size(1100, 1000);
    await _settle(tester);
    _expectNoOverlap(_drawn(tester, c));
    tester.view.physicalSize = const Size(1440, 1000);
    await _settle(tester);
    expect(_drawn(tester, c), wide);
    await _drain(tester, c);
  });

  group('own panels', () {
    late Directory home;
    final realHome = appHomeDir;
    setUp(() {
      home = Directory.systemTemp.createTempSync('board_panels');
      appHomeDir = () => home.path;
    });
    tearDown(() {
      appHomeDir = realHome;
      home.deleteSync(recursive: true);
    });

    test('its folder is hidden from git', () {
      final path = ensureBoardPanelsFolder()!;
      expect(path, p.join(home.path, 'BrainiacPlus', 'plancia'));
      expect(File(p.join(path, '.gitignore')).readAsStringSync(), '*\n');
    });

    test('a panel survives the board being written and read', () {
      final panel = CustomPanel(
        id: 'u-n1',
        kind: CustomPanelKind.note,
        title: 'Spesa',
        color: 0xFFFFC46B,
        path: 'note/spesa.md',
      );
      final tile = BoardTile(
        id: 'custom-1',
        type: kCustomTileType,
        span: const TileSpan(1, 4),
        config: BoardPanel(panel, home.path).toConfig(),
      );
      final back = BoardLayout.tryFromJson(
        jsonDecode(jsonEncode(BoardLayout([tile]).toJson(known: const {}))),
      )!;
      final own = BoardPanel.of(back.tiles.single)!;
      expect(own.panel.title, 'Spesa');
      expect(own.root, home.path);
    });

    test('a config from elsewhere is refused, not guessed', () {
      for (final config in <Map<String, Object?>>[
        {},
        {'panel': 'x', 'root': '/a'},
        {
          'panel': {'id': 'a'},
          'root': 'relative/path',
        },
      ]) {
        expect(
          BoardPanel.of(
            BoardTile(
              id: 'c',
              type: kCustomTileType,
              span: const TileSpan(1, 4),
              config: config,
            ),
          ),
          isNull,
        );
      }
    });
  });

  testWidgets('a panel of your own shows its title and takes a new name', (
    tester,
  ) async {
    final c = await _pump(
      tester,
      edit: true,
      types: const {'core', 'projects', kCustomTileType},
    );
    final id = c
        .read(boardControllerProvider.notifier)
        .add(
          kCustomTileType,
          span: const TileSpan(1, 4),
          multiInstance: true,
          config: BoardPanel(
            CustomPanel(
              id: 'u-b1',
              kind: CustomPanelKind.buttons,
              title: 'Comandi',
              color: 0xFFFFC46B,
              buttons: const [
                PanelButton(PanelButtonAction.ask, 'Riassumi la giornata'),
              ],
            ),
            boardPanelsFolder(),
          ).toConfig(),
        );
    await _settle(tester);
    await tester.ensureVisible(_tile(id));
    await tester.pump();
    expect(find.text('Comandi'), findsWidgets);
    expect(find.textContaining('Riassumi la giornata'), findsWidgets);

    await tester.tap(find.byKey(ValueKey('board.menu.$id')));
    await _settle(tester);
    await tester.tap(find.text('Impostazioni…'));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('board.panel.name')),
      'I miei comandi',
    );
    await tester.tap(find.text('Applica'));
    await _settle(tester);
    expect(BoardPanel.of(_board(c).byId(id)!)!.panel.title, 'I miei comandi');
    await _drain(tester, c);
  });
}
