import 'dart:math' as math;
import 'dart:typed_data';

/// A uniform grid over interleaved `[x0, y0, x1, y1, …]` positions, for the
/// graph canvas: which node is under the pointer ([nearest]) and which
/// nodes fall in a rectangle ([visible]).
///
/// Rebuilt from scratch whenever the positions move (a layout frame): a
/// counting sort into ~2 points per cell, O(n) with no allocation once the
/// buffers have grown to the graph. Points with a NaN coordinate are left
/// out. Pure Dart, like the layout engine.
///
/// [nearest] is exact: it returns what a brute-force scan would (closest
/// point, ties to the lowest index), only visiting the rings of cells that
/// can still hold something closer.
class SpatialIndex {
  Float32List _p = Float32List(0);
  int _count = 0;
  double _x0 = 0;
  double _y0 = 0;
  double _maxX = 0;
  double _maxY = 0;
  double _cell = 1;
  double _inv = 1;
  int _cols = 0;
  int _rows = 0;
  // Cella c = [_start[c], _start[c + 1]) in _items, nodi in ordine crescente.
  Int32List _start = Int32List(1);
  Int32List _items = Int32List(0);
  Int32List _cellOf = Int32List(0);

  /// Points indexed by the last [rebuild] (NaN ones excluded).
  int get length => _count;

  /// Indexes [positions] (2 values per node). The list is read again by
  /// [nearest] and [visible], so rebuild after changing it.
  void rebuild(Float32List positions) {
    _p = positions;
    final n = positions.length ~/ 2;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var count = 0;
    for (var i = 0; i < n; i++) {
      final x = positions[2 * i];
      final y = positions[2 * i + 1];
      if (x.isNaN || y.isNaN) continue;
      count++;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    _count = count;
    if (count == 0) {
      _cols = 0;
      _rows = 0;
      return;
    }
    final w = maxX - minX;
    final h = maxY - minY;
    // Circa 2 punti per cella; una nuvola piatta o puntiforme ha comunque
    // una cella di lato > 0, e un rapporto estremo non fa esplodere il
    // numero di celle (al più ~2n + 1 per lato).
    final target = math.max(1, count ~/ 2);
    var cell = w > 0 && h > 0
        ? math.sqrt(w * h / target)
        : math.max(w, h) / target;
    cell = math.max(cell, math.max(w, h) / (2 * count + 1));
    if (!(cell > 0) || !cell.isFinite) cell = 1;
    _cell = cell;
    _inv = 1 / cell;
    _x0 = minX;
    _y0 = minY;
    _maxX = maxX;
    _maxY = maxY;
    _cols = (w * _inv).floor() + 1;
    _rows = (h * _inv).floor() + 1;
    final cells = _cols * _rows;

    if (_start.length < cells + 1) _start = Int32List(cells + 1);
    if (_items.length < count) _items = Int32List(n);
    if (_cellOf.length < n) _cellOf = Int32List(n);
    final start = _start;
    final items = _items;
    final cellOf = _cellOf;
    start.fillRange(0, cells + 1, 0);
    for (var i = 0; i < n; i++) {
      final x = positions[2 * i];
      final y = positions[2 * i + 1];
      if (x.isNaN || y.isNaN) {
        cellOf[i] = -1;
        continue;
      }
      final c = _rowOf(y) * _cols + _colOf(x);
      cellOf[i] = c;
      start[c]++;
    }
    // Somme prefisse (start[c] = fine della cella c), poi a ritroso: ogni
    // nodo scende al suo posto e start[c] finisce sull'inizio della cella.
    var acc = 0;
    for (var c = 0; c < cells; c++) {
      acc += start[c];
      start[c] = acc;
    }
    start[cells] = count;
    for (var i = n - 1; i >= 0; i--) {
      final c = cellOf[i];
      if (c < 0) continue;
      items[--start[c]] = i;
    }
  }

  int _colOf(double x) {
    final f = (x - _x0) * _inv;
    if (!(f >= 0)) return 0;
    if (f >= _cols) return _cols - 1;
    return f.floor();
  }

  int _rowOf(double y) {
    final f = (y - _y0) * _inv;
    if (!(f >= 0)) return 0;
    if (f >= _rows) return _rows - 1;
    return f.floor();
  }

  /// The indexed point closest to ([x], [y]) within [maxDist] (inclusive),
  /// among those [accept] lets through; ties go to the lowest index. Null
  /// when there is none.
  int? nearest(
    double x,
    double y,
    double maxDist, {
    bool Function(int node)? accept,
  }) {
    if (_count == 0 || maxDist.isNaN || maxDist < 0) return null;
    final p = _p;
    final start = _start;
    final items = _items;
    final cols = _cols;
    final rows = _rows;
    final cell = _cell;
    var best = -1;
    var bestD2 = maxDist * maxDist;
    final cx = _colOf(x);
    final cy = _rowOf(y);
    final maxRing = math.max(
      math.max(cx, cols - 1 - cx),
      math.max(cy, rows - 1 - cy),
    );
    // Margine contro l'arrotondamento fra floor((x - x0) / cella) e i bordi
    // ricalcolati qui: il limite inferiore resta prudente, quindi esatto.
    final slack = cell * 1e-9;

    void scan(int c) {
      for (var k = start[c], end = start[c + 1]; k < end; k++) {
        final i = items[k];
        final dx = p[2 * i] - x;
        final dy = p[2 * i + 1] - y;
        final d2 = dx * dx + dy * dy;
        if (d2 < bestD2 || (d2 == bestD2 && (best < 0 || i < best))) {
          if (accept != null && !accept(i)) continue;
          best = i;
          bestD2 = d2;
        }
      }
    }

    for (var r = 0; r <= maxRing; r++) {
      if (r > 0) {
        // Ogni punto dall'anello r in su sta fuori dal blocco degli anelli
        // < r: se la query è dentro il blocco, dista almeno quanto il bordo.
        final left = _x0 + (cx - r + 1) * cell;
        final right = _x0 + (cx + r) * cell;
        final top = _y0 + (cy - r + 1) * cell;
        final bottom = _y0 + (cy + r) * cell;
        if (x >= left && x <= right && y >= top && y <= bottom) {
          final margin =
              math.min(
                math.min(x - left, right - x),
                math.min(y - top, bottom - y),
              ) -
              slack;
          if (margin > 0 && margin * margin > bestD2) break;
        }
      }
      final gx0 = math.max(cx - r, 0);
      final gx1 = math.min(cx + r, cols - 1);
      final gy0 = math.max(cy - r, 0);
      final gy1 = math.min(cy + r, rows - 1);
      if (r == 0) {
        scan(cy * cols + cx);
        continue;
      }
      if (cy - r >= 0) {
        for (var gx = gx0; gx <= gx1; gx++) {
          scan((cy - r) * cols + gx);
        }
      }
      if (cy + r < rows) {
        for (var gx = gx0; gx <= gx1; gx++) {
          scan((cy + r) * cols + gx);
        }
      }
      final sy0 = math.max(cy - r + 1, gy0);
      final sy1 = math.min(cy + r - 1, gy1);
      if (cx - r >= 0) {
        for (var gy = sy0; gy <= sy1; gy++) {
          scan(gy * cols + cx - r);
        }
      }
      if (cx + r < cols) {
        for (var gy = sy0; gy <= sy1; gy++) {
          scan(gy * cols + cx + r);
        }
      }
    }
    return best < 0 ? null : best;
  }

  /// Writes into [out] the indexed points inside the rectangle (edges
  /// included) and returns how many; [out] needs room for them all (the
  /// node count always suffices). Order: by cell, then by index.
  int visible(
    double minX,
    double minY,
    double maxX,
    double maxY,
    Int32List out,
  ) {
    if (_count == 0 ||
        maxX < _x0 ||
        maxY < _y0 ||
        minX > _maxX ||
        minY > _maxY ||
        maxX < minX ||
        maxY < minY) {
      return 0;
    }
    final p = _p;
    final start = _start;
    final items = _items;
    final gx0 = _colOf(minX);
    final gx1 = _colOf(maxX);
    final gy0 = _rowOf(minY);
    final gy1 = _rowOf(maxY);
    var count = 0;
    for (var gy = gy0; gy <= gy1; gy++) {
      for (var gx = gx0; gx <= gx1; gx++) {
        final c = gy * _cols + gx;
        for (var k = start[c], end = start[c + 1]; k < end; k++) {
          final i = items[k];
          final x = p[2 * i];
          final y = p[2 * i + 1];
          if (x >= minX && x <= maxX && y >= minY && y <= maxY) {
            out[count++] = i;
          }
        }
      }
    }
    return count;
  }
}
