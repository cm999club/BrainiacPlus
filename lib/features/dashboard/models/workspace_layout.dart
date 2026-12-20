import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import '../../../core/services/bookkeeping_io.dart';

/// Where a floating panel sits and how big it is.
class PanelGeometry {
  final Offset offset;
  final Size size;

  const PanelGeometry(this.offset, this.size);

  Map<String, dynamic> toJson() => {
    'x': offset.dx,
    'y': offset.dy,
    'w': size.width,
    'h': size.height,
  };

  static PanelGeometry? tryFromJson(Object? json) {
    if (json is! Map) return null;
    double? n(String k) => (json[k] as num?)?.toDouble();
    final x = n('x'), y = n('y'), w = n('w'), h = n('h');
    if (x == null || y == null || w == null || h == null) return null;
    if (w <= 0 || h <= 0) return null;
    return PanelGeometry(Offset(x, y), Size(w, h));
  }
}

/// How the user arranged a project's page: split positions, console
/// height, the context rail, and which panels float where. Saved per
/// project so reopening it finds the desk as it was left — before, every
/// visit started from the same hard-coded layout.
class WorkspaceLayout {
  final Map<String, double> fractions;
  final double? consoleHeight;
  final bool? railOpen;

  /// Floating panels by id, in the order they were popped out.
  final Map<String, PanelGeometry?> floating;

  /// Panels the user closed: gone from the page, and from the rail too,
  /// until they are reopened from the menu.
  final Set<String> closed;

  /// The wide page as panels ([TiledLayout.toJson] of
  /// `features/dashboard/layout/tiled_layout.dart`): kept as plain JSON here,
  /// read and checked by the layout itself. Null until the user first moves
  /// or resizes a panel: the page then starts from the split positions.
  final Map<String, Object?>? tiles;

  const WorkspaceLayout({
    this.fractions = const {},
    this.consoleHeight,
    this.railOpen,
    this.floating = const {},
    this.closed = const {},
    this.tiles,
  });

  static const empty = WorkspaceLayout();

  /// Panels that became part of another, by their old id: «Hub del brand»
  /// is the «File» tab of the Brand panel since 2026-12-19, whose id is the
  /// Identità panel's.
  static const renamedPanels = {'brand': 'identity'};

  double fraction(String key, double fallback) => fractions[key] ?? fallback;

  WorkspaceLayout withFraction(String key, double value) =>
      _copy(fractions: {...fractions, key: value});

  WorkspaceLayout withConsoleHeight(double h) => _copy(consoleHeight: h);

  WorkspaceLayout withRailOpen(bool open) => _copy(railOpen: open);

  /// Opening a panel (from the menu or a popped-out window) clears its
  /// closed mark, so a closed panel comes back the same way.
  WorkspaceLayout withFloating(String id, [PanelGeometry? geometry]) => _copy(
    floating: {...floating, id: geometry ?? floating[id]},
    closed: {...closed}..remove(id),
  );

  WorkspaceLayout withClosed(String id) =>
      _copy(floating: {...floating}..remove(id), closed: {...closed, id});

  WorkspaceLayout withoutClosed(String id) =>
      _copy(closed: {...closed}..remove(id));

  WorkspaceLayout withoutFloating(String id) =>
      _copy(floating: {...floating}..remove(id));

  WorkspaceLayout withTiles(Map<String, Object?> json) => _copy(tiles: json);

  WorkspaceLayout _copy({
    Map<String, double>? fractions,
    double? consoleHeight,
    bool? railOpen,
    Map<String, PanelGeometry?>? floating,
    Set<String>? closed,
    Map<String, Object?>? tiles,
  }) => WorkspaceLayout(
    fractions: fractions ?? this.fractions,
    consoleHeight: consoleHeight ?? this.consoleHeight,
    railOpen: railOpen ?? this.railOpen,
    floating: floating ?? this.floating,
    closed: closed ?? this.closed,
    tiles: tiles ?? this.tiles,
  );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'fractions': fractions,
    'consoleHeight': ?consoleHeight,
    'railOpen': ?railOpen,
    'floating': {for (final e in floating.entries) e.key: e.value?.toJson()},
    'closed': closed.toList()..sort(),
    'tiles': ?tiles,
  };

  /// Anything unreadable falls back to defaults, field by field: a layout
  /// file is a convenience and must never stop a project from opening.
  factory WorkspaceLayout.fromJson(Map<String, dynamic> json) {
    final fractions = <String, double>{};
    final rawFractions = json['fractions'];
    if (rawFractions is Map) {
      for (final e in rawFractions.entries) {
        final v = e.value;
        if (v is num && v > 0 && v < 1) fractions['${e.key}'] = v.toDouble();
      }
    }
    final floating = <String, PanelGeometry?>{};
    final rawFloating = json['floating'];
    if (rawFloating is Map) {
      for (final e in rawFloating.entries) {
        floating['${e.key}'] = PanelGeometry.tryFromJson(e.value);
      }
      // A panel that became part of another: its window, where it was, is
      // the other's, unless that one has a window of its own already.
      for (final MapEntry(key: old, value: now) in renamedPanels.entries) {
        if (!floating.containsKey(old)) continue;
        final geometry = floating.remove(old);
        floating.putIfAbsent(now, () => geometry);
      }
    }
    final closed = <String>{};
    final rawClosed = json['closed'];
    if (rawClosed is List) {
      for (final id in rawClosed) {
        if (id is String && id.isNotEmpty && !renamedPanels.containsKey(id)) {
          closed.add(id);
        }
      }
    }
    final console = json['consoleHeight'];
    final rail = json['railOpen'];
    final tiles = json['tiles'];
    return WorkspaceLayout(
      fractions: fractions,
      consoleHeight: console is num && console > 0 ? console.toDouble() : null,
      railOpen: rail is bool ? rail : null,
      floating: floating,
      closed: closed,
      tiles: tiles is Map ? tiles.cast<String, Object?>() : null,
    );
  }
}

/// `<project>/.brainiac/workspace.json`, next to the project's rules,
/// memory and skills. Reads synchronously (a few hundred bytes, needed for
/// the first frame); writes are debounced so dragging a divider doesn't
/// hit the disk on every pixel.
class WorkspaceLayoutStore {
  final String projectPath;
  final Duration debounce;
  Timer? _pending;
  WorkspaceLayout? _toWrite;

  WorkspaceLayoutStore(
    this.projectPath, {
    this.debounce = const Duration(milliseconds: 400),
  });

  File get file => File('$projectPath/.brainiac/workspace.json');

  WorkspaceLayout load() {
    try {
      if (!file.existsSync()) return WorkspaceLayout.empty;
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map) return WorkspaceLayout.empty;
      return WorkspaceLayout.fromJson(json.cast<String, dynamic>());
    } catch (_) {
      return WorkspaceLayout.empty;
    }
  }

  void save(WorkspaceLayout layout) {
    _toWrite = layout;
    _pending?.cancel();
    _pending = Timer(debounce, flush);
  }

  /// Writes a pending save now (page closing, tests).
  void flush() {
    _pending?.cancel();
    _pending = null;
    final layout = _toWrite;
    if (layout == null) return;
    _toWrite = null;
    try {
      writeBookkeepingFile(
        file.path,
        const JsonEncoder.withIndent('  ').convert(layout.toJson()),
      );
    } catch (_) {
      // Read-only project folder: the layout just isn't remembered.
    }
  }
}

/// Keeps a remembered floating position on screen: a panel saved on a
/// monitor that is gone comes back inside the visible area.
Offset clampToBounds(Offset offset, Size panel, Size bounds) {
  final maxX = (bounds.width - panel.width).clamp(0.0, double.infinity);
  final maxY = (bounds.height - panel.height).clamp(0.0, double.infinity);
  return Offset(offset.dx.clamp(0.0, maxX), offset.dy.clamp(0.0, maxY));
}
