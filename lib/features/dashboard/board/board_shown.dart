// Quello che si vede quando il Core vola sopra la finestra: il suo widget
// non è sulla plancia, ma ci resta scritto. Puro: niente Flutter oltre al
// registro dei tipi.
import 'board_canvas.dart';
import 'board_layout.dart';
import 'tile_registry.dart';

/// [board] con i widget disposti come in [canvas]. Chi manca da lì (il Core
/// sopra la finestra) tiene il suo posto se è ancora libero, altrimenti
/// aspetta in fondo.
BoardLayout arranged(
  BoardLayout board,
  BoardCanvas canvas,
  TileRegistry registry,
) {
  var next = canvas;
  var parked = false;
  for (final tile in board.tiles) {
    if (next.rects.containsKey(tile.id)) continue;
    parked = true;
    final size = BoardCanvas.cellsOf(registry.spanOf(tile));
    final old = tile.rect;
    next = next.placed(
      tile.id,
      old != null && !next.rects.values.any(old.overlaps)
          ? old
          : BoardRect(0, next.rows, size.w, size.h),
    );
  }
  return next.applyTo(board, spanOf: registry.spanOf, keepRects: parked);
}

/// [board] coi posti che si vedono adesso sulla plancia larga. Serve prima
/// di una modifica che ne sceglie uno: senza, il widget allargato al posto
/// del Core tornerebbe stretto e lascerebbe un buco.
BoardLayout asShown(
  BoardLayout board,
  TileRegistry registry, {
  required bool coreFloats,
}) {
  if (!coreFloats || board.isPlaced) return board;
  final shown = withoutCoreTile(
    board,
    maxLanesOf: (t) => registry.byId(t)?.maxSpan.w,
  );
  if (identical(shown, board)) return board;
  return arranged(
    board,
    BoardCanvas.of(shown.tiles, spanOf: registry.spanOf),
    registry,
  );
}

/// The board without the Core tile, for when the Core floats over the
/// window: its lanes go to the tile before it (or after it, if it comes
/// first), up to that tile's widest span, so the row keeps no hole. On a
/// board arranged by hand nothing else moves: the free space is the user's.
BoardLayout withoutCoreTile(
  BoardLayout board, {
  required int? Function(String type) maxLanesOf,
}) {
  final tiles = [...board.tiles];
  final i = tiles.indexWhere((t) => t.type == 'core');
  if (i < 0) return board;
  final core = tiles.removeAt(i);
  if (board.isPlaced) return BoardLayout(tiles);
  final j = i > 0 ? i - 1 : (tiles.isEmpty ? -1 : 0);
  if (j >= 0) {
    final t = tiles[j];
    final max = maxLanesOf(t.type) ?? t.span.w;
    final w = (t.span.w + core.span.w).clamp(t.span.w, max);
    tiles[j] = t.copyWith(span: TileSpan(w, t.span.h));
  }
  return BoardLayout(tiles);
}
