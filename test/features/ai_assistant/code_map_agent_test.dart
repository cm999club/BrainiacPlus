import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:flutter_test/flutter_test.dart';

// F7 spec §3.1, §3.6–§3.7, §4.2, §4.5, §5 (commit 5): the agent can call
// code_map, behind switches that ship off. With CodeMapFeatures.shipped
// the catalogue and the prompts are today's, byte for byte.

/// Today's list_dir description: what the model reads without code_map.
const _todaysListDir =
    'List the files and folders in a workspace folder. Call this to find '
    'your way around a project before reading files — instead of running '
    'ls through run.';

/// Today's catalogue, in the order the model sees it.
const _todaysNames = [
  'read_file',
  'list_dir',
  'grep',
  'edit_file',
  'write_file',
  'run',
  'search',
  'fetch',
  'status',
  'verify',
  'remember',
  'propose_update',
  'schedule',
  'projects',
  'package',
  'apps',
  'ask',
  'skill',
  'done',
];

/// The sandbox has no project to review a proposal: no `propose_update`.
final _sandboxNames = [
  for (final n in _todaysNames)
    if (n != 'propose_update') n,
];

String _golden(String name) =>
    File('test/fixtures/agent_prompts/$name.txt').readAsStringSync();

const _projectContext = 'PROJECT CONTEXT SENTINEL\nProject: rete7\n';
const _verifyHint = 'flutter analyze + flutter test';

List<String> _names(List<Map<String, dynamic>> tools) => [
  for (final t in tools) (t['function'] as Map)['name'] as String,
];

Map<String, dynamic> _named(List<Map<String, dynamic>> tools, String name) =>
    tools.firstWhere((t) => (t['function'] as Map)['name'] == name);

SourceGraph _graph(String root) => SourceGraph.build(
  root: root,
  files: const [
    'lib/main.dart',
    'lib/game/home_screen.dart',
    'lib/game/levels.dart',
  ],
  packageName: 'rete7',
  readDart: (f) => switch (f) {
    'lib/main.dart' => "import 'game/home_screen.dart';",
    'lib/game/home_screen.dart' => "import 'levels.dart';",
    _ => '',
  },
);

SourceGraph _brainiac() => SourceGraph.fromJson(
  jsonDecode(
        File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
      )
      as Map<String, Object?>,
);

class _Access implements CodeGraphAccess {
  _Access(this.graph);
  final SourceGraph graph;
  var reads = 0;

  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) async {
    reads++;
    return graph;
  }

  @override
  Iterable<RunTouch> runsWithin(String root) => const [];

  @override
  void Function() hold(String root) => () {};
}

/// [_Access] that counts the scan's holds and their releases.
class _HoldingAccess extends _Access {
  _HoldingAccess(super.graph);

  var holds = 0;
  var releases = 0;

  @override
  void Function() hold(String root) {
    holds++;
    return () => releases++;
  }
}

/// [SourceChanges] that counts the listeners still listening.
class _CountedChanges extends SourceChanges {
  var live = 0;

  @override
  void Function() listen(void Function(SourceChange change) listener) {
    live++;
    final stop = super.listen(listener);
    return () {
      live--;
      stop();
    };
  }
}

/// A [CodeMapTool] that keeps the sessions it opens.
class _KeptSessions extends CodeMapTool {
  _KeptSessions({required super.root, required super.access, super.changes})
    : super(maxContextChars: 120000);

  final sessions = <CodeMapSession>[];

  @override
  CodeMapSession session({String? briefShown}) {
    final s = super.session(briefShown: briefShown);
    sessions.add(s);
    return s;
  }
}

/// An executor that counts its runs' beginnings and ends.
class _CountingExecutor extends AgentToolExecutor {
  _CountingExecutor({required super.workspaceRoot, super.codeMap})
    : super(runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'));

  var begun = 0;
  var ended = 0;
  final briefs = <String?>[];

  @override
  void beginRun({String? briefShown}) {
    begun++;
    briefs.add(briefShown);
    super.beginRun(briefShown: briefShown);
  }

  @override
  void endRun() {
    ended++;
    super.endRun();
  }
}

String _call(String tool, [Map<String, Object?> args = const {}]) =>
    '```tool\n${jsonEncode({'tool': tool, ...args})}\n```';

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('code_map'));
  tearDown(() => workspace.deleteSync(recursive: true));

  CodeMapTool tool({SourceGraph? graph, int budget = 120000}) => CodeMapTool(
    root: workspace.path,
    access: _Access(graph ?? _graph(workspace.path)),
    maxContextChars: budget,
  );

  group('the switches (§4.5)', () {
    test('shipped turns on only what the §9 measure passed: the planner '
        'map', () {
      // verdicts.json, 2026-10-13: plannerMap pass; brief and tool fail;
      // api incomplete (T1b had nothing to continue). Spec §15.7.
      const s = CodeMapFeatures.shipped;
      expect([s.brief, s.tool, s.api], everyElement(isFalse));
      expect(s.plannerMap, isTrue);
    });

    test('tool without brief is refused', () {
      // Not const: a const one would not even compile.
      // ignore: prefer_const_constructors
      expect(() => CodeMapFeatures(tool: true), throwsAssertionError);
      expect(const CodeMapFeatures(brief: true, tool: true).tool, isTrue);
    });
  });

  group('the catalogue (§3.1)', () {
    test('code_map resolves, and its schema fits 520 characters', () {
      expect(AgentToolCall.typeFromName('code_map'), ToolType.codeMap);
      final schema = _named(AgentToolSchemas.all, 'code_map');
      expect(jsonEncode(schema).length, lessThanOrEqualTo(520));
      final fn = schema['function'] as Map;
      final params = fn['parameters'] as Map;
      expect(params['required'], isEmpty);
      expect((params['properties'] as Map).keys, ['path']);
      final description = fn['description'] as String;
      for (final pushy in ['FIRST', 'before you change', 'public API']) {
        expect(description, isNot(contains(pushy)));
      }
    });

    test('forRun(shipped) is today\'s catalogue, byte for byte', () {
      for (final sandbox in [false, true]) {
        final shipped = AgentToolSchemas.forRun(
          CodeMapFeatures.shipped,
          sandbox: sandbox,
        );
        expect(_names(shipped), sandbox ? _sandboxNames : _todaysNames);
        for (final t in shipped) {
          final name = (t['function'] as Map)['name'];
          if (name == 'list_dir') {
            expect((t['function'] as Map)['description'], _todaysListDir);
          } else {
            expect(
              jsonEncode(t),
              jsonEncode(_named(AgentToolSchemas.all, name as String)),
            );
          }
        }
        expect(jsonEncode(shipped), isNot(contains('code_map')));
      }
    });

    test('in the sandbox the tool is never offered', () {
      final tools = AgentToolSchemas.forRun(
        const CodeMapFeatures(brief: true, tool: true),
        sandbox: true,
      );
      expect(_names(tools), _sandboxNames);
      expect(
        (_named(tools, 'list_dir')['function'] as Map)['description'],
        _todaysListDir,
      );
    });

    test('with the tool, code_map follows list_dir, which points at it', () {
      final tools = AgentToolSchemas.forRun(
        const CodeMapFeatures(brief: true, tool: true),
        sandbox: false,
      );
      final names = _names(tools);
      expect(names.indexOf('code_map'), names.indexOf('list_dir') + 1);
      expect(
        (_named(tools, 'list_dir')['function'] as Map)['description'],
        'Names and sizes of the files in one workspace folder — instead of '
        'running ls through run. For which files matter and how they '
        'connect, use code_map.',
      );
      // `all` ha anche `phone`, `github`, `browser`, `threads` e
      // `workspace3d`, che solo la chat chiede.
      expect([
        for (final n in _names(AgentToolSchemas.all))
          if (!const {
            'phone',
            'github',
            'browser',
            'threads',
            'workspace3d',
            'whatsapp',
            'instagram',
            'seo',
            'computer',
            'generate',
            'images',
          }.contains(n))
            n,
      ], names);
    });
  });

  group('perimeter (§5)', () {
    const call = AgentToolCall(tool: ToolType.codeMap, path: 'lib');

    test('a retrieval, allowed attended or not, and read-only', () {
      expect(capabilityOf(ToolType.codeMap), CapabilityClass.retrieval);
      expect(
        ExecutionPolicy.readOnly().check(call, workspaceRoot: '/p').allowed,
        isTrue,
      );
      expect(
        ExecutionPolicy.forProject(
          '/p',
          attended: false,
        ).check(call, workspaceRoot: '/p').allowed,
        isTrue,
      );
      expect(isChangingTool(ToolType.codeMap), isFalse);
    });

    test('without a session: not available in this run', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (c) async => ProcessRunResult.ok(''),
      );
      final r = await executor.execute(call);
      expect(r.ok, isFalse);
      expect(r.output, 'code_map is not available in this run.');

      final withTool = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (c) async => ProcessRunResult.ok(''),
        codeMap: tool(),
      );
      expect((await withTool.execute(call)).output, contains('not available'));
      withTool.beginRun();
      expect((await withTool.execute(call)).ok, isTrue);
      withTool.endRun();
      expect((await withTool.execute(call)).output, contains('not available'));
    });

    // TQ-07: what the tool says went wrong reaches the step as a failure:
    // the chat shows ✗, the orientation does not count it as a lookup.
    test('a refused or missing path is a failed call', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (c) async => ProcessRunResult.ok(''),
        codeMap: tool(),
      )..beginRun();
      for (final path in ['../outside', 'lib/nothing.dart']) {
        final r = await executor.execute(
          AgentToolCall(tool: ToolType.codeMap, path: path),
        );
        expect(r.ok, isFalse, reason: r.output);
      }
      executor.endRun();
    });

    test('in Plan mode it answers live, never PLAN:', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (c) async => ProcessRunResult.ok(''),
        readOnly: true,
        codeMap: tool(),
      )..beginRun();
      final r = await executor.execute(
        const AgentToolCall(tool: ToolType.codeMap, path: 'lib/game'),
      );
      expect(r.ok, isTrue);
      expect(r.output, startsWith('code_map lib/game:'));
      expect(r.output, isNot(contains('PLAN:')));
      executor.endRun();
    });

    test(
      'a read between maps ends the streak; the step is the runner\'s',
      () async {
        File('${workspace.path}/lib/main.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('void main() {}\n');
        final executor = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok(''),
          codeMap: tool(),
        )..beginRun();
        Future<ToolResult> map(String path) =>
            executor.execute(AgentToolCall(tool: ToolType.codeMap, path: path));
        executor.beginStep(1);
        await map('lib');
        executor.beginStep(2);
        await map('lib/game');
        await executor.execute(
          const AgentToolCall(tool: ToolType.readFile, path: 'lib/main.dart'),
        );
        executor.beginStep(3);
        final third = await map('lib/main.dart');
        expect(third.output, isNot(contains('You have the map')));
        executor.beginStep(4);
        final again = await map('lib');
        expect(
          again.output,
          startsWith(
            'code_map lib: unchanged since your earlier code_map lib,',
          ),
        );
        executor.endRun();
      },
    );
  });

  group('in the runner', () {
    test('two equal code_map calls in one reply run once', () async {
      final access = _Access(_graph(workspace.path));
      final runner = AgenticRunner(
        chat: _script([
          '${_call('code_map', {'path': 'lib'})}\n'
              '${_call('code_map', {'path': 'lib'})}',
          _call('done', {'summary': 'ok'}),
        ]),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok(''),
          codeMap: CodeMapTool(
            root: workspace.path,
            access: access,
            maxContextChars: 120000,
          ),
        ),
        projectContext: 'Project: rete7\n',
      );
      final result = await runner.run('look');
      final first = result.steps.first.results;
      expect(first, hasLength(2));
      expect(first[0].output, startsWith('code_map lib:'));
      expect(first[1].output, startsWith('Not run again'));
      expect(access.reads, 1);
    });

    test('a code_map never dirties the QA gate', () async {
      final runner = AgenticRunner(
        chat: _script([
          _call('code_map', {'path': 'lib'}),
          'The map says lib/game holds the game.',
        ]),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok(''),
          codeMap: tool(),
        ),
        projectContext: 'Project: rete7\n',
      );
      final result = await runner.run('where is the game?');
      expect(result.completed, isTrue);
      expect(result.endReason, SegmentEndReason.answered);
      final tools = [
        for (final s in result.steps)
          for (final r in s.results) r.call.tool,
      ];
      expect(tools, [ToolType.codeMap], reason: 'no verify was run');
    });

    // TQ-02: every end lets the scan go and stops hearing changes. The
    // counts alone did not show it: a session left open kept its hold on
    // the scan and its SourceChanges listener, run after run.
    group('endRun at every end', () {
      Future<void> runWith(
        AgentChat then, {
        int maxIterations = 12,
        CancellationSignal? signal,
        bool throws = false,
      }) async {
        final access = _HoldingAccess(_graph(workspace.path));
        final changes = _CountedChanges();
        final map = _KeptSessions(
          root: workspace.path,
          access: access,
          changes: changes,
        );
        final executor = _CountingExecutor(
          workspaceRoot: workspace.path,
          codeMap: map,
        );
        var calls = 0;
        final runner = AgenticRunner(
          // The first reply maps lib/game: the session holds the scan.
          chat: (turns, {signal}) => ++calls == 1
              ? Future.value(
                  AgentChatReply(_call('code_map', {'path': 'lib/game'})),
                )
              : then(turns, signal: signal),
          executor: executor,
          maxIterations: maxIterations,
          projectContext: 'Project: rete7\n',
        );
        if (throws) {
          await expectLater(
            runner.run('go', signal: signal),
            throwsA(isA<StateError>()),
          );
        } else {
          await runner.run('go', signal: signal);
        }
        expect((executor.begun, executor.ended), (1, 1));
        expect(access.holds, 1, reason: 'the first code_map holds the scan');
        expect(access.releases, 1, reason: 'the end lets it go');
        expect(changes.live, 0, reason: 'no listener left behind');
        final after = await map.sessions.single.answer('lib');
        expect(after.ok, isFalse);
        expect(after.text, codeMapNotAvailableText);
      }

      test('done', () async {
        await runWith(
          _script([
            _call('done', {'summary': 'ok'}),
          ]),
        );
      });

      test('the step limit', () async {
        await runWith(
          _script(List.filled(3, _call('code_map', {'path': 'lib'}))),
          maxIterations: 2,
        );
      });

      test('an engine error', () async {
        await runWith(
          (turns, {signal}) async =>
              throw const AgentTransportError(TransportKind.backendDown),
        );
      });

      test('a cancel', () async {
        final signal = CancellationSignal();
        await runWith((turns, {signal}) async {
          throw const AgentRunCancelled();
        }, signal: signal);
      });

      test('an exception', () async {
        await runWith(
          (turns, {signal}) async => throw StateError('boom'),
          throws: true,
        );
      });
    });

    group('the map at the start of a new run (D14)', () {
      Future<String> systemOf(
        WidgetTester tester, {
        required Future<String?> Function() brief,
        CodeMapFeatures features = const CodeMapFeatures(brief: true),
        _CountingExecutor? executor,
      }) async {
        String? system;
        final runner = AgenticRunner(
          chat: (turns, {signal}) async {
            system = turns.first.content;
            return const AgentChatReply('ok');
          },
          executor:
              executor ?? _CountingExecutor(workspaceRoot: workspace.path),
          projectContext: 'Project: rete7\n',
          briefFallback: '- lib/main.dart\n',
          codeMapBrief: brief,
          features: features,
        );
        final done = runner.run('go');
        await tester.pump(const Duration(seconds: 3));
        await done;
        return system!;
      }

      testWidgets('a map within 2 s is in the system prompt', (tester) async {
        final executor = _CountingExecutor(workspaceRoot: workspace.path);
        final system = await systemOf(
          tester,
          executor: executor,
          brief: () => Future.delayed(
            const Duration(milliseconds: 100),
            () => 'CODE MAP (1 code file):\n- lib/main.dart',
          ),
        );
        expect(
          system,
          endsWith(
            'PROJECT CONTEXT:\nProject: rete7\n'
            'CODE MAP (1 code file):\n- lib/main.dart',
          ),
        );
        expect(system, isNot(contains('- lib/main.dart\n')));
        expect(executor.briefs.single, contains('CODE MAP'));
      });

      testWidgets('past 2 s, the list with the line that says so', (
        tester,
      ) async {
        final never = Completer<String?>();
        final system = await systemOf(tester, brief: () => never.future);
        expect(
          system,
          endsWith(
            'PROJECT CONTEXT:\nProject: rete7\n'
            '(code map not ready at start)\n- lib/main.dart\n',
          ),
        );
      });

      testWidgets('with brief off, the list as today, and no wait', (
        tester,
      ) async {
        var asked = 0;
        final system = await systemOf(
          tester,
          features: CodeMapFeatures.shipped,
          brief: () async {
            asked++;
            return 'CODE MAP';
          },
        );
        expect(asked, 0);
        expect(
          system,
          endsWith('PROJECT CONTEXT:\nProject: rete7\n- lib/main.dart\n'),
        );
      });

      test('a resume does not ask for the map again', () async {
        var asked = 0;
        final runner = AgenticRunner(
          chat: _script(List.filled(4, _call('code_map', {'path': 'lib'}))),
          executor: _CountingExecutor(
            workspaceRoot: workspace.path,
            codeMap: tool(),
          ),
          maxIterations: 1,
          projectContext: 'Project: rete7\n',
          codeMapBrief: () async {
            asked++;
            return 'CODE MAP (3 code files):\n- lib/main.dart';
          },
          features: const CodeMapFeatures(brief: true, tool: true),
        );
        final first = await runner.run('go');
        expect(asked, 1);
        expect(first.resume, isNotNull);
        await runner.run('go', resume: first.resume);
        expect(asked, 1);
      });
    });

    group('the project context is read per run', () {
      AgenticRunner build({
        required String? Function()? projectContextOf,
        String? projectContext,
        List<String>? systems,
        int maxIterations = 12,
      }) => AgenticRunner(
        chat: (turns, {signal}) async {
          systems?.add(turns.first.content);
          return AgentChatReply(
            systems == null ? _call('code_map', {'path': 'lib'}) : 'ok',
          );
        },
        executor: _CountingExecutor(
          workspaceRoot: workspace.path,
          codeMap: tool(),
        ),
        maxIterations: maxIterations,
        projectContext: projectContext,
        projectContextOf: projectContextOf,
      );

      test(
        'asked at the start of every new run, with what it says then',
        () async {
          var rules = 'regole uno';
          var asked = 0;
          final systems = <String>[];
          final runner = build(
            projectContextOf: () {
              asked++;
              return 'Project: rete7\n$rules\n';
            },
            systems: systems,
          );

          await runner.run('uno');
          rules = 'regole due';
          await runner.run('due');

          expect(asked, 2);
          expect(systems[0], contains('regole uno'));
          expect(systems[1], contains('regole due'));
          expect(systems[1], isNot(contains('regole uno')));
          expect(systems[1], contains('PROJECT CONTEXT:'));
        },
      );

      test(
        'a resume does not ask again: its transcript has the prompt',
        () async {
          var asked = 0;
          final runner = build(
            projectContextOf: () {
              asked++;
              return 'Project: rete7\n';
            },
            maxIterations: 1,
          );
          final first = await runner.run('go');
          expect(asked, 1);
          expect(first.resume, isNotNull);

          await runner.run('go', resume: first.resume);

          expect(asked, 1);
        },
      );

      test('alone it makes the run a project run', () async {
        final systems = <String>[];
        final runner = build(
          projectContextOf: () => 'Project: rete7\n',
          systems: systems,
        );
        await runner.run('go');
        expect(systems.single, contains('INSIDE an existing project'));
      });

      test(
        'a context that cannot be built falls back to the fixed one',
        () async {
          final systems = <String>[];
          final runner = build(
            projectContext: 'Project: rete7 (fisso)\n',
            projectContextOf: () => throw const FileSystemException('gone'),
            systems: systems,
          );
          await runner.run('go');
          expect(systems.single, contains('Project: rete7 (fisso)'));
        },
      );
    });

    group('the prompts (§4.2)', () {
      Future<String> systemOf({
        String? projectContext,
        bool planMode = false,
        CodeMapFeatures features = CodeMapFeatures.shipped,
        String? briefFallback,
      }) async {
        String? system;
        final runner = AgenticRunner(
          chat: (turns, {signal}) async {
            system = turns.first.content;
            return const AgentChatReply('ok');
          },
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (c) async => ProcessRunResult.ok(''),
          ),
          projectContext: projectContext,
          briefFallback: briefFallback,
          planMode: planMode,
          verifyHint: projectContext == null ? null : _verifyHint,
          features: features,
        );
        await runner.run('task');
        return system!;
      }

      test('shipped: today\'s four prompts, byte for byte', () async {
        expect(await systemOf(), _golden('sandbox'));
        expect(await systemOf(planMode: true), _golden('sandbox_plan'));
        expect(
          await systemOf(projectContext: _projectContext),
          _golden('project'),
        );
        expect(
          await systemOf(projectContext: _projectContext, planMode: true),
          _golden('project_plan'),
        );
      });

      test('a context split in two joins back into today\'s', () async {
        expect(
          await systemOf(
            projectContext: 'PROJECT CONTEXT SENTINEL\n',
            briefFallback: 'Project: rete7\n',
          ),
          _golden('project'),
        );
      });

      test('the sandbox never mentions code_map, switches on or off', () async {
        const on = CodeMapFeatures(brief: true, tool: true);
        expect(await systemOf(features: on), _golden('sandbox'));
        expect(
          await systemOf(features: on, planMode: true),
          _golden('sandbox_plan'),
        );
      });

      test(
        'with the tool in a project: the example and the Plan words',
        () async {
          const on = CodeMapFeatures(brief: true, tool: true);
          final agent = await systemOf(
            projectContext: _projectContext,
            features: on,
          );
          const example =
              '```tool\n{"tool": "code_map", "path": "lib/feature"}\n```\n';
          expect(agent, contains(example));
          final readEnd = agent.indexOf('"end_line": 180}\n```\n');
          expect(
            agent.indexOf(example),
            readEnd + '"end_line": 180}\n```\n'.length,
          );
          expect(
            agent.replaceFirst(example, ''),
            _golden('project'),
            reason: 'nothing else changes',
          );
          final plan = await systemOf(
            projectContext: _projectContext,
            features: on,
            planMode: true,
          );
          expect(
            plan,
            startsWith(
              'PLAN MODE — do NOT change anything. Investigate with read_file '
              "(and code_map when the map doesn't show where to look), then ",
            ),
          );
        },
      );
    });

    test(
      'at budget 24,000 a map next to three 8,000-character reads',
      () async {
        for (final name in ['a', 'b', 'c']) {
          File('${workspace.path}/lib/$name.dart').createSync(recursive: true);
          File('${workspace.path}/lib/$name.dart').writeAsStringSync(
            List.generate(
              260,
              (i) => '// $name line $i padded out a bit',
            ).join('\n'),
          );
        }
        final calls = <List<AgentTurn>>[];
        final runner = AgenticRunner(
          chat: (turns, {signal}) async {
            calls.add(List.of(turns));
            return AgentChatReply(
              calls.length == 1
                  ? [
                      _call('code_map', {
                        'path': 'lib/features/ai_assistant/services',
                      }),
                      for (final n in ['a', 'b', 'c'])
                        _call('read_file', {'path': 'lib/$n.dart'}),
                    ].join('\n')
                  : _call('done', {'summary': 'ok'}),
            );
          },
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (c) async => ProcessRunResult.ok(''),
            codeMap: tool(graph: _brainiac(), budget: 24000),
          ),
          maxContextChars: 24000,
          projectContext: 'Project: bp\n',
        );
        final result = await runner.run('look');
        final map = result.steps.first.results.first;
        expect(map.call.tool, ToolType.codeMap);
        expect(map.output.length, lessThanOrEqualTo(1400));
        final fed = calls[1].last.content;
        expect(fed, contains(map.output), reason: 'the map whole');
        expect(result.steps.first.partiallySeen, isNot(contains(0)));
      },
    );

    test('a map over its share is cut at a line end, with the mark', () async {
      for (var n = 0; n < 6; n++) {
        File('${workspace.path}/lib/r$n.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            List.generate(300, (i) => '// r$n line $i padded out').join('\n'),
          );
      }
      final calls = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          calls.add(List.of(turns));
          return AgentChatReply(
            calls.length == 1
                ? [
                    _call('code_map', {
                      'path': 'lib/features/ai_assistant/services',
                    }),
                    for (var n = 0; n < 6; n++)
                      _call('read_file', {'path': 'lib/r$n.dart'}),
                  ].join('\n')
                : _call('done', {'summary': 'ok'}),
          );
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok(''),
          codeMap: tool(graph: _brainiac()),
        ),
        maxContextChars: 24000,
        projectContext: 'Project: bp\n',
      );
      final result = await runner.run('look');
      final map = result.steps.first.results.first.output;
      expect(result.steps.first.partiallySeen, contains(0));
      final fed = calls[1].last.content;
      final start = fed.indexOf('[OK] code_map lib/features');
      final end = fed.indexOf('\n[OK]', start + 1);
      final shown = fed.substring(start + '[OK] '.length, end).split('\n');
      expect(
        shown.last,
        // The view is unknown here; the repeat alone is given whole
        // (F7-REV-C1), whatever the view.
        matches(RegExp(r'^…\[\d+ more lines?: repeat this code_map alone\]$')),
      );
      final original = map.split('\n');
      for (var i = 0; i < shown.length - 1; i++) {
        expect(shown[i], original[i], reason: 'whole lines only');
      }
    });

    // F7-REV-C1: the memo counted the map as delivered whole, and the
    // repeat was told «still above» about the lines the cut had dropped.
    test('a map the turn cut is given again, not pointed at', () async {
      for (var n = 0; n < 4; n++) {
        File('${workspace.path}/lib/r$n.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            List.generate(400, (i) => '// r$n line $i padded out').join('\n'),
          );
      }
      final calls = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          calls.add(List.of(turns));
          return AgentChatReply(switch (calls.length) {
            1 => [
              _call('code_map', {'path': 'lib'}),
              for (var n = 0; n < 4; n++)
                _call('read_file', {'path': 'lib/r$n.dart'}),
            ].join('\n'),
            2 => _call('code_map', {'path': 'lib'}),
            _ => _call('done', {'summary': 'ok'}),
          });
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok(''),
          codeMap: tool(graph: _brainiac(), budget: 24000),
        ),
        maxContextChars: 24000,
        projectContext: 'Project: bp\n',
      );
      final result = await runner.run('look');
      expect(result.steps.first.partiallySeen, contains(0), reason: 'cut');
      final again = result.steps[1].results.single;
      expect(again.output, startsWith('code_map lib:\n'));
      expect(again.output, isNot(contains('still above')));
      expect(calls[2].last.content, contains(again.output), reason: 'whole');
    });

    test('a step out of the context: the map is given again', () async {
      for (final n in ['a', 'b']) {
        File('${workspace.path}/lib/$n.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('x' * 5000);
      }
      Future<List<ToolResult>> mapsWith(int budget) async {
        final runner = AgenticRunner(
          chat: _script([
            _call('code_map', {'path': 'lib/game'}),
            _call('read_file', {'path': 'lib/a.dart'}),
            _call('read_file', {'path': 'lib/b.dart'}),
            _call('code_map', {'path': 'lib/game'}),
            _call('done', {'summary': 'ok'}),
          ]),
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (c) async => ProcessRunResult.ok(''),
            codeMap: tool(),
          ),
          maxContextChars: budget,
          projectContext: 'Project: rete7\n',
        );
        final result = await runner.run('look');
        return [
          for (final s in result.steps)
            for (final r in s.results)
              if (r.call.tool == ToolType.codeMap) r,
        ];
      }

      final roomy = await mapsWith(120000);
      expect(
        roomy.last.output,
        'code_map lib/game: unchanged since your earlier code_map lib/game, '
        'still above.',
      );
      final tight = await mapsWith(9000);
      expect(tight.last.output, startsWith('code_map lib/game:\nlib/game/'));
    });

    // F7-AGT-03: the pointer trusted the trim before the step, and the
    // reads in the same reply pushed the map out of the very request that
    // carried the pointer.
    test('a pointer only to a map the next request still holds', () async {
      for (final n in ['a', 'b', 'c']) {
        File('${workspace.path}/lib/$n.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            List.generate(
              140,
              (i) => '// $n line $i padded out to 40',
            ).join('\n'),
          );
      }
      final requests = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          requests.add(List.of(turns));
          return AgentChatReply(switch (requests.length) {
            1 => _call('code_map', {'path': 'lib/game'}),
            2 => _call('read_file', {'path': 'lib/a.dart'}),
            3 => _call('read_file', {'path': 'lib/b.dart'}),
            4 => [
              _call('code_map', {'path': 'lib/game'}),
              _call('read_file', {'path': 'lib/c.dart'}),
            ].join('\n'),
            _ => _call('done', {'summary': 'ok'}),
          });
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok(''),
          codeMap: tool(),
        ),
        maxContextChars: 13000,
        projectContext: 'Project: rete7\n',
      );
      final result = await runner.run('look');
      final repeat = result.steps[3].results.first;
      expect(repeat.call.tool, ToolType.codeMap);
      expect(repeat.output, startsWith('code_map lib/game:\nlib/game/'));
      for (final (k, request) in requests.indexed) {
        final text = request.map((t) => t.content).join('\n');
        if (!text.contains('still above')) continue;
        expect(
          text,
          contains('code_map lib/game:\nlib/game/'),
          reason: 'request ${k + 1} points at a map it does not hold',
        );
      }
    });

    // TQ-03: where the context restarts after a cut, step by step.
    group('the step the context restarts from', () {
      Future<
        ({List<List<AgentTurn>> requests, List<ToolResult> maps, String a3})
      >
      runAt(int budget) async {
        File('${workspace.path}/lib/a.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            List.generate(60, (i) => '// a line $i padded out').join('\n'),
          );
        final a3 = _call('code_map', {'path': 'lib/game'});
        final requests = <List<AgentTurn>>[];
        final runner = AgenticRunner(
          chat: (turns, {signal}) async {
            requests.add(List.of(turns));
            return AgentChatReply(switch (requests.length) {
              1 => _call('code_map', {'path': 'lib/game'}),
              2 => _call('read_file', {'path': 'lib/a.dart'}),
              3 => a3,
              _ => _call('done', {'summary': 'ok'}),
            });
          },
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (c) async => ProcessRunResult.ok(''),
            codeMap: tool(),
          ),
          maxContextChars: budget,
          projectContext: 'Project: rete7\n',
        );
        final result = await runner.run('look');
        return (
          requests: requests,
          maps: [
            for (final s in result.steps)
              for (final r in s.results)
                if (r.call.tool == ToolType.codeMap) r,
          ],
          a3: a3,
        );
      }

      /// The budgets at which the projected trim of step 3 (its results
      /// as large as a turn can be) keeps from step 2's reply on
      /// (`between`), or from step 1's results on (`inside`).
      Future<({int between, int inside})> budgets() async {
        final roomy = await runAt(1000000);
        // [system, task, A1, R1, A2, R2]: nothing trimmed at this budget.
        final third = roomy.requests[2];
        expect(third, hasLength(6));
        int len(int i) => third[i].content.length;
        // A results turn is at most a turn, cut with the trim's own mark.
        final worst = AgenticRunner.trimConversation(
          [
            const AgentTurn('system', 's'),
            const AgentTurn('user', 't'),
            AgentTurn('user', 'x' * 7000),
          ],
          20000,
          request: 1,
        ).last.content.length;
        final between = worst + roomy.a3.length + len(5) + len(4) + len(1);
        expect(between, lessThan(24000), reason: 'turnCap stays 6,000');
        return (between: between, inside: between + len(3));
      }

      test(
        'the cut falls between steps: step 1 is gone, the map again',
        () async {
          final at = await budgets();
          final run = await runAt(at.between);
          expect(run.maps, hasLength(2));
          expect(run.maps.last.output, startsWith('code_map lib/game:\nlib/'));
        },
      );

      test(
        'the cut falls inside step 1, its results kept: the pointer',
        () async {
          final at = await budgets();
          final run = await runAt(at.inside);
          expect(run.maps.last.output, contains('still above'));
          final fourth = run.requests[3].map((t) => t.content).join('\n');
          expect(fourth, contains('code_map lib/game:\nlib/game/'));
        },
      );
    });

    test('modelMs is the sum of the model calls, not the tools', () async {
      var now = DateTime.utc(2026, 10, 13);
      var call = 0;
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          now = now.add(const Duration(milliseconds: 1500));
          return AgentChatReply(
            ++call < 3
                ? _call('code_map', {'path': 'lib'})
                : _call('done', {'summary': 'ok'}),
          );
        },
        executor: _ClockedExecutor(
          workspaceRoot: workspace.path,
          codeMap: tool(),
          tick: () => now = now.add(const Duration(seconds: 7)),
        ),
        clock: () => now,
        projectContext: 'Project: rete7\n',
      );
      final result = await runner.run('go');
      expect(result.modelMs, 4500);
    });
  });

  group('where it shows', () {
    test('the chat step: «consulta la mappa» and the text fenced', () {
      const r = ToolResult(
        call: AgentToolCall(tool: ToolType.codeMap, path: 'lib/game'),
        ok: true,
        output:
            'code_map lib/game:\nlib/game/ — 5 code files.\n  lib/game/a.dart',
      );
      expect(
        toolResultMarkdown(r),
        '**✓ consulta la mappa** `lib/game` · 3 righe\n'
        '```\ncode_map lib/game:\nlib/game/ — 5 code files.\n'
        '  lib/game/a.dart\n```',
      );
      const overview = ToolResult(
        call: AgentToolCall(tool: ToolType.codeMap),
        ok: true,
        output: 'Map limit for this run reached: read_file what you need.',
      );
      expect(
        toolResultMarkdown(overview),
        startsWith('**✓ consulta la mappa** · Map limit'),
      );
    });

    test('AgentActivity keeps its map lookups across copies', () {
      final a = AgentActivity.start(DateTime(2026));
      expect(a.mapLookups, 0);
      expect(a.copyWith(mapLookups: 2).mapLookups, 2);
      expect(a.copyWith(mapLookups: 2).copyWith(stepCount: 1).mapLookups, 2);
    });

    // TQ-08: the chip «mappa ×N» (§7.2) reads what the chat counts in its
    // steps; only an answered map counts.
    test(
      'the chat\'s live activity counts the map lookups of its run',
      () async {
        final controller = AiChatController(
          _UpLlm(),
          AiOrchestratorService(
            registry: AgentRegistry(),
            guardrails: AiGuardrailsService(),
          ),
          AgentResponseParser(),
          agentRunner: AgenticRunner(
            chat: _script([
              '${_call('code_map', {'path': 'lib'})}\n'
                  '${_call('code_map', {'path': '../outside'})}',
              _call('done', {'summary': 'ok'}),
            ]),
            executor: AgentToolExecutor(
              workspaceRoot: workspace.path,
              runCommand: (c) async => ProcessRunResult.ok(''),
              codeMap: tool(),
            ),
            projectContext: 'Project: rete7\n',
          ),
          checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
        );
        addTearDown(controller.dispose);
        final seen = <int>[];
        controller.addListener((s) {
          if (s.activity case final a?) seen.add(a.mapLookups);
        });
        await controller.sendAgentTask('dove sta il gioco?');
        expect(seen, isNotEmpty);
        expect(seen.reduce((a, b) => a > b ? a : b), 1);
      },
    );

    test('a map, answered or failed, never enters the chat\'s digest', () {
      const refused = 'Refused: "../x" is outside the project.';
      const map = 'code_map lib:\nlib/ — 3 code files.';
      final digest = AiChatController.historyDigestOf(
        AgentRunResult(
          steps: [
            AgentStep(
              assistantText: '',
              results: const [
                ToolResult(
                  call: AgentToolCall(tool: ToolType.codeMap, path: 'lib'),
                  ok: true,
                  output: map,
                ),
                ToolResult(
                  call: AgentToolCall(tool: ToolType.codeMap, path: '../x'),
                  ok: false,
                  output: refused,
                ),
              ],
            ),
          ],
          completed: false,
          iterations: 1,
        ),
      );
      expect(digest, isNot(contains('Refused')));
      expect(digest, isNot(contains('code_map')));
      expect(digest, isNot(contains('3 code files')));
    });
  });
}

/// A client whose engine is always up, and never called: the runner has
/// its own scripted chat.
class _UpLlm extends OllamaService {
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<bool> isAvailable() async => true;
}

/// An executor whose every tool call takes 7 s of the fake clock.
class _ClockedExecutor extends AgentToolExecutor {
  _ClockedExecutor({
    required super.workspaceRoot,
    super.codeMap,
    required this.tick,
  }) : super(runCommand: (cmd) async => ProcessRunResult.ok(''));

  final void Function() tick;

  @override
  Future<ToolResult> execute(AgentToolCall call) {
    tick();
    return super.execute(call);
  }
}

/// Scripted replies in order; past the end, `done`.
AgentChat _script(List<String> replies) {
  var i = 0;
  return (turns, {signal}) async => AgentChatReply(
    i < replies.length ? replies[i++] : _call('done', {'summary': 'ok'}),
  );
}
