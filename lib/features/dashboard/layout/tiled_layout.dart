import 'dart:math' as math;
import 'dart:ui';

/// The geometry of a project page made of panels (spec
/// 2026-12-16-project-layout-custom-panels-design, §1): every panel is a
/// rectangle on an 8 px grid. Pinned panels never overlap: a move only lands
/// on free space and a resize stops [TiledLayout.gap] short of the neighbour
/// on that side, or at the edge of the area. Floating panels sit above the
/// others and ignore them.
///
/// Pure Dart (only `dart:ui` value types): the widgets feed it pointer
/// deltas and draw what it answers.

/// A side of a panel, where its grab handle appears.
enum PanelEdge { left, top, right, bottom }

/// A panel's rectangle, in pixels of the area it lives in.
class PanelRect {
  final double x, y, w, h;

  const PanelRect(this.x, this.y, this.w, this.h);

  double get right => x + w;
  double get bottom => y + h;

  /// True when the two rectangles share some area (touching edges do not).
  bool overlaps(PanelRect o) =>
      x < o.right && right > o.x && y < o.bottom && bottom > o.y;

  /// True when the vertical spans share some height: a neighbour on the
  /// left or right.
  bool sharesRows(PanelRect o) => y < o.bottom && bottom > o.y;

  /// True when the horizontal spans share some width: a neighbour above or
  /// below.
  bool sharesColumns(PanelRect o) => x < o.right && right > o.x;

  /// This rectangle grown by [d] on every side.
  PanelRect inflate(double d) => PanelRect(x - d, y - d, w + 2 * d, h + 2 * d);

  @override
  bool operator ==(Object other) =>
      other is PanelRect &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'PanelRect($x, $y, ${w}x$h)';
}

/// One panel on the page: its id (a built-in panel's, or a custom one's),
/// where it is, and whether it is pinned into the tiling.
class TiledPanel {
  final String id;
  final PanelRect rect;
  final bool pinned;

  const TiledPanel(this.id, this.rect, {this.pinned = true});

  TiledPanel withRect(PanelRect r) => TiledPanel(id, r, pinned: pinned);
  TiledPanel withPinned(bool p) => TiledPanel(id, rect, pinned: p);

  @override
  bool operator ==(Object other) =>
      other is TiledPanel &&
      other.id == id &&
      other.rect == rect &&
      other.pinned == pinned;

  @override
  int get hashCode => Object.hash(id, rect, pinned);
}

/// The panels of one page in an area of [area] pixels. Immutable: every
/// change answers a new layout.
class TiledLayout {
  /// Grid step: positions and sizes are multiples of it.
  static const double step = 8;

  /// Space kept between two pinned panels.
  static const double gap = 16;

  /// No panel gets smaller than this.
  static const double minW = 240, minH = 140;

  final Size area;

  /// Back to front: floating panels drawn later sit on top.
  final List<TiledPanel> panels;

  const TiledLayout(this.area, this.panels);

  static double snap(double v) => (v / step).roundToDouble() * step;

  static double _clamp(double v, double lo, double hi) =>
      math.min(math.max(v, lo), math.max(lo, hi));

  TiledPanel? panel(String id) {
    for (final p in panels) {
      if (p.id == id) return p;
    }
    return null;
  }

  bool contains(String id) => panel(id) != null;

  /// The pinned panels other than [id]: the ones a pinned panel bumps into.
  Iterable<PanelRect> _obstacles(String? id) =>
      panels.where((p) => p.pinned && p.id != id).map((p) => p.rect);

  TiledLayout _replace(String id, TiledPanel Function(TiledPanel) f) =>
      TiledLayout(area, [
        for (final p in panels)
          if (p.id == id) f(p) else p,
      ]);

  /// [id] moved by [delta] from where it was when the drag began ([from]).
  /// Snapped to the grid and kept inside the area; a pinned panel that
  /// would land on another one stays where it is now.
  TiledLayout moved(String id, PanelRect from, Offset delta) {
    final p = panel(id);
    if (p == null) return this;
    final next = PanelRect(
      _clamp(snap(from.x + delta.dx), 0, area.width - from.w),
      _clamp(snap(from.y + delta.dy), 0, area.height - from.h),
      from.w,
      from.h,
    );
    if (next == p.rect) return this;
    if (p.pinned && _obstacles(id).any(next.overlaps)) return this;
    return _replace(id, (q) => q.withRect(next));
  }

  /// [id] resized from [edge] by [delta] pixels (positive = towards right or
  /// bottom), measured from its rectangle when the drag began ([from]). It
  /// grows into the free space on that side and stops [gap] short of the
  /// first pinned neighbour, or at the edge of the area; it never shrinks
  /// below [minW] × [minH].
  TiledLayout resized(String id, PanelEdge edge, PanelRect from, double delta) {
    final p = panel(id);
    if (p == null) return this;
    final others = p.pinned ? _obstacles(id).toList() : const <PanelRect>[];
    late final PanelRect next;
    switch (edge) {
      case PanelEdge.right:
        var lim = area.width;
        for (final q in others) {
          if (from.sharesRows(q) && q.x >= from.right - 0.5) {
            lim = math.min(lim, q.x - gap);
          }
        }
        final w = _clamp(snap(from.w + delta), minW, lim - from.x);
        next = PanelRect(from.x, from.y, w, from.h);
      case PanelEdge.left:
        var lim = 0.0;
        for (final q in others) {
          if (from.sharesRows(q) && q.right <= from.x + 0.5) {
            lim = math.max(lim, q.right + gap);
          }
        }
        final x = _clamp(snap(from.x + delta), lim, from.right - minW);
        next = PanelRect(x, from.y, from.right - x, from.h);
      case PanelEdge.bottom:
        var lim = area.height;
        for (final q in others) {
          if (from.sharesColumns(q) && q.y >= from.bottom - 0.5) {
            lim = math.min(lim, q.y - gap);
          }
        }
        final h = _clamp(snap(from.h + delta), minH, lim - from.y);
        next = PanelRect(from.x, from.y, from.w, h);
      case PanelEdge.top:
        var lim = 0.0;
        for (final q in others) {
          if (from.sharesColumns(q) && q.bottom <= from.y + 0.5) {
            lim = math.max(lim, q.bottom + gap);
          }
        }
        final y = _clamp(snap(from.y + delta), lim, from.bottom - minH);
        next = PanelRect(from.x, y, from.w, from.bottom - y);
    }
    if (next == p.rect) return this;
    return _replace(id, (q) => q.withRect(next));
  }

  /// The first free rectangle, scanning rows from the top left, for a panel
  /// of [want] (then smaller fallbacks, down to the minimum size); null when
  /// even a minimum panel does not fit. [skip] is left out of the obstacles.
  PanelRect? freeSpot(Size want, {String? skip}) {
    final blocked = _obstacles(skip).map((r) => r.inflate(gap - 1)).toList();
    final sizes = <Size>[
      want,
      Size(math.min(want.width, 280), math.min(want.height, 220)),
      const Size(minW, minH),
    ];
    for (final s in sizes) {
      final w = math.max(minW, snap(s.width));
      final h = math.max(minH, snap(s.height));
      for (var y = 0.0; y + h <= area.height; y += step) {
        for (var x = 0.0; x + w <= area.width; x += step) {
          final r = PanelRect(x, y, w, h);
          if (!blocked.any(r.overlaps)) return r;
        }
      }
    }
    return null;
  }

  /// [id] added with the size it asks for: pinned in the first free spot,
  /// or floating near the middle when there is none (the caller says so).
  /// An id already on the page is left as it is.
  TiledLayout added(String id, Size want) {
    if (contains(id)) return this;
    final spot = freeSpot(want);
    if (spot != null) {
      return TiledLayout(area, [...panels, TiledPanel(id, spot)]);
    }
    final w = math.min(want.width, area.width);
    final h = math.min(want.height, area.height);
    final r = PanelRect(
      snap((area.width - w) / 2),
      snap((area.height - h) / 3),
      w,
      h,
    );
    return TiledLayout(area, [...panels, TiledPanel(id, r, pinned: false)]);
  }

  /// [newId] made from the right part of [sourceId]: the source keeps
  /// [keep] of its width, the new panel takes the rest past the gap. Used
  /// when a panel has to appear beside another (the code column beside the
  /// rail). Unchanged when [newId] is already there, [sourceId] is not, or
  /// the source is too narrow to give two panels their minimum width.
  TiledLayout splitOff(String sourceId, String newId, {double keep = 0.5}) {
    final src = panel(sourceId);
    if (src == null || contains(newId)) return this;
    final r = src.rect;
    if (r.w < 2 * minW + gap) return this;
    final left = _clamp(snap(r.w * keep), minW, r.w - gap - minW);
    final right = PanelRect(r.x + left + gap, r.y, r.w - left - gap, r.h);
    return TiledLayout(area, [
      for (final p in panels)
        if (p.id == sourceId) p.withRect(PanelRect(r.x, r.y, left, r.h)) else p,
      TiledPanel(newId, right, pinned: src.pinned),
    ]);
  }

  /// Like [splitOff], top and bottom: [sourceId] keeps [keep] of its
  /// height and [newId] takes the rest below it. Unchanged when the panel
  /// is too short for two.
  TiledLayout splitDown(String sourceId, String newId, {double keep = 0.5}) {
    final src = panel(sourceId);
    if (src == null || contains(newId)) return this;
    final r = src.rect;
    if (r.h < 2 * minH + gap) return this;
    final top = _clamp(snap(r.h * keep), minH, r.h - gap - minH);
    final below = PanelRect(r.x, r.y + top + gap, r.w, r.h - top - gap);
    return TiledLayout(area, [
      for (final p in panels)
        if (p.id == sourceId) p.withRect(PanelRect(r.x, r.y, r.w, top)) else p,
      TiledPanel(newId, below, pinned: src.pinned),
    ]);
  }

  /// Like [splitOff], for the whole column [sourceId] stands in: every
  /// pinned panel with its left edge and width keeps [keep] of the width,
  /// and [newId] takes the strip on their right, from the column's top to
  /// its bottom. Unchanged when the column is too narrow for two.
  TiledLayout splitColumnOff(
    String sourceId,
    String newId, {
    double keep = 0.5,
  }) {
    final src = panel(sourceId);
    if (src == null || !src.pinned || contains(newId)) return this;
    final r = src.rect;
    if (r.w < 2 * minW + gap) return this;
    bool near(double a, double b) => (a - b).abs() <= step / 2;
    final column = <String>{
      for (final p in panels)
        if (p.pinned && near(p.rect.x, r.x) && near(p.rect.w, r.w)) p.id,
    };
    final left = _clamp(snap(r.w * keep), minW, r.w - gap - minW);
    var top = r.y, bottom = r.bottom;
    for (final p in panels) {
      if (!column.contains(p.id)) continue;
      top = math.min(top, p.rect.y);
      bottom = math.max(bottom, p.rect.bottom);
    }
    final strip = PanelRect(
      r.x + left + gap,
      top,
      r.w - left - gap,
      bottom - top,
    );
    final next = TiledLayout(area, [
      for (final p in panels)
        if (column.contains(p.id))
          p.withRect(PanelRect(p.rect.x, p.rect.y, left, p.rect.h))
        else
          p,
      TiledPanel(newId, strip),
    ]);
    // A panel of another column between two of this one would be cut.
    final others = next._obstacles(newId).toList();
    if (others.any((o) => o.overlaps(strip))) return this;
    return next;
  }

  /// [id] removed, and its space given back: the pinned panels right of the
  /// gap on its left, spanning its rows, grow to its right edge; with none
  /// there, the ones above it grow to its bottom.
  TiledLayout removedAndFilled(String id) {
    final gone = panel(id);
    if (gone == null) return this;
    final rest = removed(id);
    if (!gone.pinned) return rest;
    final r = gone.rect;
    bool near(double a, double b) => (a - b).abs() <= step;
    final left = rest.panels
        .where((p) => p.pinned && near(p.rect.right + gap, r.x))
        .where(
          (p) => p.rect.y >= r.y - step && p.rect.bottom <= r.bottom + step,
        )
        .map((p) => p.id)
        .toSet();
    if (left.isNotEmpty) {
      return TiledLayout(area, [
        for (final p in rest.panels)
          if (left.contains(p.id))
            p.withRect(
              PanelRect(p.rect.x, p.rect.y, r.right - p.rect.x, p.rect.h),
            )
          else
            p,
      ]);
    }
    final above = rest.panels
        .where((p) => p.pinned && near(p.rect.bottom + gap, r.y))
        .where((p) => p.rect.x >= r.x - step && p.rect.right <= r.right + step)
        .map((p) => p.id)
        .toSet();
    return TiledLayout(area, [
      for (final p in rest.panels)
        if (above.contains(p.id))
          p.withRect(
            PanelRect(p.rect.x, p.rect.y, p.rect.w, r.bottom - p.rect.y),
          )
        else
          p,
    ]);
  }

  TiledLayout removed(String id) => TiledLayout(area, [
    for (final p in panels)
      if (p.id != id) p,
  ]);

  /// [id] unpinned: it floats, on top of the others.
  TiledLayout floated(String id) {
    final p = panel(id);
    if (p == null || !p.pinned) return this;
    return TiledLayout(area, [
      for (final q in panels)
        if (q.id != id) q,
      p.withPinned(false),
    ]);
  }

  /// [id] pinned again: where it is if that space is free, else in the first
  /// free spot of its size. Null when there is no room: it stays floating.
  TiledLayout? pinnedBack(String id) {
    final p = panel(id);
    if (p == null) return null;
    if (p.pinned) return this;
    var r = p.rect;
    if (_obstacles(id).any((o) => o.inflate(gap - 1).overlaps(r))) {
      final spot = freeSpot(Size(r.w, r.h), skip: id);
      if (spot == null) return null;
      r = spot;
    }
    return _replace(id, (q) => TiledPanel(id, r));
  }

  /// [id] brought to the front (only floating panels have a front).
  TiledLayout raised(String id) {
    final p = panel(id);
    if (p == null || p.pinned || panels.last.id == id) return this;
    return TiledLayout(area, [
      for (final q in panels)
        if (q.id != id) q,
      p,
    ]);
  }

  /// [id]'s rectangle shared, top to bottom, by [ids] in equal parts (each
  /// at least [minH] tall: the ones that do not fit are left out), or the
  /// first of them taking [first] of the height when there is room. [id]
  /// goes; an id already on the page keeps its own place. Used to turn the
  /// old context column into ordinary tiles.
  TiledLayout replacedByStack(String id, List<String> ids, {double? first}) {
    final src = panel(id);
    if (src == null) return this;
    final want = [
      for (final i in ids)
        if (i != id && !contains(i)) i,
    ];
    final r = src.rect;
    final fit = math.min(want.length, ((r.h + gap) / (minH + gap)).floor());
    if (fit <= 0) return removedAndFilled(id);
    final out = [
      for (final p in panels)
        if (p.id != id) p,
    ];
    final room = r.h - gap * (fit - 1);
    final top = first == null || fit < 2
        ? null
        : snap(
            (room * first).clamp(minH, math.max(minH, room - minH * (fit - 1))),
          );
    var y = r.y;
    for (var k = 0; k < fit; k++) {
      final last = k == fit - 1;
      final h = last
          ? r.bottom - y
          : top == null
          ? snap(room / fit)
          : k == 0
          ? top
          : snap((room - top) / (fit - 1));
      out.add(
        TiledPanel(want[k], PanelRect(r.x, y, r.w, h), pinned: src.pinned),
      );
      y += h + gap;
    }
    return TiledLayout(area, out);
  }

  /// The biggest empty rectangle of the page (snapped, a [gap] away from
  /// every pinned panel and inside the area), or null when not even a
  /// [minW] × [minH] panel fits. The page shows «+ Aggiungi scheda» there.
  PanelRect? largestFree() {
    final cols = (area.width / step).floor(),
        rows = (area.height / step).floor();
    if (cols <= 0 || rows <= 0) return null;
    final blocked = _obstacles(null).map((r) => r.inflate(gap)).toList();
    // Histogram of free cells above each column, row by row.
    final heights = List<int>.filled(cols, 0);
    var best = 0.0;
    PanelRect? out;
    for (var j = 0; j < rows; j++) {
      for (var i = 0; i < cols; i++) {
        final cell = PanelRect(i * step, j * step, step, step);
        heights[i] = blocked.any(cell.overlaps) ? 0 : heights[i] + 1;
      }
      // Largest rectangle in this histogram (stack of rising bars).
      final stack = <int>[];
      for (var i = 0; i <= cols; i++) {
        final h = i == cols ? 0 : heights[i];
        while (stack.isNotEmpty && heights[stack.last] >= h) {
          final top = stack.removeLast();
          final hh = heights[top];
          final left = stack.isEmpty ? 0 : stack.last + 1;
          final w = (i - left) * step, ht = hh * step;
          if (w >= minW && ht >= minH && w * ht > best) {
            best = w * ht;
            out = PanelRect(left * step, (j - hh + 1) * step, w, ht);
          }
        }
        if (i < cols) stack.add(i);
      }
    }
    return out;
  }

  /// [id] pinned at [r] (clamped to the area); unchanged when [id] is
  /// already there or [r] would overlap a pinned panel.
  TiledLayout placed(String id, PanelRect r) {
    if (contains(id)) return this;
    final fit = _fit(r, 1, 1, area);
    final blocked = _obstacles(null).map((o) => o.inflate(gap - 1));
    if (blocked.any(fit.overlaps)) return this;
    return TiledLayout(area, [...panels, TiledPanel(id, fit)]);
  }

  /// The same layout in an area of [next] pixels: every rectangle scaled in
  /// proportion, snapped, and kept inside the area at no less than the
  /// minimum size.
  TiledLayout scaledTo(Size next) {
    if (next == area || area.width <= 0 || area.height <= 0) {
      return TiledLayout(next, panels);
    }
    final sx = next.width / area.width, sy = next.height / area.height;
    return TiledLayout(next, [
      for (final p in panels) p.withRect(_fit(p.rect, sx, sy, next)),
    ]);
  }

  static PanelRect _fit(PanelRect r, double sx, double sy, Size a) {
    final w = _clamp(snap(r.w * sx), math.min(minW, a.width), a.width);
    final h = _clamp(snap(r.h * sy), math.min(minH, a.height), a.height);
    return PanelRect(
      _clamp(snap(r.x * sx), 0, a.width - w),
      _clamp(snap(r.y * sy), 0, a.height - h),
      w,
      h,
    );
  }

  /// Saved as fractions of the area, so a window of another size gets the
  /// same arrangement.
  Map<String, Object?> toJson() => {
    'panels': [
      for (final p in panels)
        {
          'id': p.id,
          'x': _frac(p.rect.x, area.width),
          'y': _frac(p.rect.y, area.height),
          'w': _frac(p.rect.w, area.width),
          'h': _frac(p.rect.h, area.height),
          if (!p.pinned) 'floating': true,
        },
    ],
  };

  static double _frac(double v, double of) =>
      of <= 0 ? 0 : (v / of * 10000).roundToDouble() / 10000;

  /// Reads [toJson] back for an area of [area] pixels. Entries that are not
  /// well formed are dropped; null when nothing usable is left.
  static TiledLayout? tryFromJson(Object? json, Size area) {
    if (json is! Map || json['panels'] is! List) return null;
    final out = <TiledPanel>[];
    final seen = <String>{};
    for (final e in json['panels'] as List) {
      if (e is! Map) continue;
      final id = e['id'];
      double? n(String k) {
        final v = e[k];
        return v is num && v.isFinite ? v.toDouble() : null;
      }

      final x = n('x'), y = n('y'), w = n('w'), h = n('h');
      if (id is! String || id.isEmpty || !seen.add(id)) continue;
      if (x == null || y == null || w == null || h == null) continue;
      if (w <= 0 || h <= 0 || w > 1 || h > 1) continue;
      final r = _fit(
        PanelRect(
          x * area.width,
          y * area.height,
          w * area.width,
          h * area.height,
        ),
        1,
        1,
        area,
      );
      out.add(TiledPanel(id, r, pinned: e['floating'] != true));
    }
    return out.isEmpty ? null : TiledLayout(area, out);
  }
}
