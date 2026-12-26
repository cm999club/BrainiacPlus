import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('manifest'));
  tearDown(() => project.deleteSync(recursive: true));

  ProjectManifest fastapi() => ProjectManifest.fromPlan(
    planRecipe(
      recipeById('api.fastapi')!,
      slug: 'note',
      root: '/x',
      port: 5101,
    ),
  );

  group('ProjectManifest', () {
    test('a snapshot of the recipe, port filled, survives a round trip', () {
      final m = fastapi();
      expect(m.recipe, 'api.fastapi');
      expect(m.kind, ProjectKind.python);
      expect(m.shape, RunShape.server);
      expect(m.run, 'uv run fastapi dev main.py --host 127.0.0.1 --port 5101');
      expect(m.open, 'http://127.0.0.1:5101/docs');
      m.save(project.path);
      final back = ProjectManifest.load(project.path)!;
      expect(back.toJson(), m.toJson());
    });

    test('a broken, foreign or future file is ignored, not half-read', () {
      final f = ProjectManifest.fileFor(project.path)
        ..createSync(recursive: true);
      for (final text in [
        '{x',
        '[]',
        '{"schema":2,"type":"api","recipe":"r","kind":"python"}',
        '{"schema":1,"type":"api","recipe":"r","kind":"cobol"}',
      ]) {
        f.writeAsStringSync(text);
        expect(ProjectManifest.load(project.path), isNull, reason: text);
      }
    });

    test('copyWith reaches every field, and clear flags say «none»', () {
      final m = fastapi().copyWith(postgresPort: 5433);
      final c = m.copyWith(
        type: 'web',
        recipe: 'web.vite-react',
        kind: ProjectKind.node,
        shape: RunShape.oneShot,
        port: 5199,
        targets: const ['android', 'web'],
        run: 'npm run dev',
        build: 'npm run build',
        test: 'npm test',
        verify: 'npm run lint',
        clean: 'rm -rf dist',
        open: 'http://127.0.0.1:5199/',
        onboarded: true,
        outcome: 'web-app',
      );
      expect(c.toJson(), {
        'schema': 1,
        'type': 'web',
        'recipe': 'web.vite-react',
        'kind': 'node',
        'shape': 'oneShot',
        'port': 5199,
        'targets': ['android', 'web'],
        'run': 'npm run dev',
        'build': 'npm run build',
        'test': 'npm test',
        'verify': 'npm run lint',
        'clean': 'rm -rf dist',
        'open': 'http://127.0.0.1:5199/',
        'onboarded': true,
        'postgresPort': 5433,
        'outcome': 'web-app',
      });
      c.save(project.path);
      expect(ProjectManifest.load(project.path)!.toJson(), c.toJson());

      // Left out means kept; a clear flag means none.
      expect(m.copyWith().toJson(), m.toJson());
      final none = m.copyWith(
        clearPort: true,
        clearRun: true,
        clearBuild: true,
        clearTest: true,
        clearVerify: true,
        clearClean: true,
        clearOpen: true,
        clearPostgresPort: true,
      );
      expect(none.port, isNull);
      expect(none.run, isNull);
      expect(none.build, isNull);
      expect(none.test, isNull);
      expect(none.verify, isNull);
      expect(none.clean, isNull);
      expect(none.open, isNull);
      expect(none.postgresPort, isNull);
      expect(none.toJson().containsKey('postgresPort'), isFalse);
      none.save(project.path);
      expect(ProjectManifest.load(project.path)!.toJson(), none.toJson());
    });

    test('only loopback http can be opened', () {
      expect(isLoopbackUrl('http://127.0.0.1:5101/docs'), isTrue);
      expect(isLoopbackUrl('http://localhost:3000'), isTrue);
      expect(isLoopbackUrl('https://127.0.0.1'), isFalse);
      expect(isLoopbackUrl('http://evil.example'), isFalse);
      expect(isLoopbackUrl('http://user@127.0.0.1'), isFalse);
      expect(isLoopbackUrl('file:///etc/passwd'), isFalse);
    });
  });

  group('ProjectRunner reads the manifest', () {
    test('run, build, test come from it, run is exec\'d', () {
      fastapi().save(project.path);
      expect(
        ProjectRunner.commandFor(project.path),
        contains('&& exec uv run fastapi dev main.py --host 127.0.0.1'),
      );
      expect(ProjectRunner.canRun(project.path), isTrue);
      expect(ProjectRunner.testCommandFor(project.path), contains('pytest'));
    });

    test('a command changed in the manifest is the one «Avvia» uses at once, '
        'with no cache to forget', () {
      final m = fastapi();
      m.save(project.path);
      expect(ProjectRunner.commandFor(project.path), contains('uv run'));
      expect(
        ProjectRunner.serverUrlFor(project.path),
        'http://127.0.0.1:5101/docs',
      );

      m
          .copyWith(
            port: 5150,
            run: 'python3 -m http.server 5150 --bind 127.0.0.1',
            test: 'pytest -x',
            clearBuild: true,
            open: 'http://127.0.0.1:5150/',
          )
          .save(project.path);
      expect(
        ProjectRunner.commandFor(project.path),
        contains('&& exec python3 -m http.server 5150'),
      );
      expect(ProjectRunner.testCommandFor(project.path), contains('pytest -x'));
      expect(
        ProjectRunner.serverUrlFor(project.path),
        'http://127.0.0.1:5150/',
      );

      // A command emptied in the panel is «not available», not the kind's.
      m.copyWith(clearRun: true).save(project.path);
      expect(ProjectRunner.canRun(project.path), isFalse);
    });

    test('a dangerous command in the manifest is never offered', () {
      const ProjectManifest(
        type: 'other',
        recipe: 'x',
        kind: ProjectKind.generic,
        run: 'rm -rf ~/',
        clean: 'rm -rf /',
      ).save(project.path);
      expect(ProjectRunner.canRun(project.path), isFalse);
      expect(
        ProjectRunner.canClean(project.path, ProjectKind.generic),
        isFalse,
      );
      expect(ProjectRunner.blockedReason('rm -rf ~/'), isNotNull);
    });

    test('no manifest: the kind\'s defaults, as before', () {
      File('${project.path}/go.mod').writeAsStringSync('module x\n');
      File('${project.path}/main.go').writeAsStringSync('package main\n');
      expect(ProjectRunner.testCommandFor(project.path), contains('go test'));
    });
  });

  test('the agent\'s verify runs the manifest\'s check', () async {
    fastapi().save(project.path);
    File('${project.path}/pyproject.toml').writeAsStringSync('[project]\n');
    String? ran;
    final executor = AgentToolExecutor(
      workspaceRoot: project.path,
      runCommand: (cmd) async {
        ran = cmd;
        return const ProcessRunResult.ok('ok');
      },
      lockedFiles: const {},
    );
    final r = await executor.verify(const AgentToolCall(tool: ToolType.verify));
    expect(ran, contains('uv run ruff check && uv run pytest -q'));
    expect(r.ok, isTrue);
  });

  test('an agent may not rewrite the manifest', () {
    final policy = ExecutionPolicy.forProject(project.path, attended: true);
    final d = policy.check(
      AgentToolCall(
        tool: ToolType.writeFile,
        path: '.brainiac/project.json',
        content: '{}',
      ),
      workspaceRoot: project.path,
    );
    expect(d.allowed, isFalse);
    final ok = policy.check(
      AgentToolCall(
        tool: ToolType.writeFile,
        path: '.brainiac/memory.md',
        content: 'x',
      ),
      workspaceRoot: project.path,
    );
    expect(ok.allowed, isTrue);
  });

  group('the name people read', () {
    test('kept, and read again; none for a project made before', () {
      fastapi().copyWith(title: 'Caffè del mattino').save(project.path);
      expect(ProjectManifest.load(project.path)!.title, 'Caffè del mattino');
      fastapi().save(project.path);
      expect(ProjectManifest.load(project.path)!.title, isNull);
      expect(fastapi().toJson().containsKey('title'), isFalse);
    });

    test('one line, only what can be seen, never endless', () {
      expect(ProjectManifest.cleanTitle(null), isNull);
      expect(ProjectManifest.cleanTitle(' \n\t '), isNull);
      expect(ProjectManifest.cleanTitle('\u202E\u200B'), isNull);
      expect(
        ProjectManifest.cleanTitle('  Il\nmio \u202Ereel\u0007 '),
        'Il mio reel',
      );
      expect(ProjectManifest.cleanTitle('Caffè ☕ 早安'), 'Caffè ☕ 早安');
      // The joiner holds an emoji together.
      expect(ProjectManifest.cleanTitle('👨\u200D💻 bot'), '👨\u200D💻 bot');
      expect(
        ProjectManifest.cleanTitle('😀' * 200)!.runes.length,
        ProjectManifest.maxTitle,
      );
    });
  });
}
