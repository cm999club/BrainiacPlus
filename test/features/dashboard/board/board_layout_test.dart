// The board model: versioned, tolerant JSON that never loses a tile it does
// not know, configs compared deeply, the designed default of spec §4.3 and the
// v1 migration.
import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:flutter_test/flutter_test.dart';

const _all = {
  'lastProject',
  'core',
  'quickActions',
  'projects',
  'news',
  'github',
  'autonomy',
  'recap',
};

List<String> _ids(BoardLayout l) => [for (final t in l.tiles) t.id];

List<String> _spans(BoardLayout l) => [for (final t in l.tiles) '${t.span}'];

void main() {
  test('v2 JSON round-trips', () {
    final l = BoardLayout([
      ...kDesignedBoard,
      const BoardTile(
        id: 'quickActions-2',
        type: 'quickActions',
        span: TileSpan(1, 3),
        config: {
          'actions': ['newProject', 'shortcuts'],
        },
      ),
    ]);

    expect(BoardLayout.tryFromJson(jsonDecode(jsonEncode(l.toJson()))), l);
    expect(l.toJson()['version'], 2);
  });

  test('tiles compare by value, configs deeply', () {
    BoardTile tile(Map<String, Object?> config) => BoardTile(
      id: 'quickActions',
      type: 'quickActions',
      span: const TileSpan(1, 3),
      config: config,
    );

    final a = tile({
      'actions': ['a', 'b'],
    });
    final b = tile({
      'actions': List<Object?>.of(['a', 'b']),
    });
    expect(a, b);
    expect(a.hashCode, b.hashCode);

    expect(
      a ==
          tile({
            'actions': ['b', 'a'],
          }),
      isFalse,
    );

    expect(
      tile({
        'n': {'x': 1},
      }),
      tile({
        'n': {'x': 1},
      }),
    );
  });

  test('tile configs are immutable values, nested maps and lists too', () {
    // A config read from disk, copied or set is a value: mutating it in
    // place would change the layout behind the controller's back and skip
    // the write.
    final read = BoardTile.tryFromJson({
      'type': 'news',
      'config': {
        'feeds': ['a', 'b'],
        'filter': {'lang': 'it'},
      },
    })!;
    final source = <String, Object?>{
      'feeds': ['a'],
      'filter': <String, Object?>{'lang': 'it'},
    };
    final copied = read.copyWith(config: source);
    final set = BoardLayout([read]).setConfig('news', source).tiles.single;

    for (final tile in [read, copied, set]) {
      expect(() => tile.config['x'] = 1, throwsUnsupportedError);
      expect(
        () => (tile.config['feeds']! as List).add('c'),
        throwsUnsupportedError,
      );
      expect(
        () => (tile.config['filter']! as Map)['lang'] = 'en',
        throwsUnsupportedError,
      );
    }

    // The caller's map stays theirs: freezing copies it.
    (source['feeds']! as List).add('z');
    expect(copied.config['feeds'], ['a']);
    expect(copied.config['filter'], isA<Map<String, Object?>>());
  });

  test('tolerant field by field', () {
    final l = BoardLayout.tryFromJson({
      'tiles': [
        {'id': '', 'type': 'core', 'span': 'x', 'config': 3},
        {
          'span': {'w': 1, 'h': 1},
        },
      ],
    });

    expect(l, isNotNull);
    expect(l!.tiles, [
      const BoardTile(id: 'core', type: 'core', span: TileSpan(1, 3)),
    ]);
    expect(l.tiles.single.config, isEmpty);
  });

  test('an unknown type is kept with its config', () {
    final l = BoardLayout.tryFromJson({
      'version': 2,
      'tiles': [
        {
          'type': 'weather',
          'id': 'weather-1',
          'config': {'city': 'Roma'},
        },
      ],
    })!;

    expect(l.tiles.single.type, 'weather');
    expect(l.tiles.single.id, 'weather-1');
    expect(l.tiles.single.config, {'city': 'Roma'});
    expect(BoardLayout.tryFromJson(jsonDecode(jsonEncode(l.toJson()))), l);
  });

  test('duplicate ids keep the first', () {
    final l = BoardLayout.tryFromJson({
      'tiles': [
        {
          'id': 'core',
          'type': 'core',
          'span': {'w': 1, 'h': 3},
        },
        {
          'id': 'core',
          'type': 'core',
          'span': {'w': 3, 'h': 5},
        },
      ],
    })!;

    expect(l.tiles, hasLength(1));
    expect(l.tiles.single.span, const TileSpan(1, 3));
  });

  test('not a layout is null', () {
    expect(BoardLayout.tryFromJson('x'), isNull);
    expect(BoardLayout.tryFromJson({'tiles': 3}), isNull);
    expect(BoardLayout.tryFromJson(null), isNull);
  });

  test('spans are clamped to 4 lanes and 10 rows', () {
    expect(TileSpan.tryFromJson({'w': 9, 'h': 0}), const TileSpan(4, 1));
    expect(TileSpan.tryFromJson({'w': 2, 'h': 40}), const TileSpan(2, 10));
  });

  test('the designed board', () {
    const designed = BoardLayout(kDesignedBoard);

    expect(_ids(designed), [
      'lastProject',
      'core',
      'quickActions',
      'projects',
      'news',
      'github',
      'autonomy',
      'recap',
    ]);
    expect(_spans(designed), [
      '2×4',
      '1×4',
      '1×4',
      '4×5',
      '2×4',
      '2×4',
      '1×4',
      '2×2',
    ]);
  });

  test('defaults keep only available types', () {
    final l = BoardLayout.defaults({'core', 'autonomy', 'recap', 'projects'});

    expect(_ids(l), ['core', 'projects', 'autonomy', 'recap']);
  });

  test('default v1 becomes the designed default', () {
    expect(
      BoardLayout.fromV1(
        ['core', 'projects'],
        v1IsDefault: true,
        available: _all,
      ),
      BoardLayout.defaults(_all),
    );
  });

  test('customised v1 keeps order, default spans, drops ribbon', () {
    final l = BoardLayout.fromV1(
      ['projects', 'recap', 'ribbon', 'core'],
      v1IsDefault: false,
      available: _all,
    );

    expect(_ids(l), ['projects', 'recap', 'core']);
    expect(_spans(l), ['4×5', '2×2', '1×4']);
    expect(l.tiles.map((t) => t.type), ['projects', 'recap', 'core']);
  });

  test('edits', () {
    BoardLayout base() =>
        BoardLayout.defaults({'core', 'autonomy', 'recap', 'projects'});

    expect(base().moveBy('core', -1), base());

    expect(_ids(base().moveBy('core', 1)), [
      'projects',
      'core',
      'autonomy',
      'recap',
    ]);

    expect(_ids(base().moveBefore('recap', 'core')), [
      'recap',
      'core',
      'projects',
      'autonomy',
    ]);

    expect(
      base().resize('recap', const TileSpan(3, 2)).byId('recap')!.span,
      const TileSpan(3, 2),
    );

    expect(_ids(base().remove('core')), ['projects', 'autonomy', 'recap']);

    expect(
      base().add(
        const BoardTile(id: 'core', type: 'core', span: TileSpan(3, 5)),
      ),
      base(),
    );

    expect(
      base().setConfig('projects', {'view': 'list'}).byId('projects')!.config,
      {'view': 'list'},
    );
  });
}
