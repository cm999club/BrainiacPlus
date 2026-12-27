// Edit mode of the board: headers drag to move, corners resize in cell steps
// (touch too), a ⋯ menu per widget does the same from the keyboard, a
// catalogue adds, and the tiles themselves stay out of reach while editing.
// Menu, dialog and catalogue actions write at once; drags wait for the
// debounce, and leaving edit mode writes them.
import 'dart:convert';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_edit.dart';
import 'package:brainiac_plus/features/dashboard/board/board_gallery.dart';
import 'package:brainiac_plus/features/dashboard/board/board_grid.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_frame.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_health_provider.dart';
import 'package:brainiac_plus/features/dashboard/custom_panels/panel_gallery.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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

/// The dashboard at [size] over [prefs], with the four base tiles unless
/// [registry] says otherwise, and edit mode as [edit]; one `pump()` lets the
/// layout load. [reduceMotion] turns the platform's animations off.
Future<ProviderContainer> _pumpBoard(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  Map<String, Object> prefs = const {},
  TileRegistry? registry,
  bool edit = true,
  bool reduceMotion = false,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      ...boardOverrides(registry: registry ?? registryOf(kBaseTileIds)),
      // The Core on the board, not over the window.
      coreFloatsProvider.overrideWithValue(false),
      systemHealthWatchProvider.overrideWith((ref) {}),
    ],
  );
  container.read(boardEditModeProvider.notifier).state = edit;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: reduceMotion
            ? (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              )
            : null,
        home: const Scaffold(body: JarvisDashboard()),
      ),
    ),
  );
  await tester.pump();
  return container;
}

/// Takes the board down and lets its timers and tickers run out.
Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

/// A frame, then long enough for a menu, a dialog or a sheet to finish
/// opening or closing (the Core breathes forever: no pumpAndSettle).
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _tile(String id) => find.byKey(ValueKey('tile.$id'));

/// The card of [id] in the gallery.
Finder _card(String id) => find.byKey(ValueKey('gallery.entry.$id'));

/// Picks [id] in the gallery: the first click shows it, the second adds it.
Future<void> _addFromGallery(WidgetTester tester, String id) async {
  await tester.ensureVisible(_card(id));
  await tester.tap(_card(id));
  await tester.pump();
  await tester.tap(_card(id));
  await _settle(tester);
}

List<String> _ids(ProviderContainer container) => [
  for (final t in container.read(boardControllerProvider).tiles) t.id,
];

TileSpan? _span(ProviderContainer container, String id) =>
    container.read(boardControllerProvider).byId(id)?.span;

/// What the v2 key holds now, as `id w×h`.
Future<List<String>> _saved() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(BoardController.storageKey);
  if (raw == null) return const [];
  final layout = BoardLayout.tryFromJson(jsonDecode(raw))!;
  return [for (final t in layout.tiles) '${t.id} ${t.span}'];
}

/// Opens the ⋯ menu of [id] by pointer.
Future<void> _openMenu(WidgetTester tester, String id) async {
  final button = find.byKey(ValueKey('board.menu.$id'));
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await _settle(tester);
}

/// Opens the ⋯ menu of [id] from the keyboard: focus on the button, Enter.
Future<void> _openMenuByKeyboard(WidgetTester tester, String id) async {
  final icon = find.descendant(
    of: find.byKey(ValueKey('board.menu.$id')),
    matching: find.byType(Icon),
  );
  await tester.ensureVisible(icon);
  Focus.of(tester.element(icon)).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _settle(tester);
}

/// Picks the [index]-th enabled entry of the open menu with the arrows and
/// Enter.
Future<void> _pickByKeyboard(WidgetTester tester, int index) async {
  for (var i = 0; i <= index; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _settle(tester);
}

/// A type with no limits worth the name, to see the raw snap.
final TileType _free = TileType(
  id: 'free',
  label: 'Libero',
  icon: AppIcons.info,
  defaultSpan: const TileSpan(1, 1),
  minSpan: const TileSpan(1, 1),
  maxSpan: const TileSpan(4, 10),
  builder: (_, _) => const SizedBox(),
);

TileType _builtIn(String id) => builtInTileTypes.firstWhere((t) => t.id == id);

void main() {
  test('snapSpan snaps to cells', () {
    TileSpan snap(
      double width,
      double height, {
      TileType? type,
      int lanes = 4,
      TileSpan current = const TileSpan(1, 1),
    }) => snapSpan(
      width: width,
      height: height,
      laneWidth: 338,
      type: type ?? _free,
      lanes: lanes,
      current: current,
    );

    expect(snap(692, 64).w, 2);
    expect(snap(860, 64).w, 2);
    expect(snap(880, 64).w, 3);
    expect(snap(338, 224).h, 3);
    expect(snap(338, 300).h, 4);
    // The Core is at most 3 lanes wide.
    expect(snap(1400, 224, type: _builtIn('core')).w, 3);
    // At 3 lanes no tile is wider than 3, whatever the drag says.
    expect(
      snap(1400, 384, type: _builtIn('projects'), lanes: 3),
      const TileSpan(3, 5),
    );
  });

  test('snapSpan keeps the saved width when only the height changes', () {
    final projects = _builtIn('projects');
    TileSpan snap(double width, double height, {required int lanes}) =>
        snapSpan(
          width: width,
          height: height,
          laneWidth: 338,
          type: projects,
          lanes: lanes,
          current: const TileSpan(4, 5),
        );

    // At 3 lanes Progetti 4×5 is drawn 3 lanes wide (1046 px): a corner
    // pulled down to 6 rows chose no width.
    expect(snap(1046, 464, lanes: 3), const TileSpan(4, 6));
    // At 1 lane the width cannot be chosen at all (min 2 lanes), and never
    // goes below the type's minimum, whatever the drag says.
    expect(snap(338, 464, lanes: 1), const TileSpan(4, 6));
    expect(snap(100, 464, lanes: 1), const TileSpan(4, 6));
    // A width really pulled at 3 lanes is saved reduced (spec §5).
    expect(snap(692, 384, lanes: 3), const TileSpan(2, 5));
  });

  testWidgets('the bar offers Aggiungi widget, Elenco, Ripristina, Fine; '
      'Fine leaves', (tester) async {
    final container = await _pumpBoard(tester);

    expect(find.byType(BoardEditBar), findsOneWidget);
    for (final label in [
      'Aggiungi widget',
      'Crea pannello',
      'Elenco',
      'Ripristina',
      'Fine',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(
      find.text(
        'Trascina un widget dove vuoi, tira un lato o l\'angolo per la misura. '
        'Dalla tastiera: Alt+frecce sposta, Alt+Maiusc+frecce ridimensiona.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Fine'));
    await tester.pump();

    expect(container.read(boardEditModeProvider), isFalse);
    expect(find.byType(BoardEditBar), findsNothing);
    expect(find.byType(TileEditChrome), findsNothing);

    await _drain(tester, container);
  });

  testWidgets('at 3 lanes dragging a header onto another tile moves it there', (
    tester,
  ) async {
    final container = await _pumpBoard(tester, size: const Size(1100, 1600));
    expect(_ids(container), ['core', 'projects', 'autonomy', 'recap']);

    final handle = find.byKey(const ValueKey('board.drag.autonomy'));
    await tester.drag(
      handle,
      tester.getCenter(_tile('core')) - tester.getCenter(handle),
    );
    await _settle(tester);

    expect(_ids(container), ['autonomy', 'core', 'projects', 'recap']);

    await _drain(tester, container);
  });

  testWidgets('dropping a header on the tile right after it moves it after '
      'that tile', (tester) async {
    final container = await _pumpBoard(tester, size: const Size(1100, 1600));
    await tester.ensureVisible(_tile('recap'));
    await tester.pump();

    // «Before recap» is where autonomy already is: the drop steps over it.
    final handle = find.byKey(const ValueKey('board.drag.autonomy'));
    await tester.drag(
      handle,
      tester.getCenter(_tile('recap')) - tester.getCenter(handle),
    );
    await _settle(tester);

    expect(_ids(container), ['core', 'projects', 'recap', 'autonomy']);

    await _drain(tester, container);
  });

  testWidgets('dropping a header on a later tile puts it in that tile\'s '
      'place, as the highlight promises', (tester) async {
    // Tall enough for the Core's header and Autonomia at once.
    final container = await _pumpBoard(tester, size: const Size(1100, 1600));

    // Two places later: the Core lands where Autonomia was, after it.
    final handle = find.byKey(const ValueKey('board.drag.core'));
    await tester.drag(
      handle,
      tester.getCenter(_tile('autonomy')) - tester.getCenter(handle),
    );
    await _settle(tester);
    expect(_ids(container), ['projects', 'autonomy', 'core', 'recap']);

    // Backwards it still lands in the target's place, before it.
    final recap = find.byKey(const ValueKey('board.drag.recap'));
    await tester.drag(
      recap,
      tester.getCenter(_tile('autonomy')) - tester.getCenter(recap),
    );
    await _settle(tester);
    expect(_ids(container), ['projects', 'recap', 'autonomy', 'core']);

    await _drain(tester, container);
  });

  testWidgets('dropping a header on the slot after the last row moves it to '
      'the last place', (tester) async {
    // Tall enough for the Core's header and the trailing slot at once.
    final container = await _pumpBoard(tester, size: const Size(1100, 1600));
    final handle = find.byKey(const ValueKey('board.drag.core'));
    // The holes come first in the board, the trailing slot last.
    final trailing = find.text('Aggiungi qui').last;

    await tester.drag(
      handle,
      tester.getCenter(trailing) - tester.getCenter(handle),
    );
    await _settle(tester);

    expect(_ids(container), ['projects', 'autonomy', 'recap', 'core']);

    await _drain(tester, container);
  });

  testWidgets('dragging the corner resizes in cell steps', (tester) async {
    final container = await _pumpBoard(tester);
    expect(_span(container, 'projects'), const TileSpan(4, 5));

    await tester.drag(
      find.byKey(const ValueKey('board.resize.projects')),
      const Offset(-708, 0),
    );
    await tester.pump();

    expect(_span(container, 'projects'), const TileSpan(2, 5));

    await _drain(tester, container);
  });

  testWidgets('a vertical corner drag resizes; the board does not take it', (
    tester,
  ) async {
    final container = await _pumpBoard(tester);
    final board = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(BoardGrid),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Off the top, so a drag down could scroll the board back if it won.
    board.position.jumpTo(100);
    await tester.pump();

    await tester.drag(
      find.byKey(const ValueKey('board.resize.projects')),
      const Offset(0, 160),
    );
    await tester.pump();

    expect(_span(container, 'projects'), const TileSpan(4, 7));
    expect(board.position.pixels, 100);

    await _drain(tester, container);
  });

  testWidgets('at 3 lanes a resize saves the reduced width', (tester) async {
    final container = await _pumpBoard(tester, size: const Size(1100, 760));

    // Under the 4-row Core the corner is below the fold: bring it in.
    final corner = find.byKey(const ValueKey('board.resize.projects'));
    await tester.ensureVisible(corner);
    await tester.pump();

    // Wider than the window allows: 3 lanes, not the 4 the drag reaches.
    await tester.drag(corner, const Offset(300, 0));
    await tester.pump(BoardController.writeDelay * 2);

    expect(_span(container, 'projects'), const TileSpan(3, 5));
    expect(await _saved(), contains('projects 3×5'));

    await _drain(tester, container);
  });

  testWidgets('at 3 lanes a stretched tile resizes from its saved width', (
    tester,
  ) async {
    final container = await _pumpBoard(tester, size: const Size(1100, 760));
    // Projects does not fit beside the Core: the row closes and the Core,
    // saved 1×4, is drawn across all 3 lanes.
    expect(tester.getSize(_tile('core')).width, 1060);

    // Only the height changes, so the saved width must stay 1.
    await tester.drag(
      find.byKey(const ValueKey('board.resize.core')),
      const Offset(0, 80),
    );
    await tester.pump();

    expect(_span(container, 'core'), const TileSpan(1, 5));

    await _drain(tester, container);
  });

  testWidgets('the ⋯ menu moves, resizes and removes from the keyboard', (
    tester,
  ) async {
    final container = await _pumpBoard(tester);

    // Recap is last: «Sposta dopo» is off, «Sposta prima» is the first entry.
    await _openMenuByKeyboard(tester, 'recap');
    expect(find.text('Sposta prima'), findsOneWidget);
    await _pickByKeyboard(tester, 0);
    expect(_ids(container), ['core', 'projects', 'recap', 'autonomy']);

    await _openMenuByKeyboard(tester, 'recap');
    // Sposta prima · Sposta dopo · Dimensione…
    await _pickByKeyboard(tester, 2);
    expect(find.text('Larghezza: 2 corsie'), findsOneWidget);
    expect(find.text('Altezza: 2 righe'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board.size.w.inc')));
    await tester.pump();
    expect(find.text('Larghezza: 3 corsie'), findsOneWidget);
    await tester.tap(find.text('Applica'));
    await _settle(tester);
    expect(_span(container, 'recap'), const TileSpan(3, 2));

    await _openMenuByKeyboard(tester, 'recap');
    // Sposta prima · Sposta dopo · Dimensione… · Rimuovi
    await _pickByKeyboard(tester, 3);
    expect(_ids(container), ['core', 'projects', 'autonomy']);
    expect(_tile('recap'), findsNothing);

    await _drain(tester, container);
  });

  testWidgets('Rimuovi offers Annulla, and the bar undoes too', (tester) async {
    final container = await _pumpBoard(tester);
    Finder undoButton() => find.byKey(const ValueKey('board.undo'));
    bool undoOn() => tester.widget<TextButton>(undoButton()).onPressed != null;
    expect(undoOn(), isFalse);

    await _openMenu(tester, 'recap');
    await tester.tap(find.text('Rimuovi'));
    await tester.pump();
    expect(_tile('recap'), findsNothing);
    expect(
      find.text('«Riepilogo del giorno» tolto dalla plancia'),
      findsOneWidget,
    );
    expect(undoOn(), isTrue);

    await _settle(tester);
    await tester.tap(find.widgetWithText(SnackBarAction, 'Annulla'));
    await tester.pump();
    expect(_ids(container), ['core', 'projects', 'autonomy', 'recap']);

    await _openMenu(tester, 'autonomy');
    await tester.tap(find.text('Rimuovi'));
    await tester.pump();
    expect(_ids(container), ['core', 'projects', 'recap']);
    await tester.tap(undoButton());
    await tester.pump();
    expect(_ids(container), ['core', 'projects', 'autonomy', 'recap']);

    await _drain(tester, container);
  });

  testWidgets('menu actions and leaving edit mode write at once; drags wait', (
    tester,
  ) async {
    final container = await _pumpBoard(tester);

    await _openMenu(tester, 'recap');
    await tester.tap(find.text('Rimuovi'));
    await tester.pump();
    expect(await _saved(), ['core 1×4', 'projects 4×5', 'autonomy 1×4']);

    await tester.drag(
      find.byKey(const ValueKey('board.resize.projects')),
      const Offset(-708, 0),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(_span(container, 'projects'), const TileSpan(2, 5));
    expect(await _saved(), contains('projects 4×5'));

    await tester.tap(find.text('Fine'));
    await tester.pump();
    expect(await _saved(), contains('projects 2×5'));

    await _drain(tester, container);
  });

  testWidgets('Impostazioni… appears only for types with settings', (
    tester,
  ) async {
    final note = TileType(
      id: 'note',
      label: 'Nota',
      icon: AppIcons.stickyNote,
      defaultSpan: const TileSpan(1, 3),
      minSpan: const TileSpan(1, 2),
      maxSpan: const TileSpan(2, 4),
      builder: (_, tile) =>
          TileFrame(title: 'Nota', child: Text('${tile.config['text'] ?? ''}')),
      settingsBuilder: (context, tile, onChanged) => TextButton(
        onPressed: () => onChanged({'text': 'ciao'}),
        child: Text('Scrivi ciao (ora: ${tile.config['text'] ?? '—'})'),
      ),
    );
    final container = await _pumpBoard(
      tester,
      registry: TileRegistry([_builtIn('core'), note]),
      prefs: _savedV2([('core', 'core', 1, 3), ('note-1', 'note', 1, 3)]),
    );

    await _openMenu(tester, 'core');
    expect(find.text('Dimensione…'), findsOneWidget);
    expect(find.text('Impostazioni…'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);

    await _openMenu(tester, 'note-1');
    await tester.tap(find.text('Impostazioni…'));
    await _settle(tester);
    await tester.tap(find.text('Scrivi ciao (ora: —)'));
    await tester.pump();
    // The dialog shows the draft; the board waits for «Applica».
    expect(find.text('Scrivi ciao (ora: ciao)'), findsOneWidget);
    expect(container.read(boardControllerProvider).byId('note-1')!.config, {});
    await tester.tap(find.text('Applica'));
    await tester.pump();

    expect(container.read(boardControllerProvider).byId('note-1')!.config, {
      'text': 'ciao',
    });
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(BoardController.storageKey), contains('"ciao"'));

    await _drain(tester, container);
  });

  testWidgets('a hole offers «Aggiungi qui»: the gallery puts the widget '
      'there', (tester) async {
    final container = await _pumpBoard(tester);
    container.read(boardControllerProvider.notifier).remove('autonomy');
    await tester.pump();

    await tester.tap(find.text('Aggiungi qui').first);
    await _settle(tester);

    expect(find.byType(PanelGallery), findsOneWidget);
    await _addFromGallery(tester, 'autonomy');

    expect(find.byType(PanelGallery), findsNothing);
    expect(_ids(container), ['core', 'autonomy', 'projects', 'recap']);
    expect(_span(container, 'autonomy'), const TileSpan(2, 4));

    await _drain(tester, container);
  });

  testWidgets("in edit mode a tile's own buttons fire neither by pointer nor "
      'by keyboard', (tester) async {
    var presses = 0;
    final fake = TileType(
      id: 'fake',
      label: 'Finto',
      icon: AppIcons.info,
      defaultSpan: const TileSpan(1, 3),
      minSpan: const TileSpan(1, 1),
      maxSpan: const TileSpan(4, 10),
      builder: (_, _) => KeyedSubtree(
        key: const ValueKey('fake.tile'),
        child: Center(
          child: TextButton(
            onPressed: () => presses++,
            child: const Text('Premi'),
          ),
        ),
      ),
    );
    final container = await _pumpBoard(
      tester,
      registry: TileRegistry([_builtIn('core'), fake]),
      prefs: _savedV2([('core', 'core', 1, 3), ('fake', 'fake', 1, 3)]),
    );

    await tester.tap(find.text('Premi'), warnIfMissed: false);
    await tester.pump();
    expect(presses, 0);

    bool focusInFake() {
      var inside = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        if (e.widget.key == const ValueKey('fake.tile')) inside = true;
        return !inside;
      });
      return inside;
    }

    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusInFake(), isFalse, reason: 'Tab #${i + 1}');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(presses, 0);

    await _drain(tester, container);
  });

  testWidgets("entering and leaving edit mode keeps each tile's state", (
    tester,
  ) async {
    var inits = 0;
    final fake = TileType(
      id: 'fake',
      label: 'Finto',
      icon: AppIcons.info,
      defaultSpan: const TileSpan(1, 3),
      minSpan: const TileSpan(1, 1),
      maxSpan: const TileSpan(4, 10),
      builder: (_, _) => _CountsInits(onInit: () => inits++),
    );
    final container = await _pumpBoard(
      tester,
      edit: false,
      registry: TileRegistry([fake]),
      prefs: _savedV2([('fake', 'fake', 1, 3)]),
    );
    expect(inits, 1);

    container.read(boardEditModeProvider.notifier).state = true;
    await tester.pump();
    expect(find.byType(TileEditChrome), findsOneWidget);
    container.read(boardEditModeProvider.notifier).state = false;
    await tester.pump();

    expect(inits, 1);

    await _drain(tester, container);
  });

  testWidgets('tiles animate only in edit mode, never with reduced motion', (
    tester,
  ) async {
    Iterable<Duration> durations() => tester
        .widgetList<AnimatedPositioned>(find.byType(AnimatedPositioned))
        .map((p) => p.duration);

    var container = await _pumpBoard(tester, edit: false);
    expect(durations(), isNotEmpty);
    expect(durations(), everyElement(Duration.zero));
    await _drain(tester, container);

    container = await _pumpBoard(tester);
    expect(durations(), isNotEmpty);
    expect(durations(), everyElement(const Duration(milliseconds: 220)));
    await _drain(tester, container);

    container = await _pumpBoard(tester, reduceMotion: true);
    expect(durations(), isNotEmpty);
    expect(durations(), everyElement(Duration.zero));
    await _drain(tester, container);
  });

  testWidgets('at 1100×760 the slot after the last row is reachable', (
    tester,
  ) async {
    final container = await _pumpBoard(tester, size: const Size(1100, 760));

    await _openMenu(tester, 'autonomy');
    await tester.tap(find.text('Rimuovi'));
    await _settle(tester);
    expect(_ids(container), ['core', 'projects', 'recap']);

    // 3 lanes: no holes, only the slot after the last row.
    final slot = find.text('Aggiungi qui');
    expect(slot, findsOneWidget);
    await tester.ensureVisible(slot);
    await tester.pump();
    await tester.tap(slot);
    await _settle(tester);

    expect(find.byType(PanelGallery), findsOneWidget);
    expect(_card('autonomy'), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('an unknown tile can be moved and removed, nothing else', (
    tester,
  ) async {
    final container = await _pumpBoard(
      tester,
      prefs: {
        BoardController.storageKey: jsonEncode({
          'version': 2,
          'known': _knownToday,
          'tiles': [
            {
              'id': 'core',
              'type': 'core',
              'span': {'w': 1, 'h': 3},
            },
            {'id': 'weather-1', 'type': 'weather'},
          ],
        }),
      },
    );

    expect(find.byKey(const ValueKey('board.drag.weather-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('board.resize.weather-1')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board.drag.weather-1')),
        matching: find.text('Widget non disponibile'),
      ),
      findsOneWidget,
    );

    await _openMenu(tester, 'weather-1');
    expect(find.text('Sposta prima'), findsOneWidget);
    expect(find.text('Sposta dopo'), findsOneWidget);
    expect(find.text('Rimuovi'), findsOneWidget);
    expect(find.text('Dimensione…'), findsNothing);
    expect(find.text('Impostazioni…'), findsNothing);

    await tester.tap(find.text('Rimuovi'));
    await _settle(tester);
    expect(_ids(container), ['core']);
    expect(await _saved(), ['core 1×3']);

    await _drain(tester, container);
  });

  testWidgets('the empty board opens edit mode and the catalogue', (
    tester,
  ) async {
    final container = await _pumpBoard(
      tester,
      edit: false,
      prefs: {
        BoardController.storageKey: jsonEncode({
          'version': 2,
          'known': _knownToday,
          'tiles': [],
        }),
      },
    );

    await tester.tap(find.byType(OutlinedButton));
    await _settle(tester);

    expect(container.read(boardEditModeProvider), isTrue);
    expect(find.byType(PanelGallery), findsOneWidget);
    // Each entry says what the widget does, not only its name.
    await tester.tap(_card('recap'));
    await tester.pump();
    expect(find.text('Cosa hanno fatto gli agenti oggi'), findsWidgets);

    await _drain(tester, container);
  });

  testWidgets('the size dialog keeps the width when the window has fewer '
      'lanes than the widget needs', (tester) async {
    TileSpan? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showTileSizeDialog(
              context,
              type: _builtIn('recap'),
              current: const TileSpan(2, 2),
              lanes: 1,
            ),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();

    IconButton button(String key) =>
        tester.widget<IconButton>(find.byKey(ValueKey(key)));
    expect(button('board.size.w.inc').onPressed, isNull);
    expect(button('board.size.w.dec').onPressed, isNull);
    expect(button('board.size.h.inc').onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('board.size.h.inc')));
    await tester.pump();
    expect(find.text('Altezza: 3 righe'), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
  });

  testWidgets('«Applica» keeps a width the dialog could not or did not '
      'change', (tester) async {
    TileSpan? chosen;
    var lanes = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showTileSizeDialog(
              context,
              type: _builtIn('projects'),
              current: const TileSpan(4, 5),
              lanes: lanes,
            ),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
    }

    // 1 lane, under the 2 Progetti needs: the width stepper is off, and
    // a height-only change keeps the saved 4 lanes.
    await open();
    await tester.tap(find.byKey(const ValueKey('board.size.h.inc')));
    await tester.pump();
    await tester.tap(find.text('Applica'));
    await tester.pumpAndSettle();
    expect(chosen, const TileSpan(4, 6));

    // 3 lanes, nothing touched: still 4×5, not the 3 the dialog shows.
    lanes = 3;
    await open();
    expect(find.text('Larghezza: 3 corsie'), findsOneWidget);
    await tester.tap(find.text('Applica'));
    await tester.pumpAndSettle();
    expect(chosen, const TileSpan(4, 5));

    // 3 lanes, one lane less chosen: saved reduced, as spec §5 says.
    await open();
    await tester.tap(find.byKey(const ValueKey('board.size.w.dec')));
    await tester.pump();
    await tester.tap(find.text('Applica'));
    await tester.pumpAndSettle();
    expect(chosen, const TileSpan(2, 5));
  });

  testWidgets('the size dialog reads on its night surface under the light '
      'theme too: «+» at AA, the button\'s outline at 3:1', (tester) async {
    // The app follows the system theme; the dialog's surface is night in
    // both, so its controls must not take the light theme's dark ink.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTileSizeDialog(
              context,
              type: _builtIn('recap'),
              current: const TileSpan(2, 2),
              lanes: 4,
            ),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();

    for (final key in ['board.size.w.inc', 'board.size.h.inc']) {
      final button = find.byKey(ValueKey(key));
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      final glyph = tester
          .renderObject<RenderParagraph>(
            find.descendant(of: button, matching: find.text('+')),
          )
          .text
          .style!
          .color!;
      expect(
        contrastRatio(
          Color.alphaBlend(glyph, HudTheme.background),
          HudTheme.background,
        ),
        greaterThanOrEqualTo(4.5),
        reason: '$key glyph $glyph',
      );
      final shape =
          tester
                  .widget<Material>(
                    find.descendant(
                      of: button,
                      matching: find.byType(Material),
                    ),
                  )
                  .shape!
              as OutlinedBorder;
      expect(
        contrastRatio(
          Color.alphaBlend(shape.side.color, HudTheme.background),
          HudTheme.background,
        ),
        greaterThanOrEqualTo(3),
        reason: '$key outline ${shape.side.color}',
      );
    }
  });
}

/// A tile body that counts how many times it is created.
class _CountsInits extends StatefulWidget {
  const _CountsInits({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_CountsInits> createState() => _CountsInitsState();
}

class _CountsInitsState extends State<_CountsInits> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
