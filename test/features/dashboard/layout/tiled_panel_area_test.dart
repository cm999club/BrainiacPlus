import 'package:brainiac_plus/features/dashboard/layout/tiled_layout.dart';
import 'package:brainiac_plus/features/dashboard/layout/tiled_panel_area.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const area = Size(1000, 600);
  final layout = TiledLayout(area, const [
    TiledPanel('a', PanelRect(0, 0, 400, 600)),
    TiledPanel('b', PanelRect(600, 0, 400, 600)),
  ]);

  Future<List<TiledLayout>> pump(WidgetTester tester) async {
    final changes = <TiledLayout>[];
    await tester.binding.setSurfaceSize(area);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TiledPanelArea(
            layout: layout,
            labels: const TiledPanelLabels(
              move: 'Sposta',
              resize: 'Ridimensiona',
            ),
            onChanged: changes.add,
            specs: {
              'a': TiledPanelSpec(builder: (_) => const Text('A')),
              'b': TiledPanelSpec(
                title: 'GIT',
                builder: (_) => const Text('B'),
              ),
            },
          ),
        ),
      ),
    );
    return changes;
  }

  testWidgets(
    'dragging the right edge grows into the free space, up to the neighbour',
    (tester) async {
      final changes = await pump(tester);
      final edge = find.byKey(const ValueKey('tile-a-edge-right'));
      await tester.drag(edge, const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(changes, hasLength(1));
      expect(changes.single.panel('a')!.rect.right, 600 - TiledLayout.gap);
    },
  );

  testWidgets('a panel without its own header gets a title bar', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('GIT'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('Alt+arrow moves, Alt+Shift+arrow resizes, 8 px a step', (
    tester,
  ) async {
    final changes = await pump(tester);
    final grip = find.descendant(
      of: find.byKey(const ValueKey('tile-a')),
      matching: find.byType(Focus),
    );
    Focus.of(
      tester.element(find.byKey(const ValueKey('tile-a-move'))),
    ).requestFocus();
    await tester.pump();
    expect(grip, findsWidgets);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    // a is as tall as the area: it cannot move down.
    expect(changes, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(changes.single.panel('a')!.rect.w, 408);
  });

  group('«Stacca in primo piano» (2026-12-17)', () {
    Future<List<TiledLayout>> pumpWith(
      WidgetTester tester,
      TiledLayout shown, {
      VoidCallback? onNoRoom,
    }) async {
      final changes = <TiledLayout>[];
      await tester.binding.setSurfaceSize(area);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TiledPanelArea(
              layout: shown,
              labels: const TiledPanelLabels(
                move: 'Sposta',
                resize: 'Ridimensiona',
                lift: 'Stacca in primo piano',
                dock: 'Riaggancia nella griglia',
              ),
              onChanged: changes.add,
              onNoRoom: onNoRoom,
              specs: {
                'a': TiledPanelSpec(
                  builder: (_) => const Text('A'),
                  onClose: () {},
                  closeLabel: 'Chiudi',
                ),
                'b': TiledPanelSpec(
                  title: 'GIT',
                  builder: (_) => const Text('B'),
                ),
              },
            ),
          ),
        ),
      );
      return changes;
    }

    testWidgets('every tile offers it: in the title bar, or by the grip', (
      tester,
    ) async {
      await pumpWith(tester, layout);
      expect(find.byKey(const ValueKey('tile-a-lift')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-b-lift')), findsOneWidget);
      // The tile without our bar has its X by the grip too.
      expect(find.byKey(const ValueKey('tile-a-close')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-b-close')), findsNothing);
    });

    testWidgets('lifted, the tile floats where it was and its place stays '
        'empty; «Riaggancia» pins it back there', (tester) async {
      final changes = await pumpWith(tester, layout);
      await tester.tap(find.byKey(const ValueKey('tile-b-lift')));
      await tester.pump();
      final lifted = changes.single;
      expect(lifted.panel('b')!.pinned, isFalse);
      expect(lifted.panel('b')!.rect, layout.panel('b')!.rect);
      expect(lifted.panel('a')!.rect, layout.panel('a')!.rect);

      final back = await pumpWith(tester, lifted);
      await tester.tap(find.byKey(const ValueKey('tile-b-lift')));
      await tester.pump();
      expect(back.single.panel('b')!.pinned, isTrue);
      expect(back.single.panel('b')!.rect, layout.panel('b')!.rect);
    });

    testWidgets('a lifted tile is drawn above the pinned ones', (tester) async {
      final lifted = TiledLayout(area, const [
        TiledPanel('b', PanelRect(200, 0, 400, 600), pinned: false),
        TiledPanel('a', PanelRect(0, 0, 400, 600)),
      ]);
      await pumpWith(tester, lifted);
      final order = [
        for (final e
            in tester
                .widgetList<Positioned>(find.byType(Positioned))
                .map((p) => p.key))
          if (e == const ValueKey('tile-a') || e == const ValueKey('tile-b')) e,
      ];
      expect(order, [const ValueKey('tile-a'), const ValueKey('tile-b')]);
    });

    testWidgets('no room to dock: it stays on top, and the page is told', (
      tester,
    ) async {
      var told = 0;
      final full = TiledLayout(area, const [
        TiledPanel('a', PanelRect(0, 0, 1000, 600)),
        TiledPanel('b', PanelRect(100, 100, 400, 300), pinned: false),
      ]);
      final changes = await pumpWith(tester, full, onNoRoom: () => told++);
      await tester.tap(find.byKey(const ValueKey('tile-b-lift')));
      await tester.pump();
      expect(changes, isEmpty);
      expect(told, 1);
    });
  });
}
