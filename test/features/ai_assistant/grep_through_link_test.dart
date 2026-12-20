import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

/// A grep hit reached through a project link is shown with the link's path,
/// the one `read_file` and `edit_file` open.
void main() {
  late Directory base;
  late Directory project;

  setUp(() {
    base = Directory.systemTemp.createTempSync('grep_link');
    project = Directory('${base.path}/home/proj')..createSync(recursive: true);
    File('${base.path}/home/common/lib/util.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('int needleCount() => 1;\n');
    Directory('${project.path}/packages').createSync();
    Link('${project.path}/packages/common').createSync('../../common');
    File('${project.path}/lib/real/a.py')
      ..createSync(recursive: true)
      ..writeAsStringSync('def needle(): pass\n');
    Link('${project.path}/alias').createSync('lib/real');
  });
  tearDown(() => base.deleteSync(recursive: true));

  AgentToolExecutor exec() => AgentToolExecutor(
    workspaceRoot: project.path,
    lockedFiles: const {},
    policy: ExecutionPolicy.forProject(project.path, attended: true),
    homeDir: () => '${base.path}/home',
    runCommand: (c) async => const ProcessRunResult.ok('ran'),
  );

  test('a link out of the project: the hit opens with read and edit', () async {
    final r = await exec().execute(
      const AgentToolCall(
        tool: ToolType.grep,
        path: 'packages/common',
        query: 'needle',
      ),
    );
    expect(r.output, startsWith('packages/common/lib/util.dart:1: '));
    expect(r.output, isNot(contains(base.path)));
    final read = await exec().execute(
      const AgentToolCall(
        tool: ToolType.readFile,
        path: 'packages/common/lib/util.dart',
      ),
    );
    expect(read.ok, isTrue, reason: read.output);
    final edit = await exec().execute(
      const AgentToolCall(
        tool: ToolType.editFile,
        path: 'packages/common/lib/util.dart',
        oldText: 'needleCount',
        newText: 'needleTotal',
      ),
    );
    expect(edit.ok, isTrue, reason: edit.output);
  });

  test('a link that stays inside the project shows the link path', () async {
    final r = await exec().execute(
      const AgentToolCall(tool: ToolType.grep, path: 'alias', query: 'needle'),
    );
    expect(r.output, startsWith('alias/a.py:1: '));
    final read = await exec().execute(
      const AgentToolCall(tool: ToolType.readFile, path: 'alias/a.py'),
    );
    expect(read.ok, isTrue, reason: read.output);
  });

  test(
    'a plain folder and the project root keep project-relative paths',
    () async {
      final r = await exec().execute(
        const AgentToolCall(tool: ToolType.grep, path: 'lib', query: 'needle'),
      );
      expect(r.output, startsWith('lib/real/a.py:1: '));
    },
  );
}
