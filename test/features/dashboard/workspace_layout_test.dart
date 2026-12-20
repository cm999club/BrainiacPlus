import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:brainiac_plus/features/dashboard/models/workspace_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;

  setUp(() async => project = await Directory.systemTemp.createTemp('ws'));
  tearDown(() => project.delete(recursive: true));

  test('a layout survives a save and a reload', () {
    final store = WorkspaceLayoutStore(project.path);
    final layout = WorkspaceLayout.empty
        .withFraction('main', 0.55)
        .withConsoleHeight(420)
        .withRailOpen(false)
        .withFloating(
          'git',
          const PanelGeometry(Offset(300, 120), Size(500, 400)),
        )
        .withFloating('memory');
    store
      ..save(layout)
      ..flush();

    final back = WorkspaceLayoutStore(project.path).load();
    expect(back.fraction('main', 0.62), 0.55);
    expect(back.consoleHeight, 420);
    expect(back.railOpen, isFalse);
    expect(back.floating.keys, ['git', 'memory']);
    expect(back.floating['git']!.offset, const Offset(300, 120));
    expect(back.floating['memory'], isNull);
    expect(
      File('${project.path}/.brainiac/workspace.json').existsSync(),
      isTrue,
    );
  });

  test('no file, or a broken one, opens with the defaults', () {
    expect(
      WorkspaceLayoutStore(project.path).load().fraction('main', 0.62),
      0.62,
    );
    Directory('${project.path}/.brainiac').createSync();
    File('${project.path}/.brainiac/workspace.json').writeAsStringSync('{x');
    expect(WorkspaceLayoutStore(project.path).load().floating, isEmpty);
  });

  test('nonsense values are dropped field by field', () {
    final l = WorkspaceLayout.fromJson({
      'fractions': {'main': 1.7, 'inner': 0.3},
      'consoleHeight': -5,
      'floating': {
        'git': {'x': 1, 'y': 2, 'w': 0, 'h': 10},
      },
    });
    expect(l.fractions, {'inner': 0.3});
    expect(l.consoleHeight, isNull);
    expect(l.floating['git'], isNull);
  });

  test('docking forgets the panel', () {
    var l = WorkspaceLayout.empty.withFloating(
      'git',
      const PanelGeometry(Offset(10, 10), Size(300, 200)),
    );
    l = l.withoutFloating('git');
    expect(l.floating, isEmpty);
  });

  test('a remembered position off screen comes back inside', () {
    expect(
      clampToBounds(
        const Offset(2600, 900),
        const Size(400, 300),
        const Size(1280, 720),
      ),
      const Offset(880, 420),
    );
  });

  test('saves are debounced: many drags, one write', () async {
    final store = WorkspaceLayoutStore(
      project.path,
      debounce: const Duration(milliseconds: 30),
    );
    for (var i = 1; i <= 5; i++) {
      store.save(WorkspaceLayout.empty.withFraction('main', i / 10));
    }
    expect(store.file.existsSync(), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(store.load().fraction('main', 0), 0.5);
  });

  group('closed panels', () {
    test('closing a panel keeps it out until it is reopened', () {
      final layout = const WorkspaceLayout().withClosed('kit');
      expect(layout.closed, {'kit'});
      expect(layout.withoutClosed('kit').closed, isEmpty);
    });

    test('reopening a panel from the menu clears its closed mark', () {
      final layout = const WorkspaceLayout().withClosed('kit');
      final reopened = layout.withFloating('kit');
      expect(reopened.closed, isEmpty);
      expect(reopened.floating.containsKey('kit'), isTrue);
    });

    test('closed survives a save and a load', () {
      final layout = const WorkspaceLayout()
          .withClosed('git')
          .withClosed('kit');
      final back = WorkspaceLayout.fromJson(layout.toJson());
      expect(back.closed, {'git', 'kit'});
    });

    test('an unreadable closed entry is ignored, the rest load', () {
      final back = WorkspaceLayout.fromJson({
        'closed': ['kit', 42, null, ''],
      });
      expect(back.closed, {'kit'});
    });

    test('a layout written before closed existed loads with none closed', () {
      final back = WorkspaceLayout.fromJson({'version': 1, 'fractions': {}});
      expect(back.closed, isEmpty);
    });
  });

  test('tiles survive the round trip; a file without them reads as before', () {
    final tiles = <String, Object?>{
      'panels': [
        {'id': 'chat', 'x': 0, 'y': 0, 'w': 0.6, 'h': 1},
      ],
    };
    final back = WorkspaceLayout.fromJson(
      jsonDecode(jsonEncode(WorkspaceLayout.empty.withTiles(tiles).toJson()))
          as Map<String, dynamic>,
    );
    expect(back.tiles, tiles);
    expect(WorkspaceLayout.fromJson({'version': 1}).tiles, isNull);
    expect(WorkspaceLayout.fromJson({'tiles': 'junk'}).tiles, isNull);
  });
}
