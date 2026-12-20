import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/project_llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/cloud/cloud_bridge_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late Directory project;
  final now = DateTime(2026, 11, 21, 12);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('cloud_home');
    project = Directory.systemTemp.createTempSync('cloud_project');
    File(
      '${project.path}/.env',
    ).writeAsStringSync('ANTHROPIC_API_KEY=$fakeKey\n');
  });
  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  Future<ProviderContainer> container({ProjectCloudEngine? engine}) async {
    final store = CloudEngineStore(home: home.path);
    if (engine != null) store.write(project.path, engine);
    final c = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(MemoryLedger()),
        cloudClockProvider.overrideWithValue(() => now),
        cloudInnerAdapterProvider.overrideWithValue(
          FakeInner((_) => sseFixture('text')),
        ),
      ],
    );
    addTearDown(c.dispose);
    await c
        .read(extendedSettingsProvider.notifier)
        .setSettings(const ExtendedAppSettings(aiBackendPreset: 'llamacpp'));
    return c;
  }

  ProjectCloudEngine opus({DateTime? localUntil}) => ProjectCloudEngine(
    provider: CloudProviderId.anthropic,
    model: 'claude-opus-5-5',
    acceptedAt: now,
    localUntil: localUntil,
  );

  test('un progetto senza cloud riceve proprio il client di oggi', () async {
    final c = await container();
    final client = c.read(
      projectLlmClientProvider(
        ProjectClientKey(projectPath: project.path, agentId: 'x'),
      ),
    );
    expect(client, same(c.read(llmClientForAgentProvider('x'))));
  });

  test(
    'un progetto cloud: Claude, il modello scelto, la riserva locale',
    () async {
      final c = await container(engine: opus());
      final client = c.read(
        projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
      );
      expect(client.baseUrl, 'https://api.anthropic.com');
      expect(client.model, 'claude-opus-5-5');
      expect(client.fallbackBaseUrl, LocalAiPresets.llamacppBaseUrl);
      expect(client.fallbackModel, LocalAiPresets.llamacppModel);
    },
  );

  test('la riserva c\'è anche col failover globale spento', () async {
    final c = await container(engine: opus());
    await c
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            aiFailoverEnabled: false,
          ),
        );
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    expect(client.fallbackBaseUrl, LocalAiPresets.llamacppBaseUrl);
  });

  test('il lavoro avviato da un programma resta locale', () async {
    final c = await container(engine: opus());
    for (final origin in [TaskOrigin.automation, TaskOrigin.mcp]) {
      final client = c.read(
        projectLlmClientProvider(
          ProjectClientKey(projectPath: project.path, origin: origin),
        ),
      );
      expect(client, same(c.read(llmClientForAgentProvider(null))));
    }
  });

  test('un sottoagente con un modello Claude va al cloud con quello', () async {
    final c = await container(engine: opus());
    final client = c.read(
      projectLlmClientProvider(
        ProjectClientKey(projectPath: project.path, model: 'claude-haiku-5-5'),
      ),
    );
    expect(client.baseUrl, 'https://api.anthropic.com');
    expect(client.model, 'claude-haiku-5-5');
  });

  test('un progetto OpenRouter: il suo indirizzo, il suo modello', () async {
    final c = await container(
      engine: ProjectCloudEngine(
        provider: CloudProviderId.openrouter,
        model: 'qwen/qwen4-max',
        acceptedAt: now,
      ),
    );
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    expect(client.baseUrl, 'https://openrouter.ai');
    expect(client.model, 'qwen/qwen4-max');
    expect(client.fallbackBaseUrl, LocalAiPresets.llamacppBaseUrl);
    // A subagent that names a model of another service stays local.
    final sub = c.read(
      projectLlmClientProvider(
        ProjectClientKey(projectPath: project.path, model: 'claude-haiku-5-5'),
      ),
    );
    expect(sub.baseUrl, LocalAiPresets.llamacppBaseUrl);
  });

  test('un sottoagente con un modello locale resta locale', () async {
    final c = await container(engine: opus());
    final client = c.read(
      projectLlmClientProvider(
        ProjectClientKey(projectPath: project.path, model: 'qwen3.8-27b'),
      ),
    );
    expect(client.baseUrl, LocalAiPresets.llamacppBaseUrl);
    expect(client.model, 'qwen3.8-27b');
  });

  test('«continua in locale» fino a una data: il client è locale', () async {
    final c = await container(engine: opus(localUntil: DateTime(2026, 12)));
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    expect(client.baseUrl, LocalAiPresets.llamacppBaseUrl);
  });

  test(
    'il contesto per chiamata: quello del progetto cloud, o nessuno',
    () async {
      final c = await container(engine: opus());
      final probe = Provider<(int?, int?)>(
        (ref) => (
          cloudContextCharsFor(ref, project.path),
          cloudContextCharsFor(ref, '/altro/progetto'),
        ),
      );
      expect(c.read(probe), (120000, null));
    },
  );

  test('una chiamata del progetto cloud registra la sua spesa', () async {
    final c = await container(engine: opus());
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    await client.chatStream([]).join();
    final records = c.read(cloudSpendRecordsProvider);
    expect(records.single.model, 'claude-opus-5-5');
    expect(c.read(projectMonthSpendProvider(project.path)), greaterThan(0));
  });
}
