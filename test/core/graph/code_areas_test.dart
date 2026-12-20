import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/code_areas.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:flutter_test/flutter_test.dart';

import 'code_area_fixtures.dart';

// F7 spec §3.8 and §4.1 (commit 2): the folders a project's code lives in,
// at a depth a model can read in one line. The deepest depth with at most
// [budget] folders, then the area holding more than 35% of the code opens
// one level, as long as the list stays within [cap] — so bp's
// `lib/presentation/screens/` (half the code) opens into its leaves, and
// `screens/cart/` is on the map (F7-Q8).

SourceGraph _fixture(String name) => SourceGraph.fromJson(
  jsonDecode(File('test/fixtures/source_graph/$name.json').readAsStringSync())
      as Map<String, Object?>,
);

SourceGraph _project(Iterable<String> files, {bool flutter = false}) =>
    SourceGraph.build(
      root: '/proj',
      files: files,
      packageName: 'app',
      flutter: flutter,
      readDart: (_) => null,
    );

/// (folder, files) of each area, in order.
List<(String, int)> _shape(List<CodeArea> areas) => [
  for (final a in areas) (a.folder, a.files.length),
];

int _codeFiles(SourceGraph g) => [
  for (var i = 0; i < g.fileCount; i++)
    if (g.kindOf(i) == SourceKind.code) i,
].length;

/// Whether every code file of [area] sits directly in its folder: opening
/// it would change nothing.
bool _indivisible(SourceGraph g, CodeArea area) => area.files.every((f) {
  final path = g.files[f];
  final slash = path.lastIndexOf('/');
  return (slash < 0 ? '.' : path.substring(0, slash)) == area.folder;
});

void main() {
  group('real shapes', () {
    test('rete7: lib/game with 5 files, lib with main.dart', () {
      final g = _fixture('rete7');
      final areas = codeAreas(g);
      expect(_shape(areas), [('lib/game', 5), ('lib', 1)]);
      expect([for (final f in areas.last.files) g.files[f]], ['lib/main.dart']);
      expect(
        [for (final f in areas.first.files) g.files[f]],
        [
          'lib/game/game_screen.dart',
          'lib/game/home_screen.dart',
          'lib/game/levels.dart',
          'lib/game/progress.dart',
          'lib/game/water_grid.dart',
        ],
      );
    });

    test('BrainiacPlus: at most 14 areas before opening, lib/features/ '
        'opened into its domains', () {
      final g = _fixture('brainiac');
      expect(codeAreas(g, maxSplits: 0).length, lessThanOrEqualTo(14));
      final areas = codeAreas(g);
      final folders = [for (final a in areas) a.folder];
      expect(
        folders,
        containsAll([
          'lib/core',
          'lib/features/ai_assistant',
          'lib/features/dashboard',
          'lib/features/settings',
        ]),
      );
      expect(folders, isNot(contains('lib/features')));
      // lib/ opened: what stays in it is the file directly there.
      final lib = areas.singleWhere((a) => a.folder == 'lib');
      expect([for (final f in lib.files) g.files[f]], ['lib/main.dart']);
    });

    test('no area over 35% of the code, but for the indivisible', () {
      for (final g in [_fixture('rete7'), _fixture('brainiac')]) {
        final total = _codeFiles(g);
        for (final a in codeAreas(g)) {
          if (a.files.length > 0.35 * total) {
            expect(_indivisible(g, a), isTrue, reason: a.folder);
          }
        }
      }
    });

    test('bp: screens/ (half the code) opens into its leaves; 24 areas', () {
      final g = bpShapedGraph();
      final areas = codeAreas(g);
      expect(areas.length, 24);
      expect(_shape(areas).take(8), [
        ('lib/data', 51),
        ('lib/presentation/widgets', 22),
        ('lib/presentation/providers', 17),
        ('lib/presentation/screens/cart', 15),
        ('lib/presentation/screens/personal', 15),
        ('lib/presentation/screens/events', 14),
        ('lib/presentation/screens/auth', 12),
        ('lib/presentation/screens/home', 11),
      ]);
      final folders = [for (final a in areas) a.folder];
      expect(folders, isNot(contains('lib/presentation/screens')));
      expect(folders, isNot(contains('lib/presentation')));
      expect(
        folders,
        containsAll([
          'lib/core',
          'lib',
          'supabase/functions',
          'lib/notifications',
        ]),
      );
      expect(
        folders.where((f) => f.startsWith('lib/presentation/screens/')),
        hasLength(17),
      );
      final total = _codeFiles(g);
      expect(total, 214);
      expect(areas.fold<int>(0, (n, a) => n + a.files.length), total);
    });
  });

  group('the limits', () {
    test('cap: an opening that would pass it is not made', () {
      final g = bpShapedGraph();
      final areas = codeAreas(g, cap: 20);
      expect(areas.length, lessThanOrEqualTo(20));
      expect(
        _shape(areas),
        contains(('lib/presentation/screens', 108)),
        reason: 'opening screens/ would give 24 areas',
      );
    });

    // TQ-13: the largest candidate cannot open; the next may, and must not
    // carry the failed attempt's openings along.
    test('cap: past a candidate that cannot open, the next one opens', () {
      final g = _project([
        for (var s = 0; s < 12; s++)
          for (var k = 0; k < 2; k++) 'lib/a/s$s/f$k.dart',
        for (final s in ['b1', 'b2', 'b3'])
          for (var k = 0; k < 6; k++) 'lib/b/$s/f$k.dart',
        for (var k = 0; k < 4; k++) 'lib/c/f$k.dart',
      ]);
      expect(_shape(codeAreas(g, cap: 10)), [
        ('lib/a', 24),
        ('lib/b/b1', 6),
        ('lib/b/b2', 6),
        ('lib/b/b3', 6),
        ('lib/c', 4),
      ]);
    });

    test('maxSplits: one opening, then the list stays as it is', () {
      final areas = codeAreas(bpShapedGraph(), maxSplits: 1);
      final folders = [for (final a in areas) a.folder];
      expect(folders, contains('lib/presentation/screens'));
      expect(folders, contains('lib/presentation/widgets'));
      expect(folders, isNot(contains('lib/presentation')));
    });

    test('splitShare: nothing opens when no area passes it', () {
      final areas = codeAreas(bpShapedGraph(), splitShare: 0.9);
      expect(_shape(areas).first, ('lib/presentation', 147));
    });

    test('a folder with a single child opens through it', () {
      final g = _project([
        for (var k = 0; k < 5; k++) 'a/x/one/f$k.dart',
        for (var k = 0; k < 5; k++) 'a/x/two/f$k.dart',
        'b/one/f.dart',
        'b/two/f.dart',
        'b/three/f.dart',
      ]);
      expect(_shape(codeAreas(g, budget: 2)), [
        ('a/x/one', 5),
        ('a/x/two', 5),
        ('b', 3),
      ]);
    });

    test('an area whose files sit directly in it stays whole', () {
      final g = _project([
        for (var k = 0; k < 10; k++) 'lib/f$k.dart',
        'tool/run.dart',
      ]);
      expect(_shape(codeAreas(g)), [('lib', 10), ('tool', 1)]);
    });
  });

  group('what counts', () {
    test('a flat project is one area, the root', () {
      final g = _project(['main.py', 'util.py', 'cli.py']);
      expect(_shape(codeAreas(g)), [('.', 3)]);
    });

    test('tests, documents and platform files are not code', () {
      final g = _project([
        'lib/main.dart',
        'test/main_test.dart',
        'lib/src/a_test.dart',
        'README.md',
        'docs/guide.md',
        'android/app/MainActivity.kt',
        'linux/runner/main.cc',
      ], flutter: true);
      expect(_shape(codeAreas(g)), [('lib', 1)]);
    });

    test('no code, no areas; an empty graph, no areas', () {
      expect(codeAreas(_project(['README.md', 'test/a_test.dart'])), isEmpty);
      expect(codeAreas(_project(const [])), isEmpty);
    });
  });

  group('the order', () {
    test('more files first, then the folder path; files ascending', () {
      final g = _project([
        'b/f1.dart',
        'b/f2.dart',
        'a/f1.dart',
        'a/f2.dart',
        'c/f1.dart',
        'c/f2.dart',
        'c/f3.dart',
      ]);
      final areas = codeAreas(g);
      expect(_shape(areas), [('c', 3), ('a', 2), ('b', 2)]);
      for (final a in areas) {
        expect(a.files, [...a.files]..sort());
      }
    });

    test('the same graph gives the same areas', () {
      final a = _shape(codeAreas(bpShapedGraph()));
      final b = _shape(codeAreas(bpShapedGraph()));
      expect(a, b);
    });
  });
}
