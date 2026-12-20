import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §3.6 (D4): the blast radius is «how many files depend on this
// one, directly or through one other». The transitive count is dominated
// by import cycles (§1.4: 58 of 436 files reach a typical one here), so it
// is kept but never shown alone; «impatto alto» from 30, never «basso».

/// [files] maps each file to the URIs it imports.
SourceGraph _project(Map<String, List<String>> files) => SourceGraph.build(
  root: '/proj',
  files: files.keys,
  packageName: 'app',
  readDart: (f) => files[f]?.map((u) => "import '$u';").join('\n'),
);

/// The index of [path] in [g].
int _at(SourceGraph g, String path) => g.indexOf(path)!;

void main() {
  group('the counts', () {
    // a → b → c → d: a imports b, b imports c, c imports d.
    final chain = _project({
      'lib/a.dart': ['b.dart'],
      'lib/b.dart': ['c.dart'],
      'lib/c.dart': ['d.dart'],
      'lib/d.dart': [],
    });

    test('a chain a→b→c→d: d has 1 direct, 2 within two, 3 in all', () {
      final r = BlastIndex.of(chain).radiusOf(_at(chain, 'lib/d.dart'));
      expect(r.direct, 1);
      expect(r.withinTwo, 2);
      expect(r.transitive, 3);
      expect(r.testsWithinTwo, 0);
      expect(r.cycleSize, 1);
    });

    test('the head of the chain has nobody depending on it', () {
      final r = BlastIndex.of(chain).radiusOf(_at(chain, 'lib/a.dart'));
      expect(
        r,
        const BlastRadius(
          direct: 0,
          withinTwo: 0,
          testsWithinTwo: 0,
          transitive: 0,
          cycleSize: 1,
        ),
      );
    });

    test('a cycle a↔b plus c: cycle sizes 2, 2, 1; a file is never its own '
        'dependent', () {
      final g = _project({
        'lib/a.dart': ['b.dart'],
        'lib/b.dart': ['a.dart'],
        'lib/c.dart': ['a.dart'],
      });
      final index = BlastIndex.of(g);
      expect(index.radiusOf(_at(g, 'lib/a.dart')).cycleSize, 2);
      expect(index.radiusOf(_at(g, 'lib/b.dart')).cycleSize, 2);
      expect(index.radiusOf(_at(g, 'lib/c.dart')).cycleSize, 1);
      // a: b and c import it; b's own importers (a) is a itself.
      final a = index.radiusOf(_at(g, 'lib/a.dart'));
      expect(a.direct, 2);
      expect(a.withinTwo, 2);
      expect(a.transitive, 2);
      // b: a imports it, and c through a.
      final b = index.radiusOf(_at(g, 'lib/b.dart'));
      expect(b.direct, 1);
      expect(b.withinTwo, 2);
      expect(b.transitive, 2);
      expect(index.largestCycle, 2);
    });

    test('a file three imports away counts in all, not within two', () {
      final g = _project({
        'lib/a.dart': ['b.dart'],
        'lib/b.dart': ['c.dart'],
        'lib/c.dart': ['d.dart'],
        'lib/d.dart': ['e.dart'],
        'lib/e.dart': [],
      });
      final r = BlastIndex.of(g).radiusOf(_at(g, 'lib/e.dart'));
      expect((r.direct, r.withinTwo, r.transitive), (1, 2, 4));
    });
  });

  group('the tests', () {
    // core is imported by two tests and one file of code; a helper of the
    // tests imports core's importer, and a test imports the helper.
    final g = _project({
      'lib/core.dart': [],
      'lib/feature.dart': ['core.dart'],
      'test/core_test.dart': ['package:app/core.dart'],
      'test/more_test.dart': ['package:app/core.dart'],
      'test/helpers.dart': ['package:app/feature.dart'],
      'test/feature_test.dart': ['helpers.dart'],
    });

    test('count only in testsWithinTwo', () {
      final r = BlastIndex.of(g).radiusOf(_at(g, 'lib/core.dart'));
      expect(r.direct, 3, reason: 'two tests and feature.dart');
      expect(r.withinTwo, 1, reason: 'feature.dart, the only one not a test');
      // core_test, more_test (direct) and helpers (through feature).
      expect(r.testsWithinTwo, 3);
      expect(r.transitive, 1, reason: 'feature_test is a test');
    });

    test('dependents(withTests:) is never below the direct importers in the '
        'same view', () {
      final index = BlastIndex.of(g);
      for (var f = 0; f < g.fileCount; f++) {
        final r = index.radiusOf(f);
        final importers = [
          for (var a = 0; a < g.arcCount; a++)
            if (g.importedOf(a) == f) g.importerOf(a),
        ];
        final nonTest = importers
            .where((i) => g.kindOf(i) != SourceKind.test)
            .length;
        expect(r.direct, importers.length, reason: g.files[f]);
        expect(
          r.dependents(withTests: false),
          greaterThanOrEqualTo(nonTest),
          reason: g.files[f],
        );
        expect(
          r.dependents(withTests: true),
          greaterThanOrEqualTo(importers.length),
          reason: g.files[f],
        );
      }
      final core = index.radiusOf(_at(g, 'lib/core.dart'));
      expect(core.dependents(withTests: false), 1);
      expect(core.dependents(withTests: true), 4);
    });
  });

  group('importersOf', () {
    // F7 spec, commit 3: the code map lists who imports a file, so the
    // index hands out the importers it already holds (a view on its CSR).
    final g = _project({
      'lib/a.dart': ['d.dart'],
      'lib/b.dart': ['d.dart', 'c.dart'],
      'lib/c.dart': ['d.dart'],
      'lib/d.dart': [],
      'test/d_test.dart': ['package:app/d.dart'],
    });
    final index = BlastIndex.of(g);

    test('the files that import it directly, tests too, ascending', () {
      expect(
        [for (final i in index.importersOf(_at(g, 'lib/d.dart'))) g.files[i]],
        ['lib/a.dart', 'lib/b.dart', 'lib/c.dart', 'test/d_test.dart'],
      );
      expect(
        [for (final i in index.importersOf(_at(g, 'lib/c.dart'))) g.files[i]],
        ['lib/b.dart'],
      );
      expect(index.importersOf(_at(g, 'lib/a.dart')), isEmpty);
    });

    // TQ-13: arcs from JSON need not be in order; importersOf still is.
    test('ascending even when the arcs are not', () {
      final g = SourceGraph.fromJson({
        'v': 1,
        'root': '/proj',
        'files': ['lib/a.dart', 'lib/b.dart', 'lib/c.dart', 'lib/d.dart'],
        'arcs': [3, 0, 2, 0, 1, 0],
        'libraries': <String>[],
        'libraryImports': <int>[],
        'truncated': false,
        'unresolvedImports': 0,
        'flutter': false,
      });
      expect(BlastIndex.of(g).importersOf(0), [1, 2, 3]);
    });

    test('as many as the radius counts direct', () {
      for (var f = 0; f < g.fileCount; f++) {
        expect(index.importersOf(f).length, index.radiusOf(f).direct);
      }
    });
  });

  // F7 spec §6 (commit 17): code_dependents of the MCP server lists who
  // depends on a file, by distance — the walk of radiusOf, written out.
  group('dependents', () {
    // a → b → c → d, e → d; a test imports d, a helper imports c, a test
    // imports the helper; f and b import each other.
    final g = _project({
      'lib/a.dart': ['b.dart'],
      'lib/b.dart': ['c.dart', 'f.dart'],
      'lib/c.dart': ['d.dart'],
      'lib/d.dart': [],
      'lib/e.dart': ['d.dart'],
      'lib/f.dart': ['b.dart'],
      'test/d_test.dart': ['package:app/d.dart'],
      'test/helpers.dart': ['package:app/c.dart'],
      'test/c_test.dart': ['helpers.dart'],
    });
    List<(String, int)> named(Iterable<(int, int)> found) => [
      for (final (f, d) in found) (g.files[f], d),
    ];
    final index = BlastIndex.of(g);
    final d = _at(g, 'lib/d.dart');

    test('depth 1 is the direct importers, by path', () {
      expect(named(index.dependents(d, depth: 1)), [
        ('lib/c.dart', 1),
        ('lib/e.dart', 1),
      ]);
    });

    test('depth 2 and 3 add each level, nearest first, then by path', () {
      expect(named(index.dependents(d, depth: 2)), [
        ('lib/c.dart', 1),
        ('lib/e.dart', 1),
        ('lib/b.dart', 2),
      ]);
      expect(named(index.dependents(d, depth: 3)), [
        ('lib/c.dart', 1),
        ('lib/e.dart', 1),
        ('lib/b.dart', 2),
        ('lib/a.dart', 3),
        ('lib/f.dart', 3),
      ]);
    });

    test('a file in a cycle is never its own dependent', () {
      expect(named(index.dependents(_at(g, 'lib/b.dart'), depth: 3)), [
        ('lib/a.dart', 1),
        ('lib/f.dart', 1),
      ]);
    });

    test('tests only when asked, at their distance, walked through like '
        'radiusOf', () {
      expect(named(index.dependents(d, depth: 3, tests: true)), [
        ('lib/c.dart', 1),
        ('lib/e.dart', 1),
        ('test/d_test.dart', 1),
        ('lib/b.dart', 2),
        ('test/helpers.dart', 2),
        ('lib/a.dart', 3),
        ('lib/f.dart', 3),
        ('test/c_test.dart', 3),
      ]);
    });

    test('the same counts as radiusOf: within two and transitive', () {
      for (var f = 0; f < g.fileCount; f++) {
        final r = index.radiusOf(f);
        final two = index.dependents(f, depth: 2, tests: true);
        expect(
          two.where((x) => g.kindOf(x.$1) != SourceKind.test).length,
          r.withinTwo,
        );
        expect(
          two.where((x) => g.kindOf(x.$1) == SourceKind.test).length,
          r.testsWithinTwo,
        );
        expect(index.dependents(f, depth: g.fileCount).length, r.transitive);
      }
    });

    test('a later radius is not disturbed by a walk in between', () {
      final fresh = BlastIndex(g);
      fresh.dependents(d, depth: 3, tests: true);
      expect(fresh.radiusOf(d), BlastIndex(g).radiusOf(d));
    });
  });

  group('«impatto alto»', () {
    /// target imported by [n] files of code.
    SourceGraph fan(int n) => _project({
      'lib/target.dart': [],
      for (var i = 0; i < n; i++)
        'lib/user_${i.toString().padLeft(2, '0')}.dart': ['target.dart'],
    });

    test('flips between 29 and 30 dependents', () {
      expect(BlastIndex.highFrom, 30);
      final at29 = BlastIndex.of(fan(29));
      final at30 = BlastIndex.of(fan(30));
      final r29 = at29.radiusOf(at29.source.indexOf('lib/target.dart')!);
      final r30 = at30.radiusOf(at30.source.indexOf('lib/target.dart')!);
      expect(r29.withinTwo, 29);
      expect(r29.high, isFalse);
      expect(r30.withinTwo, 30);
      expect(r30.high, isTrue);
    });

    test('tests never make a file «high»', () {
      final g = _project({
        'lib/target.dart': [],
        for (var i = 0; i < 40; i++)
          'test/t_${i.toString().padLeft(2, '0')}_test.dart': [
            'package:app/target.dart',
          ],
      });
      final r = BlastIndex.of(g).radiusOf(_at(g, 'lib/target.dart'));
      expect(r.testsWithinTwo, 40);
      expect(r.high, isFalse);
    });
  });

  group('the index', () {
    test('Tarjan is iterative: a 10,000-file chain closed in a cycle does '
        'not overflow the stack', () {
      const n = 10000;
      String name(int i) => 'lib/f${i.toString().padLeft(5, '0')}.dart';
      final g = _project({
        for (var i = 0; i < n; i++)
          name(i): [name((i + 1) % n).substring('lib/'.length)],
      });
      expect(g.arcCount, n);
      final index = BlastIndex.of(g);
      expect(index.largestCycle, n);
      final r = index.radiusOf(0);
      expect(r.cycleSize, n);
      expect(r.direct, 1);
      expect(r.withinTwo, 2);
      expect(r.transitive, n - 1);
    });

    test('an open 10,000-file chain: every file its own component', () {
      const n = 10000;
      String name(int i) => 'lib/f${i.toString().padLeft(5, '0')}.dart';
      final g = _project({
        for (var i = 0; i < n; i++)
          name(i): [if (i + 1 < n) name(i + 1).substring('lib/'.length)],
      });
      final index = BlastIndex.of(g);
      expect(index.largestCycle, 1);
      expect(index.radiusOf(n - 1).transitive, n - 1);
    });

    test('the same SourceGraph instance gives the same index; an equal one '
        'read again gets its own', () {
      final g = _project({
        'lib/a.dart': ['b.dart'],
        'lib/b.dart': [],
      });
      final index = BlastIndex.of(g);
      expect(identical(BlastIndex.of(g), index), isTrue);
      final again = SourceGraph.fromJson(g.toJson());
      expect(again.fingerprint, g.fingerprint);
      expect(identical(BlastIndex.of(again), index), isFalse);
      expect(BlastIndex.of(again).radiusOf(1), index.radiusOf(1));
    });

    test('a radius is computed once per file', () {
      final g = _project({
        'lib/a.dart': ['b.dart'],
        'lib/b.dart': [],
      });
      final index = BlastIndex.of(g);
      expect(identical(index.radiusOf(1), index.radiusOf(1)), isTrue);
    });

    test('available only where the scan reads imports and found some', () {
      expect(
        BlastIndex.of(
          _project({
            'lib/a.dart': ['b.dart'],
            'lib/b.dart': [],
          }),
        ).available,
        isTrue,
      );
      // Dart, but no import between the project's files.
      expect(
        BlastIndex.of(_project({'lib/a.dart': [], 'lib/b.dart': []})).available,
        isFalse,
      );
      // No Dart: imports are not read here.
      final python = SourceGraph.build(
        root: '/py',
        files: const ['app/main.py', 'app/util.py'],
        packageName: null,
        readDart: (_) => null,
      );
      expect(BlastIndex.of(python).available, isFalse);
      expect(BlastIndex.of(python).radiusOf(0).direct, 0);
    });

    // The radii of this repository's real sources, in the gate; how long
    // they take is a wall-clock budget, tagged `perf` (dart_test.yaml):
    // a single sample under another session's load measured the load.
    SourceGraph brainiac() => SourceGraph.fromJson(
      jsonDecode(
            File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
          )
          as Map<String, Object?>,
    );

    test('on this repository\'s real sources, some files are high', () {
      final source = brainiac();
      final index = BlastIndex(source);
      var high = 0;
      for (var f = 0; f < source.fileCount; f++) {
        if (index.radiusOf(f).high) high++;
      }
      expect(high, greaterThan(0));
    });

    test('on this repository\'s real sources, within the §9 budgets', () {
      final source = SourceGraph.fromJson(
        jsonDecode(
              File(
                'test/fixtures/source_graph/brainiac.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>,
      );
      // Warm the code up once, then measure a fresh index (no memo).
      BlastIndex(source).radiusOf(0);
      final build = Stopwatch()..start();
      final index = BlastIndex(source);
      build.stop();
      final all = Stopwatch()..start();
      var high = 0;
      for (var f = 0; f < source.fileCount; f++) {
        if (index.radiusOf(f).high) high++;
      }
      all.stop();
      expect(high, greaterThan(0));
      // Generous next to the §9 budgets (5 ms per 1,000 files, 0.5 ms a
      // file): a loaded test machine must not make this flaky; the tool's
      // --blast holds the real budgets.
      expect(build.elapsedMilliseconds, lessThan(100));
      expect(
        all.elapsedMicroseconds / source.fileCount,
        lessThan(500),
        reason: 'mean per file, µs',
      );
    }, tags: ['perf']);
  });
}
