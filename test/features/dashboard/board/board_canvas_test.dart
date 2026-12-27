// La geometria della plancia larga: chi si sposta, chi fa posto, chi cede.
import 'dart:math';

import 'package:brainiac_plus/features/dashboard/board/board_canvas.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/board_packing.dart';
import 'package:flutter_test/flutter_test.dart';

BoardTile _t(String id, int w, int h) =>
    BoardTile(id: id, type: id, span: TileSpan(w, h));

BoardTile _at(String id, int x, int y, int w, int h) => BoardTile(
  id: id,
  type: id,
  span: BoardCanvas.spanFor(BoardRect(x, y, w, h)),
  rect: BoardRect(x, y, w, h),
);

void _sound(BoardCanvas c) {
  final all = c.rects.values.toList();
  for (var i = 0; i < all.length; i++) {
    expect(all[i].x, greaterThanOrEqualTo(0));
    expect(all[i].y, greaterThanOrEqualTo(0));
    expect(all[i].right, lessThanOrEqualTo(kCanvasColumns));
    for (var j = i + 1; j < all.length; j++) {
      expect(all[i].overlaps(all[j]), isFalse, reason: '$c');
    }
  }
  // Nessuna fascia vuota da un lato all'altro.
  for (var y = 0; y < c.rows; y++) {
    expect(
      all.any((r) => r.y <= y && y < r.bottom),
      isTrue,
      reason: 'riga $y vuota: $c',
    );
  }
}

void main() {
  test('senza posti scelti è la plancia di prima, al pixel', () {
    const width = 1240.0;
    final lane = laneWidthFor(width, 4);
    final canvas = BoardCanvas.of(kDesignedBoard);
    for (final p in packBoard(kDesignedBoard, 4).tiles) {
      final was = cellRect(p.lane, p.row, p.w, p.h, lane);
      final now = canvasRectPx(canvas.rects[p.tile.id]!, width);
      expect(now.left, closeTo(was.left, 1e-9));
      expect(now.top, closeTo(was.top, 1e-9));
      expect(now.width, closeTo(was.width, 1e-9));
      expect(now.height, closeTo(was.height, 1e-9));
    }
    // E salvarla così non inventa posti.
    const board = BoardLayout(kDesignedBoard);
    expect(canvas.applyTo(board), board);
  });

  group('spostare', () {
    final row = BoardCanvas.of([_t('a', 2, 4), _t('b', 1, 4), _t('c', 1, 4)]);

    test('due vicini si scambiano, anche di larghezza diversa', () {
      final c = row.moved('b', 0, 0);
      expect(c.rects['b'], const BoardRect(0, 0, 12, 16));
      expect(c.rects['a'], const BoardRect(12, 0, 24, 16));
      expect(c.rects['c'], row.rects['c']);
      final back = row.moved('a', 14, 1);
      expect(back.rects['b'], const BoardRect(0, 0, 12, 16));
      expect(back.rects['a'], const BoardRect(12, 0, 24, 16));
    });

    test('finché non passa la metà del vicino non cambia niente', () {
      expect(row.moved('a', 5, 0), row);
    });

    test('metà alta: prende il posto; metà bassa: va sotto', () {
      final col = BoardCanvas.of([_t('a', 4, 2), _t('b', 4, 4), _t('c', 4, 2)]);
      expect(col.moved('c', 0, 2).readingOrder, ['c', 'a', 'b']);
      expect(col.moved('c', 0, 10).readingOrder, ['a', 'c', 'b']);
      expect(col.moved('a', 0, 20).readingOrder, ['b', 'a', 'c']);
      expect(col.moved('a', 0, 90).readingOrder, ['b', 'c', 'a']);
    });

    test('tornare indietro col puntatore rimette tutto com\'era', () {
      expect(row.moved('b', 24, 0), row);
      expect(row.moved('b', 25, 1), row);
    });
  });

  group('tirare un lato', () {
    CellLimits limits(String id) => const CellLimits(12, 8, 48, 40);

    test('il vicino si stringe fino al minimo, poi scende', () {
      final c = BoardCanvas.of([_t('a', 2, 4), _t('b', 2, 4)]);
      final a = c.resized('a', {BoardEdge.right}, 6, 0, limitsOf: limits);
      expect(a.rects['a'], const BoardRect(0, 0, 30, 16));
      expect(a.rects['b'], const BoardRect(30, 0, 18, 16));
      final b = c.resized('a', {BoardEdge.right}, 20, 0, limitsOf: limits);
      expect(b.rects['a'], const BoardRect(0, 0, 44, 16));
      expect(b.rects['b'], const BoardRect(24, 16, 24, 16));
      final l = c.resized('b', {BoardEdge.left}, -6, 0, limitsOf: limits);
      expect(l.rects['a'], const BoardRect(0, 0, 18, 16));
      expect(l.rects['b'], const BoardRect(18, 0, 30, 16));
    });

    test('sotto spinge, sopra si ferma al minimo di chi c\'è', () {
      final c = BoardCanvas.of([_t('a', 4, 4), _t('b', 4, 4)]);
      final d = c.resized('a', {BoardEdge.bottom}, 0, 5, limitsOf: limits);
      expect(d.rects['a']!.h, 21);
      expect(d.rects['b']!.y, 21);
      final u = c.resized('b', {BoardEdge.top}, 0, -99, limitsOf: limits);
      expect(u.rects['a'], const BoardRect(0, 0, 48, 8));
      expect(u.rects['b'], const BoardRect(0, 8, 48, 24));
    });

    test('mai sotto il minimo né sopra il massimo del tipo', () {
      final c = BoardCanvas.of([_t('a', 2, 4)]);
      final e = {BoardEdge.right, BoardEdge.bottom};
      expect(
        c.resized('a', e, -99, -99, limitsOf: limits).rects['a'],
        const BoardRect(0, 0, 12, 8),
      );
      expect(
        c.resized('a', e, 99, 99, limitsOf: limits).rects['a'],
        const BoardRect(0, 0, 48, 40),
      );
    });
  });

  test('un gesto qualunque non sovrappone mai e non lascia fasce vuote', () {
    final random = Random(7);
    var c = BoardCanvas.of(kDesignedBoard);
    CellLimits limits(String id) => const CellLimits(12, 8, 48, 40);
    for (var i = 0; i < 1500; i++) {
      final id = c.rects.keys.elementAt(random.nextInt(c.rects.length));
      c = switch (random.nextInt(3)) {
        0 => c.moved(id, random.nextInt(48), random.nextInt(c.rows + 8)),
        1 => c.nudged(id, random.nextInt(3) - 1, random.nextInt(3) - 1),
        _ => c.resized(
          id,
          {BoardEdge.values[random.nextInt(4)]},
          random.nextInt(40) - 20,
          random.nextInt(20) - 10,
          limitsOf: limits,
        ),
      };
      _sound(c);
    }
  });

  test('da tastiera: una cella se c\'è spazio, altrimenti oltre il vicino', () {
    final c = BoardCanvas.of([_at('a', 0, 0, 12, 8), _at('b', 20, 0, 12, 8)]);
    expect(c.nudged('a', 1, 0).rects['a']!.x, 1);
    expect(c.nudged('b', -1, 0).rects['b']!.x, 19);
    final tight = BoardCanvas.of([_t('a', 1, 2), _t('b', 1, 2)]);
    expect(tight.nudged('a', 1, 0).rects['a']!.x, 12);
    expect(tight.nudged('a', 1, 0).rects['b']!.x, 0);
  });

  test('gli spazi liberi, e un widget nuovo nel primo che lo tiene', () {
    final c = BoardCanvas.of([_t('a', 2, 4), _t('b', 1, 4), _t('d', 4, 2)]);
    expect(c.holes(), [const BoardRect(36, 0, 12, 16)]);
    expect(
      c.added('n', (w: 12, h: 12)).rects['n'],
      const BoardRect(36, 0, 12, 12),
    );
    expect(
      c.added('n', (w: 24, h: 12)).rects['n'],
      const BoardRect(0, 24, 24, 12),
    );
  });

  test('un widget senza posto fra altri che ce l\'hanno trova il suo; due '
      'sovrapposti si separano', () {
    final c = BoardCanvas.of([
      _at('a', 0, 0, 24, 16),
      _at('b', 10, 4, 24, 16),
      _t('n', 1, 3),
    ]);
    _sound(c);
    expect(c.rects['a'], const BoardRect(0, 0, 24, 16));
    expect(c.rects['n'], const BoardRect(34, 0, 12, 12).copyWith(x: 24));
  });

  group('salvare', () {
    test('posti, ordine di lettura e dimensioni vanno e tornano', () {
      const board = BoardLayout(kDesignedBoard);
      final next = BoardCanvas.of(
        board.tiles,
      ).resized('news', {BoardEdge.right}, 5, 0).applyTo(board);
      expect(next.isPlaced, isTrue);
      expect(next.byId('news')!.rect!.w, 29);
      expect(next.byId('news')!.span, const TileSpan(2, 4));
      expect(BoardLayout.tryFromJson(next.toJson()), next);
    });

    test('un posto rotto vale come nessun posto, uno fuori rientra', () {
      expect(BoardRect.tryFromJson({'x': 'a', 'y': 0, 'w': 1, 'h': 1}), isNull);
      expect(
        BoardRect.tryFromJson({'x': 60, 'y': -4, 'w': 90, 'h': 900}),
        const BoardRect(0, 0, 48, 40),
      );
    });
  });

  group('dall\'elenco e dalla plancia stretta', () {
    final placed = BoardLayout([
      _at('a', 0, 0, 30, 16),
      _at('b', 30, 0, 18, 16),
      _at('c', 0, 16, 48, 12),
    ]);

    test('spostare in fondo tiene i posti degli altri', () {
      final next = movedInList(placed, 0, 2);
      expect([for (final t in next.tiles) t.id], ['b', 'c', 'a']);
      expect(next.byId('b')!.rect, const BoardRect(30, 0, 18, 16));
      expect(next.byId('a')!.rect, const BoardRect(0, 28, 30, 16));
    });

    test('cambiare solo l\'altezza non tocca la larghezza scelta', () {
      final a = placed.byId('a')!;
      final next = resizedToSpan(placed, 'a', TileSpan(a.span.w, 5));
      expect(next.byId('a')!.rect, const BoardRect(0, 0, 30, 20));
      expect(next.byId('c')!.rect!.y, 20);
    });
  });

  test('a side stops at the least width of the neighbour, then sends it '
      'below after a firm pull', () {
    final canvas = BoardCanvas.of([
      const BoardTile(
        id: 'a',
        type: 'a',
        span: TileSpan(1, 4),
        rect: BoardRect(0, 0, 24, 16),
      ),
      const BoardTile(
        id: 'b',
        type: 'b',
        span: TileSpan(1, 4),
        rect: BoardRect(24, 0, 12, 16),
      ),
    ]);
    CellLimits limits(String id) => const CellLimits(12, 4, 48, 40);
    BoardCanvas pulled(int dx) =>
        canvas.resized('a', {BoardEdge.right}, dx, 0, limitsOf: limits);
    expect(pulled(1), canvas);
    expect(pulled(3), canvas);
    expect(pulled(4).rects['a']!.w, 28);
    expect(pulled(4).rects['b']!.y, 16);
  });
}
