import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_sandbox.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_tool_search.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

/// Two servers: `git` always in view, `craft` on demand with three tools.
Future<McpRegistry> _registry({
  bool craftTrusted = true,
  List<String>? craftAllowed,
}) async {
  final registry = McpRegistry(
    connect: (config) async => McpClient(
      config: config,
      transport: config.name == 'git'
          ? FakeMcpTransport.offering(const ['status'])
          : FakeMcpTransport(
              tools: [
                {
                  'name': 'export_png',
                  'description': 'Export the canvas as a PNG image.',
                  'inputSchema': {
                    'type': 'object',
                    'properties': {
                      'path': {'type': 'string'},
                    },
                  },
                },
                {
                  'name': 'open_file',
                  'description': 'Open a document; png and svg are fine.',
                  'inputSchema': {'type': 'object'},
                },
                {
                  'name': 'list_layers',
                  'description': 'List the layers of the open document.',
                  'inputSchema': {'type': 'object'},
                },
              ],
              reply: 'exported',
            ),
    ),
  );
  await registry.connectAll([
    const McpServerConfig(name: 'git', command: 'g', trusted: true),
    McpServerConfig(
      name: 'craft',
      command: 'c',
      trusted: craftTrusted,
      onDemand: true,
      allowedTools: craftAllowed,
    ),
  ]);
  addTearDown(registry.disposeAll);
  return registry;
}

List<String> _names(List<Map<String, dynamic>> schemas) => [
  for (final s in schemas) '${(s['function'] as Map)['name']}',
];

class _RecordingSandbox implements ScriptSandbox {
  List<ScriptFunction>? functions;

  @override
  Future<ScriptRun> run(
    String code,
    List<ScriptFunction> functions,
    ScriptToolCall call,
  ) async {
    this.functions = functions;
    return const ScriptRun(ok: true, output: 'ok');
  }
}

void main() {
  group('McpServerConfig.onDemand', () {
    test('round-trips, and an old file reads as always in view', () {
      const on = McpServerConfig(name: 'a', command: 'x', onDemand: true);
      expect(McpServerConfig.tryParse(on.toJson())!.onDemand, isTrue);
      const off = McpServerConfig(name: 'a', command: 'x');
      expect(off.toJson().containsKey('onDemand'), isFalse);
      expect(
        McpServerConfig.tryParse({'name': 'a', 'command': 'x'})!.onDemand,
        isFalse,
      );
      expect(on == off, isFalse);
      expect(on.sameProcess(off), isTrue);
    });
  });

  group('McpRegistry on demand', () {
    test('an on-demand server is out of the catalogue and in the search '
        'pool', () async {
      final registry = await _registry();
      expect(_names(registry.toolSchemas), ['mcp__git__status']);
      expect(_names(registry.onDemandSchemas), [
        'mcp__craft__export_png',
        'mcp__craft__open_file',
        'mcp__craft__list_layers',
      ]);
      expect(registry.onDemandToolCounts, {'craft': 3});
    });

    test('the allowlist holds in the search pool too', () async {
      final registry = await _registry(craftAllowed: ['list_layers']);
      expect(_names(registry.onDemandSchemas), ['mcp__craft__list_layers']);
      expect(_names(registry.searchOnDemand('export png')), isEmpty);
    });

    test('a match in the name ranks above one in the description', () async {
      final registry = await _registry();
      expect(_names(registry.searchOnDemand('PNG')), [
        'mcp__craft__export_png',
        'mcp__craft__open_file',
      ]);
      expect(registry.searchOnDemand('  '), isEmpty);
      expect(registry.searchOnDemand('status'), isEmpty);
    });
  });

  group('mcp_search in the executor', () {
    AgentToolExecutor executor(
      McpRegistry registry, {
      McpToolLoadout? loadout,
      ScriptSandbox? sandbox,
      bool readOnly = false,
      ExecutionPolicy? policy,
    }) => AgentToolExecutor(
      workspaceRoot: '/tmp',
      runCommand: (_) async => ProcessRunResult.ok(''),
      mcpRegistry: registry,
      toolLoadout: loadout,
      scriptSandbox: sandbox,
      readOnly: readOnly,
      policy: policy,
    );

    const search = AgentToolCall(tool: ToolType.mcpSearch, query: 'export');

    test('what it finds joins the loadout, and the result says how to call '
        'it', () async {
      final registry = await _registry();
      final loadout = McpToolLoadout();
      final result = await executor(registry, loadout: loadout).execute(search);

      expect(result.ok, isTrue);
      expect(result.output, contains('mcp__craft__export_png'));
      expect(result.output, contains('"path"'));
      expect(loadout.names, {'mcp__craft__export_png'});
      expect(_names(loadout.schemasIn(registry)), ['mcp__craft__export_png']);
    });

    test('nothing found says which servers are on demand', () async {
      final result = await executor(
        await _registry(),
        loadout: McpToolLoadout(),
      ).execute(const AgentToolCall(tool: ToolType.mcpSearch, query: 'zzz'));
      expect(result.ok, isTrue);
      expect(result.output, contains('craft (3 tools)'));
    });

    test('without a loadout the tool says it is not available', () async {
      final result = await executor(await _registry()).execute(search);
      expect(result.ok, isFalse);
      expect(result.output, contains('on demand'));
    });

    test('plan mode searches too: it is a read', () async {
      final loadout = McpToolLoadout();
      final result = await executor(
        await _registry(),
        loadout: loadout,
        readOnly: true,
      ).execute(search);
      expect(result.ok, isTrue);
      expect(loadout.names, hasLength(1));
    });

    test('a found tool still passes the trust gate', () async {
      final registry = await _registry(craftTrusted: false);
      final loadout = McpToolLoadout();
      final run = executor(registry, loadout: loadout);
      await run.execute(search);
      final call = await run.execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__craft__export_png',
          mcpArguments: '{}',
        ),
      );
      expect(call.ok, isFalse);
      expect(call.output, contains('not marked trusted'));
    });

    test('found tools are functions of a script; the others are not', () async {
      final registry = await _registry();
      final loadout = McpToolLoadout();
      final sandbox = _RecordingSandbox();
      final run = executor(registry, loadout: loadout, sandbox: sandbox);
      await run.execute(search);
      await run.execute(
        const AgentToolCall(tool: ToolType.mcpScript, content: 'print(1)'),
      );
      expect(sandbox.functions!.map((f) => f.pythonName), [
        'git__status',
        'craft__export_png',
      ]);
    });

    test('a subagent with mcp may search; one without may not', () async {
      final base = ExecutionPolicy.forProject('/tmp', attended: true);
      final registry = await _registry();
      final allowed = await executor(
        registry,
        loadout: McpToolLoadout(),
        policy: base.narrowedTo(tools: {ToolType.mcp}),
      ).execute(search);
      expect(allowed.ok, isTrue);
      final refused = await executor(
        registry,
        loadout: McpToolLoadout(),
        policy: base.narrowedTo(tools: {ToolType.readFile}),
      ).execute(search);
      expect(refused.ok, isFalse);
    });
  });

  test('the schema names the on-demand servers and parses back', () {
    final schema = mcpSearchSchema(const {'craft': 161});
    final function = schema['function'] as Map;
    expect(function['description'], contains('craft (161 tools)'));
    expect(
      AgentToolCall.typeFromName(function['name'] as String),
      ToolType.mcpSearch,
    );
  });
}
