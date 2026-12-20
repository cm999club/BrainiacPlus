import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service.dart';
import '../services/model_catalog.dart';
import 'extended_settings_provider.dart';
import 'llm_client_provider.dart';

/// La salute del motore AI come la dice un pallino. [warning] è «risponde,
/// ma qualcosa non va»: verde sarebbe una bugia, rosso un allarme che non
/// è. [unknown] è «non ancora saputo», non «rotto».
enum AiHealth { ok, warning, down, unknown }

/// Lo stato del motore AI per ogni pallino che lo mostra: la striscia delle
/// impostazioni e la sidebar della chat.
///
/// Prima la regola viveva solo nella striscia, e la sidebar ne aveva una
/// sua: verde «risponde» col modello scelto che Ollama non ha, corallo per
/// «non risponde». Lo stesso stato si leggeva in due modi a un clic di
/// distanza. [reason] dice cosa non va quando la salute da sola non basta.
final aiHealthProvider = Provider<({AiHealth health, String? reason})>((ref) {
  final probe = ref.watch(backendStatusProvider).valueOrNull;
  final settings = ref.watch(extendedSettingsProvider);
  final target = settings.aiTarget;

  // Il server che risponde non basta: con un modello salvato che Ollama
  // non ha, ogni risposta fallisce, e il pallino diceva «attivo». Stessa
  // condizione del «non installato» nel menu del modello della card di
  // Ollama: solo Ollama sceglie il modello tra quelli installati, e un
  // elenco vuoto non prova niente.
  final modelMissing =
      LocalAiPresets.parse(settings.aiBackendPreset) == LocalAiBackend.ollama &&
      ModelCatalog.missingFromServer(
        target.model,
        ref.watch(ollamaAvailableModelsProvider(target.baseUrl)).valueOrNull ??
            const <OllamaModel>[],
      );

  // Col motore scelto spento risponde Ollama come riserva: se non ha il
  // modello di riserva, ogni risposta fallisce. La testata del motore lo
  // diceva e il pallino diceva «attivo». Stessa regola, presa da
  // ModelCatalog, perché i due non possano più dire cose diverse.
  final fallbackMissing =
      probe != null &&
      !probe.primary &&
      probe.fallback == true &&
      ModelCatalog.fallbackMissing(
        target,
        ref
                .watch(
                  ollamaAvailableModelsProvider(LocalAiPresets.ollamaBaseUrl),
                )
                .valueOrNull ??
            const <OllamaModel>[],
      );

  // null = ancora in sonda: grigio, non allarme. Un backend che non ha
  // ancora risposto non è un backend rotto.
  final aiUp = probe == null ? null : probe.primary || probe.fallback == true;
  return switch (aiUp) {
    null => (health: AiHealth.unknown, reason: null),
    true when modelMissing => (
      health: AiHealth.warning,
      reason: 'modello mancante',
    ),
    true when fallbackMissing => (
      health: AiHealth.warning,
      reason: 'modello di riserva mancante',
    ),
    true => (health: AiHealth.ok, reason: null),
    false => (health: AiHealth.down, reason: null),
  };
});
