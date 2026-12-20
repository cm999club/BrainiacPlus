import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/cloud/cloud_bridge_support.dart' as cloud;
import 'chat_send_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('cloud_chat_home');
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('la chat di un progetto cloud parla con Anthropic', () async {
    final inner = cloud.FakeInner((_) => cloud.sseFixture('text'));
    final store = CloudEngineStore(home: home.path);
    final h = ChatHarness.create(
      mode: AgentMode.chat,
      extra: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudInnerAdapterProvider.overrideWithValue(inner),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
      ],
    );
    addTearDown(h.dispose);
    File(
      '${h.project}/.env',
    ).writeAsStringSync('ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
    h.container
        .read(cloudEnginesProvider.notifier)
        .set(
          h.project,
          ProjectCloudEngine(
            provider: CloudProviderId.anthropic,
            model: 'claude-sonnet-5-5',
            acceptedAt: DateTime(2026, 11, 21),
          ),
        );
    await h.ready();

    await h.chat.sendComposed('ciao', origin: ComposeOrigin.composer);
    await h.until(() => inner.seen.isNotEmpty);

    final seen = inner.seen.single;
    expect(
      seen.options.uri.toString(),
      'https://api.anthropic.com/v1/messages',
    );
    expect(seen.json['model'], 'claude-sonnet-5-5');
    expect(h.llm.chatUsers, isEmpty, reason: 'il motore locale non lavora');
  });

  test('un contesto per chiamata nuovo vale dalla run dopo', () async {
    // The app's own agentRunnerProvider (the harness replaces it).
    final project = Directory.systemTemp.createTempSync('cloud_ctx_project');
    addTearDown(() => project.deleteSync(recursive: true));
    final c = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(
          CloudEngineStore(home: home.path),
        ),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
        activeProjectProvider.overrideWith((ref) => project.path),
      ],
    );
    addTearDown(c.dispose);
    final engine = ProjectCloudEngine(
      provider: CloudProviderId.anthropic,
      model: 'claude-sonnet-5-5',
      acceptedAt: DateTime(2026, 11, 21),
    );
    c.read(cloudEnginesProvider.notifier).set(project.path, engine);
    expect(c.read(agentRunnerProvider).maxContextChars, 120000);
    c
        .read(cloudEnginesProvider.notifier)
        .set(project.path, engine.copyWith(contextChars: 200000));
    expect(c.read(agentRunnerProvider).maxContextChars, 200000);
  });

  test('un progetto senza cloud resta sul motore di sempre', () async {
    final inner = cloud.FakeInner((_) => cloud.sseFixture('text'));
    final h = ChatHarness.create(
      mode: AgentMode.chat,
      extra: [
        cloudEngineStoreProvider.overrideWithValue(
          CloudEngineStore(home: home.path),
        ),
        cloudInnerAdapterProvider.overrideWithValue(inner),
      ],
    );
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('ciao', origin: ComposeOrigin.composer);
    expect(h.llm.chatUsers, ['ciao']);
    expect(inner.seen, isEmpty);
  });

  test('buildAgenticRunner: il contesto del progetto cloud vince', () {
    final client = OllamaService(
      baseUrl: CloudProviders.anthropic.baseUrl,
      model: 'claude-opus-5-5',
    );
    AgenticRunner build({int? contextChars}) => buildAgenticRunner(
      ollama: client,
      use: ModelUse.agentStep,
      projectPath: null,
      planMode: false,
      attended: true,
      contextChars: contextChars,
    );
    expect(build(contextChars: 120000).maxContextChars, 120000);
    // Senza: la regolazione di sempre per un indirizzo che non è un preset.
    expect(build().maxContextChars, 24000);
  });
}
