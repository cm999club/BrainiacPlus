import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

AgentStep _writing(String path) => AgentStep(
  assistantText: '',
  results: [
    ToolResult(
      call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
      ok: true,
      output: 'Wrote $path',
    ),
  ],
);

RunMeta _meta(int minute) => RunMeta(
  outcome: 'completed',
  startedAt: DateTime.utc(2026, 10, 10, 10, minute),
  durationMs: 100,
  iterations: 1,
  source: 'inline',
  planMode: false,
);

Map<String, dynamic> _onDisk(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

void main() {
  late Directory dir;
  late String path;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('kg_persist');
    path = '${dir.path}/.brainiac/knowledge_graph.json';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('recordRun does not write on the caller\'s thread; after idle the '
      'file is the state', () async {
    final c = KnowledgeGraphController(persistPath: path);
    c.recordRun('task:1', 'uno', [_writing('a.dart')], meta: _meta(1));
    // Prima writeAsStringSync bloccava il thread UI a ogni fine run.
    expect(File(path).existsSync(), isFalse);

    await c.idle;
    expect(_onDisk(path), c.state.toJson());
  });

  test('two runs back to back: the file ends as the last state, valid '
      'JSON', () async {
    final c = KnowledgeGraphController(persistPath: path);
    c.recordRun('task:1', 'uno', [_writing('a.dart')], meta: _meta(1));
    c.recordRun('task:2', 'due', [_writing('b.dart')], meta: _meta(2));
    await c.idle;

    final disk = _onDisk(path);
    expect(disk, c.state.toJson());
    expect((disk['nodes'] as List).map((n) => n['id']), contains('task:2'));
  });

  test('many runs while a write is in flight still end with the last '
      'state', () async {
    final c = KnowledgeGraphController(persistPath: path);
    for (var i = 0; i < 20; i++) {
      c.recordRun('task:$i', 'run $i', [_writing('f$i.dart')], meta: _meta(i));
      if (i == 3) await Future<void>.delayed(Duration.zero);
    }
    await c.idle;
    expect(_onDisk(path), c.state.toJson());
  });

  // Una scrittura diretta tronca il file e lo riempie in più giri
  // dell'event loop: chi lo legge in mezzo (il server MCP, o l'app al
  // riavvio se si è chiusa proprio lì) trova un file vuoto o a metà, e un
  // grafo illeggibile all'avvio riparte vuoto e sovrascrive lo storico.
  test('a reader during a save always finds a whole graph', () async {
    final c = KnowledgeGraphController(persistPath: path);
    final long = 'x' * 20000;
    for (var i = 0; i < 100; i++) {
      c.recordRun('task:$i', 'run $i $long', [
        _writing('f$i.dart'),
      ], meta: _meta(i % 60));
    }
    await c.idle;

    c.recordRun('task:last', 'ultima', [_writing('z.dart')], meta: _meta(59));
    var done = false;
    unawaited(c.idle.then((_) => done = true));
    var reads = 0;
    while (!done) {
      final text = File(path).readAsStringSync();
      expect(() => jsonDecode(text), returnsNormally, reason: 'lettura $reads');
      reads++;
      await Future<void>.delayed(Duration.zero);
    }
    expect(reads, greaterThan(0));
    expect(_onDisk(path), c.state.toJson());
  });

  test('what was saved loads back in a new controller', () async {
    final c = KnowledgeGraphController(persistPath: path);
    c.recordRun('task:1', 'uno', [_writing('a.dart')], meta: _meta(1));
    await c.idle;

    final reloaded = KnowledgeGraphController(persistPath: path);
    expect(reloaded.state.toJson(), c.state.toJson());
  });

  test('a failed write is logged and the graph in memory is intact', () async {
    // La cartella del grafo è un file: la scrittura non può riuscire.
    File('${dir.path}/blocker').writeAsStringSync('');
    final logs = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
    addTearDown(() => debugPrint = original);

    final c = KnowledgeGraphController(
      persistPath: '${dir.path}/blocker/knowledge_graph.json',
    );
    c.recordRun('task:1', 'uno', [_writing('a.dart')], meta: _meta(1));
    await c.idle;

    expect(logs.where((l) => l.contains('save failed')), hasLength(1));
    expect(c.state.nodeById('task:1'), isNotNull);

    // Il guasto non avvelena la coda: le scritture dopo ci provano ancora.
    c.recordRun('task:2', 'due', [_writing('b.dart')], meta: _meta(2));
    await c.idle;
    expect(logs.where((l) => l.contains('save failed')), hasLength(2));
  });

  // Il controller si chiude con l'app: la scrittura già in coda non deve
  // dipendere da lui per arrivare su disco.
  test('a run recorded just before dispose still reaches the disk', () async {
    final c = KnowledgeGraphController(persistPath: path);
    c.recordRun('task:1', 'uno', [_writing('a.dart')], meta: _meta(1));
    final expected = c.state.toJson();
    final idle = c.idle;
    c.dispose();
    await idle;
    expect(_onDisk(path), expected);
  });

  test(
    'without a persist path nothing is written and idle completes',
    () async {
      final c = KnowledgeGraphController();
      c.recordRun('task:1', 'uno', [_writing('a.dart')], meta: _meta(1));
      await c.idle;
      expect(dir.listSync(), isEmpty);
    },
  );

  group('where the memory of the runs lives', () {
    String path(HostOs os, String start, {bool beside = false}) =>
        runMemoryPath(
          os: os,
          startFolder: start,
          home: '/home/me',
          exists: (_) => beside,
        );
    const inHome = '/home/me/.brainiac/knowledge_graph.json';

    test('a Mac starts the app from /: the memory goes in the home', () {
      expect(path(HostOs.macos, '/'), inHome);
    });

    test('Windows too, unless a memory is already beside the program', () {
      expect(path(HostOs.windows, 'C:/BrainiacPlus'), inHome);
      expect(
        path(HostOs.windows, 'C:/BrainiacPlus', beside: true),
        'C:/BrainiacPlus/.brainiac/knowledge_graph.json',
      );
    });

    test('Linux keeps it beside the folder it starts from', () {
      expect(path(HostOs.linux, '/home/me'), inHome);
      expect(
        path(HostOs.linux, '/home/me/repo'),
        '/home/me/repo/.brainiac/knowledge_graph.json',
      );
    });

    test('without a home it stays beside the start folder', () {
      expect(
        runMemoryPath(os: HostOs.macos, startFolder: '/', home: null),
        '/.brainiac/knowledge_graph.json',
      );
    });
  });
}
