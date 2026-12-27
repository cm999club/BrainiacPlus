// La plancia larga come una pagina di progetto: ogni widget sta dove la
// persona lo mette, in celle fini, e gli altri gli fanno posto (spec
// 2026-12-27-dashboard-canvas-design). Puro: niente Flutter.
//
// Ogni gesto si calcola dalla disposizione di quando è cominciato, mai da
// quella del fotogramma prima: tornare indietro col puntatore rimette tutto
// com'era.
import 'dart:math';

import 'board_layout.dart';
import 'board_packing.dart';

/// Il passo di una riga di celle: 4 fanno una riga della plancia (64 + 16).
const double kCellRow = (kRowUnit + kBoardGap) / kCellsPerRow;

/// Il passo di una colonna di celle in una plancia larga [width].
double cellColumnFor(double width) => (width + kBoardGap) / kCanvasColumns;

/// Il rettangolo di [r] in px, in una plancia larga [width].
({double left, double top, double width, double height}) canvasRectPx(
  BoardRect r,
  double width,
) {
  final column = cellColumnFor(width);
  return (
    left: r.x * column,
    top: r.y * kCellRow,
    width: r.w * column - kBoardGap,
    height: r.h * kCellRow - kBoardGap,
  );
}

/// Fin dove un widget si stringe e si allarga, in celle.
class CellLimits {
  const CellLimits(this.minW, this.minH, this.maxW, this.maxH);

  /// Dai limiti di un tipo, in corsie e righe.
  factory CellLimits.ofSpans(TileSpan min, TileSpan max) => CellLimits(
    min.w * kColumnsPerLane,
    min.h * kCellsPerRow,
    max.w * kColumnsPerLane,
    max.h * kCellsPerRow,
  );

  final int minW, minH, maxW, maxH;

  static const any = CellLimits(
    kColumnsPerLane ~/ 2,
    kCellsPerRow,
    kCanvasColumns,
    kBoardMaxRows * kCellsPerRow,
  );
}

/// Il lato tirato.
enum BoardEdge { left, top, right, bottom }

/// I widget della plancia larga, ognuno al suo posto: mai sovrapposti e mai
/// con una fascia vuota da un lato all'altro. Immutabile.
class BoardCanvas {
  BoardCanvas._(Map<String, BoardRect> rects) : rects = Map.unmodifiable(rects);

  final Map<String, BoardRect> rects;

  /// Dai widget salvati. Senza nessun posto scelto sono quelli di
  /// `packBoard` a 4 corsie, al pixel. Un widget senza posto fra altri che
  /// ce l'hanno (l'ha aggiunto una versione vecchia, o è un tipo nuovo) va
  /// nel primo spazio libero; due sovrapposti si separano.
  factory BoardCanvas.of(
    List<BoardTile> tiles, {
    TileSpan Function(BoardTile tile)? spanOf,
  }) {
    if (!tiles.any((t) => t.rect != null)) {
      return BoardCanvas._(_packed(tiles, spanOf));
    }
    var canvas = BoardCanvas._(
      _settled({for (final t in tiles) t.id: ?t.rect}),
    );
    for (final t in tiles) {
      if (t.rect != null) continue;
      final span = spanOf?.call(t) ?? t.span;
      canvas = canvas.added(t.id, cellsOf(span));
    }
    return canvas;
  }

  static ({int w, int h}) cellsOf(TileSpan span) =>
      (w: span.w * kColumnsPerLane, h: span.h * kCellsPerRow);

  static Map<String, BoardRect> _packed(
    List<BoardTile> tiles,
    TileSpan Function(BoardTile tile)? spanOf,
  ) => {
    for (final p in packBoard(tiles, kBoardMaxLanes, spanOf: spanOf).tiles)
      p.tile.id: BoardRect(
        p.lane * kColumnsPerLane,
        p.row * kCellsPerRow,
        p.w * kColumnsPerLane,
        p.h * kCellsPerRow,
      ),
  };

  /// Le righe di celle occupate.
  int get rows => rects.values.fold(0, (m, r) => max(m, r.bottom));

  /// Gli id nell'ordine in cui si leggono: dall'alto, poi da sinistra.
  List<String> get readingOrder {
    final ids = [...rects.keys];
    ids.sort((a, b) => _byPlace(rects[a]!, rects[b]!));
    return ids;
  }

  static int _byPlace(BoardRect a, BoardRect b) =>
      a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x);

  /// Le collisioni si sciolgono verso il basso, nell'ordine di lettura; chi
  /// è in [fixed] non si muove.
  static Map<String, BoardRect> _settled(
    Map<String, BoardRect> rects, {
    Set<String> fixed = const {},
  }) {
    final done = <String, BoardRect>{for (final id in fixed) id: ?rects[id]};
    final rest = [
      for (final e in rects.entries)
        if (!fixed.contains(e.key)) e,
    ]..sort((a, b) => _byPlace(a.value, b.value));
    for (final e in rest) {
      done[e.key] = _dropped(e.value, done.values);
    }
    return _closed({for (final id in rects.keys) id: done[id]!});
  }

  /// [r] al primo posto libero scendendo da dov'è.
  static BoardRect _dropped(BoardRect r, Iterable<BoardRect> others) {
    var at = r;
    while (true) {
      final hits = others.where(at.overlaps);
      if (hits.isEmpty) return at;
      at = at.copyWith(y: hits.map((o) => o.bottom).reduce(max));
    }
  }

  /// Senza le fasce vuote da un lato all'altro.
  static Map<String, BoardRect> _closed(Map<String, BoardRect> rects) {
    final order = rects.entries.toList()
      ..sort((a, b) => _byPlace(a.value, b.value));
    final out = {...rects};
    var end = 0, lift = 0;
    for (final e in order) {
      final r = e.value;
      if (r.y > end) lift += r.y - end;
      end = max(end, r.bottom);
      if (lift > 0) out[e.key] = r.copyWith(y: r.y - lift);
    }
    return out;
  }

  /// [id] portato con l'angolo in alto a sinistra a [x], [y]. Con [magnet]
  /// si accosta ai bordi vicini; chi stava lì passa nel posto lasciato
  /// libero, se ci sta, altrimenti scende.
  BoardCanvas moved(String id, int x, int y, {bool magnet = true}) {
    final from = rects[id];
    if (from == null) return this;
    final others = {...rects}..remove(id);
    var at = from.copyWith(
      x: x.clamp(0, kCanvasColumns - from.w),
      y: max(0, y),
    );
    if (magnet) at = _snapped(at, others.values);

    // Sopra un altro widget: metà alta prende il suo posto, metà bassa va
    // sotto di lui.
    final under = _mostCovered(at, others.values);
    if (under != null && at.y >= under.y) {
      final sameRow = under.y < from.bottom && from.y < under.bottom;
      if (at.y > under.y + under.h / 2) {
        at = at.copyWith(y: under.bottom);
      } else {
        at = at.copyWith(y: under.y);
        if (sameRow) at = _besideOrPast(from, at, under);
      }
    }
    if (at == from) return this;

    final placed = <String, BoardRect>{id: at};
    final hit = [
      for (final e in others.entries)
        if (e.value.overlaps(at)) e,
    ]..sort((a, b) => _byPlace(a.value, b.value));
    final still = {
      for (final e in others.entries)
        if (!e.value.overlaps(at)) e.key: e.value,
    };
    for (final e in hit) {
      final free = _inPlaceOf(from, at, e.value, [
        ...placed.values,
        ...still.values,
      ]);
      if (free != null) placed[e.key] = free;
    }
    return BoardCanvas._(
      _settled({
        for (final key in rects.keys) key: placed[key] ?? rects[key]!,
      }, fixed: placed.keys.toSet()),
    );
  }

  static BoardRect? _mostCovered(BoardRect at, Iterable<BoardRect> others) {
    BoardRect? best;
    var most = 0;
    for (final o in others) {
      if (!o.overlaps(at)) continue;
      final int area =
          (min<int>(at.right, o.right) - max<int>(at.x, o.x)) *
          (min<int>(at.bottom, o.bottom) - max<int>(at.y, o.y));
      if (area > most) {
        most = area;
        best = o;
      }
    }
    return best;
  }

  /// Nella stessa riga: finché non passa la metà del vicino gli resta
  /// accanto, poi lo scavalca.
  static BoardRect _besideOrPast(
    BoardRect from,
    BoardRect at,
    BoardRect other,
  ) {
    final middle = other.x + other.w / 2;
    final int x;
    if (other.x >= from.right) {
      x = at.right > middle ? other.right - at.w : other.x - at.w;
    } else if (other.right <= from.x) {
      x = at.x < middle ? other.x : other.right;
    } else {
      return at;
    }
    return at.copyWith(x: x.clamp(0, kCanvasColumns - at.w));
  }

  /// Un posto per [other] in quello che [from] ha lasciato, andando ad [at];
  /// null se non ci sta senza toccare [taken]. In colonna non serve: chi sta
  /// lì scende e basta, senza lasciare buchi.
  static BoardRect? _inPlaceOf(
    BoardRect from,
    BoardRect at,
    BoardRect other,
    List<BoardRect> taken,
  ) {
    final shared = min(from.right, other.right) - max(from.x, other.x);
    if (shared * 2 > min(from.w, other.w)) {
      return null;
    }
    final starts = {
      from.y,
      for (final t in taken)
        if (t.bottom > from.y && t.bottom < from.bottom) t.bottom,
    }.toList()..sort();
    for (final y in starts) {
      for (var i = 0; i < from.w; i++) {
        final x = at.x < from.x ? from.right - other.w - i : from.x + i;
        if (x < 0 || x + other.w > kCanvasColumns) continue;
        final r = other.copyWith(x: x, y: y);
        if (!taken.any(r.overlaps)) return r;
      }
    }
    return null;
  }

  /// [at] accostato al bordo più vicino, a una cella di distanza: le corsie
  /// e i lati degli altri widget.
  static BoardRect _snapped(BoardRect at, Iterable<BoardRect> others) {
    int near(int value, Iterable<int> targets) {
      for (final t in targets) {
        if (t == value) return value;
      }
      for (final t in targets) {
        if ((t - value).abs() == 1) return t;
      }
      return value;
    }

    final x = near(at.x, [
      for (var c = 0; c < kCanvasColumns; c += kColumnsPerLane) c,
      for (final o in others) ...[o.x, o.right, o.right - at.w, o.x - at.w],
      kCanvasColumns - at.w,
    ]);
    final y = near(at.y, [
      0,
      for (final o in others) ...[o.y, o.bottom],
    ]);
    return at.copyWith(x: x.clamp(0, kCanvasColumns - at.w), y: max(0, y));
  }

  /// Un passo da tastiera: di una cella se c'è spazio, altrimenti dall'altra
  /// parte del vicino.
  BoardCanvas nudged(String id, int dx, int dy) {
    final from = rects[id];
    if (from == null) return this;
    final to = from.copyWith(
      x: (from.x + dx).clamp(0, kCanvasColumns - from.w),
      y: max(0, from.y + dy),
    );
    if (to == from) return this;
    final hits = [
      for (final e in rects.entries)
        if (e.key != id && e.value.overlaps(to)) e.value,
    ]..sort(_byPlace);
    if (hits.isEmpty) return moved(id, to.x, to.y, magnet: false);
    final next = hits.first;
    if (dx > 0) return moved(id, next.right - from.w, from.y, magnet: false);
    if (dx < 0) return moved(id, next.x, from.y, magnet: false);
    if (dy > 0) return moved(id, from.x, next.bottom, magnet: false);
    return moved(id, from.x, next.y, magnet: false);
  }

  /// Un lato di [id] (o due, all'angolo) spostato di [dx] colonne e [dy]
  /// righe. Il vicino da quella parte si stringe fino al suo minimo; oltre,
  /// di fianco scende, sopra ferma il lato. Sotto si scende sempre.
  BoardCanvas resized(
    String id,
    Set<BoardEdge> edges,
    int dx,
    int dy, {
    CellLimits Function(String id)? limitsOf,
  }) {
    final from = rects[id];
    if (from == null) return this;
    CellLimits limits(String key) => limitsOf?.call(key) ?? CellLimits.any;
    final own = limits(id);
    final next = {...rects};
    var r = from;

    // Un widget già fuori dai limiti (una versione vecchia, un tipo
    // cambiato) non salta: i limiti si allargano fino a dov'è.
    final minW = min(own.minW, from.w), maxW = max(own.maxW, from.w);
    final minH = min(own.minH, from.h), maxH = max(own.maxH, from.h);

    if (edges.contains(BoardEdge.right)) {
      r = r.copyWith(
        w: (from.w + dx).clamp(minW, min<int>(maxW, kCanvasColumns - from.x)),
      );
    } else if (edges.contains(BoardEdge.left)) {
      final w = (from.w - dx).clamp(minW, min<int>(maxW, from.right));
      r = r.copyWith(x: from.right - w, w: w);
    }
    if (edges.contains(BoardEdge.bottom)) {
      r = r.copyWith(h: (from.h + dy).clamp(minH, maxH));
    } else if (edges.contains(BoardEdge.top)) {
      // Chi sta sopra cede fino al suo minimo, poi il lato si ferma.
      var top = 0;
      for (final e in rects.entries) {
        final o = e.value;
        if (e.key == id || o.bottom > from.y) continue;
        if (o.x < r.right && r.x < o.right) {
          top = max(top, o.y + min(o.h, limits(e.key).minH));
        }
      }
      final h = (from.h - dy).clamp(minH, min<int>(maxH, from.bottom - top));
      r = r.copyWith(y: from.bottom - h, h: h);
    }
    r = _heldBySides(id, from, r, limits);
    if (r == from) return this;

    next[id] = r;
    for (final e in rects.entries) {
      final o = e.value;
      if (e.key == id || !o.overlaps(r)) continue;
      final least = limits(e.key);
      if (o.x >= from.right && o.right - r.right >= min(least.minW, o.w)) {
        next[e.key] = o.copyWith(x: r.right, w: o.right - r.right);
      } else if (o.right <= from.x && r.x - o.x >= min(least.minW, o.w)) {
        next[e.key] = o.copyWith(w: r.x - o.x);
      } else if (o.bottom <= from.y) {
        next[e.key] = o.copyWith(h: r.y - o.y);
      }
    }
    return BoardCanvas._(_settled(next, fixed: {id}));
  }

  /// Quante colonne oltre il minimo del vicino si tirano prima che lui
  /// lasci il posto e scenda.
  static const int _hold = 3;

  /// [r] fermo al minimo del vicino di fianco finché non lo si supera di
  /// [_hold] colonne: pochi pixel di troppo non lo buttano sotto, un tiro
  /// deciso sì.
  BoardRect _heldBySides(
    String id,
    BoardRect from,
    BoardRect r,
    CellLimits Function(String id) limits,
  ) {
    var left = r.x, right = r.right;
    for (final e in rects.entries) {
      final o = e.value;
      if (e.key == id || !o.overlaps(r)) continue;
      final least = min(limits(e.key).minW, o.w);
      if (o.x >= from.right) {
        final stop = o.right - least;
        if (r.right > stop && r.right - stop <= _hold) {
          right = min(right, stop);
        }
      } else if (o.right <= from.x) {
        final stop = o.x + least;
        if (r.x < stop && stop - r.x <= _hold) left = max(left, stop);
      }
    }
    return r.copyWith(x: left, w: right - left);
  }

  /// [id] nel primo spazio libero di quella misura, o in fondo.
  BoardCanvas added(String id, ({int w, int h}) size) {
    if (rects.containsKey(id)) return this;
    return BoardCanvas._({...rects, id: firstSpot(size.w, size.h)});
  }

  /// [id] a [at], tale e quale: chi c'era fa posto.
  BoardCanvas placed(String id, BoardRect at) =>
      BoardCanvas._(_settled({...rects, id: at}, fixed: {id}));

  BoardCanvas removed(String id) => rects.containsKey(id)
      ? BoardCanvas._(_closed({...rects}..remove(id)))
      : this;

  BoardRect firstSpot(int w, int h) {
    final bottom = rows;
    for (var y = 0; y + h <= bottom; y++) {
      for (var x = 0; x + w <= kCanvasColumns; x++) {
        final r = BoardRect(x, y, w, h);
        final hit = rects.values.where(r.overlaps);
        if (hit.isEmpty) return r;
        x = hit.map((o) => o.right).reduce(max) - 1;
      }
    }
    return BoardRect(0, bottom, w, h);
  }

  /// Gli spazi liberi che reggono almeno un widget, i più grandi per primi.
  List<BoardRect> holes({int minW = 10, int minH = 7, int most = 6}) {
    final taken = [...rects.values];
    final out = <BoardRect>[];
    while (out.length < most) {
      final hole = _largestFree(taken, rows, minW, minH);
      if (hole == null) break;
      out.add(hole);
      taken.add(hole);
    }
    return out;
  }

  /// Lo spazio libero più grande: per ogni riga, quanto è libera ogni
  /// colonna andando in su, e il rettangolo migliore che ci sta sotto.
  static BoardRect? _largestFree(
    List<BoardRect> taken,
    int rows,
    int minW,
    int minH,
  ) {
    final free = List.filled(kCanvasColumns, 0);
    BoardRect? best;
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < kCanvasColumns; x++) {
        final cell = BoardRect(x, y, 1, 1);
        free[x] = taken.any(cell.overlaps) ? 0 : free[x] + 1;
      }
      for (var x = 0; x < kCanvasColumns; x++) {
        var h = free[x];
        for (var end = x; end < kCanvasColumns && h >= minH; end++) {
          h = min(h, free[end]);
          final w = end - x + 1;
          if (h < minH || w < minW) continue;
          if (best == null || w * h > best.w * best.h) {
            best = BoardRect(x, y - h + 1, w, h);
          }
        }
      }
    }
    return best;
  }

  /// [layout] con questi posti. Ordine e [TileSpan] seguono (li usano la
  /// plancia stretta e le versioni vecchie); una disposizione uguale a
  /// quella che ordine e dimensioni danno da soli resta senza posti scelti.
  /// Con [keepOrder] l'ordine della lista non cambia; con [keepRects] i
  /// posti restano scritti comunque.
  BoardLayout applyTo(
    BoardLayout layout, {
    TileSpan Function(BoardTile tile)? spanOf,
    bool keepOrder = false,
    bool keepRects = false,
  }) {
    final order = readingOrder;
    final tiles = [
      for (final id in keepOrder ? [for (final t in layout.tiles) t.id] : order)
        if (layout.byId(id) case final t?)
          if (rects[id] case final r?) t.copyWith(rect: r, span: spanFor(r)),
    ];
    final packed = _packed(tiles, spanOf);
    final natural = !keepRects && tiles.every((t) => packed[t.id] == t.rect);
    return BoardLayout(
      List.unmodifiable(
        natural ? [for (final t in tiles) t.withoutRect()] : tiles,
      ),
    );
  }

  /// La dimensione in corsie e righe più vicina a [r].
  static TileSpan spanFor(BoardRect r) => TileSpan(
    (r.w / kColumnsPerLane).round().clamp(1, kBoardMaxLanes),
    (r.h / kCellsPerRow).round().clamp(1, kBoardMaxRows),
  );

  @override
  bool operator ==(Object other) =>
      other is BoardCanvas &&
      other.rects.length == rects.length &&
      rects.entries.every((e) => other.rects[e.key] == e.value);

  @override
  int get hashCode => Object.hashAllUnordered([
    for (final e in rects.entries) (e.key, e.value),
  ]);

  @override
  String toString() => 'BoardCanvas($rects)';
}

// ── La stessa plancia, cambiata dall'elenco o dalla plancia stretta ─────

/// [layout] col widget [from] portato alla posizione [to] dell'elenco. Se la
/// plancia larga ha posti scelti, il widget prende lì il posto di quello che
/// stava in [to]: l'elenco non butta via la disposizione.
BoardLayout movedInList(BoardLayout layout, int from, int to) {
  final next = layout.move(from, to);
  if (!layout.isPlaced || identical(next, layout) || layout.tiles.isEmpty) {
    return next;
  }
  final canvas = BoardCanvas.of(layout.tiles);
  final tile = layout.tiles[from];
  final target = layout.tiles[to.clamp(0, layout.tiles.length - 1)];
  final a = canvas.rects[tile.id]!, b = canvas.rects[target.id]!;
  final below = to > from && b.y >= a.bottom;
  return canvas
      .moved(tile.id, b.x, below ? b.bottom : b.y, magnet: false)
      .applyTo(next, keepOrder: true);
}

/// [layout] con [id] grande [span]; sulla plancia larga cambia solo il lato
/// che cambia davvero.
BoardLayout resizedToSpan(BoardLayout layout, String id, TileSpan span) {
  final tile = layout.byId(id);
  if (tile == null) return layout;
  final next = layout.resize(id, span);
  if (!layout.isPlaced) return next;
  final canvas = BoardCanvas.of(layout.tiles);
  final r = canvas.rects[id]!;
  final size = BoardCanvas.cellsOf(span);
  final w = span.w == tile.span.w ? r.w : size.w;
  final h = span.h == tile.span.h ? r.h : size.h;
  if (w == r.w && h == r.h) return next;
  final x = min(r.x, kCanvasColumns - w);
  return canvas
      .placed(id, BoardRect(x, r.y, w, h))
      .applyTo(next, keepOrder: true);
}
