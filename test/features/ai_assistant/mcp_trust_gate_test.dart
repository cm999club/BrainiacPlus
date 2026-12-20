import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

const _listCall = AgentToolCall(
  tool: ToolType.mcp,
  mcpTool: 'mcp__files__list_dir',
  mcpArguments: '{}',
);

void main() {
  Future<McpRegistry> registryWith({required bool trusted}) async {
    final registry = McpRegistry(
      connect: (config) async => McpClient(
        config: config,
        // Always answers: the only thing under test is the trust gate.
        transport: FakeMcpTransport.offering(const [
          'list_dir',
        ], reply: 'server ran the tool'),
      ),
    );
    await registry.connectAll([
      McpServerConfig(name: 'files', command: 'fake', trusted: trusted),
    ]);
    return registry;
  }

  AgentToolExecutor executorFor(
    McpRegistry registry, {
    McpConfirmation? confirm,
  }) => AgentToolExecutor(
    workspaceRoot: '/tmp',
    runCommand: (_) async => ProcessRunResult.ok(''),
    mcpRegistry: registry,
    confirmMcpCall: confirm,
  );

  test('a trusted server runs without asking anyone', () async {
    final registry = await registryWith(trusted: true);
    addTearDown(registry.disposeAll);
    var asked = false;

    final result = await executorFor(
      registry,
      confirm: (_, _, _) async {
        asked = true;
        return true;
      },
    ).execute(_listCall);

    expect(asked, isFalse, reason: 'trust means never being asked');
    expect(result.ok, isTrue);
    expect(result.output, 'server ran the tool');
  });

  test(
    'an untrusted server in an UNATTENDED run is refused, not hung',
    () async {
      // This is the whole reason trust is per-server rather than per-call: a
      // background run has nobody to answer a prompt, so asking would block it
      // forever. Refusing with a reason is the only honest option.
      final registry = await registryWith(trusted: false);
      addTearDown(registry.disposeAll);

      // No confirmation callback = nobody is watching.
      final result = await executorFor(registry).execute(_listCall);

      expect(result.ok, isFalse);
      expect(result.output, contains('not marked trusted'));
      expect(result.output, contains('unattended'));
    },
  );

  test(
    'an untrusted server asks when a human is there, and runs on yes',
    () async {
      final registry = await registryWith(trusted: false);
      addTearDown(registry.disposeAll);
      String? sawServer;
      String? sawArguments;

      final result =
          await executorFor(
            registry,
            confirm: (server, tool, arguments) async {
              sawServer = server;
              sawArguments = arguments;
              return true;
            },
          ).execute(
            const AgentToolCall(
              tool: ToolType.mcp,
              mcpTool: 'mcp__files__list_dir',
              mcpArguments: '{"path":"/etc"}',
            ),
          );

      // The prompt must carry the arguments: the MCP spec asks that the user
      // see tool inputs before the call leaves, so an exfiltration attempt is
      // visible rather than implied.
      expect(sawServer, 'files');
      expect(sawArguments, '{"path":"/etc"}');
      expect(result.ok, isTrue);
    },
  );

  test('a denial refuses the call and says so', () async {
    final registry = await registryWith(trusted: false);
    addTearDown(registry.disposeAll);

    final result = await executorFor(
      registry,
      confirm: (_, _, _) async => false,
    ).execute(_listCall);

    expect(result.ok, isFalse);
    expect(result.output, contains('declined'));
  });

  test('an unknown server is never trusted', () async {
    final registry = await registryWith(trusted: true);
    addTearDown(registry.disposeAll);

    expect(registry.isTrusted('mcp__ghost__anything'), isFalse);
    expect(registry.isTrusted('not-an-mcp-name'), isFalse);
  });

  // Plan mode promises that nothing changes: every other side-effect tool
  // answers «PLAN: …» and stops. An MCP server can write files or commit, so
  // in plan mode a call must never leave — trusted or not — and the model
  // gets a preview of what it would have done instead.
  group('plan mode', () {
    late FakeMcpTransport transport;

    Future<McpRegistry> planRegistry({
      required bool trusted,
      List<String>? allowedTools,
    }) async {
      transport = FakeMcpTransport.offering(const [
        'list_dir',
        'write_file',
      ], reply: 'server ran the tool');
      final registry = McpRegistry(
        connect: (config) async =>
            McpClient(config: config, transport: transport),
      );
      await registry.connectAll([
        McpServerConfig(
          name: 'files',
          command: 'fake',
          trusted: trusted,
          allowedTools: allowedTools,
        ),
      ]);
      addTearDown(registry.disposeAll);
      return registry;
    }

    AgentToolExecutor planExecutor(
      McpRegistry registry, {
      McpConfirmation? confirm,
    }) => AgentToolExecutor(
      workspaceRoot: '/tmp',
      runCommand: (_) async => ProcessRunResult.ok(''),
      mcpRegistry: registry,
      confirmMcpCall: confirm,
      readOnly: true,
    );

    test(
      'a trusted server is not called: the model gets a PLAN preview',
      () async {
        final registry = await planRegistry(trusted: true);

        final result = await planExecutor(registry).execute(
          const AgentToolCall(
            tool: ToolType.mcp,
            mcpTool: 'mcp__files__write_file',
            mcpArguments: '{"path":"notes.md"}',
          ),
        );

        expect(
          transport.called,
          isEmpty,
          reason: 'nothing may leave in plan mode',
        );
        expect(result.ok, isTrue);
        expect(result.output, startsWith('PLAN:'));
        expect(result.output, contains('write_file'));
        expect(result.output, contains('"files"'));
        expect(result.output, contains('{"path":"notes.md"}'));
      },
    );

    test('an untrusted server is not called and nobody is asked', () async {
      final registry = await planRegistry(trusted: false);
      var asked = false;

      final result = await planExecutor(
        registry,
        confirm: (_, _, _) async {
          asked = true;
          return true;
        },
      ).execute(_listCall);

      expect(asked, isFalse, reason: 'a preview needs no approval');
      expect(transport.called, isEmpty);
      expect(result.output, startsWith('PLAN:'));
    });

    test('an unattended plan run previews too, instead of a refusal', () async {
      final registry = await planRegistry(trusted: false);

      final result = await planExecutor(registry).execute(_listCall);

      expect(transport.called, isEmpty);
      expect(result.ok, isTrue);
      expect(result.output, startsWith('PLAN:'));
    });

    test('a tool outside the allowlist is refused as it would be for real, '
        'not previewed', () async {
      final registry = await planRegistry(
        trusted: true,
        allowedTools: const ['list_dir'],
      );

      final result = await planExecutor(registry).execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__files__write_file',
          mcpArguments: '{}',
        ),
      );

      expect(transport.called, isEmpty);
      expect(result.ok, isFalse);
      expect(result.output, isNot(startsWith('PLAN:')));
      expect(result.output, contains('not enabled'));
    });

    test('a server that is not connected is refused, not previewed', () async {
      final registry = await planRegistry(trusted: true);

      final result = await planExecutor(registry).execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__ghost__anything',
          mcpArguments: '{}',
        ),
      );

      expect(result.ok, isFalse);
      expect(result.output, isNot(startsWith('PLAN:')));
      expect(result.output, contains('not connected'));
    });

    test('long arguments are clipped in the preview', () async {
      final registry = await planRegistry(trusted: true);
      final longArguments = '{"text":"${'x' * 2000}"}';

      final result = await planExecutor(registry).execute(
        AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__files__write_file',
          mcpArguments: longArguments,
        ),
      );

      expect(transport.called, isEmpty);
      expect(result.output, startsWith('PLAN:'));
      expect(result.output.length, lessThan(500));
    });

    test('the clip never splits a character in two', () async {
      final registry = await planRegistry(trusted: true);
      // `{"t":"` is 6 code units: the emoji's high surrogate lands on the
      // last unit the preview keeps.
      final arguments = '{"t":"${'x' * 293}😀 resto"}';

      final result = await planExecutor(registry).execute(
        AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__files__write_file',
          mcpArguments: arguments,
        ),
      );

      // A lone surrogate does not survive UTF-8: the model server would get
      // a broken string (or reject the JSON that carries it).
      expect(utf8.decode(utf8.encode(result.output)), result.output);
    });

    test('the preview says nothing ran, so the model does not invent a '
        'result', () async {
      final registry = await planRegistry(trusted: true);

      final result = await planExecutor(registry).execute(_listCall);

      expect(result.output, contains('not run in plan mode'));
    });

    test('arguments that are not JSON are refused as they would be for '
        'real', () async {
      final registry = await planRegistry(trusted: true);

      final result = await planExecutor(registry).execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__files__write_file',
          mcpArguments: '{"path":',
        ),
      );

      expect(transport.called, isEmpty);
      expect(result.ok, isFalse);
      expect(result.output, contains('Could not parse arguments as JSON'));
    });

    test('arguments that are JSON but not an object preview as what would '
        'be sent: nothing', () async {
      final registry = await planRegistry(trusted: true);

      final result = await planExecutor(registry).execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__files__write_file',
          mcpArguments: '[1,2]',
        ),
      );

      expect(result.output, startsWith('PLAN:'));
      expect(result.output, contains('with no arguments'));
      expect(result.output, isNot(contains('[1,2]')));
    });

    test(
      'a tool the server does not offer is refused, not previewed',
      () async {
        // No allowlist: only the server's own catalogue can say no.
        final registry = await planRegistry(trusted: true);

        final result = await planExecutor(registry).execute(
          const AgentToolCall(
            tool: ToolType.mcp,
            mcpTool: 'mcp__files__delete_everything',
            mcpArguments: '{}',
          ),
        );

        expect(transport.called, isEmpty);
        expect(result.ok, isFalse);
        expect(result.output, isNot(startsWith('PLAN:')));
        expect(result.output, contains('delete_everything'));
      },
    );

    test(
      'the runner the app builds for plan mode previews MCP calls',
      () async {
        // The guarantee rests on buildAgenticRunner handing planMode to the
        // executor: pin it on the real builder, not on a hand-made executor.
        final registry = await planRegistry(trusted: true);
        final dir = Directory.systemTemp.createTempSync('plan_mcp');
        addTearDown(() => dir.deleteSync(recursive: true));

        AgenticRunner runner(bool planMode) => buildAgenticRunner(
          use: ModelUse.agentStep,
          ollama: OllamaService(),
          projectPath: dir.path,
          planMode: planMode,
          attended: true,
          mcpRegistry: registry,
        );

        expect(runner(true).executor.readOnly, isTrue);
        expect(runner(false).executor.readOnly, isFalse);
        final result = await runner(true).executor.execute(_listCall);
        expect(transport.called, isEmpty);
        expect(result.output, startsWith('PLAN:'));
      },
    );
  });

  test('trust defaults to false and survives a settings round trip', () {
    expect(const McpServerConfig(name: 'x', command: 'y').trusted, isFalse);

    const trusted = McpServerConfig(name: 'x', command: 'y', trusted: true);
    expect(McpServerConfig.tryParse(trusted.toJson())!.trusted, isTrue);

    // A settings file written before trust existed must not grant it.
    expect(
      McpServerConfig.tryParse(const {'name': 'x', 'command': 'y'})!.trusted,
      isFalse,
    );
  });
}
