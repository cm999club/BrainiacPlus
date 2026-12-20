import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/config/app_version.dart';
import 'package:brainiac_plus/core/gateway/gateway_core_router.dart';
import 'package:brainiac_plus/core/gateway/gateway_mcp_backend.dart';
import 'package:brainiac_plus/core/gateway/gateway_rpc_channel.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_factory.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il client dei test del server stdio: righe JSON su flussi di byte, come
/// stdin e stdout, senza passare dal backend.
class _Wire {
  final toServer = StreamController<List<int>>();
  final fromServer = StreamController<List<int>>();
  final _pending = <Object, Completer<Map<String, dynamic>>>{};
  var _next = 0;

  _Wire() {
    fromServer.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final message = jsonDecode(line) as Map<String, dynamic>;
          final id = message['id'];
          if (id != null) _pending.remove(id)?.complete(message);
        });
  }

  Future<Object?> request(String method, [Map<String, Object?>? params]) async {
    final id = ++_next;
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    toServer.add(
      utf8.encode(
        '${jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params})}\n',
      ),
    );
    final message = await reply.future.timeout(const Duration(seconds: 5));
    return message['result'];
  }

  Future<void> handshake() async {
    await request('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'test', 'version': '0'},
    });
    toServer.add(
      utf8.encode(
        '${jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'})}\n',
      ),
    );
    await pumpEventQueue();
  }

  Future<void> close() async {
    await toServer.close();
    await fromServer.close();
  }
}

Future<List<String>?> _probe(String baseUrl) async =>
    baseUrl.contains('8081') ? const ['qwen3.8-27b'] : null;

void main() {
  late Directory dataDir;
  late Directory sandbox;
  late McpServerPaths paths;
  late _Wire wire;
  late GatewayMcpBackend backend;

  setUp(() async {
    dataDir = Directory.systemTemp.createTempSync('gw_mcp_data');
    sandbox = Directory.systemTemp.createTempSync('gw_mcp_sandbox');

    // Il mondo di prova: un progetto noto, due chat, di cui una con byte
    // scomodi, e un fatto in memoria.
    final project = Directory('${sandbox.path}/demo')..createSync();
    File('${project.path}/pubspec.yaml').writeAsStringSync('name: demo\n');
    Directory('${project.path}/lib').createSync();
    File(
      '${project.path}/lib/main.dart',
    ).writeAsStringSync("import 'a.dart';\nvoid main() {}\n");
    File('${project.path}/lib/a.dart').writeAsStringSync('const a = 1;\n');
    Directory('${project.path}/.brainiac').createSync();
    File(
      '${project.path}/.brainiac/description.md',
    ).writeAsStringSync('Un progetto di prova.');
    File(
      '${project.path}/.brainiac/memory.md',
    ).writeAsStringSync('- [2026-10-01] un fatto\n');

    File('${dataDir.path}/chat_sessions.json').writeAsStringSync(
      jsonEncode({
        'activeId': 's2',
        'sessions': [
          {
            'id': 's1',
            'title': 'Prima',
            'createdAt': '2026-10-01T10:00:00.000',
          },
          {
            'id': 's2',
            'title': 'Seconda',
            'createdAt': '2026-10-02T10:00:00.000',
          },
        ],
      }),
    );
    File('${dataDir.path}/chat_history_s1.json').writeAsStringSync(
      jsonEncode([
        {
          'id': 'm1',
          'role': 'user',
          'content': 'nul\u0000 emoji \u{1F680} riga\r\ndue   fine',
          'timestamp': '2026-10-01T10:00:00.000',
        },
        {
          'id': 'm2',
          'role': 'assistant',
          'content': 'ok',
          'timestamp': '2026-10-01T10:00:01.000',
        },
      ]),
    );

    paths = McpServerPaths(
      appSupportDir: dataDir,
      projectRoots: [sandbox.path],
      sandboxRoot: sandbox.path,
      spoolDir: Directory('${dataDir.path}/mcp-spool'),
      runMemory: ['${dataDir.path}/.brainiac/knowledge_graph.json'],
    );

    wire = _Wire();
    buildBrainiacMcpServer(
      input: wire.toServer.stream,
      output: wire.fromServer.sink,
      paths: paths,
      appRunning: () => true,
      probe: _probe,
    );
    await wire.handshake();
    backend = await GatewayMcpBackend.start(
      paths,
      appRunning: () => true,
      probe: _probe,
    );
  });

  tearDown(() async {
    await backend.close();
    await wire.close();
    for (final d in [dataDir, sandbox]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  Future<void> sameTool(String name, Map<String, Object?> args) async {
    final viaStdio = await wire.request('tools/call', {
      'name': name,
      'arguments': args,
    });
    final viaBackend = await backend.callTool(name, args);
    // Il nome del file della richiesta porta i microsecondi di adesso.
    String stable(Object? v) =>
        jsonEncode(v).replaceAll(RegExp(r'\d{10,}\.json'), 'N.json');
    expect(stable(viaBackend), stable(viaStdio), reason: name);
  }

  group('parity', () {
    test('every tool answers exactly like the stdio server', () async {
      final project = '${sandbox.path}/demo';
      expect(
        jsonEncode(await backend.listTools()),
        jsonEncode(await wire.request('tools/list')),
      );
      await sameTool('list_projects', {});
      await sameTool('list_chats', {});
      await sameTool('read_chat', {'session_id': 's1'});
      await sameTool('read_memory', {});
      await sameTool('read_memory', {'project_path': project});
      await sameTool('agent_runs', {});
      await sameTool('project_context', {'project_path': project});
      await sameTool('code_map', {'project_path': project});
      await sameTool('code_dependents', {
        'project_path': project,
        'path': 'lib/a.dart',
      });
      await sameTool('backend_status', {});
      await sameTool('remember', {'fact': 'prova dal test'});
      await sameTool('enqueue_agent', {
        'prompt': 'fai una cosa',
        'project_path': project,
      });
      // E un rifiuto resta un risultato `isError`, uguale.
      await sameTool('read_chat', {'session_id': '../fuori'});
    });

    test('parity for the 4 resources and the templates', () async {
      final project = '${sandbox.path}/demo';
      expect(
        jsonEncode(await backend.listResources()),
        jsonEncode(await wire.request('resources/list')),
      );
      expect(
        jsonEncode(await backend.listResourceTemplates()),
        jsonEncode(await wire.request('resources/templates/list')),
      );
      for (final uri in [
        'brainiac://memory/global',
        'brainiac://runs',
        'brainiac://chat/s1',
        'brainiac://project-context/${Uri.encodeComponent(project)}',
      ]) {
        expect(
          jsonEncode(await backend.readResource(uri)),
          jsonEncode(await wire.request('resources/read', {'uri': uri})),
          reason: uri,
        );
      }
    });

    test('TestParityKeepsControlCharacters', () async {
      final viaBackend = await backend.callTool('read_chat', {
        'session_id': 's1',
      });
      final viaStdio = await wire.request('tools/call', {
        'name': 'read_chat',
        'arguments': {'session_id': 's1'},
      });
      expect(jsonEncode(viaBackend), jsonEncode(viaStdio));
      final text = jsonEncode(viaBackend);
      // I byte scomodi arrivano, sul filo come escape JSON.
      expect(text, contains(r'nul\u0000 emoji'));
      expect(text, contains('\u{1F680}'));
      expect(text, contains(r'riga\r\ndue'));
      final body =
          ((viaBackend['content']! as List).first as Map)['text']! as String;
      expect(body, contains('nul\u0000 emoji \u{1F680} riga\r\ndue'));
    });
  });

  group('router', () {
    late StreamController<List<int>> toCore;
    late StreamController<List<int>> fromCore;
    late GatewayRpcChannel channel;
    late List<(String, DateTime)> seen;
    late int hellos;
    late Future<Map<String, dynamic>> Function(
      String method,
      Map<String, Object?> params,
    )
    ask;

    setUp(() {
      toCore = StreamController<List<int>>();
      fromCore = StreamController<List<int>>();
      channel = GatewayRpcChannel(toCore.stream, fromCore.sink);
      seen = [];
      hellos = 0;
      GatewayCoreRouter(
        mcp: backend,
        seen: (id, at) => seen.add((id, at)),
        coreVersion: kAppVersion,
        onHello: (_) => hellos++,
      ).attach(channel);
      final replies = <Map<String, dynamic>>[];
      final wake = StreamController<void>.broadcast();
      fromCore.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            replies.add(jsonDecode(line) as Map<String, dynamic>);
            wake.add(null);
          });
      var id = 0;
      ask = (method, params) async {
        toCore.add(
          utf8.encode(
            '${jsonEncode({'jsonrpc': '2.0', 'id': ++id, 'method': method, 'params': params})}\n',
          ),
        );
        while (replies.isEmpty) {
          await wake.stream.first.timeout(const Duration(seconds: 5));
        }
        return replies.removeAt(0);
      };
    });

    tearDown(() async {
      await channel.close();
      await toCore.close();
    });

    test('router answers hello with kGatewayProtocol', () async {
      final reply = await ask('hello', {'protocol': 1, 'gateway': '0.1.0'});
      expect(reply['result'], {
        'protocol': kGatewayProtocol,
        'core': kAppVersion,
      });
      expect(hellos, 1);
    });

    test('mcp requests return the backend maps unchanged', () async {
      final tools = await ask('mcp.tools.list', {});
      expect(
        jsonEncode(tools['result']),
        jsonEncode(await backend.listTools()),
      );

      final call = await ask('mcp.tools.call', {
        'client': 'c1',
        'name': 'read_chat',
        'arguments': {'session_id': 's1'},
      });
      expect(
        jsonEncode(call['result']),
        jsonEncode(await backend.callTool('read_chat', {'session_id': 's1'})),
      );

      final templates = await ask('mcp.resources.templates', {});
      expect(
        jsonEncode(templates['result']),
        jsonEncode(await backend.listResourceTemplates()),
      );
      final list = await ask('mcp.resources.list', {});
      expect(
        jsonEncode(list['result']),
        jsonEncode(await backend.listResources()),
      );
      final read = await ask('mcp.resources.read', {
        'client': 'c1',
        'uri': 'brainiac://runs',
      });
      expect(
        jsonEncode(read['result']),
        jsonEncode(await backend.readResource('brainiac://runs')),
      );
    });

    test('mcp.server.info repeats the initialize result', () async {
      final reply = await ask('mcp.server.info', {});
      final info = reply['result'] as Map<String, dynamic>;
      expect(info['name'], 'brainiacplus');
      expect(info['version'], isNotEmpty);
      expect(info['instructions'], isNotEmpty);
      expect(jsonEncode(info), jsonEncode(await backend.serverInfo()));
    });

    test('bad params are a domain error, not a crash', () async {
      final reply = await ask('mcp.tools.call', {'client': 'c1'});
      expect(reply['error'], containsPair('code', -32000));
      expect((reply['error'] as Map)['data'], {'code': 'invalidParams'});
    });

    test('client.seen reports who was seen', () async {
      toCore.add(
        utf8.encode(
          '${jsonEncode({
            'jsonrpc': '2.0',
            'method': 'client.seen',
            'params': {'client': 'c1', 'at': '2026-11-23T10:00:00Z'},
          })}\n',
        ),
      );
      await pumpEventQueue();
      expect(seen, [('c1', DateTime.utc(2026, 11, 23, 10))]);
    });
  });

  group('contract fixtures', () {
    // Il mondo vuoto e deterministico: nessun progetto, percorsi fissi.
    Future<(GatewayMcpBackend, Directory)> emptyWorld() async {
      final data = Directory.systemTemp.createTempSync('gw_mcp_empty');
      final backend = await GatewayMcpBackend.start(
        McpServerPaths(
          appSupportDir: data,
          projectRoots: const ['/brainiac-contract/agent_workspace'],
          sandboxRoot: '/brainiac-contract/agent_workspace',
          spoolDir: Directory('${data.path}/mcp-spool'),
          runMemory: const [],
        ),
        probe: _probe,
      );
      return (backend, data);
    }

    test('mcp.tools.list.response.json and mcp.tools.call.json do not '
        'drift from the real server', () async {
      final (backend, data) = await emptyWorld();
      addTearDown(() async {
        await backend.close();
        data.deleteSync(recursive: true);
      });

      final list = {
        'jsonrpc': '2.0',
        'id': 1,
        'result': await backend.listTools(),
      };
      expect(
        File(
          'gateway/contract/mcp.tools.list.response.json',
        ).readAsStringSync(),
        '${jsonEncode(list)}\n',
      );

      final info = {
        'jsonrpc': '2.0',
        'id': 1,
        'result': await backend.serverInfo(),
      };
      expect(
        File('gateway/contract/mcp.server.info.json').readAsStringSync(),
        '${jsonEncode(info)}\n',
      );

      final params = {
        'client': 'c1',
        'name': 'list_projects',
        'arguments': <String, Object?>{},
      };
      final call = {
        'request': {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'mcp.tools.call',
          'params': params,
        },
        'response': {
          'jsonrpc': '2.0',
          'id': 1,
          'result': await backend.callTool('list_projects', const {}),
        },
      };
      expect(
        File('gateway/contract/mcp.tools.call.json').readAsStringSync(),
        '${jsonEncode(call)}\n',
      );
    });
  });
}
