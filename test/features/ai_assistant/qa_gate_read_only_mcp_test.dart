// The QA gate and read-only MCP tools, after chat smx7dv6u1 (2026-12-03):
// a research question («apri il sito della Milan Games Week e dammi 3
// notizie») in a chat with no project read an Instagram profile through the
// trusted, read-only `instagram` server. The gate took that lookup for a code
// change, `verify` found no project, and every «done» was refused until the
// person pressed stop — after which the chat said work «may already have been
// applied», though nothing had changed.
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/finished_status.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

/// A server with one tool that declares `readOnlyHint` and one that does not.
FakeMcpTransport _server() => FakeMcpTransport(
  tools: [
    {
      'name': 'ig_profile',
      'description': 'Reads a profile.',
      'inputSchema': {'type': 'object'},
      'annotations': {'readOnlyHint': true},
    },
    {
      'name': 'write_note',
      'description': 'Writes a note.',
      'inputSchema': {'type': 'object'},
    },
    {
      'name': 'odd_hint',
      'description': 'A hint that is not a boolean.',
      'inputSchema': {'type': 'object'},
      'annotations': {'readOnlyHint': 'yes'},
    },
  ],
  reply: '{"username":"someone"}',
);

Future<McpRegistry> _registry({required bool trusted}) async {
  final registry = McpRegistry(
    connect: (config) async => McpClient(config: config, transport: _server()),
  );
  await registry.connectAll([
    McpServerConfig(name: 'social', command: 'fake', trusted: trusted),
  ]);
  return registry;
}

/// Counts verifies and answers them green, so a test can tell "the gate
/// asked" from "the gate stayed closed".
class _CountingVerify extends AgentToolExecutor {
  final verifies = <AgentToolCall>[];

  _CountingVerify({required super.workspaceRoot, super.mcpRegistry})
    : super(runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'));

  @override
  Future<ToolResult> execute(AgentToolCall call) async {
    if (call.tool != ToolType.verify) return super.execute(call);
    verifies.add(call);
    return ToolResult(call: call, ok: true, output: 'ANALYZE: passed');
  }
}

AgentToolCall _mcp(String tool) =>
    AgentToolCall(tool: ToolType.mcp, mcpTool: 'mcp__social__$tool');

AgentChat _replies(List<AgentChatReply> replies) {
  var i = 0;
  return (conv, {signal}) async =>
      i < replies.length ? replies[i++] : const AgentChatReply('stuck');
}

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('qa_gate_mcp'));
  tearDown(() => workspace.deleteSync(recursive: true));

  group('McpRegistry.isReadOnly', () {
    test(
      'a trusted server\'s tool with readOnlyHint: true is read-only',
      () async {
        final registry = await _registry(trusted: true);
        addTearDown(registry.disposeAll);

        expect(registry.isReadOnly('mcp__social__ig_profile'), isTrue);
      },
    );

    test('no hint, a non-boolean hint, an unknown tool or a malformed name: '
        'may write', () async {
      final registry = await _registry(trusted: true);
      addTearDown(registry.disposeAll);

      expect(registry.isReadOnly('mcp__social__write_note'), isFalse);
      expect(registry.isReadOnly('mcp__social__odd_hint'), isFalse);
      expect(registry.isReadOnly('mcp__social__missing'), isFalse);
      expect(registry.isReadOnly('mcp__other__ig_profile'), isFalse);
      expect(registry.isReadOnly('ig_profile'), isFalse);
      expect(registry.isReadOnly(null), isFalse);
    });

    test(
      'an untrusted server is never believed, whatever it declares',
      () async {
        final registry = await _registry(trusted: false);
        addTearDown(registry.disposeAll);

        expect(registry.isReadOnly('mcp__social__ig_profile'), isFalse);
      },
    );
  });

  group('QA gate', () {
    test(
      'a read-only MCP lookup in a project does not ask for verify',
      () async {
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        final registry = await _registry(trusted: true);
        addTearDown(registry.disposeAll);
        final executor = _CountingVerify(
          workspaceRoot: workspace.path,
          mcpRegistry: registry,
        );
        final runner = AgenticRunner(
          chat: _replies([
            AgentChatReply('', toolCalls: [_mcp('ig_profile')]),
            const AgentChatReply('Ecco il profilo.'),
          ]),
          executor: executor,
        );

        final result = await runner.run('leggi il profilo');

        expect(result.completed, isTrue);
        expect(executor.verifies, isEmpty);
      },
    );

    test(
      'an MCP tool that may write still makes verify earn the close',
      () async {
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        final registry = await _registry(trusted: true);
        addTearDown(registry.disposeAll);
        final executor = _CountingVerify(
          workspaceRoot: workspace.path,
          mcpRegistry: registry,
        );
        final runner = AgenticRunner(
          chat: _replies([
            AgentChatReply('', toolCalls: [_mcp('write_note')]),
            const AgentChatReply('Fatto.'),
          ]),
          executor: executor,
        );

        final result = await runner.run('scrivi una nota');

        expect(result.completed, isTrue);
        expect(executor.verifies, hasLength(1));
      },
    );

    test(
      'no project anywhere in the workspace: «done» closes, unverified '
      'and said so, instead of being refused until the person stops it',
      () async {
        // The workspace holds no toolchain marker, at the root or below.
        Directory('${workspace.path}/notes').createSync();
        final registry = await _registry(trusted: true);
        addTearDown(registry.disposeAll);
        final executor = _CountingVerify(
          workspaceRoot: workspace.path,
          mcpRegistry: registry,
        );
        final runner = AgenticRunner(
          chat: _replies([
            AgentChatReply('', toolCalls: [_mcp('write_note')]),
            const AgentChatReply(
              '',
              toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'Ecco.')],
            ),
          ]),
          executor: executor,
        );

        final result = await runner.run('dammi 3 notizie');

        expect(result.completed, isTrue);
        expect(result.endReason, SegmentEndReason.done);
        expect(executor.verifies, isEmpty);
        expect(result.summary, contains('non verificato'));
        final refused = result.steps
            .expand((s) => s.results)
            .where((r) => r.call.tool == ToolType.done && !r.ok);
        expect(refused, isEmpty);
      },
    );
  });

  group('finishedWithoutFilesStatus / onlyReadTools', () {
    final lookup = [
      AgentStep(
        assistantText: '',
        results: [
          ToolResult(call: _mcp('ig_profile'), ok: true, output: '{}'),
          const ToolResult(
            call: AgentToolCall(tool: ToolType.search, query: 'x'),
            ok: true,
            output: 'results',
          ),
        ],
      ),
    ];
    bool readOnly(AgentToolCall c) => c.mcpTool == 'mcp__social__ig_profile';

    test('a read-only MCP lookup is not «an action completed»', () {
      expect(finishedWithoutFilesStatus(lookup), isNotNull);
      expect(finishedWithoutFilesStatus(lookup, readOnlyMcp: readOnly), isNull);
    });

    test('a run of lookups is a read-only run', () {
      expect(onlyReadTools(lookup), isFalse);
      expect(onlyReadTools(lookup, readOnlyMcp: readOnly), isTrue);
    });
  });
}
