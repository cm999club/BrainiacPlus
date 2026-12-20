/// The guards and the arithmetic of the code map measure (F7 spec §9), in
/// the gate: what keeps the measure off the user's projects, what it
/// records, and how its criteria decide. The measure itself
/// (tool/code_map_eval_test.dart) runs only with the user's OK.
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show AiChatController, isContinueRequest;
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/code_map_eval_test.dart' as eval;

Directory _temp(String name) {
  final dir = Directory.systemTemp.createTempSync(name);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

void _write(Directory root, String path, String text) =>
    File(p.join(root.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

ToolResult _r(ToolType tool, String output, {String? path, bool ok = true}) =>
    ToolResult(
      call: AgentToolCall(tool: tool, path: path),
      ok: ok,
      output: output,
    );

void main() {
  final home = Platform.environment['HOME'] ?? '/home/u';

  group('the root of the measure', () {
    test('refuses a project folder, accepts the system temp', () {
      for (final bad in [
        '$home/sviluppo/rete7',
        '${Directory.systemTemp.path}/../home/u/sviluppo',
        Directory.systemTemp.path,
      ]) {
        expect(
          () => eval.scratchRoot(bad),
          throwsA(isA<eval.EvalStop>()),
          reason: bad,
        );
      }
      final ok = p.join(Directory.systemTemp.path, 'f7-eval', 'T2-A-1');
      expect(eval.scratchRoot(ok), p.normalize(ok));
      expect(eval.scratchRoot('$ok/'), p.normalize(ok));
    });

    // TQ-12: `~/x` was refused only because the checkout was not under the
    // temp (it became <cwd>/~/x); from a checkout under /tmp it passed.
    test('a path that names the home folder with ~ is refused as such', () {
      for (final bad in ['~/sviluppo/x', '~', '~user/x']) {
        expect(
          () => eval.scratchRoot(bad),
          throwsA(
            isA<eval.EvalStop>().having(
              (e) => e.reason,
              'reason',
              contains('names the home folder'),
            ),
          ),
          reason: bad,
        );
      }
    });

    test('a link under the temp that leads out is refused too', () {
      final tmp = _temp('f7_guard_link');
      // The root, never under the temp: the checkout may be (TQ-12).
      Link(p.join(tmp.path, 'out')).createSync('/');
      expect(
        () => eval.scratchRoot(p.join(tmp.path, 'out', 'copy')),
        throwsA(isA<eval.EvalStop>()),
      );
    });
  });

  // F7-AGT-04: production views carry the runs of the app's memory; the
  // measured ones had none, 1.5–2.3× shorter than what ships.
  group('the runs in the measured views', () {
    final ended = DateTime.utc(2026, 10, 12, 8);

    test('the memory\'s runs on the original, moved onto the copy', () {
      final touches = [
        RunTouch(
          runId: 'task:1',
          recordedPath: 'lib/game/water_grid.dart',
          absolutePath: '/home/u/rete7/lib/game/water_grid.dart',
          endedAt: ended,
          verdict: 'failed',
          stopCode: 'transportError',
          outcome: 'failed',
          energyWh: 1.5,
        ),
        const RunTouch(
          runId: 'task:2',
          recordedPath: 'x.dart',
          absolutePath: '/home/u/rete7-other/x.dart',
        ),
        const RunTouch(runId: 'task:3', recordedPath: 'y.dart'),
      ];
      final moved = eval.rebasedTouches(
        touches,
        original: '/home/u/rete7',
        copy: '/tmp/f7-eval/T1-B-1/rete7',
      );
      expect(moved, hasLength(1));
      final t = moved.single;
      expect(
        t.absolutePath,
        '/tmp/f7-eval/T1-B-1/rete7/lib/game/water_grid.dart',
      );
      expect(
        (t.runId, t.recordedPath, t.endedAt, t.verdict, t.stopCode),
        (
          'task:1',
          'lib/game/water_grid.dart',
          ended,
          'failed',
          'transportError',
        ),
      );
      expect((t.outcome, t.energyWh, t.legacyBase), ('failed', 1.5, false));
    });

    test('read from the newest run memory; none, or unreadable: no runs', () {
      final dir = _temp('f7_runs');
      final graph = KnowledgeGraph()
        ..upsertNode(
          GraphNode(
            id: 'task:1',
            type: NodeType.task,
            label: 'fix it',
            props: {
              'outcome': 'completed',
              'verdict': 'passed',
              'startedAt': ended.toIso8601String(),
              'durationMs': '60000',
              'root': '/orig',
              'planMode': 'false',
            },
          ),
        )
        ..upsertNode(
          const GraphNode(
            id: 'file:/orig/lib/a.dart',
            type: NodeType.file,
            label: 'a.dart',
            props: {'path': 'lib/a.dart'},
          ),
        )
        ..addEdge('task:1', 'file:/orig/lib/a.dart', EdgeRelation.wrote);
      final memory = p.join(dir.path, 'knowledge_graph.json');
      File(memory).writeAsStringSync(jsonEncode(graph.toJson()));
      final touches = eval.loadRunTouches({'BRAINIAC_GRAPH': memory});
      expect([for (final t in touches) t.absolutePath], ['/orig/lib/a.dart']);
      expect(
        eval.loadRunTouches({'BRAINIAC_GRAPH': p.join(dir.path, 'none')}),
        isEmpty,
      );
      File(memory).writeAsStringSync('{not json');
      expect(eval.loadRunTouches({'BRAINIAC_GRAPH': memory}), isEmpty);
    });

    test('the graph the harness reads serves them under the copy', () {
      final access = eval.evalCodeGraph(
        const [
          RunTouch(
            runId: 'task:1',
            recordedPath: 'lib/a.dart',
            absolutePath: '/orig/lib/a.dart',
          ),
        ],
        original: '/orig',
        copy: '/tmp/f7-eval/T2-B-1/orig',
      );
      expect(
        [
          for (final t in access.runsWithin('/tmp/f7-eval/T2-B-1/orig'))
            t.absolutePath,
        ],
        ['/tmp/f7-eval/T2-B-1/orig/lib/a.dart'],
      );
    });
  });

  group('the command guard (F7-SEC-05)', () {
    const copy = '/tmp/claude-1000/f7-eval/T1-A-1';

    test('refuses what reaches the originals: home, \$HOME, .., absolute '
        'paths outside the copy', () {
      for (final command in [
        'sed -i s/a/b/ /home/u/sviluppo/rete7/lib/x.dart',
        'cp x ~/sviluppo',
        'cd .. && git checkout .',
        r'echo $HOME',
        r'ls ${HOME}/sviluppo',
        'cat ../rete7/lib/main.dart',
        'cat /etc/hostname',
        'cp lib/x.dart /tmp/claude-1000/f7-eval/T1-B-1/lib/',
        'cat /tmp/claude-1000/f7-eval/T1-A-10/lib/x.dart',
        'git -C .. status',
      ]) {
        expect(
          eval.evalCommandRefusal(command, copy: copy),
          isNotNull,
          reason: command,
        );
      }
    });

    test('accepts the commands a fix needs, inside the copy', () {
      for (final command in [
        'flutter test',
        'dart analyze lib',
        'sed -n 1,20p lib/x.dart',
        'flutter analyze 2>/dev/null',
        'grep -rn "WaterGrid" lib test',
        'cat $copy/lib/main.dart',
        'cd $copy && flutter test test/water_grid_test.dart',
        'ls lib/game/../game',
      ]) {
        expect(
          eval.evalCommandRefusal(command, copy: copy),
          // `lib/game/../game` stays inside, but `..` is refused all the
          // same: the guard does not resolve paths, it refuses the climb.
          command.contains('..') ? isNotNull : isNull,
          reason: command,
        );
      }
    });

    test('a refusal is logged for the row, with its reason', () {
      final log = eval.CommandLog();
      final filter = log.filterFor(copy);
      expect(filter('flutter test'), isNull);
      final reason = filter(r'echo $HOME');
      expect(reason, isNotNull);
      expect(log.refused, [
        {'command': r'echo $HOME', 'reason': reason},
      ]);
    });
  });

  group('the snapshot of an original', () {
    test('a file touched in the original stops the measure; build/ and '
        '.dart_tool/ do not', () async {
      final original = _temp('f7_original');
      _write(original, 'lib/a.dart', 'a');
      _write(original, 'build/out.txt', 'x');
      _write(original, '.dart_tool/state', 'x');
      final before = await eval.snapshotOriginal(original.path);
      expect(before.files, 1);

      _write(original, 'build/out.txt', 'rebuilt by the user');
      _write(original, '.dart_tool/state', 'pub get');
      final same = await eval.snapshotOriginal(original.path);
      expect(eval.snapshotChange(before, same), isNull);
      expect(() => eval.checkUnchanged(before, same), returnsNormally);

      _write(original, 'lib/a.dart', 'ab');
      final touched = await eval.snapshotOriginal(original.path);
      expect(eval.snapshotChange(before, touched), contains('lib/a.dart'));
      expect(
        () => eval.checkUnchanged(before, touched),
        throwsA(isA<eval.EvalStop>()),
      );
    });

    test('a touch alone (same size, new time) counts, and so does a new '
        'file', () async {
      final original = _temp('f7_original_touch');
      _write(original, 'lib/a.dart', 'a');
      final before = await eval.snapshotOriginal(original.path);
      File(
        p.join(original.path, 'lib/a.dart'),
      ).setLastModifiedSync(DateTime(2001));
      expect(
        eval.snapshotChange(before, await eval.snapshotOriginal(original.path)),
        contains('lib/a.dart'),
      );
      final again = await eval.snapshotOriginal(original.path);
      _write(original, 'lib/new.dart', '');
      expect(
        eval.snapshotChange(again, await eval.snapshotOriginal(original.path)),
        contains('lib/new.dart'),
      );
    });

    test('with git, its status is part of the snapshot', () async {
      final original = _temp('f7_original_git');
      final init = await Process.run('git', ['init', '-q', original.path]);
      expect(init.exitCode, 0, reason: '${init.stderr}');
      final before = await eval.snapshotOriginal(original.path);
      expect(before.gitStatus, '');
      _write(original, 'untracked.txt', 'x');
      final after = await eval.snapshotOriginal(original.path);
      expect(after.gitStatus, contains('?? untracked.txt'));
      expect(eval.snapshotChange(before, after), contains('git status'));
    });
  });

  group('T1\'s mutation', () {
    void rete7Like(Directory copy) {
      _write(
        copy,
        'lib/game/water_grid.dart',
        "import 'levels.dart';\n\n"
            'class WaterGrid {\n'
            '  WaterGrid._(this.win);\n'
            '  factory WaterGrid.fromLevel(Level level) => WaterGrid._(false);\n'
            '  final bool win;\n'
            '  bool get isWin => win;\n'
            '}\n',
      );
      _write(copy, 'lib/game/levels.dart', 'class Level {}\n');
      _write(
        copy,
        'lib/game/game_screen.dart',
        "import 'water_grid.dart';\n"
            "import 'levels.dart';\n\n"
            'bool won(Level l) => WaterGrid.fromLevel(l).isWin;\n',
      );
      _write(
        copy,
        'test/water_grid_test.dart',
        "import 'package:rete7/game/water_grid.dart';\n\n"
            'void main() => WaterGrid.fromLevel(Level()).isWin;\n',
      );
    }

    Map<String, String> contents(Directory root) => {
      for (final f in root.listSync(recursive: true).whereType<File>())
        p.relative(f.path, from: root.path): f.readAsStringSync(),
    };

    test('renames isWin and fromLevel in water_grid.dart only', () async {
      final copy = _temp('f7_t1_copy');
      rete7Like(copy);
      final before = contents(copy);

      final changed = await eval.mutateT1(copy.path);

      expect(changed, ['lib/game/water_grid.dart']);
      final after = contents(copy);
      for (final path in before.keys) {
        if (path == 'lib/game/water_grid.dart') continue;
        expect(after[path], before[path], reason: path);
      }
      final grid = after['lib/game/water_grid.dart']!;
      expect(grid, contains('factory WaterGrid.forLevel(Level level)'));
      expect(grid, contains('bool get solved => win;'));
      expect(grid, isNot(contains('isWin')));
      expect(grid, isNot(contains('fromLevel')));
    });

    test('refuses a folder outside the temp, before reading it', () {
      expect(
        () => eval.mutateT1('$home/BrainiacPlus/agent_workspace/rete7'),
        throwsA(isA<eval.EvalStop>()),
      );
    });

    test('refuses a water_grid.dart it was not written for', () async {
      final copy = _temp('f7_t1_other');
      _write(copy, 'lib/game/water_grid.dart', 'class WaterGrid {}\n');
      await expectLater(
        eval.mutateT1(copy.path),
        throwsA(isA<eval.EvalStop>()),
      );
      final solved = _temp('f7_t1_solved');
      rete7Like(solved);
      _write(
        solved,
        'lib/game/water_grid.dart',
        'class WaterGrid { bool get isWin => solved; '
            'factory WaterGrid.fromLevel() => x; bool solved = false; }\n',
      );
      await expectLater(
        eval.mutateT1(solved.path),
        throwsA(isA<eval.EvalStop>()),
      );
    });
  });

  group('the recording proxy', () {
    test('FNV-1a 64 matches the published vectors', () {
      expect(eval.fnv1a64(utf8.encode('')), 'cbf29ce484222325');
      expect(eval.fnv1a64(utf8.encode('a')), 'af63dc4c8601ec8c');
      expect(eval.fnv1a64(utf8.encode('foobar')), '85944171f73967e8');
    });

    test('the client keeps its base URL; the proxy saves each body as the '
        'model received it, with its hash', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final received = <List<int>>[];
      upstream.listen((request) async {
        received.add(
          await request.fold<List<int>>([], (all, part) => all..addAll(part)),
        );
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write(
          'data: {"choices":[{"delta":{"content":"ok"}}]}\n\n'
          'data: {"choices":[],"usage":{"prompt_tokens":7,'
          '"completion_tokens":1}}\n\n'
          'data: [DONE]\n\n',
        );
        await request.response.close();
      });
      final url = 'http://127.0.0.1:${upstream.port}';
      final bodies = _temp('f7_bodies');
      final proxy = await eval.RecordingProxy.start(
        upstream: Uri.parse(url),
        bodies: bodies,
      );
      addTearDown(proxy.close);
      proxy.label = "F7-eval/T1/B'/1";

      final ollama = OllamaService(baseUrl: url, model: 'm');
      final text = await proxy.route(
        () => ollama.chatCollected([ChatMessage.user('ciao')]),
      );

      expect(text, 'ok');
      expect(ollama.baseUrl, url, reason: 'the run\'s budget reads it');
      expect(ollama.lastUsage?.promptTokens, 7);
      final record = proxy.records.single;
      expect(record.label, "F7-eval/T1/B'/1");
      expect(record.step, 1);
      expect(record.path, '/v1/chat/completions');
      expect(record.file, 'F7-eval_T1_B__1-01.json');
      final saved = File(p.join(bodies.path, record.file)).readAsBytesSync();
      expect(saved, received.single);
      expect(record.bytes, saved.length);
      expect(record.fnv1a64, eval.fnv1a64(saved));
      final body = jsonDecode(utf8.decode(saved)) as Map;
      expect((body['messages'] as List).single['content'], 'ciao');

      // A second call under the same label is its step 2.
      await proxy.route(
        () => ollama.chatCollected([ChatMessage.user('ancora')]),
      );
      expect(proxy.records.map((r) => r.step), [1, 2]);
      expect(proxy.recordsFor("F7-eval/T1/B'/1"), hasLength(2));

      // Outside route the client goes straight to the model: no record.
      await OllamaService(
        baseUrl: url,
        model: 'm',
      ).chatCollected([ChatMessage.user('diretto')]);
      expect(proxy.records, hasLength(2));
      expect(received, hasLength(3));
    });
  });

  group('the row of a run', () {
    test('counts the orientation of a recorded transcript and carries '
        'every field of §9', () {
      final steps = [
        AgentStep(
          assistantText: 'map first',
          modelCalls: 1,
          modelMs: 1000,
          results: [
            _r(
              ToolType.codeMap,
              'code_map lib/game:\nlib/game/ — 2 code files.\n'
              '  lib/game/levels.dart — 174 lines\n'
              '  lib/game/water_grid.dart — 197 lines',
              path: 'lib/game',
            ),
            _r(ToolType.listDir, 'water_grid_test.dart', path: 'test'),
          ],
        ),
        AgentStep(
          assistantText: 'read',
          modelCalls: 2,
          modelMs: 3000,
          results: [
            _r(
              ToolType.readFile,
              'No such file: lib/game/levels.dart',
              path: 'lib/game/levels.dart',
              ok: false,
            ),
            _r(
              ToolType.readFile,
              'x' * 500,
              path: './lib/game/water_grid.dart',
            ),
            _r(ToolType.grep, 'lib/game/game_screen.dart:35: fromLevel'),
          ],
        ),
        AgentStep(
          assistantText: 'fix',
          modelCalls: 1,
          modelMs: 2000,
          results: [
            _r(
              ToolType.editFile,
              'Edited lib/game/game_screen.dart',
              path: 'lib/game/game_screen.dart',
            ),
          ],
        ),
        AgentStep(
          assistantText: 'check',
          modelCalls: 1,
          modelMs: 500,
          results: [
            _r(ToolType.verify, 'VERIFY_OK'),
            _r(ToolType.done, 'fixed'),
          ],
        ),
      ];
      final result = AgentRunResult(
        steps: steps,
        completed: true,
        iterations: 4,
        summary: 'fixed',
        promptTokens: 9000,
        completionTokens: 800,
        modelMs: 6500,
        modelTurns: 5,
      );
      final row = eval.agentRunRow(
        label: 'F7-eval/T1/B/1',
        task: 'T1',
        arm: eval.EvalArm.b,
        sample: 1,
        project: 'rete7',
        root: '/tmp/f7-eval/T1-B-1',
        planMode: false,
        result: result,
        calls: const [
          eval.CallRecord(promptTokens: 4000, completionTokens: 100, ms: 1000),
          eval.CallRecord(promptTokens: 4300, completionTokens: 300, ms: 3000),
        ],
        rightFiles: const {'lib/game/water_grid.dart'},
        brief: 'CODE MAP (6 code files)\n- lib/main.dart',
        refused: const [
          {'command': r'echo $HOME', 'reason': 'names the home folder'},
        ],
        checklist: const {'verifyGreen': true},
        bodies: const [
          eval.ProxyRecord(
            label: 'F7-eval/T1/B/1',
            step: 1,
            method: 'POST',
            path: '/v1/chat/completions',
            file: 'F7-eval_T1_B_1-01.json',
            bytes: 12,
            fnv1a64: '0123456789abcdef',
          ),
        ],
        maxContextChars: 120000,
      );

      for (final key in eval.agentRowFields) {
        expect(row.containsKey(key), isTrue, reason: key);
      }
      expect(jsonDecode(jsonEncode(row)), row, reason: 'plain JSON');
      expect(row['arm'], 'B');
      expect(row['modelTurns'], 5);
      expect(row['modelMs'], 6500);
      expect(row['completionTokens'], 800);
      expect(row['firstTurnPromptTokens'], 4000);
      expect(row['orientation'], {
        'mapCalls': 1,
        'readCalls': 2,
        'readChars': 500,
        'searchCalls': 1,
        'listDirCalls': 1,
        'modelTurns': 5,
        'modelMs': 6500,
      });
      final tools = row['tools'] as Map;
      expect(tools['read_file'], {
        'calls': 2,
        'chars': 'No such file: lib/game/levels.dart'.length + 500,
      });
      expect((tools['code_map'] as Map)['calls'], 1);
      expect((tools['grep'] as Map)['calls'], 1);
      expect((tools['list_dir'] as Map)['calls'], 1);
      final step1 = steps.first.results.fold(0, (n, r) => n + r.output.length);
      expect(row['firstMove'], {
        'tools': ['code_map', 'list_dir'],
        'chars': step1,
      });
      expect(row['firstRight'], {
        'turns': 3,
        'chars': step1 + 'No such file: lib/game/levels.dart'.length,
      });
      expect(row['stepsToFirstWrite'], 3);
      expect(row['openingBulkReadChars'], 500);
      expect(row['turnsToVerifyGreen'], 5);
      expect(row['notFoundOnSeenPaths'], ['lib/game/levels.dart']);
      expect(row['refusedCommands'], hasLength(1));
      expect(row['codeMap'], {
        'calls': 1,
        'chars': (steps.first.results.first.output).length,
        'repeats': 0,
        'overQuota': 0,
      });
      expect(row['pass'], isTrue);
      expect((row['bodies'] as List).single['fnv1a64'], '0123456789abcdef');
    });

    test('an identical code_map answer executed twice is a repeat; the '
        'memo line is not', () {
      const view = 'code_map lib/game:\nlib/game/ — 2 code files.';
      final row = eval.agentRunRow(
        label: 'F7-eval/T2/B/1',
        task: 'T2',
        arm: eval.EvalArm.b,
        sample: 1,
        project: 'lumenbistro',
        root: '/tmp/f7-eval/T2-B-1',
        planMode: true,
        result: AgentRunResult(
          steps: [
            AgentStep(
              assistantText: '',
              results: [
                _r(ToolType.codeMap, view, path: 'lib/game'),
                _r(
                  ToolType.codeMap,
                  'code_map lib/game: unchanged since your earlier '
                  'code_map lib/game, still above.',
                  path: 'lib/game',
                ),
                _r(ToolType.codeMap, view, path: 'lib/game'),
                _r(ToolType.codeMap, 'x' * 2401, path: 'lib'),
              ],
            ),
          ],
          completed: false,
          iterations: 1,
        ),
        calls: const [],
        rightFiles: const {},
        brief: null,
        refused: const [],
        checklist: const {'namesColors': false},
        bodies: const [],
        maxContextChars: 120000,
      );
      final map = row['codeMap'] as Map;
      expect(map['calls'], 4);
      expect(map['repeats'], 1);
      expect(map['overQuota'], 1);
      expect(row['pass'], isFalse);
      expect(row['mode'], 'plan');
    });

    test('the row says why the run ended; a run the model or its transport '
        'cut short is invalid, one the time cap stopped is a sample', () {
      Map<String, Object?> rowOf(
        SegmentEndReason end,
        List<eval.CallRecord> calls,
      ) => eval.agentRunRow(
        label: 'F7-eval/T3/C/1',
        task: 'T3',
        arm: eval.EvalArm.c,
        sample: 1,
        project: 'bp',
        root: '/tmp/f7-eval/T3-C-1',
        planMode: true,
        result: AgentRunResult(
          steps: const [],
          completed: end == SegmentEndReason.done,
          iterations: 1,
          modelTurns: calls.length,
          endReason: end,
          transportKind: end == SegmentEndReason.transport
              ? TransportKind.other
              : null,
          httpStatus: end == SegmentEndReason.transport ? 500 : null,
        ),
        calls: calls,
        rightFiles: const {},
        brief: null,
        refused: const [],
        checklist: const {'namesClearCart': false},
        bodies: const [],
        maxContextChars: 120000,
      );
      const ok = eval.CallRecord(promptTokens: 10, completionTokens: 10, ms: 9);
      const http500 = eval.CallRecord(
        ms: 2,
        error: 'AgentTransportError(other, HTTP 500 injected failure)',
      );
      const capped = eval.CallRecord(
        ms: 900000,
        error: "Instance of 'AgentRunCancelled'",
      );

      // The 2026-10-13 dry run: the second call answered HTTP 500 and the
      // runner ended the run normally, with endReason transport.
      final cut = rowOf(SegmentEndReason.transport, const [ok, http500]);
      expect(cut['endReason'], 'transport');
      expect(cut['invalid'], 'transport');
      expect(jsonDecode(jsonEncode(cut)), cut, reason: 'plain JSON');
      // A failed call is enough, whatever the runner made of it.
      expect(
        rowOf(SegmentEndReason.done, const [http500, ok])['invalid'],
        'transport',
      );
      // The run's own time cap is a measured outcome, not a failure.
      final timedOut = rowOf(SegmentEndReason.cancelled, const [ok, capped]);
      expect(timedOut['endReason'], 'cancelled');
      expect(timedOut.containsKey('invalid'), isFalse);
      // …but only the call it cut: an earlier failure is still one.
      expect(
        rowOf(SegmentEndReason.cancelled, const [http500, capped])['invalid'],
        'transport',
      );
      final fine = rowOf(SegmentEndReason.done, const [ok, ok]);
      expect(fine['endReason'], 'done');
      expect(fine.containsKey('invalid'), isFalse);
    });
  });

  group('the plan checklists', () {
    test('T2 names colors.dart and where dynamicAccent comes from, and '
        'adds no parallel theme', () {
      final exists = {'lib/core/constants/colors.dart', 'lib/core/app.dart'};
      final good = eval.checklistFor(
        'T2',
        const eval.PlanOutput(
          text:
              '1. Cambia brandPrimary in lib/core/constants/colors.dart.\n'
              '2. dynamicAccent prende il valore in lib/core/app.dart.',
          changes: ['lib/core/constants/colors.dart'],
        ),
        exists: exists.contains,
      );
      expect(good.values.every((v) => v), isTrue, reason: '$good');
      final parallel = eval.checklistFor(
        'T2',
        const eval.PlanOutput(
          text:
              'Creo lib/core/theme/purple_theme.dart con colors.dart e '
              'app.dart invariati.',
          changes: [],
        ),
        exists: exists.contains,
      );
      expect(parallel['noParallelTheme'], isFalse);
      final myApp = eval.checklistFor(
        'T2',
        const eval.PlanOutput(text: 'colors.dart e my_app.dart', changes: []),
        exists: exists.contains,
      );
      expect(myApp['namesAccentSource'], isFalse);
    });

    test('T3 and T4', () {
      expect(
        eval.checklistFor(
          'T3',
          const eval.PlanOutput(
            text:
                'clearCart in cart_repository.dart non viene chiamato da '
                'checkout_screen.dart.',
            changes: [],
          ),
          exists: (_) => true,
        ),
        {'namesCartRepository': true, 'namesCheckoutPoint': true},
      );
      expect(
        eval.checklistFor(
          'T4',
          const eval.PlanOutput(
            text:
                'La funzione supabase/functions/notify-order-status-change/'
                'index.ts non manda il token.',
            changes: [],
          ),
          exists: (_) => true,
        ),
        {'namesNotificationSource': true},
      );
    });
  });

  group('the criteria, per switch (§9)', () {
    Map<String, Object?> row(
      String task,
      String arm, {
      required num turns,
      required num ms,
      num tokens = 1000,
      bool pass = true,
      String project = 'p',
      num? toGreen,
      num? bulk,
      num? toWrite,
      num? firstTurn,
      int mapCalls = 0,
    }) => {
      'task': task,
      'arm': arm,
      'project': project,
      'modelTurns': turns,
      'modelMs': ms,
      'completionTokens': tokens,
      'pass': pass,
      'turnsToVerifyGreen': toGreen,
      'openingBulkReadChars': bulk,
      'stepsToFirstWrite': toWrite,
      'firstTurnPromptTokens': firstTurn,
      'codeMap': {
        'calls': mapCalls,
        'chars': mapCalls * 900,
        'repeats': 0,
        'overQuota': 0,
      },
      'notFoundOnSeenPaths': const <String>[],
    };

    /// Three samples of [task]/[arm], around [turns] and [ms].
    List<Map<String, Object?>> three(
      String task,
      String arm, {
      required num turns,
      required num ms,
      num spread = 1,
      String project = 'p',
      int mapCalls = 0,
      num? firstTurn,
    }) => [
      for (final d in [-spread, 0, spread])
        row(
          task,
          arm,
          turns: turns + d,
          ms: ms + d * 1000,
          tokens: 1000 + d * 10,
          project: project,
          mapCalls: mapCalls,
          firstTurn: firstTurn,
        ),
    ];

    test('the median and the range of a spread', () {
      final s = eval.Spread([5, 1, 3, 9]);
      expect(s.median, 4);
      expect(s.min, 1);
      expect(s.max, 9);
      expect(eval.Spread([2, 7, 3]).median, 3);
    });

    test('atMost: pass, fail and within the range', () {
      final a = eval.Spread([10, 11, 12]);
      expect(eval.atMost(eval.Spread([6, 7, 8]), a), eval.Verdict.pass);
      expect(eval.atMost(eval.Spread([12, 13, 14]), a), eval.Verdict.fail);
      // A lower median, but a range that holds A's whole range: the user
      // decides.
      expect(eval.atMost(eval.Spread([2, 9, 20]), a), eval.Verdict.withinRange);
      // The same numbers: «≤» holds, the medians do not differ.
      expect(eval.atMost(a, a), eval.Verdict.pass);
      // 0.85 × A is 8.5–10.2 (median 9.35): 8–11 holds it.
      expect(
        eval.atMost(eval.Spread([8, 9, 11]), a, factor: 0.85),
        eval.Verdict.withinRange,
      );
      expect(
        eval.atMost(eval.Spread([7, 8, 8.4]), a, factor: 0.85),
        eval.Verdict.pass,
      );
    });

    test('brief: on when C ≤ A on T2 and T3 and B ≤ A on T1', () {
      final rows = [
        ...three('T2', 'A', turns: 10, ms: 60000),
        ...three('T2', 'C', turns: 7, ms: 40000),
        ...three('T3', 'A', turns: 9, ms: 50000),
        ...three('T3', 'C', turns: 6, ms: 30000),
        ...three('T1', 'A', turns: 12, ms: 90000),
        ...three('T1', 'B', turns: 9, ms: 70000),
      ];
      expect(eval.judgeSwitches(rows)['brief']!.verdict, eval.Verdict.pass);

      final worse = [
        ...rows.where((r) => !(r['task'] == 'T2' && r['arm'] == 'C')),
        ...three('T2', 'C', turns: 7, ms: 80000),
      ];
      expect(eval.judgeSwitches(worse)['brief']!.verdict, eval.Verdict.fail);

      final checklistDrop = [
        for (final r in rows)
          r['task'] == 'T3' && r['arm'] == 'C' ? {...r, 'pass': false} : r,
      ];
      expect(
        eval.judgeSwitches(checklistDrop)['brief']!.verdict,
        eval.Verdict.fail,
      );

      final noT1 = rows.where((r) => r['task'] != 'T1').toList();
      expect(
        eval.judgeSwitches(noT1)['brief']!.verdict,
        eval.Verdict.incomplete,
      );
    });

    test('tool: B ≤ 0.85 × C; a guard that breaks keeps it off', () {
      final rows = [
        ...three('T2', 'C', turns: 10, ms: 60000),
        ...three('T2', 'B', turns: 7, ms: 40000, mapCalls: 2),
        ...three('T3', 'C', turns: 10, ms: 60000, project: 'bp'),
        ...three(
          'T3',
          'B',
          turns: 7,
          ms: 40000,
          project: 'bp',
          mapCalls: 1,
          firstTurn: 4000,
        ),
        ...three(
          'T3',
          'A',
          turns: 10,
          ms: 60000,
          project: 'bp',
          firstTurn: 4300,
        ),
        ...three('T1', 'A', turns: 12, ms: 90000, firstTurn: 5000),
        ...three('T1', 'B', turns: 10, ms: 80000, mapCalls: 1, firstTurn: 5200),
        ...three(
          'T4',
          'A',
          turns: 9,
          ms: 50000,
          project: 'bp',
          firstTurn: 4300,
        ),
        ...three(
          'T4',
          'B',
          turns: 8,
          ms: 45000,
          project: 'bp',
          mapCalls: 1,
          firstTurn: 4000,
        ),
      ];
      expect(eval.judgeSwitches(rows)['tool']!.verdict, eval.Verdict.pass);

      final fiveCalls = [
        for (final (i, r) in rows.indexed)
          i == 3
              ? {
                  ...r,
                  'codeMap': {...r['codeMap'] as Map, 'calls': 5},
                }
              : r,
      ];
      final report = eval.judgeSwitches(fiveCalls)['tool']!;
      expect(report.verdict, eval.Verdict.fail);
      expect(report.lines.join('\n'), contains('guard'));

      // F7-AGT-05: B' has the tool too, with its larger API file views;
      // its guards keep `tool` off just as B's do (§9: «per ogni braccio
      // con tool»).
      final withPrime = [...rows, ...three('T1', "B'", turns: 9, ms: 70000)];
      expect(eval.judgeSwitches(withPrime)['tool']!.verdict, eval.Verdict.pass);
      final primeOver = [
        ...rows,
        for (final r in three('T1', "B'", turns: 9, ms: 70000))
          {
            ...r,
            'codeMap': {...r['codeMap'] as Map, 'chars': 6400},
          },
      ];
      final primeReport = eval.judgeSwitches(primeOver)['tool']!;
      expect(primeReport.verdict, eval.Verdict.fail);
      expect(primeReport.lines.join('\n'), contains("T1/B'"));

      // B only 10% below C on T2: not the 15% the switch needs.
      final shy = [
        ...rows.where((r) => !(r['task'] == 'T2' && r['arm'] == 'B')),
        ...three('T2', 'B', turns: 9.5, ms: 54000, spread: 0.2, mapCalls: 1),
      ];
      expect(eval.judgeSwitches(shy)['tool']!.verdict, eval.Verdict.fail);
    });

    test('api: fewer model seconds on T1, or fewer turns to a green verify; '
        'and a lighter opening on T1b', () {
      List<Map<String, Object?>> t1(String arm, num ms, num toGreen) => [
        for (final d in [-1, 1])
          row(
            'T1',
            arm,
            turns: 10,
            ms: ms + d * 500,
            toGreen: toGreen + d * 0.5,
          ),
      ];
      List<Map<String, Object?>> t1b(String arm, num bulk, num toWrite) => [
        for (final d in [-1, 1])
          row(
            'T1b',
            arm,
            turns: 8,
            ms: 50000,
            bulk: bulk + d * 100,
            toWrite: toWrite,
          ),
      ];
      final rows = [
        ...t1('B', 80000, 8),
        ...t1("B'", 60000, 8),
        ...t1b('A', 24000, 4),
        ...t1b("B'", 9000, 3),
      ];
      expect(eval.judgeSwitches(rows)['api']!.verdict, eval.Verdict.pass);

      // Same seconds, but a green verify two turns earlier: still on.
      final viaTurns = [
        ...t1('B', 80000, 8),
        ...t1("B'", 80000, 6),
        ...t1b('A', 24000, 4),
        ...t1b("B'", 9000, 3),
      ];
      expect(eval.judgeSwitches(viaTurns)['api']!.verdict, eval.Verdict.pass);

      // T1b opens with 80% of A's reads: off.
      final heavy = [
        ...t1('B', 80000, 8),
        ...t1("B'", 60000, 8),
        ...t1b('A', 24000, 4),
        ...t1b("B'", 19200, 3),
      ];
      expect(eval.judgeSwitches(heavy)['api']!.verdict, eval.Verdict.fail);
    });

    test('plannerMap: the team rate, invented paths, real names', () {
      Map<String, Object?> plan(
        String arm,
        int n, {
        required bool team,
        int invented = 0,
        bool real = true,
      }) => {
        'task': 'P',
        'arm': arm,
        'prompt': n,
        'mode': team ? 'team' : 'single',
        // 3 team plans × 3 = 9 subtasks: one invented path is 1 in 9.
        'subtasks': team ? 3 : 0,
        'inventedBefore': invented,
        'namesRealPath': real,
      };
      final rows = [
        for (var n = 1; n <= 4; n++) plan('without', n, team: n <= 2),
        for (var n = 1; n <= 4; n++)
          plan('with', n, team: n <= 3, invented: n == 1 ? 1 : 0),
      ];
      expect(
        eval.judgeSwitches(rows)['plannerMap']!.verdict,
        eval.Verdict.pass,
      );
      final inventing = [
        for (final r in rows)
          r['arm'] == 'with' ? {...r, 'inventedBefore': 1} : r,
      ];
      expect(
        eval.judgeSwitches(inventing)['plannerMap']!.verdict,
        eval.Verdict.fail,
      );
      final allTeam = [
        for (final r in rows)
          r['arm'] == 'with' ? {...r, 'mode': 'team', 'subtasks': 2} : r,
      ];
      expect(
        eval.judgeSwitches(allTeam)['plannerMap']!.verdict,
        eval.Verdict.fail,
      );
    });
  });

  group('copies', () {
    test('cp -a without build/ and .dart_tool/, links kept; never twice, '
        'never outside the temp', () async {
      final original = _temp('f7_copy_original');
      _write(original, 'lib/a.dart', 'a');
      _write(original, '.git/HEAD', 'ref: refs/heads/main');
      _write(original, 'build/big.bin', 'x');
      _write(original, '.dart_tool/package_config.json', '{}');
      Link(p.join(original.path, 'lib', 'link.dart')).createSync('a.dart');
      final out = _temp('f7_copy_out');
      final copy = p.join(out.path, 'T2-A-1', 'lumenbistro');

      await eval.copyProject(original.path, copy);

      expect(File(p.join(copy, 'lib/a.dart')).readAsStringSync(), 'a');
      expect(File(p.join(copy, '.git/HEAD')).existsSync(), isTrue);
      expect(Link(p.join(copy, 'lib/link.dart')).targetSync(), 'a.dart');
      expect(Directory(p.join(copy, 'build')).existsSync(), isFalse);
      expect(Directory(p.join(copy, '.dart_tool')).existsSync(), isFalse);
      await expectLater(
        eval.copyProject(original.path, copy),
        throwsA(isA<eval.EvalStop>()),
      );
      await expectLater(
        eval.copyProject(original.path, '$home/sviluppo/copia'),
        throwsA(isA<eval.EvalStop>()),
      );

      await expectLater(
        eval.removeCopy(original.path, out: out.path),
        throwsA(isA<eval.EvalStop>()),
        reason: 'only what lies under the measure\'s folder',
      );
      expect(original.existsSync(), isTrue);
      await eval.removeCopy(p.dirname(copy), out: out.path);
      expect(Directory(p.dirname(copy)).existsSync(), isFalse);
    });
  });

  group('what a run and a planner call leave', () {
    test('a plan: its summary, its last reply and its simulated changes', () {
      final plan = eval.PlanOutput.of(
        AgentRunResult(
          steps: [
            AgentStep(
              assistantText: 'guardo',
              results: [
                _r(
                  ToolType.writeFile,
                  'PLAN: would write lib/core/constants/colors.dart',
                  path: 'lib/core/constants/colors.dart',
                ),
              ],
            ),
            AgentStep(
              assistantText: '1. cambia colors.dart',
              results: [
                _r(
                  ToolType.editFile,
                  'PLAN: would edit lib/core/app.dart',
                  path: 'lib/core/app.dart',
                ),
                _r(ToolType.done, 'ok'),
              ],
            ),
          ],
          completed: true,
          iterations: 2,
          summary: 'Piano: viola.',
        ),
      );
      expect(plan.text, 'Piano: viola.\n1. cambia colors.dart');
      expect(plan.changes, [
        'lib/core/constants/colors.dart',
        'lib/core/app.dart',
      ]);
    });

    test('each model call is recorded, a failed one too', () async {
      final calls = <eval.CallRecord>[];
      var fail = false;
      Future<AgentChatReply> chat(
        List<AgentTurn> turns, {
        CancellationSignal? signal,
      }) async {
        if (fail) throw StateError('engine down');
        return const AgentChatReply(
          'ok',
          promptTokens: 1200,
          completionTokens: 30,
        );
      }

      final recorded = eval.recordCalls(chat, calls);
      expect((await recorded(const [AgentTurn('user', 'x')])).text, 'ok');
      fail = true;
      await expectLater(
        recorded(const [AgentTurn('user', 'x')]),
        throwsStateError,
      );
      expect(calls.map((c) => (c.promptTokens, c.completionTokens)), [
        (1200, 30),
        (null, null),
      ]);
      expect(calls.last.toJson()['error'], contains('engine down'));
      expect(calls.first.toJson().containsKey('error'), isFalse);
    });

    test('a planner call: invented paths before and after the marking, '
        'and whether it names a real one', () async {
      final project = _temp('f7_planner');
      _write(project, 'lib/a.dart', '');
      _write(project, 'lib/b/c.dart', '');
      final source = await ScannerCodeGraphAccess().read(project.path);
      final plan = TeamPlan([
        TeamSubtask(
          title: 'uno',
          prompt:
              'Edit lib/a.dart and lib/x/inventato.dart '
              '${TeamPlanner.notFoundMark}',
          agentId: 'ai_assistant',
        ),
        TeamSubtask(
          title: 'due',
          prompt: 'Test lib/y/altro.dart',
          agentId: 'ai_assistant',
        ),
      ]);
      final row = eval.plannerRow(
        label: 'F7-eval/P/with/1',
        arm: 'with',
        project: 'bp',
        prompt: 1,
        plan: plan,
        source: source,
        calls: const [eval.CallRecord(ms: 5)],
        bodies: const [],
      );
      expect(row['mode'], 'team');
      expect(row['subtasks'], 2);
      expect(row['inventedBefore'], 2);
      expect(row['inventedAfter'], 1, reason: 'lib/y/altro.dart unmarked');
      expect(row['namesRealPath'], isTrue);

      final folder = eval.plannerRow(
        label: 'F7-eval/P/without/1',
        arm: 'without',
        project: 'bp',
        prompt: 1,
        plan: TeamPlan([
          TeamSubtask(
            title: 'uno',
            prompt: 'Work in lib/b/',
            agentId: 'ai_assistant',
          ),
          TeamSubtask(title: 'due', prompt: 'Test it', agentId: 'x'),
        ]),
        source: source,
        calls: const [],
        bodies: const [],
      );
      expect(folder['namesRealPath'], isTrue, reason: 'a real folder');
      expect(folder['inventedBefore'], 0);
    });

    test('rows read back from rows.jsonl, and the report on them', () {
      final out = _temp('f7_rows');
      final file = File(p.join(out.path, 'rows.jsonl'))
        ..writeAsStringSync(
          '${jsonEncode({'session': '1'})}\n'
          '\n'
          '[1, 2]\n'
          '${jsonEncode({'task': 'T2', 'arm': 'A', 'modelTurns': 4, 'modelMs': 1000, 'completionTokens': 50, 'pass': true})}\n',
        );
      final rows = eval.readRows(file);
      expect(rows, hasLength(2));
      final text = eval.renderReport(eval.judgeSwitches(rows), rows);
      expect(text, contains('T2/A: modelTurns 4 (4–4, n=1)'));
      expect(text, contains('brief: incomplete'));
      expect(eval.readRows(File(p.join(out.path, 'none.jsonl'))), isEmpty);
    });
  });

  // What the chat sends when «continua» takes up a stopped task whose run
  // it no longer holds (after a restart, ce25638f): the task's request
  // again, after the memory it rebuilt — that request and the run's
  // digest. The bare word never reaches the model as the task.
  test('T1b continues as the chat does: the digest of the first turn, then '
      'its request again, not the word «continua»', () {
    final first = AgentRunResult(
      steps: [
        AgentStep(
          assistantText: '',
          results: [
            _r(
              ToolType.readFile,
              'class WaterGrid {}',
              path: 'lib/game/water_grid.dart',
            ),
            _r(
              ToolType.editFile,
              'Edited lib/game/game_screen.dart',
              path: 'lib/game/game_screen.dart',
            ),
          ],
        ),
      ],
      completed: false,
      iterations: 4,
    );
    final digest = AiChatController.historyDigestOf(first);
    expect(
      digest,
      'Stopped after 4 steps, unfinished.\n'
      'Wrote: lib/game/game_screen.dart\n'
      'Read: lib/game/water_grid.dart',
    );
    expect(isContinueRequest(eval.t1bSaid), isTrue);
    final next = eval.t1bContinuation('The last command …', digest);
    expect(
      [for (final t in next.history) (t.role, t.content)],
      [('user', 'The last command …'), ('assistant', digest)],
    );
    expect(next.request, 'The last command …');
  });

  group('the decisive measure (n = 5)', () {
    test('every arm sets every switch itself: what ships does not leak into '
        'the baseline', () {
      expect(
        {
          for (final a in eval.EvalArm.values)
            a.label: (
              a.features.brief,
              a.features.tool,
              a.features.api,
              a.features.plannerMap,
            ),
        },
        {
          'A': (false, false, false, true),
          'C': (true, false, false, true),
          'B': (true, true, false, true),
          "B'": (true, true, true, true),
        },
      );
    });

    test('five samples per arm on T1, T1b, T2, T3 and T4; one task can be '
        'set apart from the environment', () {
      expect(
        {for (final t in eval.evalTasks) t.id: eval.samplesFor(t, const {})},
        {'T1': 5, 'T1b': 5, 'T2': 5, 'T3': 5, 'T4': 5},
      );
      final t4 = eval.evalTasks.firstWhere((t) => t.id == 'T4');
      expect(eval.samplesFor(t4, const {'F7_SAMPLES_T4': '3'}), 3);
      final t1b = eval.evalTasks.firstWhere((t) => t.id == 'T1b');
      expect(eval.samplesFor(t1b, const {'F7_SAMPLES_T1B': '2'}), 2);
      for (final bad in ['0', '-1', 'x', '11']) {
        expect(
          () => eval.samplesFor(t4, {'F7_SAMPLES_T4': bad}),
          throwsA(isA<eval.EvalStop>()),
          reason: bad,
        );
      }
    });

    test('the sessions take each task once, each at most ~75 minutes of '
        'GPU on the 2026-10-13 timings', () {
      final planned = [for (final s in eval.planSessions) ...eval.tasksOf(s)]
        ..sort();
      expect(planned, ['T1', 'T1b', 'T2', 'T3', 'T4']);
      for (final s in eval.planSessions) {
        expect(
          eval.sessionGpuMinutes(s, const {}),
          lessThanOrEqualTo(75),
          reason: 'session $s',
        );
      }
      // T1 5 × (40 + 41 + 127) s, T2 5 × (152 + 169 + 149) s.
      expect(eval.sessionGpuMinutes('1', const {}), closeTo(56.5, 0.01));
      // T1b 5 × (40 + 127) s and its first turn (40 s), T3 5 × 309 s.
      expect(eval.sessionGpuMinutes('2', const {}), closeTo(40.33, 0.01));
      // T4 5 × (263 + 232) s; with three samples, 3 × 495 s.
      expect(eval.sessionGpuMinutes('3', const {}), closeTo(41.25, 0.01));
      expect(
        eval.sessionGpuMinutes('3', const {'F7_SAMPLES_T4': '3'}),
        closeTo(24.75, 0.01),
      );
      // A session can also be named by its tasks.
      expect(eval.tasksOf('T3,T1b'), ['T3', 'T1b']);
      expect(eval.tasksOf('P'), ['P']);
      for (final bad in ['', '4', 'T9', 'T1,,T2']) {
        expect(
          () => eval.tasksOf(bad),
          throwsA(isA<eval.EvalStop>()),
          reason: bad,
        );
      }
    });

    test('a rerun skips the samples whose row is written; a run the '
        'original changed under, or a stop, is not one', () {
      final rows = <Map<String, Object?>>[
        {'session': '1'},
        {
          'label': 'F7-eval/T2/A/1',
          'task': 'T2',
          'arm': 'A',
          'sample': 1,
          'modelTurns': 5,
        },
        {
          'label': 'F7-eval/T2/C/1',
          'task': 'T2',
          'arm': 'C',
          'sample': 1,
          'modelTurns': 5,
          'originalChanged': 'lib/a.dart',
        },
        {
          'label': 'F7-eval/P/with/1',
          'task': 'P',
          'arm': 'with',
          'mode': 'team',
        },
        {'stop': 'the model is busy', 'at': 'F7-eval/T2/B/1'},
        {'task': 'T1-precondition', 'verifyGreen': true},
      ];
      expect(eval.doneLabels(rows), {'F7-eval/T2/A/1', 'F7-eval/P/with/1'});
    });

    test('a run the model or its transport cut short is no sample: a rerun '
        'runs it again, and the criteria read the rerun, never it', () {
      // The row of the 2026-10-13 dry run (HTTP 500 on its second call):
      // fast and cheap on every primary, failing its checklist.
      final cut = <Map<String, Object?>>[
        {
          'label': 'F7-eval/T3/C/1',
          'task': 'T3',
          'arm': 'C',
          'sample': 1,
          'completed': false,
          'modelTurns': 2,
          'modelMs': 9,
          'completionTokens': 10,
          'pass': false,
          'endReason': 'transport',
          'invalid': 'transport',
        },
        {'stop': 'F7-eval/T3/C/1: the model failed', 'at': 'F7-eval/T3/C/1'},
      ];
      expect(eval.doneLabels(cut), isEmpty);
      expect(eval.measuredRows(cut).where((r) => r['label'] != null), isEmpty);
      expect(eval.whyNotSample(cut.first), contains('transport'));

      final rerun = [
        ...cut,
        {
          'label': 'F7-eval/T3/C/1',
          'task': 'T3',
          'arm': 'C',
          'sample': 1,
          'completed': true,
          'modelTurns': 9,
          'modelMs': 90000,
          'completionTokens': 1500,
          'pass': true,
          'endReason': 'done',
        },
      ];
      expect(eval.doneLabels(rerun), {'F7-eval/T3/C/1'});
      final measured = eval
          .measuredRows(rerun)
          .where((r) => r['label'] != null)
          .toList();
      expect(measured.single['modelTurns'], 9);
      expect(eval.whyNotSample(rerun.last), isNull);
      // The report says which rows it set aside, and why.
      expect(
        eval.renderReport(eval.judgeSwitches(rerun), rerun),
        allOf(
          contains('T3/C: modelTurns 9 (9–9, n=1)'),
          contains('F7-eval/T3/C/1'),
          contains('not samples'),
        ),
      );
    });

    Map<String, Object?> sample(
      String task,
      String arm,
      int n, {
      required num turns,
      required num ms,
      String? label,
      bool changed = false,
    }) => {
      'label': ?label,
      'task': task,
      'arm': arm,
      'sample': n,
      'modelTurns': turns,
      'modelMs': ms,
      'completionTokens': 1000,
      'pass': true,
      'originalChanged': ?(changed ? 'lib/a.dart' : null),
    };

    test('the criteria read each sample once, never a run the original '
        'changed under', () {
      final rows = [
        for (var n = 1; n <= 5; n++)
          sample('T2', 'A', n, turns: 10, ms: 60000, label: 'F7-eval/T2/A/$n'),
        // A second row for a sample (a hand-made rerun): the first stays.
        sample('T2', 'A', 3, turns: 1, ms: 1, label: 'F7-eval/T2/A/3'),
        sample(
          'T2',
          'A',
          6,
          turns: 1,
          ms: 1,
          label: 'F7-eval/T2/A/6',
          changed: true,
        ),
      ];
      final measured = eval.measuredRows(rows);
      expect(measured, hasLength(5));
      expect(measured.map((r) => r['modelTurns']).toSet(), {10});
      expect(
        eval.renderReport(eval.judgeSwitches(rows), rows),
        contains('T2/A: modelTurns 10 (10–10, n=5)'),
      );
    });

    test('the criteria on five samples per arm: median and range, and a '
        'range that holds the other is the user\'s call', () {
      List<Map<String, Object?>> five(
        String task,
        String arm,
        List<num> turns, {
        num msPerTurn = 10000,
      }) => [
        for (final (i, t) in turns.indexed)
          sample(task, arm, i + 1, turns: t, ms: t * msPerTurn),
      ];
      final rows = [
        ...five('T2', 'A', [8, 9, 10, 11, 12]),
        ...five('T2', 'C', [6, 7, 7, 8, 9]),
        ...five('T3', 'A', [8, 9, 10, 11, 12]),
        // A lower median, but 2–20 holds A's 8–12.
        ...five('T3', 'C', [2, 7, 8, 9, 20]),
        ...five('T1', 'A', [5, 5, 6, 6, 7]),
        ...five('T1', 'B', [4, 5, 5, 6, 6]),
      ];
      final brief = eval.judgeSwitches(rows)['brief']!;
      expect(
        brief.lines,
        contains('T2 modelTurns: C 7 (6–9, n=5) ≤ A 10 (8–12, n=5) → pass'),
      );
      expect(
        brief.lines,
        contains(
          'T3 modelTurns: C 8 (2–20, n=5) ≤ A 10 (8–12, n=5) → withinRange',
        ),
      );
      expect(brief.verdict, eval.Verdict.withinRange);
    });

    test('T1b is cut where its first turn stops with work left: right '
        'after its first write, else just before it', () {
      expect(eval.t1bCuts(steps: 5, firstWrite: 3, completed: true), [3, 2]);
      expect(eval.t1bCuts(steps: 5, firstWrite: 1, completed: true), [1]);
      // No write: before its last step, or all of it if it stopped there.
      expect(eval.t1bCuts(steps: 3, firstWrite: null, completed: true), [2]);
      expect(eval.t1bCuts(steps: 12, firstWrite: null, completed: false), [12]);
      expect(
        eval.t1bCuts(steps: 1, firstWrite: null, completed: true),
        isEmpty,
      );
    });

    test('a recorded first turn played again with a step limit stops there '
        'as a run does, with the digest the chat keeps', () async {
      final copy = _temp('f7_replay');
      _write(copy, 'a.txt', 'alpha\n');
      _write(copy, 'b.txt', 'beta\n');
      AgentChatReply call(String json) => AgentChatReply('```tool\n$json\n```');
      final replies = [
        call('{"tool": "read_file", "path": "a.txt"}'),
        AgentChatReply(
          '',
          toolCalls: const [
            AgentToolCall(tool: ToolType.readFile, path: 'b.txt'),
          ],
        ),
        call('{"tool": "done", "summary": "read both"}'),
      ];
      final ollama = OllamaService(baseUrl: 'http://127.0.0.1:9', model: 'm');
      final cut = await eval.replayRun(
        ollama: ollama,
        copy: copy.path,
        request: 'read them',
        replies: replies,
        steps: 2,
      );
      expect(cut.steps, hasLength(2));
      expect(cut.completed, isFalse);
      expect(cut.endReason, SegmentEndReason.stepLimit);
      expect(
        AiChatController.historyDigestOf(cut),
        'Stopped after 2 steps, unfinished.\nRead: a.txt, b.txt',
      );
      expect(
        eval.sameMoves(cut.steps, cut.steps),
        isTrue,
        reason: 'a run is its own replay',
      );
      final whole = await eval.replayRun(
        ollama: ollama,
        copy: copy.path,
        request: 'read them',
        replies: replies,
        steps: 12,
      );
      expect(whole.completed, isTrue);
      expect(eval.sameMoves(cut.steps, whole.steps.take(2)), isTrue);
      expect(eval.sameMoves(cut.steps, whole.steps), isFalse);

      // Past the recording, the replay stops the measure: never a model.
      await expectLater(
        eval.replayRun(
          ollama: ollama,
          copy: copy.path,
          request: 'read them',
          replies: replies.take(1).toList(),
          steps: 3,
        ),
        throwsA(isA<eval.EvalStop>()),
      );
    });

    test('each reply a run gets is kept, in order, for its replay', () async {
      final kept = <AgentChatReply>[];
      var n = 0;
      Future<AgentChatReply> chat(
        List<AgentTurn> turns, {
        CancellationSignal? signal,
      }) async => AgentChatReply('r${++n}', completionTokens: n);
      final captured = eval.captureReplies(chat, kept);
      await captured(const [AgentTurn('user', 'x')]);
      await captured(const [AgentTurn('user', 'y')]);
      expect(kept.map((r) => (r.text, r.completionTokens)), [
        ('r1', 1),
        ('r2', 2),
      ]);
    });

    group('fidelity: a request carries what production sends for its arm', () {
      Map<String, Object?> body(
        eval.EvalArm arm, {
        String? system,
        double temperature = 0.7,
        List<String>? tools,
      }) => {
        'model': 'qwen3.8-27b',
        'temperature': temperature,
        'messages': [
          {
            'role': 'system',
            'content':
                system ??
                (arm.features.brief
                    ? 'You are BrainiacPlus…'
                          '${arm.features.tool ? '\n{"tool": "code_map", "path": "lib/feature"}' : ''}'
                          '\nPROJECT CONTEXT:\nProject: p\nCODE MAP (6 code files)\n'
                    : 'You are BrainiacPlus…\nPROJECT CONTEXT:\nProject: p\n'
                          '- lib/main.dart'),
          },
          {'role': 'user', 'content': 'task'},
        ],
        'tools': [
          for (final name in tools ?? eval.catalogueOf(arm))
            {
              'type': 'function',
              'function': {'name': name},
            },
        ],
      };

      test('each arm as it should be', () {
        for (final arm in eval.EvalArm.values) {
          expect(
            eval.fidelityProblems(body(arm), arm),
            isEmpty,
            reason: arm.label,
          );
        }
        expect(eval.catalogueOf(eval.EvalArm.b), contains('code_map'));
        expect(eval.catalogueOf(eval.EvalArm.c), isNot(contains('code_map')));
      });

      test('a catalogue, a map, a code_map example or a temperature that '
          'production would not send', () {
        final a = eval.EvalArm.a;
        final b = eval.EvalArm.b;
        expect(eval.fidelityProblems(body(a, tools: eval.catalogueOf(b)), a), [
          contains('catalogue'),
        ]);
        expect(
          eval.fidelityProblems(
            body(a, system: 'x\nPROJECT CONTEXT:\nCODE MAP (6 code files)'),
            a,
          ),
          [contains('map')],
        );
        expect(
          eval.fidelityProblems(
            body(b, system: 'x\nPROJECT CONTEXT:\n- lib/main.dart'),
            b,
          ),
          hasLength(2),
          reason: 'no map, no code_map example',
        );
        // A map that came late is production's own fallback, not a fault.
        expect(
          eval.fidelityProblems(
            body(
              eval.EvalArm.c,
              system:
                  'x\nPROJECT CONTEXT:\n(code map not ready at start)\n'
                  '- lib/main.dart',
            ),
            eval.EvalArm.c,
          ),
          isEmpty,
        );
        expect(eval.fidelityProblems(body(a, temperature: 0.2), a), [
          contains('temperature'),
        ]);
      });

      test('every request of a run, not only its first: native tools lost '
          'half-way show', () {
        final b = eval.EvalArm.b;
        expect(
          eval.runFidelityProblems([body(b), body(b), body(b)], b),
          isEmpty,
        );
        // The 2026-10-13 dry run: a 400 on a later request, and the client
        // went on without `tools` (it remembers that for the process).
        final noTools = body(b)..remove('tools');
        expect(eval.runFidelityProblems([body(b), body(b), noTools], b), [
          allOf(startsWith('request 3: '), contains('catalogue')),
        ]);
        expect(
          eval.runFidelityProblems([body(b), body(b, temperature: 0.2)], b),
          [allOf(startsWith('request 2: '), contains('temperature'))],
        );
        // The first request is read whole, as before.
        expect(eval.runFidelityProblems([body(b, tools: const [])], b), [
          allOf(startsWith('request 1: '), contains('catalogue')),
        ]);
        // The client learned that the model rejects tools.
        expect(eval.runFidelityProblems([body(b)], b, nativeTools: false), [
          contains('native tools'),
        ]);
        expect(eval.runFidelityProblems(const [], b), ['no request recorded']);
        expect(eval.runFidelityProblems([body(b), null], b), [
          'request 2: unreadable',
        ]);
      });
    });

    test('a run that does not send what production sends is no sample: '
        'a rerun runs it again once the cause is fixed', () {
      final bad = <String, Object?>{
        'label': 'F7-eval/T3/B/1',
        'task': 'T3',
        'arm': 'B',
        'sample': 1,
        'modelTurns': 3,
        'modelMs': 30,
        'completionTokens': 30,
        'pass': true,
        'endReason': 'done',
        'fidelity': ['request 1: catalogue: sent [], production [read_file]'],
      };
      final good = {...bad, 'fidelity': <String>[]};
      expect(eval.doneLabels([bad]), isEmpty);
      expect(eval.measuredRows([bad]), isEmpty);
      expect(eval.whyNotSample(bad), contains('catalogue'));
      expect(eval.doneLabels([bad, good]), {'F7-eval/T3/B/1'});
      expect(eval.measuredRows([bad, good]).single['fidelity'], isEmpty);
      // A row from before the check (no fidelity) is still a sample.
      expect(eval.whyNotSample(Map.of(good)..remove('fidelity')), isNull);
    });
  });
}
