import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/providers/last_failover_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The client is what actually fails over: the reserve picked in the
  // settings must be the one it is built with, for the app and for every
  // persona. Before, it always asked Ollama for the model chosen under
  // Ollama — on 2026-10-11 a GGUF name Ollama never had.
  ProviderContainer containerWith(ExtendedAppSettings s) {
    final c = ProviderContainer(
      overrides: [extendedSettingsProvider.overrideWith((ref) => _Seed(s))],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('the client asks Ollama for the chosen reserve model', () {
    final c = containerWith(
      const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        ollamaModelName:
            'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M',
        aiFallbackModel: 'qwen3:32b',
      ),
    );
    final client = c.read(llmClientProvider);
    expect(client.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
    expect(client.fallbackModel, 'qwen3:32b');
    final agent = c.read(llmClientForAgentProvider('coder'));
    expect(agent.fallbackModel, 'qwen3:32b');
  });

  test('a chosen reserve engine reaches the client', () {
    final c = containerWith(
      const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackBackend: 'ds4',
      ),
    );
    final client = c.read(llmClientProvider);
    expect(client.fallbackBaseUrl, LocalAiPresets.ds4BaseUrl);
    expect(client.fallbackModel, LocalAiPresets.ds4Model);
  });

  test('changing the reserve model rebuilds the client', () {
    final c = containerWith(
      const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        ollamaModelName: 'qwen3:32b',
      ),
    );
    expect(c.read(llmClientProvider).fallbackModel, 'qwen3:32b');
    final s = c.read(extendedSettingsProvider);
    c.read(extendedSettingsProvider.notifier).state = s.copyWith(
      aiFallbackModel: 'qwen2.5-coder:32b-instruct-q4_K_M',
    );
    expect(
      c.read(llmClientProvider).fallbackModel,
      'qwen2.5-coder:32b-instruct-q4_K_M',
    );
  });

  test('a hand-over reported by any client becomes the last failover', () {
    final c = containerWith(const ExtendedAppSettings(aiBackendPreset: 'ds4'));
    final event = FailoverEvent(
      at: DateTime(2026, 10, 12),
      fromUrl: LocalAiPresets.ds4BaseUrl,
      fromModel: LocalAiPresets.ds4Model,
      toUrl: LocalAiPresets.ollamaBaseUrl,
      toModel: 'qwen3:32b',
      cause: 'connessione rifiutata: il server non era acceso',
      outcome: FailoverOutcome.served,
    );
    c.read(llmClientForAgentProvider('coder')).onFailover!(event);
    expect(c.read(lastFailoverProvider), same(event));
  });
}
