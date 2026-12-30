import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_sandbox.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

/// A sandbox that does not run Python: it makes [calls] through the bridge
/// it is handed, in order, and ends with [printed] — or with [error]. What
/// the bridge answered is kept, so a test sees what a real script would.
class _ScriptedSandbox implements ScriptSandbox {
  _ScriptedSandbox({
    this.calls = const [],
    this.printed = 'done',
    this.error,
    this.reason = '',
  });

  final List<(String, Map<String, dynamic>)> calls;
  final String printed;
  final String? error;
  final String reason;

  final answers = <({bool ok, String text})>[];
  List<ScriptFunction>? functions;
  var ran = false;

  @override
  Future<ScriptRun> run(
    String code,
    List<ScriptFunction> functions,
    ScriptToolCall call,
  ) async {
    ran = true;
    this.functions = functions;
    for (final (name, args) in calls) {
      answers.add(await call(name, args));
    }
    return ScriptRun(
      ok: error == null,
      output: printed,
      error: error ?? '',
      reason: reason,
      calls: answers.length,
      failedCalls: answers.where((a) => !a.ok).length,
    );
  }
}

const _script = AgentToolCall(
  tool: ToolType.mcpScript,
  content: 'print(files__list_dir(path="."))',
);

void main() {
  late FakeMcpTransport server;

  Future<McpRegistry> registryWith({
    bool trusted = true,
    List<String>? allowed,
    String reply = 'a.txt b.txt',
  }) async {
    server = FakeMcpTransport.offering(const [
      'list_dir',
      'read',
    ], reply: reply);
    final registry = McpRegistry(
      connect: (config) async => McpClient(config: config, transport: server),
    );
    await registry.connectAll([
      McpServerConfig(
        name: 'files',
        command: 'fake',
        trusted: trusted,
        allowedTools: allowed,
      ),
    ]);
    addTearDown(registry.disposeAll);
    return registry;
  }

  AgentToolExecutor executorFor(
    McpRegistry registry,
    ScriptSandbox? sandbox, {
    bool readOnly = false,
    ExecutionPolicy? policy,
  }) => AgentToolExecutor(
    workspaceRoot: '/tmp',
    runCommand: (_) async => ProcessRunResult.ok(''),
    mcpRegistry: registry,
    scriptSandbox: sandbox,
    readOnly: readOnly,
    policy: policy,
  );

  group('mcp_script in the executor', () {
    test('without a sandbox the tool says it is not available', () async {
      final result = await executorFor(
        await registryWith(),
        null,
      ).execute(_script);
      expect(result.ok, isFalse);
      expect(result.output, contains('not available'));
    });

    test('a call from the script reaches the server and comes back to the '
        'script, and the model reads what was printed', () async {
      final sandbox = _ScriptedSandbox(
        calls: [
          ('mcp__files__list_dir', {'path': '.'}),
        ],
        printed: '2 files',
      );
      final result = await executorFor(
        await registryWith(),
        sandbox,
      ).execute(_script);

      expect(server.called, ['list_dir']);
      expect(sandbox.answers.single, (ok: true, text: 'a.txt b.txt'));
      expect(result.ok, isTrue);
      expect(result.output, '2 files\n[mcp_script: 1 call, 0 failed]');
      expect(sandbox.functions!.map((f) => f.pythonName), [
        'files__list_dir',
        'files__read',
      ]);
    });

    test('an untrusted server is refused inside an unattended script, and '
        'nothing reaches it', () async {
      final sandbox = _ScriptedSandbox(
        calls: [('mcp__files__list_dir', const {})],
      );
      final result = await executorFor(
        await registryWith(trusted: false),
        sandbox,
      ).execute(_script);

      expect(server.called, isEmpty);
      expect(sandbox.answers.single.ok, isFalse);
      expect(sandbox.answers.single.text, contains('not marked trusted'));
      expect(result.output, contains('1 call, 1 failed'));
    });

    test('a tool outside the allowlist is neither a function nor '
        'callable', () async {
      final sandbox = _ScriptedSandbox(calls: [('mcp__files__read', const {})]);
      await executorFor(
        await registryWith(allowed: ['list_dir']),
        sandbox,
      ).execute(_script);

      expect(sandbox.functions!.map((f) => f.pythonName), ['files__list_dir']);
      expect(server.called, isEmpty);
      expect(sandbox.answers.single.text, contains('not enabled'));
    });

    test('a big result reaches the script whole; what the script prints is '
        'cut for the model', () async {
      final big = 'x' * 20000;
      final sandbox = _ScriptedSandbox(
        calls: [('mcp__files__read', const {})],
        printed: big,
      );
      final result = await executorFor(
        await registryWith(reply: big),
        sandbox,
      ).execute(_script);

      expect(sandbox.answers.single.text, big);
      expect(result.output.length, lessThan(8100));
      expect(result.output, contains('…[truncated]'));
    });

    test(
      'plan mode runs nothing and says what the script would call',
      () async {
        final sandbox = _ScriptedSandbox();
        final result = await executorFor(
          await registryWith(),
          sandbox,
          readOnly: true,
        ).execute(_script);

        expect(sandbox.ran, isFalse);
        expect(result.ok, isTrue);
        expect(result.output, startsWith('PLAN:'));
        expect(result.output, contains('files__list_dir'));
        expect(result.output, isNot(contains('files__read')));
      },
    );

    test('a failed script returns the end of its traceback', () async {
      final sandbox = _ScriptedSandbox(
        printed: 'half',
        error: 'Traceback …\nKeyError: \'items\'',
      );
      final result = await executorFor(
        await registryWith(),
        sandbox,
      ).execute(_script);

      expect(result.ok, isFalse);
      expect(result.output, startsWith('Script failed:'));
      expect(result.output, contains("KeyError: 'items'"));
      expect(result.output, contains('Printed before the failure:\nhalf'));
    });

    test('the reason is on the first line of a failed script', () async {
      final result = await executorFor(
        await registryWith(),
        _ScriptedSandbox(
          error: 'Traceback …\nToolError: no such command',
          reason: 'ToolError: no such command',
        ),
      ).execute(_script);
      expect(
        result.output.split('\n').first,
        'Script failed: ToolError: no such command',
      );
    });

    test('a listing as long as DesignCraft\'s is not cut on its way to the '
        'script', () async {
      final big = 'x' * 240527;
      final sandbox = _ScriptedSandbox(calls: [('mcp__files__read', const {})]);
      await executorFor(
        await registryWith(reply: big),
        sandbox,
      ).execute(_script);
      expect(sandbox.answers.single, (ok: true, text: big));
    });

    test('a result past the limit is a failure that says so, never half a '
        'JSON', () async {
      final sandbox = _ScriptedSandbox(calls: [('mcp__files__read', const {})]);
      await executorFor(
        await registryWith(reply: 'x' * 2000001),
        sandbox,
      ).execute(_script);
      expect(sandbox.answers.single.ok, isFalse);
      expect(sandbox.answers.single.text, contains('ask for less'));
    });

    test('a script whose every call failed is not a success', () async {
      final result = await executorFor(
        await registryWith(allowed: ['list_dir']),
        _ScriptedSandbox(
          calls: [('mcp__files__read', const {})],
          printed: 'ERROR: caught',
        ),
      ).execute(_script);
      expect(result.ok, isFalse);
      expect(result.output, startsWith('ERROR: caught'));
    });

    test('an empty script is refused before the sandbox starts', () async {
      final sandbox = _ScriptedSandbox();
      final result = await executorFor(
        await registryWith(),
        sandbox,
      ).execute(const AgentToolCall(tool: ToolType.mcpScript, content: ' '));
      expect(result.ok, isFalse);
      expect(sandbox.ran, isFalse);
    });

    test('a subagent without mcp has no script; with mcp it has', () async {
      final base = ExecutionPolicy.forProject('/tmp', attended: true);
      final without = _ScriptedSandbox();
      final refused = await executorFor(
        await registryWith(),
        without,
        policy: base.narrowedTo(tools: {ToolType.readFile}),
      ).execute(_script);
      expect(refused.ok, isFalse);
      expect(refused.output, contains('perimetro'));
      expect(without.ran, isFalse);

      final withMcp = _ScriptedSandbox(
        calls: [('mcp__files__list_dir', const {})],
      );
      final allowed = await executorFor(
        await registryWith(),
        withMcp,
        policy: base.narrowedTo(tools: {ToolType.mcp}),
      ).execute(_script);
      expect(allowed.ok, isTrue);
      expect(withMcp.answers.single.ok, isTrue);
    });
  });

  test(
    'end to end: real Python in the real sandbox, through the gates',
    () async {
      final registry = await registryWith(reply: '{"items": [1, 2, 3]}');
      final result = await executorFor(registry, BwrapPythonSandbox()).execute(
        const AgentToolCall(
          tool: ToolType.mcpScript,
          content:
              'data = json.loads(files__list_dir(path="."))\n'
              'print("count", len(data["items"]))',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(result.output, 'count 3\n[mcp_script: 1 call, 0 failed]');
      expect(server.called, ['list_dir']);
    },
    skip: BwrapPythonSandbox.availableAt()
        ? false
        : 'bwrap or /usr/bin/python3 missing',
  );

  group('scriptFunctionsFrom', () {
    Map<String, dynamic> schema(String name, Map<String, dynamic> params) => {
      'type': 'function',
      'function': {'name': name, 'parameters': params},
    };

    test('names, required parameters first, Python-safe', () {
      final functions = scriptFunctionsFrom([
        schema('mcp__git-hub__search-issues', {
          'type': 'object',
          'properties': {
            'repo': {'type': 'string'},
            'query': {'type': 'string'},
            'from': {'type': 'string'},
            'max-items': {'type': 'integer'},
          },
          'required': ['query'],
        }),
      ]);
      final f = functions.single;
      expect(f.pythonName, 'git_hub__search_issues');
      expect(f.toolName, 'mcp__git-hub__search-issues');
      // `from` is a keyword and `max-items` not a name: call_tool only.
      expect(f.params, ['query', 'repo']);
      expect(f.signature, 'git_hub__search_issues(query, repo=None)');
    });

    test('the first of two colliding names keeps it; non-MCP tools are '
        'skipped', () {
      final functions = scriptFunctionsFrom([
        schema('mcp__a__b-c', {'type': 'object'}),
        schema('mcp__a__b_c', {'type': 'object'}),
        schema('read_file', {'type': 'object'}),
      ]);
      expect(functions.map((f) => f.toolName), ['mcp__a__b-c']);
    });

    test('the schema lists the signatures and asks for content', () {
      final s = mcpScriptSchema(const [
        ScriptFunction(
          pythonName: 'docs__search',
          toolName: 'mcp__docs__search',
          params: ['query'],
          required: {'query'},
        ),
      ]);
      final function = s['function'] as Map;
      expect(function['name'], 'mcp_script');
      expect(function['description'], contains('docs__search(query)'));
      expect((function['parameters'] as Map)['required'], ['content']);
      expect(
        AgentToolCall.typeFromName(function['name'] as String),
        ToolType.mcpScript,
      );
    });
  });

  test('the switch is off by default in both agent profiles', () {
    for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
      expect(ModelProfiles.defaults.profileFor(id).tools!.mcpScript, isFalse);
    }
    const on = AgentTools(mcpScript: true);
    expect(
      AgentTools.fromJson(on.toJson(), const AgentTools()).mcpScript,
      isTrue,
    );
  });
}
