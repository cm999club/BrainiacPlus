import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_server.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_text.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_tool.dart';
import 'package:flutter_test/flutter_test.dart';

// F7 spec §3.2, §3.6–§3.8 (commit 4): the code_map tool and its run
// session. Paths are normalised and kept inside the project; the scan is
// waited for once, kept fresh by SourceChanges and held for the run;
// repeats, streaks and the per-segment caps keep it from costing turns.

const _root = '/w/rete7';

/// rete7's code (§4.1), plus a shop corner for the suffix rules.
const Map<String, String> _sources = {
  'lib/main.dart': "import 'game/home_screen.dart';",
  'lib/game/home_screen.dart':
      "import 'game_screen.dart';\nimport 'levels.dart';\n"
      "import 'progress.dart';",
  'lib/game/game_screen.dart':
      "import 'levels.dart';\nimport 'progress.dart';\n"
      "import 'water_grid.dart';",
  'lib/game/water_grid.dart': "import 'levels.dart';",
  'lib/game/levels.dart': '',
  'lib/game/progress.dart': '',
  'lib/shop/screens/order/order_screen.dart': '',
  'lib/shop/a/cart/a_cart.dart': '',
  'lib/shop/b/cart/b_cart.dart': '',
  'test/water_grid_test.dart':
      "import 'package:rete7/game/levels.dart';\n"
      "import 'package:rete7/game/progress.dart';\n"
      "import 'package:rete7/game/water_grid.dart';",
  'test/widget_test.dart':
      "import 'package:rete7/game/home_screen.dart';\n"
      "import 'package:rete7/game/progress.dart';",
};

SourceGraph _graph({
  DateTime? scannedAt,
  Map<String, String> extra = const {},
  bool truncated = false,
}) {
  final all = {..._sources, ...extra};
  return SourceGraph.build(
    root: _root,
    files: [...all.keys, 'README.md'],
    packageName: 'rete7',
    readDart: (f) => all[f],
    flutter: true,
    truncated: truncated,
    scannedAt: scannedAt,
  );
}

SourceGraph _brainiac() => SourceGraph.fromJson(
  jsonDecode(
        File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
      )
      as Map<String, Object?>,
);

/// A [CodeGraphAccess] that serves [next] and counts what it is asked.
class _FakeAccess implements CodeGraphAccess {
  _FakeAccess(this.next);

  SourceGraph Function() next;

  /// When set, a read waits on it.
  Completer<SourceGraph>? gate;

  /// When set, each read waits on a completer of its own, added here.
  List<Completer<SourceGraph>>? queue;
  Object? error;
  final reads = <DateTime?>[];
  var holds = 0;
  var releases = 0;
  List<RunTouch> touches = const [];

  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) {
    reads.add(changedAfter);
    if (error case final e?) return Future.error(e);
    if (queue case final q?) {
      final read = Completer<SourceGraph>();
      q.add(read);
      return read.future;
    }
    if (gate case final g?) return g.future;
    return Future.value(next());
  }

  @override
  Iterable<RunTouch> runsWithin(String root) => touches;

  @override
  void Function() hold(String root) {
    holds++;
    return () => releases++;
  }
}

/// The disk the tool sees: line counts of files, folders, texts.
class _FakeDisk implements CodeMapDisk {
  _FakeDisk({
    this.lines = const {},
    this.folders = const {},
    this.texts = const {},
    this.root = _root,
  });

  /// Project-relative path → its lines.
  final Map<String, int> lines;
  final Set<String> folders;
  final Map<String, String> texts;
  final String root;

  String _relative(String absolute) => absolute == root
      ? '.'
      : absolute.startsWith('$root/')
      ? absolute.substring(root.length + 1)
      : absolute;

  @override
  Future<bool> staysInside(String root, String absolutePath) async => true;

  @override
  Future<DiskKind> kindOf(String absolutePath) async {
    final r = _relative(absolutePath);
    if (lines.containsKey(r) || texts.containsKey(r)) return DiskKind.file;
    if (r == '.' || folders.contains(r)) return DiskKind.folder;
    return DiskKind.none;
  }

  @override
  Future<int?> lineCount(String absolutePath) async =>
      lines[_relative(absolutePath)];

  @override
  Future<String?> readText(String absolutePath) async =>
      texts[_relative(absolutePath)];

  @override
  Future<List<String>> filesIn(String absoluteFolder) async => [
    for (final k in {...lines.keys, ...texts.keys})
      if (!k.contains('/')) k,
  ];
}

_FakeDisk _rete7Disk() => _FakeDisk(
  lines: const {
    'lib/game/game_screen.dart': 297,
    'lib/game/home_screen.dart': 162,
    'lib/game/levels.dart': 174,
    'lib/game/progress.dart': 36,
    'lib/game/water_grid.dart': 197,
    'lib/main.dart': 35,
    'pubspec.yaml': 64,
    'README.md': 16,
  },
  texts: const {'pubspec.yaml': 'name: rete7\n'},
  folders: const {'assets'},
);

void main() {
  group('path normalisation (§3.2, F7-Q12)', () {
    CodeMapPathInput norm(String? raw) =>
        codeMapPathOf(raw, root: _root, packageName: 'rete7');

    for (final (input, want) in <(String?, String?)>[
      (null, null),
      ('', null),
      ('  ', null),
      ('.', null),
      ('./', null),
      ('package:rete7/game/levels.dart', 'lib/game/levels.dart'),
      ('lib/game/game_screen.dart:56:25', 'lib/game/game_screen.dart'),
      ('lib/game/game_screen.dart:56', 'lib/game/game_screen.dart'),
      ('/w/rete7/lib/game', 'lib/game'),
      ('/w/rete7', null),
      ('./lib/game', 'lib/game'),
      ('lib/game/', 'lib/game'),
      (r'lib\game', 'lib/game'),
      (r'.\lib\game\levels.dart', 'lib/game/levels.dart'),
    ]) {
      test('${input == null ? 'null' : '"$input"'} → ${want ?? 'no path'}', () {
        final got = norm(input);
        expect(got.refusal, isNull);
        expect(got.relative, want);
      });
    }

    test('another package is a dependency, not a project file', () {
      final got = norm('package:flutter/material.dart');
      expect(got.relative, isNull);
      expect(
        got.refusal,
        'package:flutter/material.dart is a dependency, not a project file.',
      );
    });

    for (final outside in ['../other/x.dart', '/etc/passwd', 'lib/../../x']) {
      test('"$outside" is refused as outside the project', () {
        final got = norm(outside);
        expect(got.relative, isNull);
        expect(got.refusal, 'Refused: "$outside" is outside the project.');
      });
    }

    test('/w/rete7-other is not inside /w/rete7', () {
      expect(norm('/w/rete7-other/lib').refusal, startsWith('Refused:'));
    });
  });

  group('CodeMapSession — answers', () {
    late _FakeAccess access;
    late CodeMapTool tool;

    setUp(() {
      access = _FakeAccess(() => _graph());
      tool = CodeMapTool(
        root: _root,
        access: access,
        disk: _rete7Disk(),
        maxContextChars: 120000,
        clock: () => DateTime.utc(2026, 10, 13, 12),
      );
    });

    test('a folder: the call echoed, full paths, its rows', () async {
      final a = await tool.session().answer('lib/game');
      expect(a.ok, isTrue);
      expect(a.view, CodeMapView.folder);
      expect(a.text, startsWith('code_map lib/game:\n'));
      expect(
        a.text,
        contains('  lib/game/levels.dart — 174 lines · used by 4 files'),
      );
      expect(a.fingerprint, _graph().fingerprint);
    });

    test('a file: uses and used by, with its lines', () async {
      final a = await tool.session().answer(
        'package:rete7/game/water_grid.dart',
      );
      expect(a.view, CodeMapView.file);
      expect(a.text, startsWith('code_map lib/game/water_grid.dart:\n'));
      expect(a.text, contains('197 lines, Dart'));
      expect(a.text, contains('uses: lib/game/levels.dart'));
    });

    test('no path, and the project\'s name, give the overview', () async {
      for (final path in [null, '.', 'rete7']) {
        final a = await tool.session().answer(path);
        expect(a.view, CodeMapView.overview, reason: '$path');
        expect(a.text, startsWith('code_map (no path):'));
      }
      final shown = await tool.session(briefShown: 'CODE MAP …').answer(null);
      expect(shown.text, startsWith('Beyond the CODE MAP in your context:'));
    });

    test('a non-code file is ok, in one line', () async {
      final pubspec = await tool.session().answer('pubspec.yaml');
      expect(pubspec.ok, isTrue);
      expect(pubspec.view, CodeMapView.notCode);
      expect(pubspec.text, 'pubspec.yaml — 64 lines, not code: read_file it.');
      final readme = await tool.session().answer('README.md');
      expect(readme.ok, isTrue);
      expect(readme.text, 'README.md — 16 lines, not code: read_file it.');
    });

    test('a folder with nothing the scan lists still answers', () async {
      final a = await tool.session().answer('assets');
      expect(a.ok, isTrue);
      expect(a.text, contains('no files the scan lists'));
    });

    test('a unique suffix resolves, and says so', () async {
      final order = await tool.session().answer('screens/order');
      expect(
        order.text,
        startsWith(
          '(resolved to lib/shop/screens/order)\n'
          'code_map lib/shop/screens/order:',
        ),
      );
      final levels = await tool.session().answer('levels.dart');
      expect(levels.view, CodeMapView.file);
      expect(levels.text, startsWith('(resolved to lib/game/levels.dart)\n'));
    });

    test('an ambiguous suffix lists the candidates', () async {
      final a = await tool.session().answer('cart');
      expect(a.ok, isFalse);
      expect(a.view, CodeMapView.ambiguous);
      expect(
        a.text,
        'Ambiguous: lib/shop/a/cart, lib/shop/b/cart. Pass one of them.',
      );
    });

    test('a path that is nowhere', () async {
      final a = await tool.session().answer('lib/nothing.dart');
      expect(a.ok, isFalse);
      expect(a.view, CodeMapView.notFound);
      expect(a.text, 'No file or folder "lib/nothing.dart" in this project.');
    });

    test('outside the project: refused before any read', () async {
      final s = tool.session();
      for (final path in ['../x', '/etc/passwd']) {
        final a = await s.answer(path);
        expect(a.ok, isFalse);
        expect(a.view, CodeMapView.refused);
        expect(a.text, 'Refused: "$path" is outside the project.');
      }
      final dep = await s.answer('package:flutter/material.dart');
      expect(dep.text, endsWith('is a dependency, not a project file.'));
      expect(access.reads, isEmpty);
      expect(access.holds, 0);
    });

    test('a path past the scan\'s cap says so', () async {
      access.next = () => _graph(truncated: true);
      final t = CodeMapTool(
        root: _root,
        access: access,
        disk: _FakeDisk(lines: const {'lib/zz/late.dart': 10}),
        maxContextChars: 120000,
      );
      final a = await t.session().answer('lib/zz/late.dart');
      expect(a.ok, isTrue);
      expect(
        a.text,
        'lib/zz/late.dart — not in the map (the scan keeps the first '
        '5,000 files): read_file it.',
      );
    });

    test('hidden subtrees are never shown nor answered', () async {
      access.next = () => _graph(
        extra: const {
          'secrets/keys.dart':
              "import 'package:rete7/game/levels.dart';\n"
              "import 'package:crypto/crypto.dart';",
          'secrets2/x.dart':
              "import 'package:rete7/game/water_grid.dart';\n"
              "import 'package:http/http.dart';",
        },
      );
      final t = CodeMapTool(
        root: _root,
        access: access,
        disk: _rete7Disk(),
        maxContextChars: 120000,
        hiddenSubtrees: const {'secrets'},
      );
      final s = t.session();
      final overview = await s.answer(null);
      expect(overview.text, isNot(contains('secrets/')));
      final keys = await s.answer('secrets/keys.dart');
      expect(keys.ok, isFalse);
      expect(keys.view, CodeMapView.refused);
      expect(keys.text, isNot(contains('keys.dart —')));
      final root = await s.answer('lib');
      expect(root.text, isNot(contains('secrets/')));
      // TQ-10: the graph without them is the same graph otherwise —
      // imports the right way round, packages on the right files — and
      // the boundary is the folder: secrets2/ stays visible.
      expect((await s.answer('secrets')).view, CodeMapView.refused);
      final r = t.session();
      final levels = await r.answer('lib/game/levels.dart');
      expect(levels.text, isNot(contains('uses:')));
      expect(levels.text, isNot(contains('secrets/')));
      final grid = await r.answer('lib/game/water_grid.dart');
      expect(grid.text, contains('uses: lib/game/levels.dart'));
      expect(grid.text, contains('\n  secrets2/x.dart'));
      final other = await r.answer('secrets2/x.dart');
      expect(other.view, CodeMapView.file);
      expect(other.text, contains('uses: lib/game/water_grid.dart'));
      expect(other.text, contains('packages: http'));
      expect(other.text, isNot(contains('crypto')));
      final all = await t.session().answer(null);
      expect(all.text, isNot(contains('crypto')));
    });
  });

  // F7 spec §3.5, §4.4 (commit 12): with includeOutline (the `api`
  // switch), the view of a Dart file opens with its public API, read
  // through readSource.
  group('CodeMapSession — the public API of a file', () {
    const grid = """
class WaterGrid {
  WaterGrid(this.size);
  final int size;
  bool get isWin => false;
}
""";
    late _FakeAccess access;
    late Map<String, String?> sources;
    late List<String> asked;

    CodeMapTool tool({bool includeOutline = true, _FakeDisk? disk}) =>
        CodeMapTool(
          root: _root,
          access: access,
          disk: disk ?? _rete7Disk(),
          maxContextChars: 120000,
          includeOutline: includeOutline,
          readSource: (path) async {
            asked.add(path);
            return sources[path.substring(_root.length + 1)];
          },
        );

    setUp(() {
      access = _FakeAccess(() => _graph());
      sources = {'lib/game/water_grid.dart': grid};
      asked = [];
    });

    test('the API first, then the lists; the source read once', () async {
      final a = await tool().session().answer('lib/game/water_grid.dart');
      expect(a.view, CodeMapView.file);
      expect(
        a.text,
        startsWith(
          'code_map lib/game/water_grid.dart:\n'
          'lib/game/water_grid.dart — 197 lines, Dart. Counts are lower '
          'bounds.\n'
          'Public API:\n'
          'class WaterGrid\n'
          '  WaterGrid(this.size)\n'
          '  final int size\n'
          '  bool get isWin\n'
          'uses: lib/game/levels.dart\n',
        ),
      );
      expect(a.text.length, lessThanOrEqualTo(CodeMapLimits.fileWithApi));
      expect(asked, ['$_root/lib/game/water_grid.dart']);
    });

    test('without includeOutline: the view as before, nothing read', () async {
      final off = await tool(
        includeOutline: false,
      ).session().answer('lib/game/water_grid.dart');
      final before = await CodeMapTool(
        root: _root,
        access: access,
        disk: _rete7Disk(),
        maxContextChars: 120000,
      ).session().answer('lib/game/water_grid.dart');
      expect(off.text, before.text);
      expect(off.text, isNot(contains('Public API')));
      expect(asked, isEmpty);
    });

    test('folders and the overview never read sources', () async {
      final s = tool().session();
      await s.answer('lib/game');
      await s.answer(null);
      expect(asked, isEmpty);
    });

    test('a source over 1 MB: file too large; unreadable: no API', () async {
      sources = {};
      final big = await tool(
        disk: _FakeDisk(
          lines: const {'lib/game/water_grid.dart': tooLargeToCount},
          texts: const {'pubspec.yaml': 'name: rete7\n'},
        ),
      ).session().answer('lib/game/water_grid.dart');
      expect(
        big.text.split('\n')[2],
        'Public API: file too large; read_file with ranges',
      );
      final gone = await tool().session().answer('lib/game/water_grid.dart');
      expect(gone.text, isNot(contains('Public API')));
    });

    test('a changed API is not a repeat', () async {
      final s = tool().session();
      s.step = 1;
      await s.answer('lib/game/water_grid.dart');
      s.step = 2;
      final same = await s.answer('lib/game/water_grid.dart');
      expect(same.view, CodeMapView.repeat);
      sources['lib/game/water_grid.dart'] = grid.replaceFirst(
        'bool get isWin',
        'bool get solved',
      );
      s.step = 3;
      final changed = await s.answer('lib/game/water_grid.dart');
      expect(changed.view, CodeMapView.file);
      expect(changed.text, contains('  bool get solved'));
    });

    test(
      'the default reader: the file, not through a link, up to 1 MB',
      () async {
        final dir = Directory.systemTemp.createTempSync('code_map_src');
        addTearDown(() => dir.deleteSync(recursive: true));
        File('${dir.path}/a.dart').writeAsStringSync('class A {}');
        File('${dir.path}/big.dart').writeAsStringSync('x' * ((1 << 20) + 1));
        Link('${dir.path}/link.dart').createSync('${dir.path}/a.dart');
        expect(await readSourceFromDisk('${dir.path}/a.dart'), 'class A {}');
        expect(await readSourceFromDisk('${dir.path}/big.dart'), isNull);
        expect(await readSourceFromDisk('${dir.path}/link.dart'), isNull);
        expect(await readSourceFromDisk('${dir.path}/none.dart'), isNull);
      },
    );
  });

  group('CodeMapSession — not ready, unavailable', () {
    testWidgets('waits once, then never again; answers once it arrives', (
      tester,
    ) async {
      final access = _FakeAccess(() => _graph())
        ..gate = Completer<SourceGraph>();
      final s = CodeMapTool(
        root: _root,
        access: access,
        disk: _rete7Disk(),
        maxContextChars: 120000,
      ).session();

      CodeMapAnswer? first;
      unawaited(s.answer('lib/game').then((a) => first = a));
      await tester.pump(const Duration(milliseconds: 1900));
      expect(first, isNull, reason: 'still within the 2 s wait');
      await tester.pump(const Duration(milliseconds: 100));
      expect(first, isNotNull);
      expect(first!.ok, isFalse);
      expect(first!.view, CodeMapView.notReady);
      expect(
        first!.text,
        "Code map not ready: the project's scan is still running. "
        'Use list_dir and grep in this run.',
      );
      expect(first!.text, isNot(contains('again')));
      expect(first!.text, isNot(contains('later')));

      CodeMapAnswer? second;
      unawaited(s.answer('lib').then((a) => second = a));
      await tester.pump();
      expect(second, isNotNull, reason: 'the second call does not wait');
      expect(second!.view, CodeMapView.notReady);

      access.gate!.complete(_graph());
      await tester.pump();
      CodeMapAnswer? third;
      unawaited(s.answer('lib/game').then((a) => third = a));
      await tester.pump();
      expect(third!.ok, isTrue);
      expect(third!.view, CodeMapView.folder);
      expect(access.reads, hasLength(1), reason: 'one read, held');
    });

    test('a scan that fails is unavailable for the whole run', () async {
      final access = _FakeAccess(() => _graph())
        ..error = const SourceScanException('No such file or directory');
      final s = CodeMapTool(
        root: _root,
        access: access,
        disk: _rete7Disk(),
        maxContextChars: 120000,
      ).session();
      final a = await s.answer('lib');
      expect(a.ok, isFalse);
      expect(a.view, CodeMapView.unavailable);
      expect(a.text, 'Code map unavailable: No such file or directory');
      final b = await s.answer('lib/game');
      expect(b.text, a.text);
      expect(access.reads, hasLength(1));
    });
  });

  group('CodeMapSession — freshness (F7-ENG-02)', () {
    final t0 = DateTime.utc(2026, 10, 13, 12);
    late DateTime now;
    late _FakeAccess access;
    late SourceChanges changes;
    late CodeMapTool tool;

    setUp(() {
      now = t0.add(const Duration(seconds: 5));
      access = _FakeAccess(() => _graph(scannedAt: t0));
      changes = SourceChanges();
      tool = CodeMapTool(
        root: _root,
        access: access,
        changes: changes,
        disk: _rete7Disk(),
        maxContextChars: 120000,
        clock: () => now,
      );
    });

    test('no change: no read past the first', () async {
      final s = tool.session();
      await s.answer('lib');
      await s.answer('lib/game');
      expect(access.reads, [null]);
    });

    test('a write after the scan forces a fresh read', () async {
      final s = tool.session();
      await s.answer('lib');
      changes.wroteFile('$_root/lib/game/new_thing.dart');
      access.next = () => _graph(
        scannedAt: now.add(const Duration(milliseconds: 1)),
        extra: const {'lib/game/new_thing.dart': "import 'levels.dart';"},
      );
      final a = await s.answer('lib/game');
      expect(access.reads, [null, now]);
      expect(a.text, contains('lib/game/new_thing.dart'));
      expect(a.text, isNot(contains('may be stale')));
    });

    test('a command run in the project forces it too', () async {
      final s = tool.session();
      await s.answer('lib');
      changes.ranIn(_root);
      access.next = () =>
          _graph(scannedAt: now.add(const Duration(milliseconds: 1)));
      await s.answer('lib');
      expect(access.reads, [null, now]);
    });

    test('a change before the first call is read with it', () async {
      final s = tool.session();
      changes.wroteFile('$_root/lib/main.dart');
      await s.answer('lib');
      expect(access.reads, [now]);
    });

    test(
      'changes elsewhere, or to files the scan skips, read nothing',
      () async {
        final s = tool.session();
        await s.answer('lib');
        changes
          ..wroteFile('/w/other/lib/x.dart')
          ..wroteFile('$_root/build/out.dart')
          ..wroteFile('$_root/assets/logo.png');
        await s.answer('lib');
        expect(access.reads, [null]);
      },
    );

    testWidgets('a fresh read that times out: the may-be-stale line', (
      tester,
    ) async {
      final s = tool.session();
      CodeMapAnswer? first;
      unawaited(s.answer('lib').then((a) => first = a));
      await tester.pump();
      expect(first!.ok, isTrue);
      changes.wroteFile('$_root/lib/game/levels.dart');
      now = now.add(const Duration(milliseconds: 600));
      access.gate = Completer<SourceGraph>();
      CodeMapAnswer? second;
      unawaited(s.answer('lib/game').then((a) => second = a));
      await tester.pump(const Duration(seconds: 2));
      expect(second, isNotNull);
      expect(second!.ok, isTrue);
      expect(
        second!.text,
        endsWith(
          'Scan catching up with a change made 1 s ago: entries may be '
          'stale.',
        ),
      );
      // The read keeps going; the next call does not wait for it again.
      CodeMapAnswer? third;
      unawaited(s.answer('lib').then((a) => third = a));
      await tester.pump();
      expect(third, isNotNull);
      expect(third!.text, contains('may be stale'));
      access.gate!.complete(
        _graph(scannedAt: now.add(const Duration(seconds: 1))),
      );
      await tester.pump();
      CodeMapAnswer? fourth;
      unawaited(s.answer('lib/game').then((a) => fourth = a));
      await tester.pump();
      expect(fourth!.text, isNot(contains('may be stale')));
    });

    // F7-REV-C2: the graph in hand has the old fingerprint while the read
    // after the change runs, so a repeat matched the memo and said «scan
    // unchanged» without the may-be-stale line.
    testWidgets('a repeat while the read after a change runs is no repeat', (
      tester,
    ) async {
      final s = tool.session();
      s.step = 1;
      CodeMapAnswer? first;
      unawaited(s.answer('lib/game').then((a) => first = a));
      await tester.pump();
      expect(first!.view, CodeMapView.folder);
      changes.wroteFile('$_root/lib/main.dart');
      now = now.add(const Duration(milliseconds: 600));
      access.gate = Completer<SourceGraph>();
      Future<CodeMapAnswer> ask(int step) async {
        s.step = step;
        CodeMapAnswer? got;
        unawaited(s.answer('lib/game').then((a) => got = a));
        await tester.pump(const Duration(seconds: 2));
        return got!;
      }

      for (final step in [2, 3]) {
        final stale = await ask(step);
        expect(stale.view, CodeMapView.folder, reason: 'step $step');
        expect(stale.text, startsWith('code_map lib/game:\n'));
        expect(stale.text, contains('entries may be stale'));
        expect(stale.text, isNot(contains('scan unchanged')));
      }
      access.gate!.complete(
        _graph(scannedAt: now.add(const Duration(seconds: 1))),
      );
      await tester.pump();
      final fresh = await ask(4);
      expect(fresh.text, isNot(contains('may be stale')));
    });

    // TQ-06: two reads at once, the newer finishing first; and a change
    // while the read for an older one is still running.
    testWidgets('a read that finishes late never replaces a newer one', (
      tester,
    ) async {
      final s = tool.session();
      CodeMapAnswer? got;
      Future<CodeMapAnswer> ask(String path) async {
        got = null;
        unawaited(s.answer(path).then((a) => got = a));
        await tester.pump(const Duration(seconds: 2));
        return got!;
      }

      await ask('lib');
      access.queue = [];
      changes.wroteFile('$_root/lib/game/c1.dart');
      final c1 = now;
      now = now.add(const Duration(seconds: 1));
      await ask('lib');
      changes.wroteFile('$_root/lib/game/c2.dart');
      final c2 = now;
      now = now.add(const Duration(seconds: 1));
      await ask('lib');
      expect(access.reads, [null, c1, c2], reason: 'a read for each change');
      final [forC1, forC2] = access.queue!;
      access.queue = null;
      forC2.complete(
        _graph(
          scannedAt: c2.add(const Duration(milliseconds: 1)),
          extra: const {'lib/game/c1.dart': '', 'lib/game/c2.dart': ''},
        ),
      );
      await tester.pump();
      forC1.complete(
        _graph(
          scannedAt: c1.add(const Duration(milliseconds: 1)),
          extra: const {'lib/game/c1.dart': ''},
        ),
      );
      await tester.pump();
      final last = await ask('lib/game');
      expect(last.text, contains('lib/game/c2.dart'));
      expect(last.text, isNot(contains('may be stale')));
      expect(access.reads, hasLength(3), reason: 'nothing read again');
    });

    // TQ-05: the run overlay is per graph. A file inserted before the
    // written one shifts the indexes; the run line follows the path.
    test('the agents\' writes follow their file into a new scan', () async {
      access.touches = [
        RunTouch(
          runId: 'task:1',
          recordedPath: 'lib/game/progress.dart',
          absolutePath: '$_root/lib/game/progress.dart',
          endedAt: t0.subtract(const Duration(hours: 3)),
          verdict: 'passed',
          stopCode: 'done',
          outcome: 'completed',
        ),
      ];
      final s = tool.session();
      String rowOf(String text, String path) =>
          text.split('\n').firstWhere((l) => l.startsWith('  $path'));
      final before = await s.answer('lib/game');
      expect(rowOf(before.text, 'lib/game/progress.dart'), contains('agents'));
      changes.wroteFile('$_root/lib/game/aaa.dart');
      access.next = () => _graph(
        scannedAt: now.add(const Duration(milliseconds: 1)),
        extra: const {'lib/game/aaa.dart': ''},
      );
      s.observe(ToolType.readFile);
      final after = await s.answer('lib/game');
      expect(after.text, contains('lib/game/aaa.dart'));
      expect(rowOf(after.text, 'lib/game/progress.dart'), contains('agents'));
      for (final row in after.text.split('\n')) {
        if (!row.startsWith('  lib/game/progress.dart')) {
          expect(row, isNot(contains('agents')), reason: row);
        }
      }
    });

    test('the scan is held from the first call until close()', () async {
      final s = tool.session();
      expect(access.holds, 0);
      await s.answer('lib');
      await s.answer('lib/game');
      expect(access.holds, 1);
      expect(access.releases, 0);
      s.close();
      expect(access.releases, 1);
      // Closed: it hears no change any more.
      changes.wroteFile('$_root/lib/main.dart');
      s.close();
      expect(access.releases, 1);
    });
  });

  group('CodeMapSession — repeats and caps (F7-Q4)', () {
    late _FakeAccess access;
    late CodeMapTool tool;

    setUp(() {
      access = _FakeAccess(() => _graph());
      tool = CodeMapTool(
        root: _root,
        access: access,
        disk: _rete7Disk(),
        maxContextChars: 120000,
      );
    });

    test('the same call at a later step: same as step N', () async {
      final s = tool.session();
      s.step = 3;
      final full = await s.answer('lib/game');
      s.step = 5;
      final again = await s.answer('./lib/game/');
      expect(full.view, CodeMapView.folder);
      expect(again.ok, isTrue);
      expect(again.view, CodeMapView.repeat);
      expect(
        again.text,
        'code_map lib/game: unchanged since your earlier code_map lib/game, '
        'still above.',
      );
    });

    test('isCodeMapRepeat: a repeat, with or without the nudge', () {
      expect(isCodeMapRepeat(codeMapRepeatText('code_map lib/game')), isTrue);
      expect(
        isCodeMapRepeat(
          '${codeMapRepeatText('code_map (no path)')}\n$codeMapNudgeText',
        ),
        isTrue,
      );
      expect(
        isCodeMapRepeat(
          'code_map lib: unchanged since your earlier code_map lib/game, '
          'still above.',
        ),
        isFalse,
        reason: 'another call',
      );
      expect(isCodeMapRepeat('code_map lib/game:\nlib/game/ — 5'), isFalse);
    });

    test('the overview repeats with its own echo', () async {
      final s = tool.session();
      s.step = 1;
      await s.answer(null);
      s.step = 2;
      final again = await s.answer('.');
      expect(
        again.text,
        'code_map (no path): unchanged since your earlier code_map (no '
        'path), still above.',
      );
    });

    test(
      'forgetBefore: a step out of the context gives the text again',
      () async {
        final s = tool.session();
        s.step = 2;
        final full = await s.answer('lib/game');
        s.forgetBefore(3);
        s.step = 6;
        final again = await s.answer('lib/game');
        expect(again.view, CodeMapView.folder);
        expect(again.text, full.text);
      },
    );

    test('forgetStep: only the maps of that step are given again', () async {
      final s = tool.session();
      s.step = 1;
      await s.answer('lib');
      s.step = 2;
      final game = await s.answer('lib/game');
      s.forgetStep(2);
      s.observe(ToolType.readFile);
      s.step = 3;
      expect((await s.answer('lib')).view, CodeMapView.repeat);
      final again = await s.answer('lib/game');
      expect(again.view, CodeMapView.folder);
      expect(again.text, game.text);
    });

    test('a different scan gives the text again', () async {
      final changes = SourceChanges();
      final t0 = DateTime.utc(2026, 10, 13, 12);
      var now = t0.add(const Duration(seconds: 1));
      access.next = () => _graph(scannedAt: t0);
      final s = CodeMapTool(
        root: _root,
        access: access,
        changes: changes,
        disk: _rete7Disk(),
        maxContextChars: 120000,
        clock: () => now,
      ).session();
      s.step = 1;
      await s.answer('lib/game');
      changes.wroteFile('$_root/lib/game/extra.dart');
      now = now.add(const Duration(seconds: 1));
      access.next = () => _graph(
        scannedAt: now.add(const Duration(seconds: 1)),
        extra: const {'lib/game/extra.dart': ''},
      );
      s.step = 2;
      final again = await s.answer('lib/game');
      expect(again.view, CodeMapView.folder);
      expect(again.text, contains('lib/game/extra.dart'));
    });

    test('three in a row end with the nudge; a read resets it', () async {
      final s = tool.session();
      s.step = 1;
      final a = await s.answer('lib');
      s.step = 2;
      final b = await s.answer('lib/game');
      s.step = 3;
      final c = await s.answer('lib/main.dart');
      expect(a.text, isNot(contains('You have the map')));
      expect(b.text, isNot(contains('You have the map')));
      expect(c.text, endsWith('\nYou have the map: read_file what you need.'));

      final r = tool.session();
      await r.answer('lib');
      await r.answer('lib/game');
      r.observe(ToolType.readFile);
      final after = await r.answer('lib/main.dart');
      expect(after.text, isNot(contains('You have the map')));
      r.observe(ToolType.grep);
      final fourth = await r.answer('test');
      expect(fourth.text, isNot(contains('You have the map')));
    });

    test('a fake model calling code_map 5 times on one folder', () async {
      final s = tool.session();
      final answers = <CodeMapAnswer>[];
      for (var step = 1; step <= 5; step++) {
        s.step = step;
        answers.add(await s.answer('lib/game'));
      }
      expect(answers[0].view, CodeMapView.folder);
      for (final a in answers.sublist(1, 4)) {
        expect(a.view, CodeMapView.repeat);
        expect(a.text, contains('since your earlier code_map lib/game,'));
      }
      expect(answers[4].ok, isTrue);
      expect(answers[4].view, CodeMapView.limit);
      expect(
        answers[4].text,
        'Map limit for this run reached: read_file what you need.',
      );
      expect(access.reads, hasLength(1));
    });

    test('6,000 characters in a segment reach the limit too', () async {
      final big = _FakeAccess(_brainiac);
      final s = CodeMapTool(
        root: _brainiac().root,
        access: big,
        disk: _FakeDisk(root: '/proj'),
        maxContextChars: 120000,
      ).session();
      final answers = <CodeMapAnswer>[];
      for (final folder in [
        'lib/features/ai_assistant/services',
        'lib/core/services',
        'test/features/ai_assistant',
        'test/core/services',
      ]) {
        answers.add(await s.answer(folder));
      }
      final shown = answers.where((a) => a.view != CodeMapView.limit);
      expect(
        shown.fold<int>(0, (n, a) => n + a.text.length),
        lessThanOrEqualTo(6000),
      );
      expect(answers.last.view, CodeMapView.limit);
    });
  });

  // TQ-04: the caps of §3.6–§3.7 at their boundaries, where the
  // fixtures above never reach.
  group('the caps at their edges', () {
    test(
      'each answer within what the segment has left; 6,000 in all',
      () async {
        final g = _brainiac();
        final s = CodeMapTool(
          root: g.root,
          access: _FakeAccess(() => g),
          disk: _FakeDisk(root: '/proj'),
          maxContextChars: 120000,
        ).session();
        const folders = [
          'lib/features/ai_assistant',
          'lib/features/dashboard',
          'lib/features/settings',
        ];
        // Whole, the three views would be past 6,000: the third is cut to
        // what is left.
        final blast = BlastIndex.of(g);
        expect(
          folders.fold<int>(0, (n, f) => n + codeMapFolder(g, blast, f).length),
          greaterThan(CodeMapSessionLimits.chars),
        );
        for (final folder in folders) {
          final left = CodeMapSessionLimits.chars - s.chars;
          final a = await s.answer(folder);
          expect(a.view, CodeMapView.folder, reason: folder);
          expect(a.text.length, lessThanOrEqualTo(left), reason: folder);
        }
        expect(s.chars, lessThanOrEqualTo(CodeMapSessionLimits.chars));
      },
    );

    test('the lines around a view count in its quota', () async {
      final g = _brainiac();
      final s = CodeMapTool(
        root: g.root,
        access: _FakeAccess(() => g),
        disk: _FakeDisk(root: '/proj'),
        maxContextChars: 24000,
      ).session();
      s.step = 1;
      await s.answer('lib');
      s.step = 2;
      await s.answer('lib/core');
      s.step = 3;
      // The third in a row, by suffix: «(resolved to …)» before the view,
      // the nudge after it.
      final a = await s.answer('ai_assistant/services');
      expect(a.text, startsWith('(resolved to lib/features/ai_assistant/'));
      expect(a.text, endsWith(codeMapNudgeText));
      expect(a.text.length, lessThanOrEqualTo(codeMapTurnQuota(24000)));
    });
  });

  group('quota (§3.7, F7-Q10)', () {
    test('a quarter of the turn, less 100; never above the view\'s cap', () {
      expect(codeMapTurnQuota(24000), 1400);
      expect(codeMapTurnQuota(6000), 1400);
      expect(codeMapTurnQuota(120000), 7400);
    });

    test('at budget 24,000 an answer fits 1,400, cut at a line end', () async {
      final s = CodeMapTool(
        root: _brainiac().root,
        access: _FakeAccess(_brainiac),
        disk: _FakeDisk(root: '/proj'),
        maxContextChars: 24000,
      ).session();
      for (final path in [
        'lib/features/ai_assistant/services',
        null,
        'lib/features/ai_assistant/services/agentic_runner.dart',
      ]) {
        final a = await s.answer(path);
        expect(a.ok, isTrue, reason: '$path');
        expect(a.text.length, lessThanOrEqualTo(1400), reason: '$path');
        for (final line in a.text.split('\n')) {
          // Nothing cut in the middle of a name: a cut line ends with the
          // marker, a separator's « …», or a whole path.
          expect(line, isNot(endsWith('/')), reason: line);
        }
      }
    });
  });

  group('ScannerCodeGraphAccess', () {
    test('a second read within 30 s does not scan again', () async {
      var now = DateTime.utc(2026, 10, 13, 12);
      var scans = 0;
      final access = ScannerCodeGraphAccess(
        scan: (root) async {
          scans++;
          return _graph(scannedAt: now);
        },
        clock: () => now,
      );
      await access.read(_root);
      now = now.add(const Duration(seconds: 29));
      await access.read(_root);
      expect(scans, 1);
      now = now.add(const Duration(seconds: 2));
      await access.read(_root);
      expect(scans, 2);
    });

    test('changedAfter past the scan forces a new one', () async {
      var now = DateTime.utc(2026, 10, 13, 12);
      var scans = 0;
      final access = ScannerCodeGraphAccess(
        scan: (root) async {
          scans++;
          return _graph(scannedAt: now);
        },
        clock: () => now,
      );
      final first = await access.read(_root);
      await access.read(_root, changedAfter: first.scannedAt);
      expect(scans, 1, reason: 'a scan begun at the change sees it');
      now = now.add(const Duration(seconds: 3));
      await access.read(_root, changedAfter: now);
      expect(scans, 2);
    });

    test('reads at once share one scan', () async {
      var scans = 0;
      final gate = Completer<SourceGraph>();
      final access = ScannerCodeGraphAccess(
        scan: (root) {
          scans++;
          return gate.future;
        },
      );
      final a = access.read(_root);
      final b = access.read('$_root/');
      gate.complete(_graph(scannedAt: DateTime.now().toUtc()));
      expect(identical(await a, await b), isTrue);
      expect(scans, 1);
    });

    test('a failed scan is not kept', () async {
      var scans = 0;
      final access = ScannerCodeGraphAccess(
        scan: (root) async {
          scans++;
          if (scans == 1) throw const SourceScanException('gone');
          return _graph(scannedAt: DateTime.now().toUtc());
        },
      );
      await expectLater(
        access.read(_root),
        throwsA(isA<SourceScanException>()),
      );
      await access.read(_root);
      expect(scans, 2);
    });

    test('runs within the root, and a hold that costs nothing', () {
      final inside = RunTouch(
        runId: 'task:1',
        recordedPath: 'lib/main.dart',
        absolutePath: '$_root/lib/main.dart',
      );
      const outside = RunTouch(
        runId: 'task:2',
        recordedPath: 'x.dart',
        absolutePath: '/elsewhere/x.dart',
      );
      final access = ScannerCodeGraphAccess(
        scan: (root) async => _graph(),
        touches: () => [inside, outside],
      );
      expect(access.runsWithin(_root), [inside]);
      access.hold(_root)();
      expect(
        ScannerCodeGraphAccess(scan: (r) async => _graph()).runsWithin(_root),
        isEmpty,
      );
    });
  });

  group('IoCodeMapDisk', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('code_map_disk'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('kinds, lines, a small text and the files of a folder', () async {
      File('${dir.path}/pubspec.yaml').writeAsStringSync('name: x\n');
      File('${dir.path}/a.dart').writeAsStringSync('a\nb\nc');
      Directory('${dir.path}/lib').createSync();
      File(
        '${dir.path}/big.txt',
      ).writeAsBytesSync(List.filled(maxCountedBytes + 1, 0x41));
      const disk = IoCodeMapDisk();
      expect(await disk.kindOf('${dir.path}/a.dart'), DiskKind.file);
      expect(await disk.kindOf('${dir.path}/lib'), DiskKind.folder);
      expect(await disk.kindOf('${dir.path}/none'), DiskKind.none);
      expect(await disk.lineCount('${dir.path}/a.dart'), 3);
      expect(await disk.lineCount('${dir.path}/big.txt'), tooLargeToCount);
      expect(await disk.lineCount('${dir.path}/none'), isNull);
      expect(await disk.readText('${dir.path}/pubspec.yaml'), 'name: x\n');
      expect(await disk.readText('${dir.path}/big.txt'), isNull);
      expect(await disk.readText('${dir.path}/none'), isNull);
      expect((await disk.filesIn(dir.path))..sort(), [
        'a.dart',
        'big.txt',
        'pubspec.yaml',
      ]);
      expect(await disk.filesIn('${dir.path}/none'), isEmpty);
    });
  });

  // F7-SEC-R1: `followLinks: false` only covers a path's last part; a
  // linked folder inside the project led out, and the answer told the
  // model that a file there existed, its lines, and «read_file it».
  group('links that lead out of the project', () {
    late Directory base;
    late String root;

    setUp(() {
      base = Directory.systemTemp.createTempSync('code_map_link');
      root = '${base.path}/proj';
      File('$root/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: proj\n');
      File('$root/lib/main.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('void main() {}\n');
      File('$root/.env').writeAsStringSync('A=1\nB=2\n');
      File('${base.path}/outside/deep/id_rsa')
        ..createSync(recursive: true)
        ..writeAsStringSync('k\ne\ny\n');
      Link('$root/lib/linkdir').createSync('../../outside/deep');
      Link('$root/lib/key.txt').createSync('../../outside/deep/id_rsa');
    });
    tearDown(() => base.deleteSync(recursive: true));

    CodeMapTool real({Set<String> hidden = const {}}) => CodeMapTool(
      root: root,
      access: ScannerCodeGraphAccess(
        scan: const SourceGraphScanner(inIsolate: false).scan,
      ),
      maxContextChars: 120000,
      hiddenSubtrees: hidden,
    );

    for (final hidden in [
      const <String>{},
      {...ExecutionPolicy.alwaysForbidden},
    ]) {
      test('through a linked folder: refused, existing or not '
          '(hidden: ${hidden.length})', () async {
        final s = real(hidden: hidden).session();
        final there = await s.answer('lib/linkdir/id_rsa');
        final absent = await s.answer('lib/linkdir/nothing');
        final folder = await s.answer('lib/linkdir');
        for (final a in [there, absent, folder]) {
          expect(a.ok, isFalse, reason: a.text);
          expect(a.view, CodeMapView.refused, reason: a.text);
          expect(a.text, contains('leads outside the project'));
          expect(a.text, isNot(contains('lines')));
          expect(a.text, isNot(contains('read_file')));
        }
        expect(
          absent.text.replaceFirst('nothing', 'id_rsa'),
          there.text,
          reason: 'no existence check through the link',
        );
        s.close();
      });
    }

    test('a file the scan does not list: its lines in the app, not with '
        'hidden subtrees (the MCP server)', () async {
      final app = await real().session().answer('pubspec.yaml');
      expect(app.text, 'pubspec.yaml — 1 line, not code: read_file it.');
      final mcp = real(hidden: BrainiacMcpServer.hiddenSubtrees).session();
      final pubspec = await mcp.answer('pubspec.yaml');
      expect(pubspec.ok, isTrue);
      expect(pubspec.text, 'pubspec.yaml — not code: read_file it.');
      expect((await mcp.answer('.env')).view, CodeMapView.refused);
    });

    test('IoCodeMapDisk reads no file through a link', () async {
      const disk = IoCodeMapDisk();
      expect(await disk.lineCount('$root/lib/key.txt'), isNull);
      expect(await disk.readText('$root/lib/key.txt'), isNull);
      expect(await disk.lineCount('$root/.env'), 2);
      expect(await disk.staysInside(root, '$root/lib/main.dart'), isTrue);
      expect(await disk.staysInside(root, '$root/lib/none/x.dart'), isTrue);
      expect(await disk.staysInside(root, '$root/lib/linkdir/x'), isFalse);
      expect(await disk.staysInside(root, '$root/lib/key.txt'), isFalse);
    });
  });

  group('budgets (§3.7)', () {
    test('p95 ≤ 50 ms on brainiac.json over 200 calls', () async {
      final graph = _brainiac();
      final access = _FakeAccess(() => graph);
      final tool = CodeMapTool(
        root: graph.root,
        access: access,
        disk: _FakeDisk(root: '/proj'),
        maxContextChars: 120000,
      );
      final paths = <String?>[
        null,
        'lib/features/ai_assistant/services',
        'lib/core/graph',
        'lib/core/graph/graph_query.dart',
        'lib/features/ai_assistant/services/agentic_runner.dart',
        'services',
        'lib',
        'test/core/graph',
      ];
      // Warm up the memoised facts once, as a run's first call does.
      await tool.session().answer(paths[1]);
      final times = <int>[];
      for (var k = 0; k < 200; k++) {
        final clock = Stopwatch()..start();
        await tool.session().answer(paths[k % paths.length]);
        clock.stop();
        times.add(clock.elapsedMicroseconds);
      }
      times.sort();
      final p95 = times[(times.length * 95) ~/ 100 - 1];
      expect(p95, lessThanOrEqualTo(50000), reason: 'p95 in µs');
    }, tags: ['perf']);

    test('on this repository with the real scanner, < 100 ms', () async {
      final root = Directory.current.path;
      final tool = CodeMapTool(
        root: root,
        access: ScannerCodeGraphAccess(
          scan: const SourceGraphScanner(inIsolate: false).scan,
        ),
        maxContextChars: 120000,
      );
      final s = tool.session();
      final cold = Stopwatch()..start();
      final first = await s.answer('lib/core/graph');
      cold.stop();
      expect(first.view, CodeMapView.folder);
      final warm = Stopwatch()..start();
      final file = await s.answer('lib/core/graph/blast_radius.dart');
      warm.stop();
      expect(file.view, CodeMapView.file);
      expect(cold.elapsedMilliseconds, lessThan(100), reason: 'scan + answer');
      expect(warm.elapsedMilliseconds, lessThan(100), reason: 'answer');
      s.close();
    }, tags: ['perf']);
  });
}
