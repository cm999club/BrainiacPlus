// Dove va ogni widget: un flusso per righe che non torna mai indietro, così
// l'ordine a schermo è l'ordine della lista e l'ordine di Tab (spec
// 2026-10-26-dashboard-board §5). Puro: niente Flutter.
import 'dart:math';

import 'board_layout.dart';

const double kLaneMinWidth = 260,
    kBoardGap = 16,
    kRowUnit = 64,
    kBoardSidePadding = 20;

/// Le corsie che entrano in [width] (la plancia dentro i 20 + 20 px di
/// margine): almeno 1, al massimo [kBoardMaxLanes]. Oltre, le corsie si
/// allargano invece di moltiplicarsi.
int lanesFor(double width) =>
    ((width + kBoardGap) / (kLaneMinWidth + kBoardGap)).floor().clamp(
      1,
      kBoardMaxLanes,
    );

double laneWidthFor(double width, int lanes) =>
    (width - kBoardGap * (lanes - 1)) / lanes;

/// Un widget al suo posto: corsia e riga dell'angolo in alto a sinistra,
/// larghezza e altezza in celle.
class PackedTile {
  const PackedTile({
    required this.tile,
    required this.lane,
    required this.row,
    required this.w,
    required this.h,
  });

  final BoardTile tile;
  final int lane, row, w, h;

  @override
  String toString() => 'PackedTile(${tile.id} @ $lane,$row $w×$h)';
}

/// Uno spazio vuoto in fondo a una riga (solo a 4 corsie).
typedef BoardHole = ({int lane, int row, int w, int h});

class BoardPacking {
  const BoardPacking({
    required this.tiles,
    required this.lanes,
    required this.rows,
    required this.holes,
  });

  final List<PackedTile> tiles;
  final int lanes;
  final int rows;
  final List<BoardHole> holes;
}

/// Mette [tiles] su [lanes] corsie, nell'ordine della lista. Un widget che
/// non entra nella riga la chiude e ne apre una nuova. Con meno di 4 corsie
/// l'ultimo widget della riga chiusa si allarga a riempirla; a 4 corsie lo
/// spazio resta un buco. [spanOf] dà la dimensione da usare (per esempio
/// ridotta ai limiti del tipo); senza, quella salvata.
BoardPacking packBoard(
  List<BoardTile> tiles,
  int lanes, {
  TileSpan Function(BoardTile tile)? spanOf,
}) {
  assert(lanes >= 1, 'a board has at least one lane');
  final placed = <PackedTile>[];
  final holes = <BoardHole>[];
  var rowTop = 0, used = 0, rowHeight = 0;

  void closeRow() {
    if (used == 0) return;
    if (lanes < kBoardMaxLanes) {
      final last = placed.removeLast();
      placed.add(
        PackedTile(
          tile: last.tile,
          lane: last.lane,
          row: last.row,
          w: last.w + (lanes - used),
          h: last.h,
        ),
      );
    } else if (used < lanes) {
      holes.add((lane: used, row: rowTop, w: lanes - used, h: rowHeight));
    }
    rowTop += rowHeight;
    used = 0;
    rowHeight = 0;
  }

  for (final tile in tiles) {
    final span = spanOf?.call(tile) ?? tile.span;
    final w = min(span.w, lanes);
    final h = span.h;
    if (used + w > lanes) closeRow();
    placed.add(PackedTile(tile: tile, lane: used, row: rowTop, w: w, h: h));
    used += w;
    rowHeight = max(rowHeight, h);
  }
  closeRow();

  return BoardPacking(
    tiles: List.unmodifiable(placed),
    lanes: lanes,
    rows: rowTop,
    holes: List.unmodifiable(holes),
  );
}

/// Il rettangolo di una cella (in px, dentro il margine della plancia).
({double left, double top, double width, double height}) cellRect(
  int lane,
  int row,
  int w,
  int h,
  double laneWidth,
) => (
  left: lane * (laneWidth + kBoardGap),
  top: row * (kRowUnit + kBoardGap),
  width: w * laneWidth + (w - 1) * kBoardGap,
  height: h * kRowUnit + (h - 1) * kBoardGap,
);

/// L'altezza di [rows] righe, senza lo spazio sotto l'ultima.
double boardHeightFor(int rows) =>
    rows == 0 ? 0 : rows * (kRowUnit + kBoardGap) - kBoardGap;
