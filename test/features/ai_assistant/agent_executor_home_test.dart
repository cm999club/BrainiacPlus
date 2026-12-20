// Final review of review fixes 3, minor 6: an executor made without a home
// asks the app home (appHomeDir) at each call, not the one it saw when it
// was made, so a home set later (as the tests and the export isolate do) is
// the one whose token files hide values in a tool result.
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory base;
  late String? Function() previousHome;

  setUp(() {
    base = Directory.systemTemp.createTempSync('exec_home');
    previousHome = appHomeDir;
  });

  tearDown(() {
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  test(
    'the token of the home set after the executor was made is hidden',
    () async {
      // Not a gateway shape and not random-looking: only its value hides it.
      const token = 'homevalue-13579-later';
      final project = Directory('${base.path}/proj')..createSync();
      final exec = AgentToolExecutor(
        workspaceRoot: project.path,
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(project.path, attended: true),
        runCommand: (c) async =>
            const ProcessRunResult.ok('il ponte usa $token'),
      );
      final home = Directory('${base.path}/home')..createSync();
      appHomeDir = () => home.path;
      File('${home.path}/.brainiac/gateway/claude-code.token')
        ..createSync(recursive: true)
        ..writeAsStringSync('$token\n');
      final r = await exec.execute(
        const AgentToolCall(tool: ToolType.run, command: 'echo ciao'),
      );
      expect(r.output, contains('il ponte usa'));
      expect(r.output, isNot(contains(token)));
    },
  );
}
