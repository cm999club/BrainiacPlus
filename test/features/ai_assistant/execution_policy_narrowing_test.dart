import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

/// A project subagent narrows the run's mandate and never widens it
/// (docs/superpowers/specs/2026-10-20-project-subagents-design.md).
const _project = '/home/u/rete7';

AgentToolCall _write(String path) =>
    AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x');

void main() {
  final run = ExecutionPolicy.forProject(_project, attended: false);

  group('narrowedTo — folders', () {
    test('writes land only in the subagent\'s folders', () {
      final sub = run.narrowedTo(writePaths: ['$_project/lib/game']);
      expect(
        sub
            .check(_write('lib/game/ball.dart'), workspaceRoot: _project)
            .allowed,
        isTrue,
      );
      final outside = sub.check(
        _write('lib/ui/hud.dart'),
        workspaceRoot: _project,
      );
      expect(outside.allowed, isFalse);
      expect(outside.reason, contains('fuori dal perimetro'));
    });

    test('a folder outside the run\'s perimeter is dropped, never added', () {
      final sub = run.narrowedTo(writePaths: ['/etc', '/home/u/rete7-other']);
      expect(sub.allowedPaths, isEmpty);
      final d = sub.check(_write('/etc/hosts'), workspaceRoot: _project);
      expect(d.allowed, isFalse);
      // Nor inside the project: none of its folders survived.
      expect(
        sub.check(_write('lib/a.dart'), workspaceRoot: _project).allowed,
        isFalse,
      );
    });

    test('a relative folder is dropped: it would resolve against the cwd', () {
      final sub = run.narrowedTo(writePaths: ['lib/game']);
      expect(sub.allowedPaths, isEmpty);
    });

    test('a folder that climbs out with .. is dropped', () {
      final sub = run.narrowedTo(writePaths: ['$_project/lib/../../elsewhere']);
      expect(sub.allowedPaths, isEmpty);
    });

    test('null keeps the run\'s folders', () {
      expect(run.narrowedTo().allowedPaths, run.allowedPaths);
    });

    test('forbidden paths, capabilities and duties stay', () {
      final withQa = ExecutionPolicy.forProject(
        _project,
        attended: false,
        requiredQa: const ['flutter test'],
      );
      final sub = withQa.narrowedTo(writePaths: [_project], tools: const {});
      expect(sub.forbiddenPaths, withQa.forbiddenPaths);
      expect(sub.allowedCapabilities, withQa.allowedCapabilities);
      expect(sub.requiredQa, withQa.requiredQa);
      expect(sub.noOp, withQa.noOp);
      // secrets/ stays forbidden even with the whole project as its folder.
      expect(
        sub
            .check(_write('secrets/chiave.pem'), workspaceRoot: _project)
            .allowed,
        isFalse,
      );
    });
  });

  group('narrowedTo — tools', () {
    test('a tool outside the subagent\'s list is refused, by name', () {
      final sub = run.narrowedTo(
        tools: const {ToolType.readFile, ToolType.writeFile},
      );
      final d = sub.check(
        const AgentToolCall(tool: ToolType.run, command: 'ls'),
        workspaceRoot: _project,
      );
      expect(d.allowed, isFalse);
      expect(d.reason, contains('«run»'));
      expect(d.reason, contains('read_file'));
      expect(
        sub
            .check(
              const AgentToolCall(tool: ToolType.readFile, path: 'a'),
              workspaceRoot: _project,
            )
            .allowed,
        isTrue,
      );
    });

    test('done is always there, even with no tools at all', () {
      final sub = run.narrowedTo(tools: const {});
      expect(
        sub
            .check(
              const AgentToolCall(tool: ToolType.done, summary: 'ok'),
              workspaceRoot: _project,
            )
            .allowed,
        isTrue,
      );
    });

    test('listing a tool never grants a capability the run lacks', () {
      // The background run is unattended: no package, no schedule.
      final sub = run.narrowedTo(
        tools: const {ToolType.package, ToolType.schedule},
      );
      expect(
        sub
            .check(
              const AgentToolCall(tool: ToolType.schedule),
              workspaceRoot: _project,
            )
            .allowed,
        isFalse,
      );
      expect(
        sub
            .check(
              const AgentToolCall(tool: ToolType.package),
              workspaceRoot: _project,
            )
            .allowed,
        isFalse,
      );
    });

    test('narrowing twice intersects: a second list cannot add back', () {
      final once = run.narrowedTo(tools: const {ToolType.readFile});
      final twice = once.narrowedTo(
        tools: const {ToolType.readFile, ToolType.run},
      );
      expect(twice.allowedTools, {ToolType.readFile});
    });

    test('folders narrowing twice cannot widen either', () {
      final once = run.narrowedTo(writePaths: ['$_project/lib/game']);
      final twice = once.narrowedTo(writePaths: [_project]);
      expect(twice.allowedPaths, isEmpty);
    });

    test('a run with no list allows every tool its capabilities allow', () {
      expect(run.allowedTools, isNull);
      expect(
        run
            .check(
              const AgentToolCall(tool: ToolType.run, command: 'ls'),
              workspaceRoot: _project,
            )
            .allowed,
        isTrue,
      );
    });
  });

  group('.brainiac/agents is the person\'s', () {
    test('no run writes a subagent file, with a reason of its own', () {
      final d = run.check(
        _write('.brainiac/agents/gameplay.md'),
        workspaceRoot: _project,
      );
      expect(d.allowed, isFalse);
      expect(d.reason, contains('Sottoagenti'));
      expect(d.reason, isNot(contains('propose_update')));
    });

    test('it is in the subtrees nothing else is handed either', () {
      expect(
        ExecutionPolicy.alwaysForbidden,
        contains(ExecutionPolicy.agentsPath),
      );
      expect(ExecutionPolicy.agentsPath, '.brainiac/agents');
    });
  });

  group('tool names', () {
    test('nameOf is the inverse of typeFromName for every tool', () {
      for (final t in ToolType.values) {
        if (t == ToolType.unknown || t == ToolType.mcp) continue;
        expect(
          AgentToolCall.typeFromName(AgentToolCall.nameOf(t)),
          t,
          reason: '$t',
        );
      }
      expect(AgentToolCall.nameOf(ToolType.mcp), 'mcp');
    });
  });

  group('the executor enforces it', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('bp-narrow'));
    tearDown(() => workspace.deleteSync(recursive: true));

    AgentToolExecutor executor(ExecutionPolicy policy) => AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async => ProcessRunResult.ok('ran $cmd'),
      lockedFiles: const {},
      policy: policy,
    );

    test(
      'a write outside the subagent\'s folder never reaches the disk',
      () async {
        final ex = executor(
          ExecutionPolicy.forProject(
            workspace.path,
            attended: false,
          ).narrowedTo(writePaths: ['${workspace.path}/lib/game']),
        );
        final ok = await ex.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'lib/game/ball.dart',
            content: '// ball',
          ),
        );
        final refused = await ex.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'lib/ui/hud.dart',
            content: '// hud',
          ),
        );
        expect(ok.ok, isTrue);
        expect(refused.ok, isFalse);
        expect(File('${workspace.path}/lib/ui/hud.dart').existsSync(), isFalse);
        expect(ex.policyRefusals, hasLength(1));
      },
    );

    test('a command from a subagent without run is not executed', () async {
      final ex = executor(
        ExecutionPolicy.forProject(
          workspace.path,
          attended: false,
        ).narrowedTo(tools: const {ToolType.readFile}),
      );
      final r = await ex.execute(
        const AgentToolCall(tool: ToolType.run, command: 'touch x'),
      );
      expect(r.ok, isFalse);
      expect(r.output, contains('Rifiutato dal perimetro'));
      expect(ex.executedCommands, isEmpty);
    });
  });
}
