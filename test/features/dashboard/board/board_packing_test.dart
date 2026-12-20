// Packing: a row flow that never goes back. Up to 4 lanes, wider lanes beyond;
// below 4 lanes the last tile of a row widens to close it, at 4 lanes the
// holes stay where the user left them.
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/board_packing.dart';
import 'package:flutter_test/flutter_test.dart';

BoardTile _t(String id, int w, int h) =>
    BoardTile(id: id, type: id, span: TileSpan(w, h));

final _p1 = [
  _t('lastProject', 2, 3),
  _t('core', 1, 3),
  _t('quickActions', 1, 3),
  _t('projects', 4, 5),
  _t('autonomy', 1, 3),
  _t('recap', 2, 2),
];

/// Every placed tile as (id, lane, row, w, h), in packing order.
List<(String, int, int, int, int)> _placed(BoardPacking p) => [
  for (final t in p.tiles) (t.tile.id, t.lane, t.row, t.w, t.h),
];

void main() {
  test('lanesFor', () {
    const expected = [
      (280.0, 1),
      (520.0, 1),
      (535.0, 1),
      (536.0, 2),
      (728.0, 2),
      (1039.0, 3),
      (1060.0, 3),
      (1240.0, 4),
      (1400.0, 4),
      (1880.0, 4),
      (0.0, 1),
    ];
    for (final (width, lanes) in expected) {
      expect(lanesFor(width), lanes, reason: 'width $width');
    }
  });

  test('laneWidthFor', () {
    expect(laneWidthFor(1400, 4), 338);
    expect(laneWidthFor(1880, 4), 458);
    expect(laneWidthFor(1060, 3), closeTo(342.67, 0.01));
  });

  test('4 lanes: the designed layout, holes kept', () {
    final p = packBoard(_p1, 4);

    expect(_placed(p), [
      ('lastProject', 0, 0, 2, 3),
      ('core', 2, 0, 1, 3),
      ('quickActions', 3, 0, 1, 3),
      ('projects', 0, 3, 4, 5),
      ('autonomy', 0, 8, 1, 3),
      ('recap', 1, 8, 2, 2),
    ]);
    expect(p.lanes, 4);
    expect(p.rows, 11);
    expect(p.holes, [(lane: 3, row: 8, w: 1, h: 3)]);
  });

  test('3 lanes: the row closes by widening its last tile', () {
    final p = packBoard(_p1, 3);

    expect(_placed(p), [
      ('lastProject', 0, 0, 2, 3),
      ('core', 2, 0, 1, 3),
      ('quickActions', 0, 3, 3, 3),
      ('projects', 0, 6, 3, 5),
      ('autonomy', 0, 11, 1, 3),
      ('recap', 1, 11, 2, 2),
    ]);
    expect(p.rows, 14);
    expect(p.holes, isEmpty);
  });

  test('3 lanes, full designed board', () {
    final p = packBoard(kDesignedBoard, 3);

    // News widens because GitHub does not fit beside it; GitHub and
    // Autonomia share a row; Riepilogo closes the board alone and widens.
    expect(_placed(p), [
      ('lastProject', 0, 0, 2, 4),
      ('core', 2, 0, 1, 4),
      ('quickActions', 0, 4, 3, 4),
      ('projects', 0, 8, 3, 5),
      ('news', 0, 13, 3, 4),
      ('github', 0, 17, 2, 4),
      ('autonomy', 2, 17, 1, 4),
      ('recap', 0, 21, 3, 2),
    ]);
    expect(p.rows, 23);
    expect(p.holes, isEmpty);
  });

  test('4 lanes, full designed board: the first row is full', () {
    final p = packBoard(kDesignedBoard, 4);

    // Ultimo progetto 2×4, the Core 1×4 and Azioni rapide 1×4 close the
    // first row: no hole in the lane the quick actions take.
    expect(_placed(p).take(4), [
      ('lastProject', 0, 0, 2, 4),
      ('core', 2, 0, 1, 4),
      ('quickActions', 3, 0, 1, 4),
      ('projects', 0, 4, 4, 5),
    ]);
    expect(p.holes.where((h) => h.row == 0), isEmpty);
  });

  test('2 lanes', () {
    final p = packBoard(_p1, 2);

    expect(_placed(p), [
      ('lastProject', 0, 0, 2, 3),
      ('core', 0, 3, 1, 3),
      ('quickActions', 1, 3, 1, 3),
      ('projects', 0, 6, 2, 5),
      ('autonomy', 0, 11, 2, 3),
      ('recap', 0, 14, 2, 2),
    ]);
    expect(p.rows, 16);
  });

  test('1 lane: a stack in list order', () {
    final p = packBoard(_p1, 1);

    expect([for (final t in p.tiles) t.tile.id], [for (final t in _p1) t.id]);
    expect([for (final t in p.tiles) t.row], [0, 3, 6, 9, 14, 17]);
    expect(p.tiles.every((t) => t.w == 1 && t.lane == 0), isTrue);
    expect(p.rows, 19);
  });

  test('never goes back', () {
    final p = packBoard([_t('a', 3, 2), _t('b', 2, 2), _t('c', 1, 2)], 4);

    expect(_placed(p), [
      ('a', 0, 0, 3, 2),
      ('b', 0, 2, 2, 2),
      ('c', 2, 2, 1, 2),
    ]);
    expect(p.holes, [
      (lane: 3, row: 0, w: 1, h: 2),
      (lane: 3, row: 2, w: 1, h: 2),
    ]);
  });

  test('a row is as tall as its tallest tile', () {
    final p = packBoard([_t('a', 1, 5), _t('b', 1, 2), _t('c', 4, 1)], 4);

    expect(_placed(p).last, ('c', 0, 5, 4, 1));
    expect(p.rows, 6);
  });

  test('spanOf narrows before packing', () {
    final p = packBoard(_p1, 4, spanOf: (_) => const TileSpan(2, 2));

    expect(p.tiles, hasLength(_p1.length));
    expect(p.tiles.every((t) => t.w == 2 && t.h == 2), isTrue);
  });

  test('cellRect and height', () {
    expect(cellRect(2, 3, 1, 3, 338), (
      left: 708.0,
      top: 240.0,
      width: 338.0,
      height: 224.0,
    ));
    expect(boardHeightFor(11), 864);
    expect(boardHeightFor(0), 0);
  });
}
