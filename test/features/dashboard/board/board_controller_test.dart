// The board controller: v2 first, then the v1 migration, then the defaults;
// loading never writes, nothing is written before the read, a change made
// before the read is replayed on the saved layout, writes are debounced.
import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/controllers/dashboard_customization_controller.dart';
import 'package:brainiac_plus/features/dashboard/models/dashboard_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _all = {'core', 'autonomy', 'recap', 'projects'};
const _v1Key = DashboardLayoutController.storageKey;
const _v2Key = BoardController.storageKey;
const _defaultIds = ['core', 'projects', 'autonomy', 'recap'];

BoardController _controller({DateTime Function() now = DateTime.now}) =>
    BoardController(
      available: _all,
      delay: const Duration(milliseconds: 20),
      now: now,
    );

List<String> _ids(BoardController c) => c.state.tiles.map((t) => t.id).toList();

Future<void> _pastTheDelay() =>
    Future<void>.delayed(const Duration(milliseconds: 40));

Future<String?> _stored(String key) async =>
    (await SharedPreferences.getInstance()).getString(key);

List<String> _storedIds(String? raw) => [
  for (final t in (jsonDecode(raw!) as Map)['tiles'] as List)
    (t as Map)['id'] as String,
];

/// A saved v2 holding [ids], each of its own type at its designed span.
String _savedV2(List<String> ids) => jsonEncode(
  BoardLayout([
    for (final id in ids) BoardTile(id: id, type: id, span: designedSpan(id)),
  ]).toJson(),
);

void main() {
  test('nothing on disk → defaults; nothing written', () async {
    SharedPreferences.setMockInitialValues({});
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    expect(_ids(c), _defaultIds);
    await _pastTheDelay();
    expect(await _stored(_v2Key), isNull);
  });

  test('the default v1 on disk → designed default; v1 untouched, '
      'v2 not written', () async {
    final v1 = jsonEncode(const DashboardLayout().toJson());
    SharedPreferences.setMockInitialValues({_v1Key: v1});
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    await _pastTheDelay();
    expect(_ids(c), _defaultIds);
    expect(await _stored(_v1Key), v1);
    expect(await _stored(_v2Key), isNull);
  });

  test('a customised v1 → same types and order, default spans; hidden off '
      'the board; ribbon folds into the core', () async {
    SharedPreferences.setMockInitialValues({
      _v1Key: jsonEncode({
        'order': ['projects', 'ribbon', 'core', 'recap', 'autonomy'],
        'hidden': ['autonomy'],
      }),
    });
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    expect(_ids(c), ['projects', 'core', 'recap']);
    expect(
      [for (final t in c.state.tiles) t.span],
      const [TileSpan(4, 5), TileSpan(1, 4), TileSpan(2, 2)],
    );
  });

  test('a saved v2 wins over v1', () async {
    SharedPreferences.setMockInitialValues({
      _v1Key: jsonEncode({
        'order': ['projects', 'core', 'recap', 'autonomy', 'ribbon'],
        'hidden': <String>[],
      }),
      _v2Key: jsonEncode({
        'version': 2,
        'tiles': [
          {
            'id': 'recap',
            'type': 'recap',
            'span': {'w': 2, 'h': 2},
          },
        ],
      }),
    });
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    expect(_ids(c), ['recap']);
  });

  test('corrupt v2 → as if absent', () async {
    SharedPreferences.setMockInitialValues({_v2Key: '{not json'});
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    expect(_ids(c), _defaultIds);
    expect(c.loaded, isTrue);
  });

  test('corrupt v1 → defaults', () async {
    SharedPreferences.setMockInitialValues({_v1Key: '{not json'});
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    expect(_ids(c), _defaultIds);
    expect(c.loaded, isTrue);
  });

  test('a change before the load is replayed on the saved layout', () async {
    SharedPreferences.setMockInitialValues({
      _v2Key: _savedV2(['core', 'projects', 'autonomy']),
    });
    final c = _controller();
    addTearDown(c.dispose);
    c.remove('core');
    // Before the read the change only queues: the state does not move.
    expect(_ids(c), _defaultIds);
    await c.ready;
    expect(_ids(c), ['projects', 'autonomy']);
    await _pastTheDelay();
    expect(_storedIds(await _stored(_v2Key)), ['projects', 'autonomy']);
  });

  test('loaded turns true when the read ends', () async {
    SharedPreferences.setMockInitialValues({});
    final c = _controller();
    addTearDown(c.dispose);
    expect(c.loaded, isFalse);
    await c.ready;
    expect(c.loaded, isTrue);
  });

  test('a flush before ready waits for the load and leaves the saved v2 '
      'intact', () async {
    final saved = _savedV2(['core', 'projects', 'autonomy']);
    SharedPreferences.setMockInitialValues({_v2Key: saved});
    final c = _controller();
    addTearDown(c.dispose);
    await c.flush();
    expect(c.loaded, isTrue);
    expect(await _stored(_v2Key), saved);
  });

  test('dispose before the load writes nothing', () async {
    final saved = _savedV2(['core', 'projects', 'autonomy']);
    SharedPreferences.setMockInitialValues({_v2Key: saved});
    final c = _controller();
    c.remove('core');
    c.dispose();
    await pumpEventQueue();
    expect(await _stored(_v2Key), saved);
    await c.ready;
    expect(c.loaded, isTrue);
  });

  test('writes are debounced', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    c.moveBy('core', 1);
    c.remove('recap');
    // One turn of the event loop: an undebounced write would land here.
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getString(_v2Key), isNull);
    await _pastTheDelay();
    expect(_storedIds(prefs.getString(_v2Key)), [
      'projects',
      'core',
      'autonomy',
    ]);
  });

  test('flush writes now', () async {
    SharedPreferences.setMockInitialValues({});
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    c.remove('recap');
    await c.flush();
    expect(_storedIds(await _stored(_v2Key)), ['core', 'projects', 'autonomy']);
  });

  test('dispose flushes a pending write', () async {
    SharedPreferences.setMockInitialValues({});
    final c = _controller();
    await c.ready;
    c.remove('recap');
    c.dispose();
    await pumpEventQueue();
    expect(_storedIds(await _stored(_v2Key)), ['core', 'projects', 'autonomy']);
  });

  test('reset puts the defaults back and writes them at once', () async {
    SharedPreferences.setMockInitialValues({
      _v2Key: _savedV2(['recap', 'core']),
    });
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    c.reset();
    expect(_ids(c), _defaultIds);
    await pumpEventQueue();
    expect(_storedIds(await _stored(_v2Key)), _defaultIds);
  });

  test('writeDelay is 400 ms', () {
    // A documented limit: this only re-reads the constant; 'writes are
    // debounced' covers the behaviour.
    expect(BoardController.writeDelay, const Duration(milliseconds: 400));
  });

  test('add: single instance once; multi instance gets new ids', () async {
    SharedPreferences.setMockInitialValues({});
    final c = _controller(now: () => DateTime.fromMicrosecondsSinceEpoch(42));
    addTearDown(c.dispose);
    await c.ready;
    final before = c.state;
    expect(c.add('core'), 'core');
    expect(c.state, before);
    expect(c.add('news', multiInstance: true), 'news-42');
    expect(c.add('news', multiInstance: true), 'news-42-2');
    expect(c.state.byId('news-42')?.span, const TileSpan(2, 4));
    expect(c.state.byId('news-42-2')?.span, const TileSpan(2, 4));
    expect(_ids(c), [..._defaultIds, 'news-42', 'news-42-2']);
  });

  group('types that joined the designed board after the save', () {
    // Every type this build draws.
    const today = {
      'lastProject',
      'core',
      'quickActions',
      'projects',
      'autonomy',
      'recap',
    };

    BoardController todays() => BoardController(
      available: today,
      delay: const Duration(milliseconds: 20),
    );

    List<String> spans(BoardController c) => [
      for (final t in c.state.tiles) '${t.id} ${t.span}',
    ];

    test('the board an earlier build wrote untouched (the user\'s own file, '
        'verbatim) → today\'s designed board, and the disk is not '
        'written', () async {
      // `dashboard_board_v2` as the build of Tasks 5-9 left it on the
      // user's disk on 2026-10-27: its designed board, Core 1×3, no
      // `known`.
      const saved =
          '{"version":2,"tiles":['
          '{"id":"core","type":"core","span":{"w":1,"h":3},"config":{}},'
          '{"id":"projects","type":"projects","span":{"w":4,"h":5},'
          '"config":{}},'
          '{"id":"autonomy","type":"autonomy","span":{"w":1,"h":4},'
          '"config":{}},'
          '{"id":"recap","type":"recap","span":{"w":2,"h":2},"config":{}}]}';
      SharedPreferences.setMockInitialValues({_v2Key: saved});
      final c = todays();
      addTearDown(c.dispose);
      await c.ready;

      expect(c.state, BoardLayout.defaults(today));
      expect(spans(c), [
        'lastProject 2×4',
        'core 1×4',
        'quickActions 1×4',
        'projects 4×5',
        'autonomy 1×4',
        'recap 2×2',
      ]);
      await _pastTheDelay();
      expect(await _stored(_v2Key), saved);
    });

    test('a customised old board keeps its tiles, order and spans and gets '
        'the new types at their designed places', () async {
      // Recap moved up, projects shorter, autonomy removed: no `known`, so
      // the four first types were known and autonomy stays removed.
      SharedPreferences.setMockInitialValues({
        _v2Key: jsonEncode({
          'version': 2,
          'tiles': [
            {
              'id': 'core',
              'type': 'core',
              'span': {'w': 1, 'h': 3},
            },
            {
              'id': 'recap',
              'type': 'recap',
              'span': {'w': 2, 'h': 2},
            },
            {
              'id': 'projects',
              'type': 'projects',
              'span': {'w': 4, 'h': 3},
              'config': {'view': 'list'},
            },
          ],
        }),
      });
      final c = todays();
      addTearDown(c.dispose);
      await c.ready;

      // Each new type goes before the first tile on the board that follows
      // it in the designed board: «Ultimo progetto» before the Core, «Azioni
      // rapide» before «Progetti».
      expect(spans(c), [
        'lastProject 2×4',
        'core 1×3',
        'recap 2×2',
        'quickActions 1×4',
        'projects 4×3',
      ]);
      expect(c.state.byId('projects')?.config, {'view': 'list'});
    });

    test('a type the saved board knew and does not hold stays off', () async {
      final saved = jsonEncode({
        ...BoardLayout([
          for (final id in ['core', 'projects', 'autonomy', 'recap'])
            BoardTile(id: id, type: id, span: designedSpan(id)),
        ]).toJson(),
        'known': today.toList(),
      });
      SharedPreferences.setMockInitialValues({_v2Key: saved});
      final c = todays();
      addTearDown(c.dispose);
      await c.ready;

      expect(_ids(c), ['core', 'projects', 'autonomy', 'recap']);
    });

    test('a write records the types this build knows, so one removed after '
        'the upgrade never comes back', () async {
      SharedPreferences.setMockInitialValues({});
      final first = todays();
      await first.ready;
      first.remove('lastProject');
      await first.flush();
      first.dispose();

      final written = jsonDecode((await _stored(_v2Key))!) as Map;
      expect((written['known'] as List).toSet(), today);

      final again = todays();
      addTearDown(again.dispose);
      await again.ready;
      expect(_ids(again), [
        'core',
        'quickActions',
        'projects',
        'autonomy',
        'recap',
      ]);
    });

    test('a write keeps the types an earlier read knew and this build does '
        'not draw', () async {
      SharedPreferences.setMockInitialValues({
        _v2Key: jsonEncode({
          ...BoardLayout.defaults(today).toJson(),
          'known': [...today, 'news'],
        }),
      });
      final c = todays();
      addTearDown(c.dispose);
      await c.ready;
      c.remove('recap');
      await c.flush();

      final written = jsonDecode((await _stored(_v2Key))!) as Map;
      expect((written['known'] as List).toSet(), {...today, 'news'});
    });
  });

  test('undo walks back one change at a time and writes it', () async {
    SharedPreferences.setMockInitialValues({});
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;
    expect(c.canUndo, isFalse);

    c.remove('recap');
    c.moveBy('core', 1);
    expect(_ids(c), ['projects', 'core', 'autonomy']);
    expect(c.canUndo, isTrue);

    c.undo();
    expect(_ids(c), ['core', 'projects', 'autonomy']);
    c.undo();
    expect(_ids(c), _defaultIds);
    expect(c.canUndo, isFalse);
    c.undo();
    expect(_ids(c), _defaultIds);

    await c.flush();
    expect(_storedIds(await _stored(_v2Key)), _defaultIds);
  });

  test('undo brings back the board a reset replaced', () async {
    SharedPreferences.setMockInitialValues({
      _v2Key: _savedV2(['recap', 'core']),
    });
    final c = _controller();
    addTearDown(c.dispose);
    await c.ready;

    c.reset();
    expect(_ids(c), _defaultIds);
    c.undo();
    expect(_ids(c), ['recap', 'core']);
  });
}
