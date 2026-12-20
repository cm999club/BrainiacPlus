import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart'
    show NativeToolCall;
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

const _listTool = {
  'name': 'list_dir',
  'description': 'List a directory',
  'inputSchema': {
    'type': 'object',
    'properties': {
      'path': {'type': 'string'},
    },
  },
};

/// A server the size of pdfcraft: four tools the suite allowlists among 157
/// it does not, in the server's own order.
final _manyTools = [
  for (final name in [
    'command_list',
    'command_run',
    for (var i = 0; i < 157; i++) 'cmd_$i',
    'doc_inspect',
    'doc_save',
  ])
    {
      'name': name,
      'description': 'Does $name',
      'inputSchema': {'type': 'object'},
    },
];

const _allowed = ['command_list', 'command_run', 'doc_inspect', 'doc_save'];

String _toolName(Map<String, dynamic> schema) =>
    (schema['function'] as Map)['name'] as String;

String _toolDescription(Map<String, dynamic> schema) =>
    (schema['function'] as Map)['description'] as String;

/// A fake server that remembers whether it was shut down, and can die on its
/// own the way a crashed process does.
class _TrackedTransport extends FakeMcpTransport {
  bool disposed = false;

  /// The process started, but its handshake fails: `initialize` gets an
  /// error back, the way a hung server ends in a timeout.
  final bool failHandshake;

  /// When set, dispose waits for it: a process slow to exit.
  Completer<void>? holdDispose;

  _TrackedTransport({this.failHandshake = false})
    : super(tools: _reconcileTools);

  @override
  void send(String message) {
    final decoded = jsonDecode(message) as Map<String, dynamic>;
    if (!failHandshake || decoded['method'] != 'initialize') {
      return super.send(message);
    }
    scheduleMicrotask(
      () => emit({
        'jsonrpc': '2.0',
        'id': decoded['id'],
        'error': {'code': -32603, 'message': 'handshake failed'},
      }),
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await holdDispose?.future;
    return super.dispose();
  }
}

const _reconcileTools = [
  _listTool,
  {'name': 'read_file', 'inputSchema': <String, dynamic>{}},
];

/// The registry's `connect` hook, counting every server it starts so a test
/// can tell a kept process from a restarted one.
class _Spawner {
  /// Names that fail to start, the way a missing command does.
  final Set<String> failing;

  /// Names whose process starts but whose handshake fails.
  final Set<String> handshakeFailing;

  /// When set, every start waits for it — a slow server still handshaking.
  Completer<void>? gate;

  final List<McpServerConfig> started = [];
  final List<_TrackedTransport> transports = [];
  final List<McpClient> clients = [];

  _Spawner({this.failing = const {}, this.handshakeFailing = const {}});

  Future<McpClient> call(McpServerConfig config) async {
    started.add(config);
    if (gate != null) await gate!.future;
    if (failing.contains(config.name)) throw 'command not found';
    final transport = _TrackedTransport(
      failHandshake: handshakeFailing.contains(config.name),
    );
    final client = McpClient(config: config, transport: transport);
    transports.add(transport);
    clients.add(client);
    return client;
  }
}

void main() {
  group('registry aggregation', () {
    test(
      'tools arrive namespaced so they cannot collide with built-ins',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: FakeMcpTransport(tools: const [_listTool]),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(name: 'files', command: 'fake'),
        ]);
        addTearDown(registry.disposeAll);

        final schema = registry.toolSchemas.single;
        expect((schema['function'] as Map)['name'], 'mcp__files__list_dir');
        // The server's own JSON Schema is passed through untouched — the
        // contract belongs to the server, not to us.
        expect(
          ((schema['function'] as Map)['parameters'] as Map)['properties'],
          containsPair('path', anything),
        );
      },
    );

    test(
      'no servers configured means an empty catalogue — today\'s behavior',
      () async {
        final registry = McpRegistry(connect: (_) async => throw 'unused');
        await registry.connectAll(const []);

        expect(registry.toolSchemas, isEmpty);
        expect(registry.connectedServers, isEmpty);
      },
    );

    test('disabled servers are never launched', () async {
      var launched = 0;
      final registry = McpRegistry(
        connect: (config) async {
          launched++;
          return McpClient(config: config, transport: FakeMcpTransport());
        },
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'off', command: 'fake', enabled: false),
      ]);

      expect(launched, 0);
    });

    test('a server that will not start costs only itself', () async {
      // The property that matters: one broken integration must not take the
      // agent's whole tool catalogue with it.
      final registry = McpRegistry(
        connect: (config) async {
          if (config.name == 'broken') throw 'command not found';
          return McpClient(
            config: config,
            transport: FakeMcpTransport(tools: const [_listTool]),
          );
        },
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'broken', command: 'nope'),
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      expect(registry.connectedServers, ['files']);
      expect(registry.failures.keys, ['broken']);
      expect(registry.toolSchemas, hasLength(1));
    });
  });

  group('routing', () {
    test('a call reaches its server and returns the text', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(
            tools: const [_listTool],
            reply: 'a.txt\nb.txt',
          ),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      final result = await registry.call(
        'mcp__files__list_dir',
        '{"path":"/tmp"}',
      );

      expect(result.ok, isTrue);
      expect(result.output, 'a.txt\nb.txt');
    });

    test('isError from the server marks the result failed', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(
            tools: const [_listTool],
            reply: 'permission denied',
            replyIsError: true,
          ),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      final result = await registry.call('mcp__files__list_dir', '{}');

      expect(result.ok, isFalse);
      expect(result.output, 'permission denied');
    });

    test('an unknown server is a readable message, not an exception', () async {
      // The model reads this and can pick another route; throwing would end
      // the run instead.
      final registry = McpRegistry(connect: (_) async => throw 'unused');
      await registry.connectAll(const []);

      final result = await registry.call('mcp__ghost__do_thing', '{}');

      expect(result.ok, isFalse);
      expect(result.output, contains('not connected'));
    });

    test('malformed arguments are reported, not thrown', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(tools: const [_listTool]),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      final result = await registry.call('mcp__files__list_dir', '{not json');

      expect(result.ok, isFalse);
      expect(result.output, contains('Could not parse arguments'));
    });

    test('a tool name containing __ survives the split', () async {
      // Only the FIRST separator after the prefix divides server from tool.
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(
            tools: const [
              {'name': 'deeply__nested__tool', 'inputSchema': {}},
            ],
            reply: 'reached it',
          ),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'srv', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      final result = await registry.call(
        'mcp__srv__deeply__nested__tool',
        '{}',
      );

      expect(result.output, 'reached it');
    });
  });

  group('allowlist, hint and timeout', () {
    test('an allowlist shows the model only the listed tools', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(tools: _manyTools),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(
          name: 'pdfcraft',
          command: 'fake',
          allowedTools: _allowed,
        ),
      ]);
      addTearDown(registry.disposeAll);

      // The server's order, not the allowlist's: the filter only removes.
      expect(registry.toolSchemas.map(_toolName), [
        'mcp__pdfcraft__command_list',
        'mcp__pdfcraft__command_run',
        'mcp__pdfcraft__doc_inspect',
        'mcp__pdfcraft__doc_save',
      ]);
    });

    test('without an allowlist every tool still reaches the model', () async {
      // Settings written before allowlists existed parse to a null list,
      // and must keep behaving exactly as they did.
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(tools: _manyTools),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'pdfcraft', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      expect(registry.toolSchemas, hasLength(161));
    });

    test(
      'an allowlisted name the server does not offer is simply absent',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: FakeMcpTransport(tools: _manyTools),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(
            name: 'pdfcraft',
            command: 'fake',
            allowedTools: ['command_list', 'renamed_upstream'],
          ),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.toolSchemas.map(_toolName), [
          'mcp__pdfcraft__command_list',
        ]);
        expect(registry.toolStatsByServer['pdfcraft'], (shown: 1, total: 161));
      },
    );

    // Settings lists every tool of the server to tick, not only the ones
    // the model sees: the allowlist is built from the real names.
    test('toolsByServer lists every tool, flagged by the allowlist', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(tools: _manyTools),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(
          name: 'pdfcraft',
          command: 'fake',
          allowedTools: ['command_list'],
        ),
        McpServerConfig(name: 'off', command: 'fake', enabled: false),
      ]);
      addTearDown(registry.disposeAll);

      final tools = registry.toolsByServer['pdfcraft']!;
      expect(tools, hasLength(161));
      expect(
        [
          for (final t in tools)
            if (t.shown) t.name,
        ],
        ['command_list'],
      );
      // A switched-off server has no process, hence no tools to list.
      expect(registry.toolsByServer.containsKey('off'), isFalse);
    });

    test(
      'an empty allowlist hides every tool but keeps the server up',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: FakeMcpTransport(tools: _manyTools),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(name: 'pdfcraft', command: 'fake', allowedTools: []),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.toolSchemas, isEmpty);
        expect(registry.connectedServers, ['pdfcraft']);
        // Zero shown out of 161 is what lets Settings warn instead of
        // reading as an empty server.
        expect(registry.toolStatsByServer['pdfcraft'], (shown: 0, total: 161));
      },
    );

    test(
      'counts follow what the model sees; stats also give the total',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: FakeMcpTransport(
              tools: config.name == 'pdfcraft' ? _manyTools : const [_listTool],
            ),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(
            name: 'pdfcraft',
            command: 'fake',
            allowedTools: _allowed,
          ),
          McpServerConfig(name: 'files', command: 'fake'),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.toolCountByServer, {'pdfcraft': 4, 'files': 1});
        expect(registry.toolStatsByServer, {
          'pdfcraft': (shown: 4, total: 161),
          'files': (shown: 1, total: 1),
        });
      },
    );

    test('the hint follows every description of its own server only', () async {
      const hint =
          'File: usa percorsi assoluti dentro /home/u/sviluppo; '
          'altrove il salvataggio si perde.';
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(
            tools: config.name == 'pdfcraft'
                ? const [
                    {
                      'name': 'doc_save',
                      'description': 'Save the document',
                      'inputSchema': {'type': 'object'},
                    },
                    // No description: the fallback still gets the hint.
                    {
                      'name': 'doc_open',
                      'inputSchema': {'type': 'object'},
                    },
                  ]
                : const [_listTool],
          ),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'pdfcraft', command: 'fake', hint: hint),
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      final byName = {
        for (final schema in registry.toolSchemas)
          _toolName(schema): _toolDescription(schema),
      };
      expect(byName['mcp__pdfcraft__doc_save'], 'Save the document\n$hint');
      expect(
        byName['mcp__pdfcraft__doc_open'],
        'Tool "doc_open" from the pdfcraft server.\n$hint',
      );
      expect(byName['mcp__files__list_dir'], 'List a directory');
    });

    test(
      'a call outside the allowlist is refused and never reaches the server',
      () async {
        final transport = FakeMcpTransport(tools: _manyTools, reply: 'done');
        final registry = McpRegistry(
          connect: (config) async =>
              McpClient(config: config, transport: transport),
        );
        await registry.connectAll(const [
          McpServerConfig(
            name: 'pdfcraft',
            command: 'fake',
            allowedTools: _allowed,
          ),
        ]);
        addTearDown(registry.disposeAll);

        // A model that read the name somewhere else (an old transcript, the
        // server's own docs) still cannot reach a hidden tool.
        final refused = await registry.call('mcp__pdfcraft__cmd_7', '{}');
        // Refused before the arguments are even read.
        final refusedBadJson = await registry.call(
          'mcp__pdfcraft__cmd_8',
          '{not json',
        );
        final allowed = await registry.call(
          'mcp__pdfcraft__command_list',
          '{}',
        );

        expect(refused.ok, isFalse);
        expect(
          refused.output,
          'Refused: the tool "cmd_7" is not enabled for the MCP server '
          '"pdfcraft".',
        );
        expect(refusedBadJson.ok, isFalse);
        expect(refusedBadJson.output, startsWith('Refused: the tool "cmd_8"'));
        expect(allowed.ok, isTrue);
        // Only the allowed call travelled: the recorder works, and the
        // refused ones never left the registry.
        expect(transport.called, ['command_list']);
      },
    );

    test(
      'timeoutSeconds bounds a spawned server instead of the 30 s default',
      () async {
        // A real process that never answers and exits on its own after 5 s,
        // so nothing outlives the test. With the default 30 s the handshake
        // would end on the exit instead of on the timeout.
        final registry = McpRegistry();
        await registry.connectAll(const [
          McpServerConfig(
            name: 'mute',
            command: '/bin/sh',
            args: ['-c', 'exec sleep 5'],
            timeoutSeconds: 1,
          ),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.connectedServers, isEmpty);
        expect(registry.failures['mute'], contains('within 1s'));
      },
      timeout: const Timeout(Duration(seconds: 15)),
    );
  });

  group('the agent path end to end', () {
    test('a native mcp__ call becomes an executed MCP tool result', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(
            tools: const [_listTool],
            reply: 'listing done',
          ),
        ),
      );
      await registry.connectAll(const [
        // Trusted: the executor's trust gate (see mcp_trust_gate_test.dart)
        // would otherwise refuse this, which is the point of that gate.
        McpServerConfig(name: 'files', command: 'fake', trusted: true),
      ]);
      addTearDown(registry.disposeAll);

      // 1. The model emits a native tool call with the namespaced name.
      final calls = ToolCallParser().parseNative(const [
        NativeToolCall(
          id: 'c1',
          name: 'mcp__files__list_dir',
          arguments: '{"path":"/tmp"}',
        ),
      ]);
      expect(calls.single.tool, ToolType.mcp);
      expect(calls.single.mcpTool, 'mcp__files__list_dir');

      // 2. The executor routes it to the registry instead of a built-in.
      final executor = AgentToolExecutor(
        workspaceRoot: '/tmp',
        runCommand: (_) async => ProcessRunResult.ok('should not run'),
        mcpRegistry: registry,
      );
      final result = await executor.execute(calls.single);

      expect(result.ok, isTrue);
      expect(result.output, 'listing done');
    });

    test(
      'without a registry an MCP call says so instead of crashing',
      () async {
        final calls = ToolCallParser().parseNative(const [
          NativeToolCall(
            id: 'c1',
            name: 'mcp__files__list_dir',
            arguments: '{}',
          ),
        ]);
        final executor = AgentToolExecutor(
          workspaceRoot: '/tmp',
          runCommand: (_) async => ProcessRunResult.ok(''),
        );

        final result = await executor.execute(calls.single);

        expect(result.ok, isFalse);
        expect(result.output, contains('No MCP servers'));
      },
    );
  });

  group('connectAll reconciles instead of restarting everything', () {
    const files = McpServerConfig(name: 'files', command: 'fake', args: ['a']);
    const git = McpServerConfig(name: 'git', command: 'fake');

    test('toggling trust keeps the running server', () async {
      // The old connectAll killed and respawned every server on any edit:
      // one trust switch cost every integration its state.
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      await registry.connectAll([files.copyWith(trusted: true)]);

      expect(spawner.started, hasLength(1));
      expect(spawner.transports.single.disposed, isFalse);
      expect(registry.isTrusted('mcp__files__list_dir'), isTrue);
    });

    test('a new allowlist applies to the running server at once', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      expect(registry.toolSchemas, hasLength(2));
      await registry.connectAll([
        files.copyWith(allowedTools: const ['list_dir']),
      ]);

      expect(spawner.started, hasLength(1));
      expect(registry.toolSchemas.map((s) => (s['function'] as Map)['name']), [
        'mcp__files__list_dir',
      ]);
    });

    test('a new timeout reaches the running client', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      await registry.connectAll([files.copyWith(timeoutSeconds: 120)]);

      expect(spawner.started, hasLength(1));
      expect(spawner.clients.single.timeout, const Duration(seconds: 120));

      // Unset again: back to the default, still the same process.
      await registry.connectAll(const [files]);
      expect(spawner.started, hasLength(1));
      expect(spawner.clients.single.timeout, const Duration(seconds: 30));
    });

    test('a changed command line restarts that server only', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files, git]);
      await registry.connectAll([
        files.copyWith(args: const ['b']),
        git,
      ]);

      expect(spawner.started.map((c) => c.name), ['files', 'git', 'files']);
      expect(spawner.started.last.args, ['b']);
      expect(spawner.transports[0].disposed, isTrue);
      expect(spawner.transports[1].disposed, isFalse);
      // Settings order, not "kept first": the catalogue does not depend on
      // which server happened to be running already.
      expect(registry.connectedServers, ['files', 'git']);
    });

    test('removed, disabled and renamed servers are shut down', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [
        files,
        git,
        McpServerConfig(name: 'notes', command: 'fake'),
      ]);
      await registry.connectAll([
        files.copyWith(enabled: false),
        // git is gone from the list.
        const McpServerConfig(name: 'notes2', command: 'fake'),
      ]);

      expect(spawner.transports.take(3).map((t) => t.disposed), [
        true,
        true,
        true,
      ]);
      expect(spawner.started.map((c) => c.name).last, 'notes2');
      expect(registry.connectedServers, ['notes2']);
      // Disabled is a choice, not a failure.
      expect(registry.failures, isEmpty);
    });

    test(
      'a server that will not start leaves the running ones alone',
      () async {
        final spawner = _Spawner(failing: {'broken'});
        final registry = McpRegistry(connect: spawner.call);
        addTearDown(registry.disposeAll);

        await registry.connectAll(const [files]);
        await registry.connectAll(const [
          files,
          McpServerConfig(name: 'broken', command: 'nope'),
        ]);

        expect(registry.connectedServers, ['files']);
        expect(registry.failures.keys, ['broken']);
        expect(spawner.transports.single.disposed, isFalse);

        // Taking the broken server out clears its failure too.
        await registry.connectAll(const [files]);
        expect(registry.failures, isEmpty);
      },
    );

    test(
      'a server whose handshake fails is shut down, not left running',
      () async {
        // The process started and only the handshake failed (a timeout, an
        // error reply). Kept nowhere, it lived until the app exited, and every
        // later save of the server list started one more.
        final spawner = _Spawner(handshakeFailing: {'files'});
        final registry = McpRegistry(connect: spawner.call);
        addTearDown(registry.disposeAll);

        await registry.connectAll(const [files]);
        await registry.connectAll(const [files, git]);

        expect(registry.failures.keys, ['files']);
        expect(registry.connectedServers, ['git']);
        expect(spawner.started.map((c) => c.name), ['files', 'files', 'git']);
        expect(spawner.transports.map((t) => t.disposed), [true, true, false]);
      },
    );

    test('a server that died is started again, not kept', () async {
      // Restart-all used to revive a crashed server on any settings edit;
      // keeping a dead client would leave it dead until the app restarts.
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      spawner.transports.single.die();
      await pumpEventQueue();
      await registry.connectAll(const [files]);

      expect(spawner.started, hasLength(2));
      expect(registry.connectedServers, ['files']);
      final reply = await registry.call('mcp__files__list_dir', '{}');
      expect(reply.ok, isTrue);
    });

    test('disposeAll waits for the reconcile in flight and shuts down what '
        'it published', () async {
      // Teardown during a slow handshake: the reconcile published its new
      // client while disposeAll was still walking the list (a concurrent
      // modification), and that client outlived the registry.
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      await registry.connectAll(const [files]);
      final hold = spawner.transports.single.holdDispose = Completer<void>();
      final gate = spawner.gate = Completer<void>();
      final stuck = registry.connectAll(const [files, git]);
      await pumpEventQueue();

      final disposing = registry.disposeAll();
      // Unreachable from the call on, before any process has exited.
      expect(registry.connectedServers, isEmpty);
      expect(registry.toolSchemas, isEmpty);

      gate.complete();
      await pumpEventQueue();
      hold.complete();
      await Future.wait([stuck, disposing]);

      expect(spawner.started.map((c) => c.name), ['files', 'git']);
      expect(spawner.transports.map((t) => t.disposed), [true, true]);
      expect(registry.connectedServers, isEmpty);
      expect(registry.failures, isEmpty);
    });

    test('overlapping reconciles never start the same server twice', () async {
      // Settings can change again while a slow server is still handshaking.
      // Two reconciles reading the same "running" list would both start it:
      // two processes, and the same tool names twice in the catalogue.
      final spawner = _Spawner()..gate = Completer<void>();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      final first = registry.connectAll(const [files]);
      final second = registry.connectAll(const [files, git]);
      await pumpEventQueue();
      spawner.gate!.complete();
      await Future.wait([first, second]);

      expect(spawner.started.map((c) => c.name), ['files', 'git']);
      expect(registry.connectedServers, ['files', 'git']);
      expect(registry.toolSchemas, hasLength(4));
    });
  });

  group('a change that narrows applies while a reconcile is still running', () {
    // One hung server holds a reconcile for its whole timeout (initialize and
    // tools/list each wait up to 120 s). The trust gate is a deterministic
    // block: revoking trust, disabling a server or removing a tool from its
    // allowlist cannot wait behind that handshake.
    const files = McpServerConfig(
      name: 'files',
      command: 'fake',
      args: ['a'],
      trusted: true,
    );
    const git = McpServerConfig(name: 'git', command: 'fake');

    /// `running` is up; the next reconcile is stuck connecting `git`.
    Future<({_Spawner spawner, McpRegistry registry, Future<void> stuck})>
    stuckReconcile(McpServerConfig running) async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);
      await registry.connectAll([running]);
      final gate = spawner.gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final stuck = registry.connectAll([running, git]);
      await pumpEventQueue();
      expect(spawner.started.map((c) => c.name), ['files', 'git']);
      return (spawner: spawner, registry: registry, stuck: stuck);
    }

    test('revoking trust is effective before the reconcile ends', () async {
      final s = await stuckReconcile(files);
      expect(s.registry.isTrusted('mcp__files__list_dir'), isTrue);

      final second = s.registry.connectAll([files.copyWith(trusted: false)]);

      // No await: the server is still running, but it is no longer trusted.
      expect(s.registry.isTrusted('mcp__files__list_dir'), isFalse);

      s.spawner.gate!.complete();
      await Future.wait([s.stuck, second]);
      expect(s.registry.isTrusted('mcp__files__list_dir'), isFalse);
      expect(s.registry.connectedServers, ['files']);
      // The same process the whole time.
      expect(s.spawner.started.where((c) => c.name == 'files'), hasLength(1));
      expect(s.spawner.transports.first.disposed, isFalse);
    });

    test('a narrowed allowlist hides and refuses the tool at once', () async {
      final s = await stuckReconcile(files);

      final second = s.registry.connectAll([
        files.copyWith(allowedTools: const ['list_dir']),
      ]);

      expect(s.registry.toolSchemas.map(_toolName), ['mcp__files__list_dir']);
      expect(s.registry.toolCountByServer, {'files': 1});
      final refused = await s.registry.call('mcp__files__read_file', '{}');
      expect(refused.ok, isFalse);
      expect(refused.output, contains('not enabled'));
      expect(s.spawner.transports.first.called, isEmpty);

      s.spawner.gate!.complete();
      await Future.wait([s.stuck, second]);
      expect(s.registry.toolSchemas.map(_toolName), ['mcp__files__list_dir']);
      expect(s.spawner.transports.first.called, isEmpty);
    });

    test('a disabled server is unreachable at once', () async {
      final s = await stuckReconcile(files);

      final second = s.registry.connectAll([
        files.copyWith(enabled: false),
        git,
      ]);

      expect(s.registry.toolSchemas, isEmpty);
      expect(s.registry.connectedServers, isEmpty);
      expect(s.registry.isTrusted('mcp__files__list_dir'), isFalse);
      final reply = await s.registry.call('mcp__files__list_dir', '{}');
      expect(reply.ok, isFalse);
      expect(reply.output, contains('not connected'));
      expect(s.spawner.transports.first.called, isEmpty);

      s.spawner.gate!.complete();
      await Future.wait([s.stuck, second]);
      expect(s.registry.connectedServers, ['git']);
      expect(s.spawner.transports.first.disposed, isTrue);
    });

    test('a server whose process changes is unreachable at once', () async {
      // The roots sync dropping a --filesystem, or args edited by hand: the
      // running process keeps the wider sandbox (and the old hint in its
      // descriptions) until the queue reaches the restart.
      final s = await stuckReconcile(files);

      final second = s.registry.connectAll([
        files.copyWith(args: const ['b']),
        git,
      ]);

      expect(s.registry.connectedServers, isEmpty);
      expect(s.registry.toolSchemas, isEmpty);
      expect(s.registry.isTrusted('mcp__files__list_dir'), isFalse);
      final reply = await s.registry.call('mcp__files__list_dir', '{}');
      expect(reply.ok, isFalse);
      expect(reply.output, contains('not connected'));
      expect(s.spawner.transports.first.called, isEmpty);

      s.spawner.gate!.complete();
      await Future.wait([s.stuck, second]);
      expect(s.registry.connectedServers, ['files', 'git']);
      expect(s.spawner.transports.first.disposed, isTrue);
      expect(s.spawner.started.last.args, ['b']);
      expect(s.spawner.transports.first.called, isEmpty);
    });

    test('a wider setting waits for the reconcile that applies it', () async {
      // Narrowing cannot wait, widening can: nothing is granted that the
      // published server was not already allowed.
      final narrow = files.copyWith(
        trusted: false,
        allowedTools: const ['list_dir'],
      );
      final s = await stuckReconcile(narrow);

      final second = s.registry.connectAll([files]);

      expect(s.registry.isTrusted('mcp__files__list_dir'), isFalse);
      expect(s.registry.toolSchemas.map(_toolName), ['mcp__files__list_dir']);
      final refused = await s.registry.call('mcp__files__read_file', '{}');
      expect(refused.ok, isFalse);
      expect(s.spawner.transports.first.called, isEmpty);

      s.spawner.gate!.complete();
      await Future.wait([s.stuck, second]);
      expect(s.registry.isTrusted('mcp__files__list_dir'), isTrue);
      expect(s.registry.toolSchemas, hasLength(2));
    });
  });

  group('prompts', () {
    McpRegistry registryWith(Map<String, FakeMcpTransport> servers) =>
        McpRegistry(
          connect: (config) async =>
              McpClient(config: config, transport: servers[config.name]!),
        );

    test('lists the prompts of live servers, by server slug', () async {
      final registry = registryWith({
        'vectorcraft': FakeMcpTransport(
          prompts: [
            {'name': 'poster'},
            {'name': 'recolor'},
          ],
        ),
        'files': FakeMcpTransport(tools: const [_listTool]),
      });
      await registry.connectAll([
        McpServerConfig(name: 'vectorcraft', command: 'fake'),
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      expect(
        [for (final p in registry.prompts) '${p.server}:${p.prompt.name}'],
        ['vectorcraft:poster', 'vectorcraft:recolor'],
      );
    });

    test(
      'getPrompt reaches the server; a gone one is a clear refusal',
      () async {
        final registry = registryWith({
          'vectorcraft': FakeMcpTransport(
            prompts: [
              {'name': 'poster'},
            ],
            promptMessages: {
              'poster': [
                {
                  'role': 'user',
                  'content': {'type': 'text', 'text': 'Fai una locandina'},
                },
              ],
            },
          ),
        });
        final config = McpServerConfig(name: 'vectorcraft', command: 'fake');
        await registry.connectAll([config]);
        expect(
          await registry.getPrompt('vectorcraft', 'poster', const {}),
          'Fai una locandina',
        );

        await registry.connectAll(const []);
        expect(registry.prompts, isEmpty);
        await expectLater(
          registry.getPrompt('vectorcraft', 'poster', const {}),
          throwsA(
            isA<McpException>().having(
              (e) => e.message,
              'message',
              'Il server vectorcraft non è collegato.',
            ),
          ),
        );
      },
    );
  });
}
