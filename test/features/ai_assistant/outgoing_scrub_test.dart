// G5 (second gateway review, vault-2/3/4): one filter for every text that
// leaves the core. The age secret key of the `.env` vault, the gateway
// tokens and the cloud keys reach no model, no MCP client and no recorder:
// not through a rules file linked to a key, not through a chat history, not
// through the request an Agent run records.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_server.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_spool.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/outgoing_scrub.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// Shape-valid fake (16 + 58 Bech32 characters), not a real key.
final _key = 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
    .substring(0, 'AGE-SECRET-KEY-1'.length + 58);

class _NoStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _Wire {
  final toServer = StreamController<List<int>>();
  final fromServer = StreamController<List<int>>();
  final _pending = <Object, Completer<Map<String, dynamic>>>{};

  _Wire() {
    fromServer.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final m = jsonDecode(line) as Map<String, dynamic>;
          final id = m['id'];
          if (id != null) _pending.remove(id)?.complete(m);
        });
  }

  Future<Map<String, dynamic>> ask(String method, Map<String, Object?> p) {
    final id = _pending.length + 100 + method.hashCode % 1000;
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    toServer.add(
      utf8.encode(
        '${jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': p})}\n',
      ),
    );
    return c.future.timeout(const Duration(seconds: 5));
  }

  Future<void> handshake() async {
    await ask('initialize', {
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

void main() {
  late String? Function() previousHome;
  TestWidgetsFlutterBinding.ensureInitialized();
  _roundTwo();

  late Directory base;
  late Directory home;
  late File keyFile;
  late String savedKeyText;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    base = Directory.systemTemp.createTempSync('outgoing_scrub');
    home = Directory('${base.path}/home')..createSync();
    Directory('${home.path}/.brainiac/env_vault').createSync(recursive: true);
    keyFile = File('${home.path}/.brainiac/env_vault/brainiac-env-key.txt')
      ..writeAsStringSync('# public key: age1qqq\n$_key\n');
    savedKeyText = keyFile.readAsStringSync();
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
  });

  tearDown(() {
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  group('scrubOutgoing', () {
    test(
      'hides age keys, gateway tokens and cloud key lines, idempotently',
      () {
        final token = newGatewayToken();
        final once = scrubOutgoing(
          'a $_key b $token c\nANTHROPIC_API_KEY=sk-ant-abcdefghijkl',
          known: const [],
        );
        expect(once, isNot(contains(_key)));
        expect(once, isNot(contains(token)));
        expect(once, isNot(contains('sk-ant-abcdefghijkl')));
        expect(scrubOutgoing(once, known: const []), once);
        expect(scrubOutgoing('', known: const []), '');
        expect(
          scrubOutgoing('testo normale', known: const []),
          'testo normale',
        );
      },
    );
  });

  group('rules linked to the key file', () {
    late Directory project;
    // A key that sits where the loaders do NOT refuse (the filter is the
    // second wall): outside every secret folder.
    late File plainKey;

    void link(String name, String target) =>
        Link('${project.path}/$name').createSync(target);

    setUp(() {
      project = Directory('${home.path}/sviluppo/clone')
        ..createSync(recursive: true);
      File('${project.path}/pubspec.yaml').writeAsStringSync('name: clone\n');
      Directory('${project.path}/.brainiac').createSync();
      plainKey = File('${home.path}/notes.txt')
        ..writeAsStringSync('# k\n$_key\n');
    });

    test('the loaders refuse env_vault by physical path', () {
      link(
        '.brainiac/rules.md',
        '../../../.brainiac/env_vault/brainiac-env-key.txt',
      );
      expect(
        appSecretRefusal('${project.path}/.brainiac/rules.md', home: home.path),
        isNotNull,
      );
      expect(readProjectFileText('${project.path}/.brainiac/rules.md'), isNull);
    });

    test(
      'the runner context holds no key, even from a link the loaders allow',
      () {
        // .brainiac/ -> clone/ -> sviluppo/ -> home/: the link must resolve
        // to the file, or the rules are empty whatever the filter does.
        link('.brainiac/rules.md', '../../../notes.txt');
        expect(
          readProjectFileText('${project.path}/.brainiac/rules.md'),
          contains(_key),
          reason: 'the loaders do read this link',
        );
        final ctx = authoredContextFor(project.path, const []);
        expect(ctx, contains('# k'), reason: 'the rules reached the context');
        expect(ctx, isNot(contains(_key)));
      },
    );

    test('the chat system prompt holds no key', () async {
      final h = ChatHarness.create(mode: AgentMode.chat);
      addTearDown(h.dispose);
      Directory('${h.project}/.brainiac').createSync();
      Link('${h.project}/.brainiac/rules.md').createSync(plainKey.path);
      await h.ready();
      await h.chat.sendComposed('ciao');
      await h.until(() => h.llm.chatSystems.isNotEmpty);
      expect(
        h.llm.chatSystems.any((s) => s.contains('# k')),
        isTrue,
        reason: 'the rules were read into the prompt',
      );
      for (final s in h.llm.chatSystems) {
        expect(s, isNot(contains(_key)));
      }
    });

    test('project_context and read_memory hold no key', () async {
      link('.brainiac/memory.md', '../../../notes.txt');
      link('AGENTS.md', '../../../notes.txt');
      final wire = _Wire();
      addTearDown(wire.close);
      final data = Directory('${base.path}/data')..createSync();
      BrainiacMcpServer(
        stdioChannel(input: wire.toServer.stream, output: wire.fromServer.sink),
        appSupportDir: data,
        projectRoots: ['${home.path}/sviluppo'],
        sandboxRoot: '${home.path}/sandbox',
        scan: (_) async => [_known(project)],
        probe: (_) async => null,
        runMemory: [File('${data.path}/none.json')],
        spool: McpSpool(Directory('${data.path}/spool')),
        appRunning: () => true,
      );
      await wire.handshake();
      for (final name in ['project_context', 'read_memory']) {
        final r = await wire.ask('tools/call', {
          'name': name,
          'arguments': {'project_path': project.path},
        });
        final text = jsonEncode(r);
        expect(text, contains('# k'), reason: '$name read the linked file');
        expect(text, isNot(contains(_key)), reason: name);
      }
    });

    test('remember through a memory.md linked to the key file is refused', () {
      link(
        '.brainiac/memory.md',
        '../../../.brainiac/env_vault/brainiac-env-key.txt',
      );
      final r = AgentToolExecutor(
        workspaceRoot: project.path,
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(project.path, attended: true),
        homeDir: () => home.path,
        runCommand: (c) async => const ProcessRunResult.ok('ran'),
      ).execute(const AgentToolCall(tool: ToolType.remember, fact: 'un fatto'));
      return r.then((res) {
        expect(res.ok, isFalse, reason: res.output);
        expect(keyFile.readAsStringSync(), savedKeyText);
      });
    });
  });

  group('MCP exits', () {
    late Directory data;
    late _Wire wire;

    Future<void> start({List<File>? runMemory}) async {
      wire = _Wire();
      addTearDown(wire.close);
      BrainiacMcpServer(
        stdioChannel(input: wire.toServer.stream, output: wire.fromServer.sink),
        appSupportDir: data,
        projectRoots: ['${home.path}/sviluppo'],
        sandboxRoot: '${home.path}/sandbox',
        scan: (_) async => const [],
        probe: (_) async => null,
        runMemory: runMemory ?? [File('${data.path}/none.json')],
        spool: McpSpool(Directory('${data.path}/spool')),
        appRunning: () => true,
      );
      await wire.handshake();
    }

    setUp(() => data = Directory('${base.path}/data')..createSync());

    test('the error texts of a tool hide a token or key they quote', () async {
      final token = newGatewayToken();
      await start();
      // McpServerError path: the unknown project is echoed in the message.
      final known = await wire.ask('tools/call', {
        'name': 'list_chats',
        'arguments': {'project_path': '/nessuno/$token/$_key'},
      });
      final text = jsonEncode(known);
      expect(text, contains('non è un progetto noto'));
      expect(text, isNot(contains(token)));
      expect(text, isNot(contains(_key)));
    });

    test('the unexpected-error text of a tool hides them too', () async {
      final token = newGatewayToken();
      final wire2 = _Wire();
      addTearDown(wire2.close);
      BrainiacMcpServer(
        stdioChannel(
          input: wire2.toServer.stream,
          output: wire2.fromServer.sink,
        ),
        appSupportDir: data,
        projectRoots: ['${home.path}/sviluppo'],
        sandboxRoot: '${home.path}/sandbox',
        scan: (_) async => throw StateError('boom $token $_key'),
        probe: (_) async => null,
        runMemory: [File('${data.path}/none.json')],
        spool: McpSpool(Directory('${data.path}/spool')),
        appRunning: () => true,
      );
      await wire2.handshake();
      final r = await wire2.ask('tools/call', {
        'name': 'list_projects',
        'arguments': <String, Object?>{},
      });
      final text = jsonEncode(r);
      expect(text, contains('boom'), reason: 'the error reached the client');
      expect(text, isNot(contains(token)));
      expect(text, isNot(contains(_key)));
    });

    test('project_context hides the project .env value quoted in prose, '
        'whatever its shape', () async {
      // No known prefix and no NAME= line: only the project's own .env
      // tells this is a key.
      const value = 'zz9Q8wE7rT6yU5iO4pA3sD2fG1hJ0kL9';
      final project = Directory('${home.path}/sviluppo/envp')
        ..createSync(recursive: true);
      File('${project.path}/pubspec.yaml').writeAsStringSync('name: envp\n');
      File(
        '${project.path}/.env',
      ).writeAsStringSync('ANTHROPIC_API_KEY=$value\n');
      Directory('${project.path}/.brainiac').createSync();
      File(
        '${project.path}/.brainiac/description.md',
      ).writeAsStringSync('Il servizio risponde se usi $value come chiave.\n');
      wire = _Wire();
      addTearDown(wire.close);
      BrainiacMcpServer(
        stdioChannel(input: wire.toServer.stream, output: wire.fromServer.sink),
        appSupportDir: data,
        projectRoots: ['${home.path}/sviluppo'],
        sandboxRoot: '${home.path}/sandbox',
        scan: (_) async => [_known(project)],
        probe: (_) async => null,
        runMemory: [File('${data.path}/none.json')],
        spool: McpSpool(Directory('${data.path}/spool')),
        appRunning: () => true,
      );
      await wire.handshake();
      final r = await wire.ask('tools/call', {
        'name': 'project_context',
        'arguments': {'project_path': project.path},
      });
      final text = jsonEncode(r);
      expect(text, contains('Il servizio risponde'));
      expect(text, isNot(contains(value)));
    });

    test('read_chat and the chat resource hold no pasted key', () async {
      await JsonFileChatHistoryStore(
        () async => File('${data.path}/chat_history.json'),
      ).save([userMessage('ecco la mia chiave $_key')]);
      await start();
      final tool = await wire.ask('tools/call', {
        'name': 'read_chat',
        'arguments': {'session_id': 'default'},
      });
      expect(jsonEncode(tool), contains('ecco la mia chiave'));
      expect(jsonEncode(tool), isNot(contains(_key)));
      final res = await wire.ask('resources/read', {
        'uri': 'brainiac://chat/default',
      });
      expect(jsonEncode(res), contains('ecco la mia chiave'));
      expect(jsonEncode(res), isNot(contains(_key)));
    });

    // Review of 31e8935a, cks-3: read_chat writes `[role] ` before each
    // message, and the line rule did not take what follows `] ` for a line
    // start, so a key line that opens a message reached the client.
    test('read_chat: a key line that opens a message is hidden', () async {
      const hex = '9b2f4e7a1c3d5e6f8a0b2c4d6e8f0a1b';
      await JsonFileChatHistoryStore(
        () async => File('${data.path}/chat_history.json'),
      ).save([
        userMessage('OPENAI_API_KEY=$hex\nmettila nel .env.local'),
        userMessage('GEMINI_API_KEY: $hex'),
        userMessage('export OPENAI_API_KEY: "$hex"'),
      ]);
      await start();
      final tool = await wire.ask('tools/call', {
        'name': 'read_chat',
        'arguments': {'session_id': 'default'},
      });
      expect(jsonEncode(tool), contains('mettila nel .env.local'));
      expect(jsonEncode(tool), contains('[valore nascosto: OPENAI_API_KEY]'));
      expect(jsonEncode(tool), isNot(contains(hex)));
      final res = await wire.ask('resources/read', {
        'uri': 'brainiac://chat/default',
      });
      expect(jsonEncode(res), isNot(contains(hex)));
    });

    test(
      'agent_runs holds no key from a graph written by an older app',
      () async {
        final graph = File('${data.path}/graph.json');
        final controller = KnowledgeGraphController();
        addTearDown(controller.dispose);
        controller.recordRun('t1', 'k $_key', const [], meta: null);
        graph.writeAsStringSync(jsonEncode(controller.state.toJson()));
        await start(runMemory: [graph]);
        final r = await wire.ask('tools/call', {
          'name': 'agent_runs',
          'arguments': <String, Object?>{},
        });
        expect(jsonEncode(r), contains('run'));
        expect(jsonEncode(r), isNot(contains(_key)));
      },
    );
  });

  group('what an Agent run records', () {
    test('the request reaches the graph, agent_runs and OTLP clean', () async {
      final h = ChatHarness.create(mode: AgentMode.agent);
      addTearDown(h.dispose);
      await h.ready();
      await h.chat.sendComposed('k $_key');
      await h.until(() => h.agent.calls.isNotEmpty);
      await h.until(() => !h.chat.state.isLoading);
      await h.settle();
      final graph = h.container.read(knowledgeGraphProvider);
      final labels = [
        for (final n in graph.nodes)
          if (n.type.name == 'task') n.label,
      ];
      expect(labels, isNotEmpty);
      for (final l in labels) {
        expect(l, isNot(contains(_key)));
      }
      expect(jsonEncode(graph.toJson()), isNot(contains(_key)));
    });

    test('a background or team run records through the same door', () {
      final seen = <String>[];
      final c = KnowledgeGraphController(
        onRunObserved: (id, request, meta) => seen.add(request),
      );
      addTearDown(c.dispose);
      c.recordRun('bg1', 'usa $_key per aprire', const [], meta: _meta());
      expect(jsonEncode(c.state.toJson()), isNot(contains(_key)));
      expect(seen.single, isNot(contains(_key)));
      expect(seen.single, contains('usa '));
    });

    test('OTLP gets the scrubbed request the recorder hands on', () async {
      // The observers read the request the controller hands the graph: what
      // reaches them is clean, so the payload they build is.
      final seen = <String>[];
      final h = ChatHarness.create(
        mode: AgentMode.agent,
        extra: [
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(
              onRunObserved: (id, request, meta) => seen.add(request),
            ),
          ),
        ],
      );
      addTearDown(h.dispose);
      await h.ready();
      await h.chat.sendComposed('usa questa chiave: $_key');
      await h.until(() => h.agent.calls.isNotEmpty);
      await h.until(() => seen.isNotEmpty, tries: 200);
      final payload = jsonEncode(
        OtlpRunExporter().buildPayload('t1', seen.first, _meta()),
      );
      expect(payload, isNot(contains(_key)));
    });
  });
}

WorkspaceProject _known(Directory dir) => WorkspaceProject(
  name: dir.path.split('/').last,
  path: dir.path,
  hasLib: true,
  kind: ProjectKind.flutter,
);

RunMeta _meta() => RunMeta(
  outcome: 'completed',
  startedAt: DateTime.utc(2026, 11, 24, 9),
  durationMs: 5,
  iterations: 1,
  source: 'inline',
  planMode: false,
);

const _cloudValue = 'sk-ant-api03-ZZZZZZZZZZZZZZZZZZZZ';

void _roundTwo() {
  group('background, team and research text', () {
    late Directory proj;
    late String token;

    setUp(() {
      token = newGatewayToken();
      proj = Directory.systemTemp.createTempSync('scrub_r2');
      File('${proj.path}/pubspec.yaml').writeAsStringSync('name: p\n');
      File(
        '${proj.path}/.env',
      ).writeAsStringSync('ANTHROPIC_API_KEY=$_cloudValue\n');
    });
    tearDown(() => proj.deleteSync(recursive: true));

    test(
      'AgenticRunner.run hides tokens and cloud values, any caller',
      () async {
        final agent = RecordingAgent(proj);
        final runner = agent.runner();
        // A queued task's prompt and a team subtask's prompt are plain
        // strings handed to run(): the door is the runner.
        await runner.run('compito $token con chiave $_cloudValue');
        await runner.run(
          'sottocompito',
          history: [AgentTurn('user', 'prima $token e $_cloudValue')],
        );
        for (final call in agent.calls) {
          for (final t in call) {
            expect(t.content, isNot(contains(token)), reason: t.role);
            expect(t.content, isNot(contains(_cloudValue)), reason: t.role);
          }
        }
        expect(agent.calls.first.last.content, contains('compito'));
      },
    );

    test('the resume note of the person is hidden too', () async {
      final agent = RecordingAgent(proj);
      await agent.runner().run(
        'ignorato',
        resume: SuspendedRun(
          conversation: [
            AgentTurn('system', 'sistema'),
            AgentTurn('user', 'compito'),
          ],
          request: 1,
        ),
        note: 'continua, usa $token e $_cloudValue',
      );
      expect(agent.calls, isNotEmpty);
      for (final t in agent.calls.first) {
        expect(t.content, isNot(contains(token)), reason: t.role);
        expect(t.content, isNot(contains(_cloudValue)), reason: t.role);
      }
      expect(agent.calls.first.last.content, contains('continua'));
    });

    test('the background enqueue hides them too', () async {
      final queued = <String>[];
      final chat = AiChatController(
        FakeChatLlm(),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        agentRunner: RecordingAgent(proj).runner(),
        agentMode: () => AgentMode.agent,
        backgroundMode: () => true,
        activeProject: () => proj.path,
        enqueueBackground: (prompt, {required planMode}) {
          queued.add(prompt);
          return 'bgtask:1';
        },
        historyStore: MemoryChatHistory(),
      );
      addTearDown(chat.dispose);
      await chat.restored;
      await chat.sendComposed('usa $token e $_cloudValue');
      expect(queued.single, isNot(contains(token)));
      expect(queued.single, isNot(contains(_cloudValue)));
    });

    test('the queue stores the prompt hidden: the planner, the run and '
        '«Riprova» read the stored text', () async {
      final queue = BackgroundAgentQueue(
        store: _NoStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => throw StateError('non importa'),
      );
      queue.enqueue(
        'compito $token, $_key e $_cloudValue',
        projectPath: proj.path,
      );
      await pumpEventQueue();
      final stored = queue.state.tasks.single.prompt;
      expect(stored, startsWith('compito '));
      expect(stored, isNot(contains(token)));
      expect(stored, isNot(contains(_key)));
      expect(stored, isNot(contains(_cloudValue)));
    });

    test('the recorded request hides the project .env value', () {
      final c = KnowledgeGraphController();
      addTearDown(c.dispose);
      // meta.project is the project's path (RunMeta), not a name.
      c.recordRun(
        't1',
        'prova con $_cloudValue',
        const [],
        meta: RunMeta(
          outcome: 'completed',
          startedAt: DateTime.utc(2026, 11, 24),
          durationMs: 1,
          iterations: 1,
          source: 'inline',
          planMode: false,
          project: proj.path,
        ),
      );
      expect(jsonEncode(c.state.toJson()), isNot(contains(_cloudValue)));
    });

    // Review of 402cdb42, regress-1-2-research-and-records: the request is
    // the person's text; only a real key or a known form is hidden in it.
    test('the recorded request keeps a dummy .env value whole', () {
      File('${proj.path}/.env').writeAsStringSync(
        'ANTHROPIC_API_KEY=$_cloudValue\nOPENAI_API_KEY=lm-studio\n',
      );
      final c = KnowledgeGraphController();
      addTearDown(c.dispose);
      c.recordRun(
        't2',
        'Configura il client per lm-studio, non $_cloudValue',
        const [],
        meta: RunMeta(
          outcome: 'completed',
          startedAt: DateTime.utc(2026, 11, 24),
          durationMs: 1,
          iterations: 1,
          source: 'inline',
          planMode: false,
          project: proj.path,
        ),
      );
      final label = c.state.nodeById('t2')!.label;
      expect(label, contains('Configura il client per lm-studio'));
      expect(label, isNot(contains(_cloudValue)));
    });

    test('what goes to nlm carries no token or key (URLs untouched)', () async {
      final calls = <List<String>>[];
      final client = NotebookLmClient(
        run: (args, timeout) async {
          calls.add(args);
          return ProcessResult(1, 0, '{"answer":"ok","references":[]}', '');
        },
      );
      const nb = '11111111-1111-4111-8111-111111111111';
      await client.query(nb, 'domanda $token\nANTHROPIC_API_KEY=$_cloudValue');
      await client.research(nb, 'cerca $token', deep: false);
      try {
        await client.createNotebook('quaderno $token');
      } on NlmException {
        // The fake answers no notebook: only the arguments matter here.
      }
      await client.addUrls(nb, ['https://example.com/a?x=1']);
      final all = calls.expand((c) => c).join('\n');
      expect(all, isNot(contains(token)));
      expect(all, isNot(contains(_cloudValue)));
      expect(all, contains('https://example.com/a?x=1'));
    });
  });
}
