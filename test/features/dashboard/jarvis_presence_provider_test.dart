import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// Nessun microfono: la presenza legge solo lo stato dell'ascolto.
class _SilentSource implements AudioSource {
  @override
  String get label => 'sorgente finta';
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => false;
  @override
  Future<bool> open() async => false;
  @override
  Future<void> close() async {}
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

ProviderContainer _container({
  required String preset,
  String? servedUrl,
  ({bool primary, bool? fallback}) status = (primary: true, fallback: true),
  bool ollamaInstalled = true,
}) {
  final container = ProviderContainer(
    overrides: [
      ollamaInstalledProbeProvider.overrideWithValue(() => ollamaInstalled),
      extendedSettingsProvider.overrideWith(
        (ref) => _FixedSettings(ExtendedAppSettings(aiBackendPreset: preset)),
      ),
      activeBackendUrlProvider.overrideWith((ref) => servedUrl),
      // Di norma il primario «su»: con il primario giù la riga parla di
      // lui, e i primi test guardano solo il nome della riserva.
      backendStatusProvider.overrideWith((ref) async => status),
      backgroundAgentQueueProvider.overrideWith(
        (ref) => BackgroundAgentQueue(
          store: _MemStore(),
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async => const AgentRunResult(
                steps: [],
                completed: true,
                iterations: 0,
              ),
        ),
      ),
      ambientListenerProvider.overrideWith(
        (ref) => AmbientListener(
          source: _SilentSource(),
          transcribe: (_) async => null,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // La riga del Core nomina il motore di riserva che sta rispondendo, letto
  // dall'indirizzo che ha servito l'ultima risposta: prima diceva «dal
  // backend secondario» senza dire quale, e derivePresence da solo non
  // basta a provarlo, perché il nome glielo passa questo provider.
  test('DS4 scelto, risponde Ollama: la riga dice «da Ollama»', () {
    final container = _container(
      preset: 'ds4',
      servedUrl: LocalAiPresets.ollamaBaseUrl,
    );

    final presence = container.read(jarvisPresenceProvider);
    expect(presence.mood, JarvisMood.alert);
    expect(
      presence.line,
      'Motore di riserva attivo: sto rispondendo da Ollama',
    );
  });

  test('Ollama scelto, risponde DS4: la riga dice «da DwarfStar (DS4)»', () {
    final container = _container(
      preset: 'ollama',
      servedUrl: LocalAiPresets.ds4BaseUrl,
    );

    expect(
      container.read(jarvisPresenceProvider).line,
      'Motore di riserva attivo: sto rispondendo da DwarfStar (DS4)',
    );
  });

  // Prima la riga, con DS4 giù e Ollama che rispondeva, diceva solo «DS4
  // non risponde — avvialo da Settings»: la riserva non compariva mai.
  test('DS4 giù, Ollama su: la riga dice che risponde Ollama', () async {
    final container = _container(
      preset: 'ds4',
      status: (primary: false, fallback: true),
    );
    await container.read(backendStatusProvider.future);

    final presence = container.read(jarvisPresenceProvider);
    expect(presence.mood, JarvisMood.alert);
    expect(presence.line, 'DwarfStar (DS4) non risponde: rispondo da Ollama');
  });

  test('Ollama giù, riserva giù: il consiglio è «ollama serve»', () async {
    final container = _container(
      preset: 'ollama',
      status: (primary: false, fallback: false),
    );
    await container.read(backendStatusProvider.future);

    expect(
      container.read(jarvisPresenceProvider).line,
      'Ollama non risponde — avvialo con «ollama serve»',
    );
  });

  test('Ollama mai installato: il consiglio è dove scaricarlo', () async {
    final container = _container(
      preset: 'ollama',
      status: (primary: false, fallback: false),
      ollamaInstalled: false,
    );
    await container.read(backendStatusProvider.future);

    expect(
      container.read(jarvisPresenceProvider).line,
      'Ollama non risponde — installalo da ollama.com/download',
    );
  });

  test('il consiglio di avvio segue il motore scelto', () {
    expect(
      presenceStartHint(LocalAiBackend.ds4),
      'avvialo da $kSettingsEngine',
    );
    expect(
      presenceStartHint(LocalAiBackend.llamacpp),
      'avvialo da $kSettingsEngine',
    );
    expect(
      presenceStartHint(LocalAiBackend.ollama),
      'avvialo con «ollama serve»',
    );
    expect(presenceStartHint(LocalAiBackend.custom), 'controlla il server');
  });

  test('senza Ollama installato il consiglio è dove scaricarlo', () {
    expect(
      presenceStartHint(LocalAiBackend.ollama, ollamaInstalled: false),
      'installalo da ollama.com/download',
    );
    // Gli altri motori non cambiano.
    expect(
      presenceStartHint(LocalAiBackend.ds4, ollamaInstalled: false),
      'avvialo da $kSettingsEngine',
    );
  });
}
