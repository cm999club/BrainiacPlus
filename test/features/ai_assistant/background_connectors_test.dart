// A background job with a connector, end to end: the real queue, runner and
// tool, a made-up engine and a made-up OpenWA. The case of 2026-12-30: a
// message ordered from the Core, handed to the background, never sent and
// never asked about.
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
import 'package:brainiac_plus/features/ai_assistant/controllers/background_connectors.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/companion/core_notices.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/whatsapp/whatsapp_fakes.dart';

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

/// Says each of [replies] once, then only that it is done.
class _Script extends OllamaService {
  _Script(this.replies);
  final List<String> replies;
  final prompts = <String>[];
  @override
  Future<bool> isAnyBackendAvailable() async => true;
  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async => 'Fatto, messaggio inviato.';
  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    prompts.add(jsonEncode(tools ?? const []));
    return replies.isEmpty ? 'Fatto, messaggio inviato.' : replies.removeAt(0);
  }
}

String _send(String to) =>
    '```tool\n${jsonEncode({'tool': 'whatsapp', 'action': 'send', 'query': to, 'content': 'Il sito è online'})}\n```';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;
  late FakeOpenWa wa;
  late _Notifier notifier;
  late List<String> told;

  setUp(() async {
    // The binding answers every request with 400: these go to a real
    // loopback server.
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('bp-bg-conn');
    notifier = _Notifier();
    told = [];
    wa = await FakeOpenWa.start();
    wa.routes['GET /api/sessions/s1/chats'] = (
      200,
      [
        {'id': 'g@g.us', 'name': 'Amici del forno', 'kind': 'group'},
        {'id': '391@c.us', 'name': 'Marco Rinaldi', 'kind': 'individual'},
      ],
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

  Future<(ProviderContainer, _Script)> start(List<String> replies) async {
    final store = WhatsappStore(home.path);
    await store.writeSessionId('s1');
    await store.writeKey(WhatsappStore.viewerKeyFile, 'viewer-key-1');
    await store.writeKey(WhatsappStore.operatorKeyFile, 'operator-key-1');
    final model = _Script(replies);
    final c = ProviderContainer(
      overrides: [
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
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
        taskChatProvider.overrideWithValue((task, text) async {
          told.add(text);
        }),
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

  String order(ProviderContainer c, String words, {TaskOrigin? origin}) => c
      .read(backgroundAgentQueueProvider.notifier)
      .enqueue(
        'Contesto della chat\n$words',
        words: words,
        chatSession: 'chat-1',
        origin: origin ?? TaskOrigin.person,
      );

  test('an order with the right name goes out by itself', () async {
    final (c, _) = await start([_send('Amici del forno')]);
    order(
      c,
      'manda al gruppo Amici del forno su whatsapp che il sito è online',
    );
    await until(() => !only(c).isActive);
    expect(only(c).status, TaskStatus.completed, reason: only(c).error);
    expect(sends(), 1);
    expect(c.read(interactionBrokerProvider).pending, isEmpty);
    expect(only(c).summary, contains('inviato a Amici del forno'));
    await until(() => told.isNotEmpty);
    expect(told.single, contains('Il sito è online'));
  });

  test('a misspelled name asks, on the Core too, and a yes sends it', () async {
    final (c, _) = await start([_send('Amici del forno')]);
    order(
      c,
      'manda al gruppo Amcii del frono su whatsapp che il sito è online',
    );
    final broker = c.read(interactionBrokerProvider);
    await until(() => broker.pending.isNotEmpty);
    expect(sends(), 0);
    final card = broker.pending.single;
    expect(card.askedBy, contains('Amcii del frono'));
    expect(card.sessionId, isNull);
    expect(approvalHere(card)!.text, 'Il sito è online');
    expect(notifier.shown.single, contains('Amici del forno'));
    broker.answer(
      card.id,
      const InteractionAnswer(approval: ApprovalScope.once),
    );
    await until(() => !only(c).isActive);
    expect(sends(), 1);
    expect(only(c).status, TaskStatus.completed);
  });

  test('a no sends nothing, and says so', () async {
    final (c, _) = await start([_send('Amici del forno')]);
    order(
      c,
      'manda al gruppo Amcii del frono su whatsapp che il sito è online',
    );
    final broker = c.read(interactionBrokerProvider);
    await until(() => broker.pending.isNotEmpty);
    broker.answer(
      broker.pending.single.id,
      const InteractionAnswer(approval: ApprovalScope.never),
    );
    await until(() => told.isNotEmpty);
    expect(sends(), 0);
    expect(told.single, contains('non inviato'));
  });

  test('a job that says «inviato» and sent nothing has failed', () async {
    final (c, _) = await start([]);
    order(
      c,
      'manda al gruppo Amici del forno su whatsapp che il sito è online',
    );
    await until(() => told.isNotEmpty);
    expect(only(c).status, TaskStatus.failed);
    expect(told.single, contains('senza mandare il messaggio'));
  });

  test('stopping the job takes its card away', () async {
    final (c, _) = await start([_send('Amici del forno')]);
    final id = order(
      c,
      'manda al gruppo Amcii del frono su whatsapp che il sito è online',
    );
    final broker = c.read(interactionBrokerProvider);
    await until(() => broker.pending.isNotEmpty);
    c.read(backgroundAgentQueueProvider.notifier).cancel(id);
    await until(() => broker.pending.isEmpty);
    expect(sends(), 0);
  });

  test('what a program started has no connectors', () async {
    final (c, model) = await start([_send('Amici del forno')]);
    order(
      c,
      'manda al gruppo Amici del forno su whatsapp che il sito è online',
      origin: TaskOrigin.automation,
    );
    await until(() => !only(c).isActive);
    expect(sends(), 0);
    expect(c.read(interactionBrokerProvider).pending, isEmpty);
    expect(model.prompts.join(), isNot(contains('"whatsapp"')));
  });
}
