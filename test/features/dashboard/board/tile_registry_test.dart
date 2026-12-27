// The tile registry: which widgets this version can draw, under which name,
// how big by default and within which limits (spec §6), and the controller
// sees exactly those ids.
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('built-in types: ids, labels, spans', () {
    // id: (label, default, min, max). Tasks that add a tile add its row.
    const expected = {
      'lastProject': ('Ultimo progetto', '2×4', '2×3', '4×4'),
      'core': ('Core', '1×4', '1×3', '3×5'),
      'quickActions': ('Azioni rapide', '1×4', '1×2', '2×4'),
      'autonomy': ('Autonomia', '1×4', '1×3', '2×4'),
      'recap': ('Riepilogo del giorno', '2×2', '2×2', '4×3'),
      'projects': ('Progetti', '4×5', '2×4', '4×10'),
      'machine': ('Macchina', '1×4', '1×3', '2×5'),
      'usage': ('Risparmio', '1×4', '1×3', '2×5'),
      'custom': ('Pannello', '1×4', '1×2', '4×10'),
    };

    expect(builtInTileTypes.map((t) => t.id), expected.keys);
    for (final t in builtInTileTypes) {
      final (label, defaultSpan, minSpan, maxSpan) = expected[t.id]!;
      expect(t.label, label, reason: t.id);
      expect('${t.defaultSpan}', defaultSpan, reason: t.id);
      expect('${t.minSpan}', minSpan, reason: t.id);
      expect('${t.maxSpan}', maxSpan, reason: t.id);
    }
  });

  test('default spans equal the designed board', () {
    for (final t in builtInTileTypes) {
      if (!kDesignedBoard.any((d) => d.type == t.id)) continue;
      expect(t.defaultSpan, designedSpan(t.id), reason: t.id);
    }
  });

  test('«Macchina» lives only in the catalogue: never added by itself to '
      'a board', () {
    expect(kDesignedBoard.any((d) => d.type == 'machine'), isFalse);
    expect(
      BoardLayout.defaults({
        for (final t in builtInTileTypes) t.id,
      }).tiles.any((t) => t.type == 'machine'),
      isFalse,
    );
  });

  test('clamp: inside min and max, at most 4 lanes', () {
    TileType type(String id) => builtInTileTypes.firstWhere((t) => t.id == id);

    expect(type('core').clamp(const TileSpan(4, 9)), const TileSpan(3, 5));
    expect(
      type('quickActions').clamp(const TileSpan(4, 9)),
      const TileSpan(2, 4),
    );
    expect(
      type('quickActions').clamp(const TileSpan(1, 1)),
      const TileSpan(1, 2),
    );
    expect(
      type('projects').clamp(const TileSpan(6, 10)),
      const TileSpan(4, 10),
    );
    expect(type('recap').clamp(const TileSpan(1, 1)), const TileSpan(2, 2));
  });

  test('every built-in is removable', () {
    for (final t in builtInTileTypes) {
      expect(t.removable, isTrue, reason: t.id);
    }
  });

  test('only the widgets with something to choose have settings', () {
    final withSettings = {
      for (final t in builtInTileTypes)
        if (t.settingsBuilder != null) t.id,
    };
    expect(withSettings, {'quickActions', 'custom'});
  });

  test('the registry finds a type by id and lists its ids', () {
    const registry = TileRegistry([]);
    expect(registry.byId('core'), isNull);
    expect(registry.ids, isEmpty);

    final builtIn = TileRegistry(builtInTileTypes);
    expect(builtIn.byId('recap')!.label, 'Riepilogo del giorno');
    expect(builtIn.byId('weather'), isNull);
  });

  test('the controller sees the registry ids', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(
      container.read(boardTileTypeIdsProvider),
      builtInTileTypes.map((t) => t.id).toSet(),
    );

    final narrowed = ProviderContainer(
      overrides: [
        tileRegistryProvider.overrideWithValue(
          TileRegistry([builtInTileTypes.first]),
        ),
      ],
    );
    addTearDown(narrowed.dispose);
    expect(narrowed.read(boardTileTypeIdsProvider), {
      builtInTileTypes.first.id,
    });
  });
}
