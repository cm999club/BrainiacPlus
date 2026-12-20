import 'package:brainiac_plus/core/services/ollama_service.dart'
    show NativeToolCall;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final parser = ToolCallParser();

  group('AgentToolSchemas', () {
    test('every schema name resolves to a real ToolType', () {
      // The contract that makes native tool calling work at all: a rename on
      // one side alone would produce calls that silently become `unknown`.
      for (final name in AgentToolSchemas.names) {
        expect(
          AgentToolCall.typeFromName(name),
          isNot(ToolType.unknown),
          reason: 'schema "$name" has no matching ToolType',
        );
      }
    });

    test('every built-in ToolType has a schema', () {
      final covered = AgentToolSchemas.names
          .map(AgentToolCall.typeFromName)
          .toSet();
      final expected = ToolType.values.toSet()
        ..remove(ToolType.unknown)
        // `mcp` deliberately has no STATIC schema: MCP tool schemas are
        // contributed by McpRegistry at runtime, from whatever servers the
        // user configured. A static entry here would be a lie.
        ..remove(ToolType.mcp)
        // Nor `mcp_script`: its schema lists the functions of those same
        // servers, so it is built with them (mcpScriptSchema).
        ..remove(ToolType.mcpScript)
        // Nor `mcp_search`: it names the on-demand servers (mcpSearchSchema).
        ..remove(ToolType.mcpSearch);
      expect(covered, expected);
    });

    test('schemas carry the OpenAI function shape', () {
      for (final tool in AgentToolSchemas.all) {
        expect(tool['type'], 'function');
        final fn = tool['function'] as Map;
        expect(fn['name'], isA<String>());
        expect(fn['description'], isA<String>());
        expect((fn['parameters'] as Map)['type'], 'object');
      }
    });

    test('done is offered last — it ends the run', () {
      expect(AgentToolSchemas.names.last, 'done');
    });
  });

  group('parseNative', () {
    test('well-formed arguments map onto the same AgentToolCall', () {
      final calls = parser.parseNative(const [
        NativeToolCall(
          id: 'c1',
          name: 'write_file',
          arguments: '{"path":"lib/a.dart","content":"void main() {}"}',
        ),
      ]);

      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.path, 'lib/a.dart');
      expect(calls.single.content, 'void main() {}');
    });

    test('malformed arguments still recover via the lenient pass', () {
      // The exact failure the fenced-block parser was written for: raw
      // newlines inside `content`. Native tool calling makes this rarer, not
      // impossible — so the recovery has to work here too.
      final calls = parser.parseNative(const [
        NativeToolCall(
          id: 'c1',
          name: 'write_file',
          arguments: '{"path":"a.dart","content":"line one\nline two"}',
        ),
      ]);

      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.path, 'a.dart');
      expect(calls.single.content, 'line one\nline two');
    });

    test('an unknown tool name is dropped, not passed through', () {
      final calls = parser.parseNative(const [
        NativeToolCall(id: 'c1', name: 'launch_missiles', arguments: '{}'),
      ]);

      expect(calls, isEmpty);
    });

    test('several calls keep their order', () {
      final calls = parser.parseNative(const [
        NativeToolCall(id: 'a', name: 'read_file', arguments: '{"path":"x"}'),
        NativeToolCall(id: 'b', name: 'run', arguments: '{"command":"ls"}'),
      ]);

      expect(calls.map((c) => c.tool).toList(), [
        ToolType.readFile,
        ToolType.run,
      ]);
      expect(calls.last.command, 'ls');
    });

    test('empty arguments yield a call with no fields, not a crash', () {
      final calls = parser.parseNative(const [
        NativeToolCall(id: 'c1', name: 'status', arguments: ''),
      ]);

      expect(calls.single.tool, ToolType.status);
      expect(calls.single.path, isNull);
    });

    test('done carries its summary through', () {
      final calls = parser.parseNative(const [
        NativeToolCall(
          id: 'c1',
          name: 'done',
          arguments: '{"summary":"created the widget and ran the tests"}',
        ),
      ]);

      expect(calls.single.tool, ToolType.done);
      expect(calls.single.summary, 'created the widget and ran the tests');
    });
  });

  group('the fenced-block path is untouched', () {
    test('still parses a ```tool block', () {
      final calls = parser.parse(
        'sure\n```tool\n{"tool":"run","command":"echo hi"}\n```\n',
      );

      expect(calls.single.tool, ToolType.run);
      expect(calls.single.command, 'echo hi');
    });
  });
}
