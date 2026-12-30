import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:brainiac_plus/core/services/inference_scope.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_watch.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

const _png = 'iVBORw0KGgo=';

/// The first bytes of a PNG of 720 by 480: enough to read its size.
const _wide = 'iVBORw0KGgoAAAANSUhEUgAAAtAAAAHg';

/// A program that says how far it is, and has a picture of its document.
class _Program implements McpTransport {
  final _out = StreamController<String>.broadcast();
  final sent = <Map<String, dynamic>>[];

  /// The document it describes, when it has one: each change adds a layer.
  List<List<int>>? layers;
  List<Map<String, dynamic>> get calls => [
    for (final m in sent)
      if (m['method'] == 'tools/call') (m['params'] as Map).cast(),
  ];

  @override
  Stream<String> get lines => _out.stream;
  @override
  Future<void> get closed => Completer<void>().future;
  @override
  Future<void> dispose() async {}

  @override
  void send(String message) {
    final m = jsonDecode(message) as Map<String, dynamic>;
    sent.add(m);
    if (m['id'] == null) return;
    scheduleMicrotask(() => _answer(m));
  }

  void _emit(Map<String, dynamic> m) =>
      _out.add(jsonEncode({'jsonrpc': '2.0', ...m}));

  void _answer(Map<String, dynamic> m) {
    final params = (m['params'] as Map?) ?? const {};
    if (params['name'] == 'command_run') layers?.add([90, 60, 180, 60]);
    Map<String, dynamic> tool(String name, {bool reads = false}) => {
      'name': name,
      'inputSchema': {
        'type': 'object',
        'properties': {
          if (name == 'render_preview') 'max_side': {'type': 'integer'},
        },
      },
      if (reads) 'annotations': {'readOnlyHint': true},
    };
    final token = (params['_meta'] as Map?)?['progressToken'];
    if (token != null) {
      _emit({
        'method': 'notifications/progress',
        'params': {
          'progressToken': token,
          'progress': 3,
          'total': 4,
          'message': 'page 3',
        },
      });
    }
    _emit({
      'id': m['id'],
      'result': switch (m['method']) {
        'initialize' => {
          'protocolVersion': kMcpProtocolVersion,
          'capabilities': {'tools': <String, dynamic>{}},
        },
        'tools/list' => {
          'tools': [
            tool('command_run'),
            tool('doc_save'),
            tool('doc_inspect', reads: true),
            tool('render_preview', reads: true),
          ],
        },
        _ => {
          'content': [
            if (params['name'] == 'render_preview')
              {
                'type': 'image',
                'mimeType': 'image/png',
                'data': layers == null ? _png : _wide,
              }
            else if (params['name'] == 'doc_inspect' && layers != null)
              {
                'type': 'text',
                'text': jsonEncode({
                  'name': 'Untitled',
                  'width': 900,
                  'height': 600,
                  'layers': [
                    for (final (i, at) in layers!.indexed)
                      {'id': i, 'name': 'Layer $i', 'bounds': at},
                  ],
                }),
              }
            else
              {'type': 'text', 'text': 'fatto'},
          ],
        },
      },
    });
  }
}

void main() {
  late _Program program;
  late McpRegistry registry;
  late InferenceScope scope;

  Future<void> connect(McpServerConfig config) async {
    program = _Program();
    scope = InferenceScope(ScopeKind.chat);
    registry = McpRegistry(
      connect: (c) async => McpClient(config: c, transport: program),
    );
    addTearDown(registry.disposeAll);
    await registry.connectAll([config]);
  }

  McpServerConfig photo({bool trusted = true}) =>
      craftMcpServer(craftAppById('photocraft')!, const [], trusted: trusted);

  Future<({bool ok, String output})> run(
    String tool, {
    McpConfirmation? confirm,
    Map<String, Object?> args = const {},
  }) => scope.run(() async {
    final r =
        await AgentToolExecutor(
          workspaceRoot: '/tmp',
          runCommand: (_) async => ProcessRunResult.ok(''),
          mcpRegistry: registry,
          confirmMcpCall: confirm,
        ).execute(
          AgentToolCall(
            tool: ToolType.mcp,
            mcpTool: tool,
            mcpArguments: jsonEncode(args),
          ),
        );
    return (ok: r.ok, output: r.output);
  });
  ToolWork work() => ToolActivity.instance.worksOf(scope.id).single;
  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 700));

  test('a change is shown with its progress, then its picture', () async {
    await connect(photo());
    final r = await run(
      'mcp__photocraft__command_run',
      args: {'id': 'image.crop'},
    );
    expect(r.output, 'fatto');
    final op = work().current!;
    expect((op.words.title, op.phase), ('image crop', OperationPhase.done));
    expect((op.progress, op.note), (0.75, 'page 3'));
    expect(work().place, isNull, reason: 'nobody saw a window');
    await quiet();
    expect(work().image, base64Decode(_png));
    expect(program.calls.last['name'], 'render_preview');
    expect(program.calls.last['arguments'], {'max_side': 720});
    expect(work().count, 1, reason: 'the picture is not the agent\'s');
  });

  test('a burst takes one picture, a reading takes none', () async {
    await connect(photo());
    await run('mcp__photocraft__doc_inspect');
    await quiet();
    expect(program.calls, hasLength(1));
    await run('mcp__photocraft__command_run');
    await run('mcp__photocraft__command_run');
    await quiet();
    expect(program.calls.map((c) => c['name']), [
      'doc_inspect',
      // Once per burst, before the first change.
      'doc_inspect',
      'command_run',
      'command_run',
      'render_preview',
    ]);
  });

  test('the picture is marked where the agent changed the document', () async {
    await connect(photo());
    program.layers = [
      [0, 0, 900, 600],
    ];
    await run('mcp__photocraft__command_run');
    await quiet();
    final mark = work().marks.single;
    expect(mark.name, 'Layer 1');
    expect(mark.at, const Rect.fromLTRB(.1, .1, .3, .2));

    // The next one is told apart from what was there.
    program.layers!.last = [0, 0, 9, 6];
    await run('mcp__photocraft__command_run');
    await quiet();
    expect(work().marks.single.name, 'Layer 2');

    // A save moves nothing: what was touched last stays in sight.
    await run('mcp__photocraft__doc_save');
    await quiet();
    expect(work().marks.single.name, 'Layer 2');
  });

  test('any other program shows its work once its server is trusted', () async {
    await connect(
      const McpServerConfig(name: 'notes', command: 'x', trusted: true),
    );
    await run('mcp__notes__command_run');
    await quiet();
    expect(program.calls.last['name'], 'render_preview');
    expect(work().image, isNotNull);
  });

  test('a server nobody trusts gets only the agent\'s calls', () async {
    await connect(const McpServerConfig(name: 'notes', command: 'x'));
    await run('mcp__notes__command_run', confirm: (_, _, _) async => true);
    await quiet();
    expect(program.calls, hasLength(1));
    expect(work().image, isNull);
  });

  test('it waits for the person\'s yes, and says a no', () async {
    await connect(photo(trusted: false));
    OperationPhase? seen;
    await run(
      'mcp__photocraft__command_run',
      confirm: (_, _, _) async {
        seen = work().current!.phase;
        return false;
      },
    );
    expect(seen, OperationPhase.waiting);
    expect(work().current!.phase, OperationPhase.refused);
    expect(program.calls, isEmpty);
  });

  test('a call that reaches no server opens no card', () async {
    await connect(photo());
    await run('mcp__ghost__x');
    await connect(photo(trusted: false));
    await run('mcp__photocraft__command_run');
    expect(ToolActivity.instance.worksOf(scope.id), isEmpty);
  });

  test('without a listener no progress token leaves', () async {
    await connect(photo());
    await registry.call('mcp__photocraft__command_run', '{}');
    expect(program.calls.single.containsKey('_meta'), isFalse);
  });

  test('the picture must cost nothing: no tool that changes or that wants '
      'arguments', () {
    McpTool tool(
      String name, {
      bool readOnly = true,
      Map<String, dynamic> schema = const {},
    }) => McpTool(
      name: name,
      description: '',
      inputSchema: schema,
      readOnly: readOnly,
    );
    final writes = [tool('render_page', readOnly: false)];
    expect(pictureCallOf(writes), isNull);
    expect(pictureCallOf(writes, known: true)!.tool, 'render_page');
    expect(
      pictureCallOf([
        tool(
          'screenshot',
          schema: {
            'required': ['path'],
          },
        ),
      ]),
      isNull,
    );
    expect(
      pictureCallOf([tool('get_viewport_screenshot', readOnly: false)])!.tool,
      'get_viewport_screenshot',
    );
  });
}
