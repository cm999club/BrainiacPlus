import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('remember is a first-class tool: enum, name mapping, native schema', () {
    expect(AgentToolCall.typeFromName('remember'), ToolType.remember);
    expect(AgentToolSchemas.names, contains('remember'));
    // done must stay last — the exit sits after the work tools.
    expect(AgentToolSchemas.names.last, 'done');
  });

  test('the block parser extracts the fact', () {
    final calls = ToolCallParser().parse(
      'Salvo questo.\n```tool\n'
      '{"tool": "remember", "fact": "il DB è sqlite"}\n```',
    );
    expect(calls, hasLength(1));
    expect(calls.single.tool, ToolType.remember);
    expect(calls.single.fact, 'il DB è sqlite');
  });

  group('executor', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('remember_ws'));
    tearDown(() => workspace.deleteSync(recursive: true));

    AgentToolExecutor executor() => AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (_) async => ProcessRunResult.ok(''),
      lockedFiles: const {},
    );

    test('remember appends a dated fact to the workspace memory', () async {
      final result = await executor().execute(
        const AgentToolCall(tool: ToolType.remember, fact: 'CI su fly.io'),
      );
      expect(result.ok, isTrue);
      final memory = const ProjectMemoryService().read(workspace.path);
      expect(memory, contains('CI su fly.io'));
      expect(memory, matches(RegExp(r'- \[\d{4}-\d{2}-\d{2}\] CI su fly\.io')));
    });

    test('empty fact is refused', () async {
      final result = await executor().execute(
        const AgentToolCall(tool: ToolType.remember, fact: '   '),
      );
      expect(result.ok, isFalse);
      expect(
        File('${workspace.path}/.brainiac/memory.md').existsSync(),
        isFalse,
      );
    });
  });
}
