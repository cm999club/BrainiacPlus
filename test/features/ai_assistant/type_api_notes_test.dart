import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/type_api_notes.dart';
import 'package:flutter_test/flutter_test.dart';

// F7 spec §4.4 (a), commit 11: the API of the types a verify error names,
// in verify's output and so in the QA gate, read from the recorded rete7
// outputs (msgs 1, 20, 21, 40 of the incident chat) without a GPU.

final Map<String, dynamic> _fx =
    jsonDecode(File('test/fixtures/rete7_type_errors.json').readAsStringSync())
        as Map<String, dynamic>;

String _out(String key) => _fx[key] as String;

/// A project folder with [files] (project-relative path → text).
Directory _project(Map<String, String> files) {
  final dir = Directory.systemTemp.createTempSync('type_api');
  for (final MapEntry(key: path, value: text) in files.entries) {
    File('${dir.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }
  return dir;
}

Map<String, String> _files(String key) =>
    (_fx[key] as Map<String, dynamic>).cast<String, String>();

/// A [CodeGraphAccess] over the real scanner, run in this isolate.
class _SyncScan implements CodeGraphAccess {
  int reads = 0;

  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) async {
    reads++;
    return scanSourceGraphSync(root);
  }

  @override
  Iterable<RunTouch> runsWithin(String root) => const [];

  @override
  void Function() hold(String root) => () {};
}

/// A [CodeGraphAccess] that never answers.
class _Stuck implements CodeGraphAccess {
  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) =>
      Future.delayed(const Duration(days: 1), () => throw StateError('late'));

  @override
  Iterable<RunTouch> runsWithin(String root) => const [];

  @override
  void Function() hold(String root) => () {};
}

void main() {
  final temps = <Directory>[];
  Directory project(Map<String, String> files) {
    final d = _project(files);
    temps.add(d);
    return d;
  }

  tearDown(() {
    for (final d in temps) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    temps.clear();
  });

  group('typeErrorSites', () {
    test('analyzer lines: the type and the file:line:column cited', () {
      final parsed = typeErrorSites(
        "  error • The getter 'index' isn't defined for the type 'Level'. "
        "Try importing the library that defines 'index' • "
        'lib/game/game_screen.dart:48:56 • undefined_getter\n'
        "error • The method 'pour' isn't defined for the class 'WaterGrid' • "
        'lib/game/game_screen.dart:42:26 • undefined_method\n'
        "error • The setter 'x' isn't defined for the type 'List<int>' • "
        'lib/a.dart:1:2 • undefined_setter\n'
        "error • The operator '+' isn't defined for the type 'Cell?' • "
        'lib/a.dart:3:4 • undefined_operator\n',
      );
      expect(
        [
          for (final s in parsed.sites)
            '${s.type} ${s.cited}:${s.line}:${s.column}',
        ],
        [
          'Level lib/game/game_screen.dart:48:56',
          'WaterGrid lib/game/game_screen.dart:42:26',
          'List lib/a.dart:1:2',
          'Cell lib/a.dart:3:4',
        ],
      );
      expect(parsed.from, isEmpty);
    });

    test('compiler lines, ERROR: prefix and the «is from» line', () {
      final parsed = typeErrorSites(_out('msg1Console'));
      expect(parsed.sites.first.type, 'WaterGrid');
      expect(parsed.sites.first.cited, 'lib/game/game_screen.dart');
      expect(parsed.sites.first.line, 56);
      expect(parsed.sites.first.column, 25);
      expect(parsed.sites[1].type, 'Level');
      expect(parsed.from['Level']?.uri, 'package:rete7/game/levels.dart');
      expect(parsed.from['Level']?.path, 'lib/game/levels.dart');
      expect(
        parsed.from['WaterGrid']?.uri,
        'package:rete7/game/water_grid.dart',
      );
    });

    test('a named parameter names no type: the call it cites does', () {
      final analyzer = typeErrorSites(
        "error • The named parameter 'levelIndex' isn't defined. Try "
        'correcting the name • lib/game/home_screen.dart:72:41 • '
        'undefined_named_parameter',
      );
      expect(analyzer.sites.single.type, isNull);
      expect(analyzer.sites.single.cited, 'lib/game/home_screen.dart');
      expect(analyzer.sites.single.line, 72);
      final compiler = typeErrorSites(
        'lib/game/home_screen.dart:72:41: Error: No named parameter with the '
        "name 'levelIndex'.",
      );
      expect(compiler.sites.single.type, isNull);
      expect(compiler.sites.single.column, 41);
    });

    test('other errors give no site', () {
      expect(
        typeErrorSites(
          "error • The modifier 'final' was already specified • "
          'lib/game/game_screen.dart:164:9 • duplicated_modifier\n'
          "error • Undefined name 'levels' • test/widget_test.dart:14:33 • "
          'undefined_identifier\nANALYZE: passed\n',
        ).sites,
        isEmpty,
      );
    });
  });

  group('the notes on the recorded outputs (§1.1, offline)', () {
    test('msg 20: WaterGrid and Level as the project was then', () async {
      final dir = project(_files('projectAt20'));
      final notes = await typeApiNotes(
        _out('msg20Analyze'),
        root: dir.path,
        access: _SyncScan(),
      );
      expect(notes, isNotNull);
      final blocks = notes!.split('\nAPI of ');
      expect(blocks, hasLength(2));
      expect(
        blocks[0],
        startsWith('API of WaterGrid (lib/game/water_grid.dart):\n'),
      );
      expect(blocks[0], contains('class WaterGrid'));
      expect(
        blocks[0],
        contains(
          'WaterGrid({this.size, this.maxLevel, this.target, '
          'List<int>? levels, List<bool>? walls})',
        ),
      );
      expect(blocks[0], contains('bool isWall(int i)'));
      expect(blocks[0], contains('MoveResult addDrop(int x, int y)'));
      expect(blocks[0], isNot(contains('fromLevel')));
      expect(blocks[1], startsWith('Level (lib/game/levels.dart):\n'));
      expect(blocks[1], contains('final int number'));
      expect(blocks[1], contains('WaterGrid createGrid()'));
      expect(blocks[1], isNot(contains('index')));
      for (final b in notes.split(RegExp(r'\n(?=API of )'))) {
        expect(b.length, lessThanOrEqualTo(TypeApiLimits.perType));
      }
    });

    test('msg 21 gives the same notes as msg 20', () async {
      final dir = project(_files('projectAt20'));
      final a = await typeApiNotes(_out('msg20Analyze'), root: dir.path);
      final b = await typeApiNotes(_out('msg21Analyze'), root: dir.path);
      expect(b, isNotNull);
      expect(b, a);
    });

    test('msg 40, the QA gate: WaterGrid and Level from their «is from» '
        'lines, after the first error', () async {
      final dir = project(_files('projectAt40'));
      final out = _out('msg40Verify');
      final annotated = await TypeApiNotes(root: dir.path).annotate(out);
      final lines = annotated.split('\n');
      expect(lines[0], 'ANALYZE: FAILED');
      expect(lines[1], contains('duplicated_modifier'));
      expect(lines[2], 'API of WaterGrid (lib/game/water_grid.dart):');
      expect(lines[3], 'class WaterGrid');
      expect(annotated, contains('  factory WaterGrid.fromLevel(Level level)'));
      expect(annotated, contains('  bool get isWin'));
      expect(annotated, contains('API of Level (lib/game/levels.dart):'));
      expect(annotated, contains('  int get rows'));
      // Everything that was there still is, in order.
      expect(
        annotated.replaceAll(RegExp(r'API of [\s\S]*?\n(?=error •)'), ''),
        out,
      );
      // A head cut at 1,400 (the runner's `_keepHead`, marker included)
      // keeps both notes whole.
      final head = annotated.substring(0, 1400 - 80);
      final notes = (await typeApiNotes(out, root: dir.path))!;
      expect(head, contains(notes));
    });

    test('msg 1: «Member not found» names WaterGrid first', () async {
      final dir = project(_files('projectAt20'));
      final notes = await typeApiNotes(_out('msg1Console'), root: dir.path);
      expect(notes, startsWith('API of WaterGrid (lib/game/water_grid.dart):'));
      expect(notes, contains('\nAPI of Level (lib/game/levels.dart):'));
    });
  });

  group('the file that defines the type', () {
    const user = '''
import '../model/shape.dart';
import 'package:demo/util/helpers.dart';

void use(Box b) => b.grow();
''';
    const box = 'class Box {\n  void shrink() {}\n}\n';

    test('the «is from» line first', () async {
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/screen/user.dart': user,
        'lib/model/shape.dart': box,
        'lib/real/box_impl.dart': 'class Box {\n  void real() {}\n}\n',
      });
      final notes = await typeApiNotes(
        "lib/screen/user.dart:4:24: Error: The method 'grow' isn't defined "
        "for the type 'Box'.\n - 'Box' is from 'package:demo/real/box_impl.dart' "
        "('lib/real/box_impl.dart').",
        root: dir.path,
      );
      expect(notes, startsWith('API of Box (lib/real/box_impl.dart):'));
      expect(notes, contains('void real()'));
    });

    test('then the files the cited file imports', () async {
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/screen/user.dart': user,
        'lib/model/shape.dart': box,
        'lib/util/helpers.dart': 'int helper() => 1;\n',
      });
      final notes = await typeApiNotes(
        "error • The method 'grow' isn't defined for the type 'Box' • "
        'lib/screen/user.dart:4:24 • undefined_method',
        root: dir.path,
      );
      expect(
        notes,
        'API of Box (lib/model/shape.dart):\nclass Box\n  void shrink()',
      );
    });

    test('a barrel the cited file imports, one hop', () async {
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/screen/user.dart': "import '../model/model.dart';\n",
        'lib/model/model.dart': "export 'shape.dart';\n",
        'lib/model/shape.dart': box,
      });
      final notes = await typeApiNotes(
        "error • The method 'grow' isn't defined for the type 'Box' • "
        'lib/screen/user.dart:1:1 • undefined_method',
        root: dir.path,
      );
      expect(notes, startsWith('API of Box (lib/model/shape.dart):'));
    });

    test('then the one snake_case file of the scan', () async {
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/screen/user.dart': 'void main() {}\n',
        'lib/deep/water_grid.dart':
            'class WaterGrid {\n  int get size => 1;\n}\n',
      });
      final scan = _SyncScan();
      final notes = await typeApiNotes(
        "error • The getter 'rows' isn't defined for the type 'WaterGrid' • "
        'lib/screen/user.dart:1:1 • undefined_getter',
        root: dir.path,
        access: scan,
      );
      expect(notes, startsWith('API of WaterGrid (lib/deep/water_grid.dart):'));
      expect(scan.reads, 1);

      File('${dir.path}/lib/other/water_grid.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('class WaterGrid {}\n');
      final two = await typeApiNotes(
        "error • The getter 'rows' isn't defined for the type 'WaterGrid' • "
        'lib/screen/user.dart:1:1 • undefined_getter',
        root: dir.path,
        access: _SyncScan(),
      );
      expect(two, isNull, reason: 'two candidates: no guess');
      expect(snakeCaseOf('WaterGrid'), 'water_grid');
      expect(snakeCaseOf('HTTPClient'), 'http_client');
      expect(snakeCaseOf('Level'), 'level');
      expect(snakeCaseOf('A2B'), 'a2_b');
    });

    test('a scan that never answers does not hold the notes', () async {
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/screen/user.dart': 'void main() {}\n',
      });
      final notes =
          await TypeApiNotes(
            root: dir.path,
            access: _Stuck(),
            timeout: const Duration(milliseconds: 50),
          ).notesFor(
            "error • The getter 'rows' isn't defined for the type 'WaterGrid' • "
            'lib/screen/user.dart:1:1 • undefined_getter',
          );
      expect(notes, isNull);
    });

    test('a type of another package, or a file outside the project, gives '
        'nothing', () async {
      final outside = project({'lib/box.dart': box});
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/screen/user.dart': user,
        'lib/model/shape.dart': box,
      });
      Link(
        '${dir.path}/lib/linked.dart',
      ).createSync('${outside.path}/lib/box.dart');
      expect(
        await typeApiNotes(
          "lib/screen/user.dart:4:24: Error: The getter 'x' isn't defined for "
          "the type 'Widget'.\n - 'Widget' is from "
          "'package:flutter/src/widgets/framework.dart' "
          "('/home/u/flutter/packages/flutter/lib/src/widgets/framework.dart').",
          root: dir.path,
        ),
        isNull,
      );
      expect(
        await typeApiNotes(
          "error • The method 'grow' isn't defined for the type 'Box' • "
          '../${outside.uri.pathSegments.where((s) => s.isNotEmpty).last}/lib/box.dart:1:1 • '
          'undefined_method',
          root: dir.path,
        ),
        isNull,
      );
      expect(
        await typeApiNotes(
          "error • The method 'grow' isn't defined for the type 'Box' • "
          '${outside.path}/lib/box.dart:1:1 • undefined_method',
          root: dir.path,
        ),
        isNull,
      );
      expect(
        await typeApiNotes(
          "error • The method 'grow' isn't defined for the type 'Box' • "
          'lib/linked.dart:1:1 • undefined_method',
          root: dir.path,
        ),
        isNull,
        reason: 'a link out of the project is not read',
      );
    });

    test('a named parameter: the class of the call it cites', () async {
      final dir = project(_files('projectAt40'));
      final notes = await typeApiNotes(
        "error • The named parameter 'levelIndex' isn't defined. Try "
        'correcting the name • lib/game/home_screen.dart:72:41 • '
        'undefined_named_parameter',
        root: dir.path,
      );
      expect(
        notes,
        startsWith(
          'API of GameScreen (lib/game/game_screen.dart):\n'
          'class GameScreen extends StatefulWidget\n'
          '  const GameScreen({required this.level, super.key, this.onWin})',
        ),
      );
    });
  });

  group('caps and placement', () {
    test('at most 2 types, each at most 600 characters', () async {
      final big = StringBuffer('class Big {\n');
      for (var i = 0; i < 60; i++) {
        big.writeln('  int memberNumber$i(int alpha, int beta) => 0;');
      }
      big.writeln('}');
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/a.dart':
            "import 'big.dart';\nimport 'c.dart';\nimport 'd.dart';\n",
        'lib/big.dart': big.toString(),
        'lib/c.dart': 'class C {\n  int get c => 1;\n}\n',
        'lib/d.dart': 'class D {\n  int get d => 1;\n}\n',
      });
      String err(String t) =>
          "error • The getter 'x' isn't defined for the type '$t' • "
          'lib/a.dart:1:1 • undefined_getter';
      final notes = await typeApiNotes(
        [err('Big'), err('C'), err('D'), err('Big')].join('\n'),
        root: dir.path,
      );
      final blocks = notes!.split(RegExp(r'\n(?=API of )'));
      expect(blocks, hasLength(2));
      expect(blocks[0], startsWith('API of Big (lib/big.dart):'));
      expect(blocks[0].length, lessThanOrEqualTo(TypeApiLimits.perType));
      expect(
        blocks[0].split('\n').last,
        matches(RegExp(r'^…\+\d+ members: read_file with start_line=\d+$')),
      );
      expect(blocks[1], startsWith('API of C (lib/c.dart):'));
    });

    test('after the first error line, after the first compiler block, or at '
        'the end', () {
      const notes = 'API of X (lib/x.dart):\nclass X';
      expect(
        insertTypeApiNotes(
          'ANALYZE: FAILED\nerror • one • a.dart:1:1 • e\nerror • two\n'
          '3 issues found.',
          notes,
        ),
        'ANALYZE: FAILED\nerror • one • a.dart:1:1 • e\n$notes\nerror • two\n'
        '3 issues found.',
      );
      expect(
        insertTypeApiNotes(
          'Building…\n'
          "ERROR: lib/a.dart:5:3: Error: Member not found: 'X.y'.\n"
          'ERROR:   X.y();\n'
          'ERROR:     ^\n'
          "ERROR: lib/a.dart:6:3: Error: Member not found: 'X.z'.\n",
          notes,
        ),
        'Building…\n'
        "ERROR: lib/a.dart:5:3: Error: Member not found: 'X.y'.\n"
        'ERROR:   X.y();\n'
        'ERROR:     ^\n'
        '$notes\n'
        "ERROR: lib/a.dart:6:3: Error: Member not found: 'X.z'.\n",
      );
      expect(
        insertTypeApiNotes(
          "  lib/a.dart:5:3: Error: The getter 'y' isn't defined for the type "
          "'X'.\n   - 'X' is from 'package:p/x.dart' ('lib/x.dart').\n"
          '  Try correcting the name.\nTEST: FAILED',
          notes,
        ),
        "  lib/a.dart:5:3: Error: The getter 'y' isn't defined for the type "
        "'X'.\n   - 'X' is from 'package:p/x.dart' ('lib/x.dart').\n"
        '  Try correcting the name.\n$notes\nTEST: FAILED',
      );
      expect(
        insertTypeApiNotes('no errors here', notes),
        'no errors here\n$notes',
      );
    });

    // TQ-11: what the doc comments promise, each with a test.
    test('after the first error, even when warnings and infos come first', () {
      const notes = 'API of X (lib/x.dart):\nclass X';
      expect(
        insertTypeApiNotes(
          'ANALYZE: FAILED\n'
          'info • Prefer const • lib/a.dart:2:3 • prefer_const\n'
          'warning • Unused import • lib/a.dart:1:8 • unused_import\n'
          "error • The getter 'y' isn't defined for the type 'X' • "
          'lib/a.dart:5:3 • undefined_getter\n'
          '3 issues found.',
          notes,
        ),
        'ANALYZE: FAILED\n'
        'info • Prefer const • lib/a.dart:2:3 • prefer_const\n'
        'warning • Unused import • lib/a.dart:1:8 • unused_import\n'
        "error • The getter 'y' isn't defined for the type 'X' • "
        'lib/a.dart:5:3 • undefined_getter\n'
        '$notes\n'
        '3 issues found.',
      );
    });

    test('the class of a call: named, qualified, generic; none for a '
        'function or a method', () {
      int col(String line, String at) => line.indexOf(at) + 1;
      for (final (line, want) in [
        ('  final s = GameScreen.named(level: 3);', 'GameScreen'),
        ('  final s = ui.GameScreen(level: 3);', 'GameScreen'),
        ('  final b = Box<int>(level: 3);', 'Box'),
        ('  final b = Box<Map<String, int>>(level: 3);', 'Box'),
        ('  start(level: 3);', null),
        ('  grid.pour(level: 3);', null),
      ]) {
        expect(
          calleeTypeAt('void f() {\n$line\n}\n', 2, col(line, 'level')),
          want,
          reason: line,
        );
      }
    });

    test('one pass reads at most 40 files', () async {
      final texts = <String, String>{
        'pubspec.yaml': 'name: demo\n',
        'lib/a.dart': [
          for (var k = 0; k < 60; k++) "import 'f$k.dart';",
        ].join('\n'),
        for (var k = 0; k < 60; k++) 'lib/f$k.dart': 'class F$k {}\n',
      };
      final read = <String>[];
      final notes = TypeApiNotes(
        root: '/demo',
        read: (absolute) async {
          read.add(absolute);
          return texts[absolute.substring('/demo/'.length)];
        },
      );
      expect(
        await notes.notesFor(
          "error • The getter 'x' isn't defined for the type 'Missing' • "
          'lib/a.dart:1:1 • undefined_getter',
        ),
        isNull,
      );
      expect(read.length, lessThanOrEqualTo(TypeApiLimits.reads));
      expect(read.length, TypeApiLimits.reads, reason: 'the cap, not less');
    });

    test('a file over 1 MB is not read for its API', () async {
      final big = StringBuffer('class Big {\n  int get size => 1;\n}\n');
      while (big.length <= TypeApiLimits.fileBytes) {
        big.writeln('// ${'x' * 120}');
      }
      final dir = project({
        'pubspec.yaml': 'name: demo\n',
        'lib/a.dart': "import 'big.dart';\n",
        'lib/big.dart': big.toString(),
      });
      const out =
          "error • The getter 'x' isn't defined for the type 'Big' • "
          'lib/a.dart:1:1 • undefined_getter';
      expect(await typeApiNotes(out, root: dir.path), isNull);
      File(
        '${dir.path}/lib/big.dart',
      ).writeAsStringSync('class Big {\n  int get size => 1;\n}\n');
      expect(
        await typeApiNotes(out, root: dir.path),
        startsWith('API of Big (lib/big.dart):'),
      );
    });

    test('no such error: the output is the same string', () async {
      final dir = project(_files('projectAt40'));
      const out =
          'ANALYZE: FAILED\nerror • The modifier \'final\' was already '
          'specified • lib/game/game_screen.dart:164:9 • duplicated_modifier';
      final notes = TypeApiNotes(root: dir.path);
      expect(await notes.notesFor(out), isNull);
      expect(identical(await notes.annotate(out), out), isTrue);
      expect(await notes.notesFor('ANALYZE: passed\nTEST: passed'), isNull);
    });
  });

  group('in verify, and so in the QA gate', () {
    late Directory dir;
    late List<String> ran;

    ProcessRunResult toolchain(String cmd) {
      ran.add(cmd);
      final out = _out('msg40Verify');
      if (cmd.contains('flutter analyze')) {
        final analyze = out.substring(0, out.indexOf('\nTEST: FAILED'));
        return ProcessRunResult.failed(
          analyze.replaceFirst('ANALYZE: FAILED\n', ''),
        );
      }
      if (cmd.contains('flutter test')) {
        return ProcessRunResult.failed(
          out.substring(
            out.indexOf('TEST: FAILED\n') + 'TEST: FAILED\n'.length,
          ),
        );
      }
      return ProcessRunResult.ok('ran: $cmd');
    }

    setUp(() {
      ran = [];
      dir = project({
        ..._files('projectAt40'),
        'test/widget_test.dart': 'void main() {}\n',
        '.dart_tool/package_config.json': '{}',
      });
      // pubspec.yaml prima di package_config: niente pub get.
      File('${dir.path}/pubspec.yaml').setLastModifiedSync(DateTime(2020));
    });

    AgentToolExecutor executor({bool api = true, bool planMode = false}) =>
        AgentToolExecutor(
          workspaceRoot: dir.path,
          runCommand: (cmd) async => toolchain(cmd),
          readOnly: planMode,
          typeApi: api ? TypeApiNotes(root: dir.path) : null,
        );

    test('a red verify carries the notes; ok stays false', () async {
      final result = await executor().verify(
        const AgentToolCall(tool: ToolType.verify),
      );
      expect(result.ok, isFalse);
      expect(
        result.output,
        startsWith('ANALYZE: FAILED\nerror • The modifier'),
      );
      expect(
        result.output,
        contains('\nAPI of WaterGrid (lib/game/water_grid.dart):\n'),
      );
      expect(
        result.output,
        contains('\nAPI of Level (lib/game/levels.dart):\n'),
      );
      expect(result.output, contains('TEST: FAILED'));
    });

    test('without the api switch, verify is exactly as before', () async {
      final off = await executor(
        api: false,
      ).verify(const AgentToolCall(tool: ToolType.verify));
      final on = await executor().verify(
        const AgentToolCall(tool: ToolType.verify),
      );
      expect(off.output, isNot(contains('API of')));
      expect(
        on.output.replaceAll(RegExp(r'API of [\s\S]*?\n(?=error •)'), ''),
        off.output,
      );
    });

    test('Plan mode and a green verify add nothing', () async {
      final plan = await executor(
        planMode: true,
      ).verify(const AgentToolCall(tool: ToolType.verify));
      expect(plan.output, startsWith('PLAN: would verify'));
      expect(plan.output, isNot(contains('API of')));

      final green = AgentToolExecutor(
        workspaceRoot: dir.path,
        runCommand: (cmd) async =>
            const ProcessRunResult.ok('No issues found!'),
        typeApi: TypeApiNotes(root: dir.path),
      );
      final ok = await green.verify(const AgentToolCall(tool: ToolType.verify));
      expect(ok.ok, isTrue);
      expect(ok.output, isNot(contains('API of')));
    });

    // TQ-07: the notes are of one project. A verify of a package nested
    // in it, or of another project, gets its output as it is: the types
    // would be looked up, and files read, in the wrong root.
    test(
      'a verify of another project than the notes\' gets no notes',
      () async {
        File('${dir.path}/packages/core/pubspec.yaml')
          ..createSync(recursive: true)
          ..writeAsStringSync('name: core\n');
        final e = executor();
        final nested = await e.verify(
          const AgentToolCall(tool: ToolType.verify, path: 'packages/core'),
        );
        expect(nested.ok, isFalse);
        expect(nested.output, contains('ANALYZE: FAILED'));
        expect(nested.output, isNot(contains('API of')));
        final own = await e.verify(const AgentToolCall(tool: ToolType.verify));
        expect(
          own.output,
          contains('API of WaterGrid'),
          reason: 'the root has',
        );
      },
    );

    test('the gate nudge with the output carries the notes', () async {
      final seen = <List<AgentTurn>>[];
      final replies = [
        '```tool\n{"tool":"write_file","path":"lib/game/extra.dart",'
            '"content":"class Extra {}"}\n```',
        'The game is fixed, enjoy!',
        'Still fixed.',
      ];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(i < replies.length ? replies[i++] : 'stop');
        },
        executor: executor(),
      );
      await runner.run('fix the game');
      final nudge = seen[2].last.content;
      expect(nudge, contains('QA gate: not done yet'));
      expect(nudge, contains('API of WaterGrid (lib/game/water_grid.dart):'));
      expect(nudge, contains('  factory WaterGrid.fromLevel(Level level)'));
    });
  });

  // F7 spec §4.4 (b), commit 12: a write to a Dart file others import
  // shows its public API as it is now, where the incident's error was
  // born (§1.1: callers written against an API rewritten a step before).
  group('after a write to a Dart file others use', () {
    late Directory dir;

    // Il progetto come l'agente l'ha trovato prima delle scritture dei msgs
    // 35–39: le schermate del msg 33, il modello di allora (levels.dart
    // importa water_grid.dart: 2 diretti e 3 entro due per water_grid).
    Map<String, String> before() => {
      ..._files('projectAt40'),
      'lib/game/water_grid.dart': _files(
        'projectAt20',
      )['lib/game/water_grid.dart']!,
      'lib/game/levels.dart': _files('projectAt20')['lib/game/levels.dart']!,
    };

    setUp(() => dir = project(before()));

    AgentToolExecutor executor({
      bool api = true,
      bool planMode = false,
      Directory? root,
    }) => AgentToolExecutor(
      workspaceRoot: (root ?? dir).path,
      runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      readOnly: planMode,
      typeApi: api
          ? TypeApiNotes(root: (root ?? dir).path, access: _SyncScan())
          : null,
    );

    Future<ToolResult> write(
      AgentToolExecutor e,
      String path,
      String content,
    ) => e.execute(
      AgentToolCall(tool: ToolType.writeFile, path: path, content: content),
    );

    final newGrid = _files('projectAt40')['lib/game/water_grid.dart']!;

    test('Public API now, used by N files, at most 400 characters', () async {
      final r = await write(executor(), 'lib/game/water_grid.dart', newGrid);
      expect(r.ok, isTrue);
      final lines = r.output.split('\n');
      expect(lines[0], 'Wrote lib/game/water_grid.dart');
      expect(lines[1], 'Public API now — used by 3 files (2 direct):');
      expect(lines[2], 'class WaterGrid');
      expect(r.output, contains('  factory WaterGrid.fromLevel(Level level)'));
      final note = r.output.substring(lines[0].length + 1);
      expect(note.length, lessThanOrEqualTo(TypeApiLimits.afterWrite));
      // F7-AGT-02: the file is in the model's own turn; a cut note never
      // sends it to read it again, and the members callers use (the
      // getter, the methods) come before the fields that filled the 400
      // characters.
      expect(lines.last, matches(RegExp(r'^…\+\d+ members$')));
      expect(note, isNot(contains('read_file')));
      expect(r.output, contains('\n  bool get isWin\n'));
      expect(r.output, contains('\n  bool isFilled(int x, int y)\n'));
      expect(r.output, isNot(contains('final List<bool> walls')));
    });

    test('edit_file: the API of the file after the edit', () async {
      final e = executor();
      await write(
        e,
        'lib/game/levels.dart',
        'class Level {\n  int get a => 1;\n}\n',
      );
      final r = await e.execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: 'lib/game/levels.dart',
          oldText: 'int get a => 1;',
          newText: 'int get a => 1;\n  int get unlockedBy => 0;',
        ),
      );
      expect(
        r.output,
        'Edited lib/game/levels.dart\n'
        'Public API now — used by 2 files (2 direct):\n'
        'class Level\n'
        '  int get a\n'
        '  int get unlockedBy',
      );
    });

    test('no importers, not Dart, Plan mode, unchanged, a failed write: the '
        'result as today', () async {
      Future<List<String>> outputs(AgentToolExecutor e) async => [
        (await write(
          e,
          'lib/game/progress.dart',
          'class Progress {}\n',
        )).output,
        (await write(e, 'README.md', 'rete7\n')).output,
        (await write(
          e,
          'lib/game/game_screen.dart',
          _files('projectAt40')['lib/game/game_screen.dart']!,
        )).output,
        (await write(e, '../outside.dart', 'class X {}')).output,
      ];
      final on = await outputs(executor());
      final off = await outputs(executor(api: false, root: project(before())));
      expect(on, off);
      expect(on[0], 'Wrote lib/game/progress.dart');
      expect(on[2], startsWith('Unchanged:'));
      final plan = await write(
        executor(planMode: true),
        'lib/game/water_grid.dart',
        newGrid,
      );
      expect(plan.output, 'PLAN: would write lib/game/water_grid.dart');
    });

    test('a file over 1 MB: file too large', () async {
      final huge = 'class WaterGrid {}\n${'// ${'x' * 76}\n' * 14000}';
      expect(huge.length, greaterThan(TypeApiLimits.fileBytes));
      final r = await write(executor(), 'lib/game/water_grid.dart', huge);
      expect(
        r.output,
        'Wrote lib/game/water_grid.dart\n'
        'Public API now — used by 3 files (2 direct): file too large; '
        'read_file with ranges',
      );
    });

    test('the api switch off: identical', () async {
      final off = await write(
        executor(api: false),
        'lib/game/water_grid.dart',
        newGrid,
      );
      expect(off.output, 'Wrote lib/game/water_grid.dart');
    });

    test('publicApiNote keeps to its cap and says when nothing is public', () {
      expect(
        publicApiNote('class _A {}', usedBy: 'used by 1 file (1 direct)'),
        'Public API now — used by 1 file (1 direct): none',
      );
      final note = publicApiNote(newGrid, usedBy: 'used by 2 files (1 direct)');
      expect(note.length, lessThanOrEqualTo(TypeApiLimits.afterWrite));
      expect(
        note,
        startsWith(
          'Public API now — used by 2 files (1 direct):\nclass WaterGrid\n',
        ),
      );
      // Each type's fields after its other members; types in file order.
      expect(
        publicApiNote('''
class A {
  final int x;
  A(this.x);
  int get y => x;
}
int top() => 1;
class B {
  int z = 0;
  void go() {}
}
''', usedBy: 'used by 1 file (1 direct)'),
        'Public API now — used by 1 file (1 direct):\n'
        'class A\n'
        '  A(this.x)\n'
        '  int get y\n'
        '  final int x\n'
        'int top()\n'
        'class B\n'
        '  void go()\n'
        '  int z',
      );
    });

    // The acceptance of commit 12, offline: the write sequence of msgs
    // 35–40 of smv1q3ejh replayed on the project as the agent found it.
    // The contents of msgs 36, 37 and 39 are not in the chat: today's
    // water_grid.dart without its isWin getter stands for msg 36, today's
    // levels.dart for msg 37, the getter added back by edit_file for 39.
    test('replay of the msgs 35–40 writes', () async {
      final e = executor();
      const getter =
          '  /// Alias di [win] usato dal rendering.\n  bool get isWin => win;\n\n';
      expect(newGrid, contains(getter));
      final msg36 = await write(
        e,
        'lib/game/water_grid.dart',
        newGrid.replaceFirst(getter, ''),
      );
      final msg37 = await write(
        e,
        'lib/game/levels.dart',
        _files('projectAt40')['lib/game/levels.dart']!,
      );
      final msg39 = await e.execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: 'lib/game/water_grid.dart',
          oldText:
              '  /// La meta è piena: livello completato.\n  bool win = false;\n',
          newText:
              '  /// La meta è piena: livello completato.\n  bool win = false;\n\n'
              '  /// Alias di [win] usato dal rendering.\n  bool get isWin => win;\n',
        ),
      );
      final progress = await write(
        e,
        'lib/game/progress.dart',
        'class Progress {}\n',
      );
      expect(
        msg36.output,
        contains('Public API now — used by 3 files (2 direct):'),
      );
      expect(msg36.output, isNot(contains('isWin')));
      expect(msg36.output, isNot(contains('rows')));
      expect(
        msg37.output,
        contains('Public API now — used by 3 files (3 direct):\nclass Cell'),
      );
      expect(
        msg39.output,
        startsWith('Edited lib/game/water_grid.dart\nPublic API now'),
      );
      expect(progress.output, 'Wrote lib/game/progress.dart');
    });
  });

  test('buildAgenticRunner gives the executor the notes only with the api '
      'switch, in a project with its scan', () {
    final dir = project({'pubspec.yaml': 'name: demo\n'});
    AgenticRunner build(CodeMapFeatures features, {CodeGraphAccess? graph}) =>
        buildAgenticRunner(
          use: ModelUse.agentStep,
          ollama: OllamaService(),
          projectPath: dir.path,
          planMode: false,
          attended: true,
          features: features,
          codeGraph: graph,
        );
    expect(
      build(CodeMapFeatures.shipped, graph: _SyncScan()).executor.typeApi,
      isNull,
    );
    final on = build(const CodeMapFeatures(api: true), graph: _SyncScan());
    expect(on.executor.typeApi, isNotNull);
    expect(on.executor.typeApi!.covers(dir.path), isTrue);
    expect(on.executor.typeApi!.access, isA<_SyncScan>());
    expect(build(const CodeMapFeatures(api: true)).executor.typeApi, isNull);
    // code_map's file view opens with the API only with the same switch.
    final toolOnly = build(
      const CodeMapFeatures(brief: true, tool: true),
      graph: _SyncScan(),
    );
    expect(toolOnly.executor.codeMap!.includeOutline, isFalse);
    final both = build(
      const CodeMapFeatures(brief: true, tool: true, api: true),
      graph: _SyncScan(),
    );
    expect(both.executor.codeMap!.includeOutline, isTrue);
  });
}
