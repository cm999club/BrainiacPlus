import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/app_control.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_server.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_spool.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:flutter_test/flutter_test.dart';

/// L'app finta: ricorda cosa le si chiede e risponde come le si dice.
class _FakeApp implements AppControl {
  final calls = <String>[];
  AppControlShot? shot = AppControlShot(
    png: Uint8List.fromList([137, 80, 78, 71]),
    width: 800,
    height: 500,
  );
  int? shotWidth;
  Object? refuseWith;

  @override
  List<AppControlPage> get pages => const [
    AppControlPage('dashboard', 'Plancia'),
    AppControlPage('chat', 'Chat'),
  ];

  @override
  Future<Map<String, Object?>> state() async => {
    'top_route': '/',
    'project': null,
    'chat': {'mode': 'chat', 'busy': false},
  };

  Future<String> _act(String what) async {
    calls.add(what);
    final refusal = refuseWith;
    if (refusal != null) throw refusal;
    return 'ok $what';
  }

  @override
  Future<String> openPage(String id) => _act('page:$id');

  @override
  Future<String> back() => _act('back');

  @override
  Future<String> openProject(String projectPath) =>
      _act('project:$projectPath');

  @override
  List<AppControlAction> actions() => const [
    AppControlAction(id: 'project.run', label: 'Avvia demo'),
    AppControlAction(
      id: 'project.stop',
      label: 'Fermare demo?',
      needsClick: true,
      blocked: 'Non c\'è niente in esecuzione.',
    ),
  ];

  @override
  Future<String> runAction(String id) => _act('action:$id');

  @override
  Future<Map<String, Object?>> chatSend(
    String text, {
    String? projectPath,
    bool newChat = false,
  }) async {
    await _act('chat:$text|$projectPath|$newChat');
    return {'accepted': true, 'project_path': projectPath, 'session_id': 's1'};
  }

  @override
  Future<String> chatStop() => _act('stop');

  @override
  Future<AppControlShot?> screenshot({int width = kAppShotDefaultWidth}) async {
    shotWidth = width;
    return shot;
  }
}

class _Wire {
  final toServer = StreamController<List<int>>();
  final fromServer = StreamController<List<int>>();
  final _pending = <Object, Completer<Map<String, dynamic>>>{};
  var _id = 0;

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

  Future<Map<String, dynamic>> request(
    String method, [
    Map<String, Object?> params = const {},
  ]) {
    final id = ++_id;
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    toServer.add(
      utf8.encode(
        '${jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params})}\n',
      ),
    );
    return reply.future.timeout(const Duration(seconds: 5));
  }

  Future<Map<String, dynamic>> initialize() async {
    final reply = await request('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'test', 'version': '0'},
    });
    toServer.add(
      utf8.encode(
        '${jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'})}\n',
      ),
    );
    return reply['result'] as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> call(
    String tool, [
    Map<String, Object?> args = const {},
  ]) async =>
      (await request('tools/call', {'name': tool, 'arguments': args}))['result']
          as Map<String, dynamic>;

  Future<void> close() async {
    await toServer.close();
    await fromServer.close();
  }
}

void main() {
  late Directory dataDir;
  late Directory sandbox;
  late Directory project;
  final wires = <_Wire>[];

  setUp(() {
    dataDir = Directory.systemTemp.createTempSync('ctl_data');
    sandbox = Directory.systemTemp.createTempSync('ctl_sandbox');
    project = Directory('${sandbox.path}/demo')..createSync();
  });
  tearDown(() async {
    for (final w in wires) {
      await w.close();
    }
    wires.clear();
    for (final d in [dataDir, sandbox]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  Future<_Wire> server(AppControl? control) async {
    final wire = _Wire();
    wires.add(wire);
    BrainiacMcpServer(
      stdioChannel(input: wire.toServer.stream, output: wire.fromServer.sink),
      appSupportDir: dataDir,
      projectRoots: [sandbox.path],
      sandboxRoot: sandbox.path,
      scan: (roots) async => [
        WorkspaceProject(
          name: 'demo',
          path: project.path,
          hasLib: true,
          kind: ProjectKind.flutter,
        ),
      ],
      probe: (_) async => null,
      runMemory: [File('${dataDir.path}/kg.json')],
      spool: McpSpool(Directory('${dataDir.path}/spool')),
      control: control,
    );
    await wire.initialize();
    return wire;
  }

  String text(Map<String, dynamic> result) =>
      ((result['content'] as List).firstWhere((c) => c['type'] == 'text')
              as Map)['text']
          as String;

  const controlTools = {
    'app_state',
    'app_screenshot',
    'app_open_page',
    'app_open_project',
    'app_back',
    'app_actions',
    'app_run_action',
    'chat_send',
    'chat_stop',
  };

  Future<Set<String>> toolNames(_Wire wire) async {
    final reply = await wire.request('tools/list');
    return {
      for (final t in (reply['result'] as Map)['tools'] as List)
        (t as Map)['name'] as String,
    };
  }

  test('senza un\'app (il wrapper stdio) gli strumenti di controllo non '
      'esistono, e quelli di sempre restano', () async {
    final names = await toolNames(await server(null));
    expect(names.intersection(controlTools), isEmpty);
    expect(names, contains('list_projects'));
  });

  test('con l\'app aperta ci sono tutti, e le istruzioni dicono come si '
      'guida e che le azioni distruttive aspettano la persona', () async {
    final wire = _Wire();
    wires.add(wire);
    BrainiacMcpServer(
      stdioChannel(input: wire.toServer.stream, output: wire.fromServer.sink),
      appSupportDir: dataDir,
      projectRoots: [sandbox.path],
      sandboxRoot: sandbox.path,
      scan: (_) async => const [],
      probe: (_) async => null,
      runMemory: const [],
      spool: McpSpool(Directory('${dataDir.path}/spool')),
      control: _FakeApp(),
    );
    final init = await wire.initialize();
    expect(init['instructions'], contains('app_state'));
    expect(init['instructions'], contains('clic della persona'));
    expect(await toolNames(wire), containsAll(controlTools));
  });

  test('app_open_page elenca le pagine nello schema e passa l\'id', () async {
    final app = _FakeApp();
    final wire = await server(app);
    final reply = await wire.request('tools/list');
    final tool = ((reply['result'] as Map)['tools'] as List).firstWhere(
      (t) => (t as Map)['name'] == 'app_open_page',
    );
    expect((tool as Map)['inputSchema']['properties']['page']['enum'], [
      'dashboard',
      'chat',
    ]);
    final result = await wire.call('app_open_page', {'page': 'chat'});
    expect(result['isError'], isNot(true));
    expect(app.calls, ['page:chat']);
  });

  test('app_open_project accetta solo i progetti noti, col percorso '
      'risolto', () async {
    final app = _FakeApp();
    final wire = await server(app);
    final bad = await wire.call('app_open_project', {
      'project_path': '${project.path}/../../etc',
    });
    expect(bad['isError'], isTrue);
    expect(app.calls, isEmpty);
    await wire.call('app_open_project', {'project_path': project.path});
    expect(app.calls, ['project:${project.resolveSymbolicLinksSync()}']);
  });

  test('un rifiuto dell\'app torna come errore col suo messaggio, senza '
      'stack né sorgenti', () async {
    final app = _FakeApp()
      ..refuseWith = const AppControlRefusal('La persona non ha confermato.');
    final result = await (await server(
      app,
    )).call('app_run_action', {'action_id': 'project.stop'});
    expect(result['isError'], isTrue);
    expect(text(result), 'La persona non ha confermato.');
    expect(jsonEncode(result), isNot(contains('.dart')));
  });

  test('app_actions dice quali chiedono il clic e perché adesso no', () async {
    final body = text(await (await server(_FakeApp())).call('app_actions'));
    expect(body, contains('project.run: Avvia demo'));
    expect(body, contains('chiede il clic'));
    expect(body, contains('adesso no: Non c\'è niente in esecuzione.'));
  });

  test('chat_send passa testo, progetto risolto e chat nuova; un testo '
      'troppo lungo non arriva all\'app', () async {
    final app = _FakeApp();
    final wire = await server(app);
    final ok = await wire.call('chat_send', {
      'text': 'ciao',
      'project_path': project.path,
      'new_chat': true,
    });
    expect(ok['isError'], isNot(true));
    expect(jsonDecode(text(ok))['session_id'], 's1');
    expect(app.calls, ['chat:ciao|${project.resolveSymbolicLinksSync()}|true']);
    final long = await wire.call('chat_send', {
      'text': 'x' * (kAppChatMaxChars + 1),
    });
    expect(long['isError'], isTrue);
    expect(app.calls, hasLength(1));
  });

  test('un segreto nella risposta dell\'app non esce', () async {
    final app = _FakeApp();
    final wire = await server(app);
    app.refuseWith = const AppControlRefusal(
      'token bpgw_0123456789abcdef0123456789abcdef0123456789ab',
    );
    final result = await wire.call('chat_stop');
    expect(text(result), isNot(contains('0123456789abcdef0123')));
  });

  test('app_screenshot torna un PNG e la misura; una larghezza fuori dai '
      'limiti non arriva all\'app', () async {
    final app = _FakeApp();
    final wire = await server(app);
    final tooBig = await wire.call('app_screenshot', {'width': 99999});
    expect(tooBig['isError'], isTrue);
    expect(app.shotWidth, isNull);
    final result = await wire.call('app_screenshot', {'width': 1600});
    final image =
        (result['content'] as List).firstWhere((c) => c['type'] == 'image')
            as Map;
    expect(image['mimeType'], 'image/png');
    expect(base64Decode(image['data'] as String), [137, 80, 78, 71]);
    expect(text(result), contains('800×500'));
    expect(app.shotWidth, 1600);
  });

  test('senza finestra lo screenshot dice perché', () async {
    final app = _FakeApp()..shot = null;
    final result = await (await server(app)).call('app_screenshot');
    expect(result['isError'], isTrue);
    expect(text(result), contains('tray'));
    expect(app.shotWidth, kAppShotDefaultWidth);
  });

  test('app_back chiude la pagina in cima', () async {
    final app = _FakeApp();
    final result = await (await server(app)).call('app_back');
    expect(result['isError'], isNot(true));
    expect(app.calls, ['back']);
  });

  test('app_state è JSON leggibile', () async {
    final body = text(await (await server(_FakeApp())).call('app_state'));
    expect((jsonDecode(body) as Map)['top_route'], '/');
  });
}
