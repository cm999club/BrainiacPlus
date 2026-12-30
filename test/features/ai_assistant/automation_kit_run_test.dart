// An automation with its own tools, end to end (spec
// 2026-12-30-automation-kit): the real queue, runner, WhatsApp tool and MCP
// gate; a made-up engine, OpenWA and MCP server. The case: read one group,
// propose events on a private server, ask before writing.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_desk.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_outbox.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/kit_run.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/whatsapp/whatsapp_fakes.dart';
import 'fake_mcp_transport.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _Notifier implements SystemNotifier {
  final shown = <String>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async =>
      shown.add('$title | $body');
}

/// One step per reply, a text or a tool call, then only that it is done.
class _Script extends OllamaService {
  _Script(this.replies);
  final List<Object> replies;
  final tools = <String>[];
  final read = <String>[];
  var _calls = const <NativeToolCall>[];

  @override
  List<NativeToolCall> get lastToolCalls => _calls;
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async => 'Fatto.';
  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    // The split of the request into goals is not a step.
    if (messages.first.content.startsWith('Split the user')) return '[]';
    this.tools.add(jsonEncode(tools ?? const []));
    read.add(messages.map((m) => m.content).join('\n'));
    final next = replies.isEmpty ? 'Fatto.' : replies.removeAt(0);
    _calls = [if (next is NativeToolCall) next];
    return next is String ? next : '';
  }
}

String _wa(Map<String, String> args) =>
    '```tool\n${jsonEncode({'tool': 'whatsapp', ...args})}\n```';

NativeToolCall _call(String tool) => NativeToolCall(
  id: tool,
  name: 'mcp__agenda__$tool',
  arguments: '{"title":"Serata"}',
);

const _group = KitWhatsapp(chats: [(id: 'g@g.us', name: 'Serate')]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;
  late FakeOpenWa wa;
  late _Notifier notifier;
  late FakeMcpTransport agenda;

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('bp-kit-run');
    notifier = _Notifier();
    agenda = FakeMcpTransport.offering(const ['propose', 'delete']);
    wa = await FakeOpenWa.start();
    wa.routes['GET /api/sessions/s1/chats'] = (
      200,
      [
        {'id': 'g@g.us', 'name': 'Serate', 'kind': 'group', 'unreadCount': 2},
        {'id': '391@c.us', 'name': 'Bruna', 'kind': 'individual'},
      ],
    );
    wa.routes['GET /api/sessions/s1/messages'] = (
      200,
      {
        'messages': [
          {
            'id': 'a',
            'chatId': 'g@g.us',
            'body': 'sabato si balla',
            'type': 'text',
            'direction': 'incoming',
          },
        ],
        'total': 1,
      },
    );
    wa.routes['POST /api/sessions/s1/messages/send-text'] = (
      201,
      {'messageId': 'm1', 'timestamp': 1},
    );
  });
  tearDown(() async {
    await wa.close();
    home.deleteSync(recursive: true);
  });

  int sends() => wa.requests.where((r) => r.path.endsWith('send-text')).length;

  Future<(ProviderContainer, _Script)> start(
    List<Object> replies, {
    bool linked = true,
    bool trusted = false,
  }) async {
    final store = WhatsappStore(home.path);
    if (linked) {
      await store.writeSessionId('s1');
      await store.writeKey(WhatsappStore.viewerKeyFile, 'viewer-key-1');
      await store.writeKey(WhatsappStore.operatorKeyFile, 'operator-key-1');
    }
    final registry = McpRegistry(
      connect: (config) async => McpClient(config: config, transport: agenda),
    );
    await registry.connectAll([
      McpServerConfig(name: 'agenda', command: 'fake', trusted: trusted),
    ]);
    addTearDown(registry.disposeAll);
    final model = _Script(replies);
    final c = ProviderContainer(
      overrides: [
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        mcpRegistryProvider.overrideWithValue(registry),
        mcpConnectionProvider.overrideWith((ref) async => registry),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        ollamaServiceProvider.overrideWithValue(model),
        systemNotifierProvider.overrideWithValue(notifier),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
        whatsappDeskProvider.overrideWithValue(
          WhatsappDesk(
            store: store,
            outbox: WhatsappOutbox(home.path),
            clientFor: (k) => OpenWaClient(base: wa.base, apiKey: k),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(backgroundAgentQueueProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return (c, model);
  }

  Future<void> until(bool Function() done) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > const Duration(seconds: 15)) fail('never happened');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  BackgroundTask only(ProviderContainer c) =>
      c.read(backgroundAgentQueueProvider).tasks.single;

  void run(ProviderContainer c, WorkKit kit) => c
      .read(backgroundAgentQueueProvider.notifier)
      .enqueue(
        'Leggi il gruppo e prepara gli eventi',
        origin: TaskOrigin.automation,
        kit: kit.copyWith(owner: 'Serate dal gruppo'),
      );

  KitServer server(KitServerMode mode, {List<String>? tools}) =>
      KitServer(name: 'agenda', mode: mode, tools: tools);

  test('reads the chosen group and nothing else', () async {
    final (c, model) = await start([
      _wa({'action': 'read', 'query': 'Serate'}),
      _wa({'action': 'read', 'query': 'Bruna'}),
      _wa({'action': 'send', 'query': 'Serate', 'content': 'ciao'}),
    ]);
    run(c, const WorkKit(whatsapp: _group));
    await until(() => !only(c).isActive);
    final all = model.read.join('\n');
    expect(all, contains('sabato si balla'));
    expect(all, contains('solo leggere WhatsApp'));
    // Only the group was opened.
    final opened = wa.requests
        .where((r) => r.path.endsWith('/messages'))
        .toList();
    expect(opened, hasLength(1));
    expect(sends(), 0);
    expect(c.read(interactionBrokerProvider).pending, isEmpty);
    // Nothing that could carry the messages out is offered.
    for (final name in ['"run"', '"fetch"', '"web_search"', '"github"']) {
      expect(model.tools.first, isNot(contains(name)));
    }
    expect(model.tools.first, isNot(contains('mcp__agenda__')));
  });

  test('a server set to ask waits for the yes, with the automation\'s '
      'name', () async {
    final (c, _) = await start([_call('propose')], trusted: true);
    run(c, WorkKit(servers: [server(KitServerMode.ask)]));
    final broker = c.read(interactionBrokerProvider);
    await until(() => broker.pending.isNotEmpty);
    expect(agenda.called, isEmpty);
    final card = broker.pending.single;
    expect(card.askedBy, 'Serate dal gruppo');
    expect(card.offerAlways, isFalse);
    expect(notifier.shown.single, contains('propose'));
    broker.answer(
      card.id,
      const InteractionAnswer(approval: ApprovalScope.once),
    );
    await until(() => !only(c).isActive);
    expect(agenda.called, ['propose']);
    expect(only(c).status, TaskStatus.completed, reason: only(c).error);
  });

  test('a no keeps the call home', () async {
    final (c, _) = await start([_call('propose')]);
    run(c, WorkKit(servers: [server(KitServerMode.ask)]));
    final broker = c.read(interactionBrokerProvider);
    await until(() => broker.pending.isNotEmpty);
    broker.answer(
      broker.pending.single.id,
      const InteractionAnswer(approval: ApprovalScope.never),
    );
    await until(() => !only(c).isActive);
    expect(agenda.called, isEmpty);
  });

  test('a server set to act alone does, the tools left out never', () async {
    final (c, model) = await start([_call('propose'), _call('delete')]);
    run(
      c,
      WorkKit(
        servers: [
          server(KitServerMode.auto, tools: ['propose']),
        ],
      ),
    );
    await until(() => !only(c).isActive);
    expect(agenda.called, ['propose']);
    expect(c.read(interactionBrokerProvider).pending, isEmpty);
    expect(model.tools.first, contains('mcp__agenda__propose'));
    expect(model.tools.first, isNot(contains('mcp__agenda__delete')));
  });

  test('a message it writes always asks', () async {
    final (c, _) = await start([
      _wa({'action': 'send', 'query': 'Serate', 'content': 'ci siamo'}),
    ]);
    run(c, WorkKit(whatsapp: _group.copyWith(write: true)));
    final broker = c.read(interactionBrokerProvider);
    await until(() => broker.pending.isNotEmpty);
    expect(sends(), 0);
    broker.answer(
      broker.pending.single.id,
      const InteractionAnswer(approval: ApprovalScope.once),
    );
    await until(() => !only(c).isActive);
    expect(sends(), 1);
  });

  test('the chosen skill is read before the first step', () async {
    final skills = Directory('${home.path}/.brainiac/skills')
      ..createSync(recursive: true);
    File('${skills.path}/estrai.md').writeAsStringSync(
      '---\ndescription: x\n---\nLa data va scritta per prima.',
    );
    final (c, model) = await start([]);
    run(c, WorkKit(skills: [KitSkill.project('estrai', home.path)]));
    await until(() => !only(c).isActive);
    expect(model.read.first, contains('La data va scritta per prima.'));
  });

  group('without a piece it does not start, and says which', () {
    Future<void> fails(WorkKit kit, String reason, {bool linked = true}) async {
      final (c, model) = await start([], linked: linked);
      run(c, kit);
      await until(() => !only(c).isActive);
      expect(only(c).status, TaskStatus.failed);
      expect(only(c).error, contains(reason));
      expect(model.read, isEmpty);
    }

    test(
      'a server',
      () => fails(
        const WorkKit(servers: [KitServer(name: 'magazzino')]),
        '«magazzino» non è collegato',
      ),
    );
    test(
      'a tool',
      () => fails(
        WorkKit(
          servers: [
            server(KitServerMode.ask, tools: ['gone']),
          ],
        ),
        'non ha più: gone',
      ),
    );
    test(
      'a skill',
      () => fails(
        const WorkKit(skills: [KitSkill.project('gone', '/nowhere')]),
        '«gone» non c\'è più',
      ),
    );
    test(
      'WhatsApp',
      () => fails(
        const WorkKit(whatsapp: _group),
        'WhatsApp non è collegato',
        linked: false,
      ),
    );
    test(
      'the choice itself',
      () => fails(WorkKit.unreadable, 'non si leggono'),
    );
  });

  test('cards nobody answered are said, the first by name', () {
    expect(unansweredLine(const []), isNull);
    expect(unansweredLine(const ['usare «a»']), contains('usare «a»'));
    expect(unansweredLine(const ['a', 'b', 'c']), contains('2'));
  });
}
