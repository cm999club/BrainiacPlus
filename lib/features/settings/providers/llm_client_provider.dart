import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/inference_activity_provider.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service.dart';
import '../models/extended_settings.dart';
import 'extended_settings_provider.dart';
import 'last_failover_provider.dart';
import 'params_rejected_provider.dart';

/// The local-LLM client for one agent persona, or for the app as a whole.
///
/// Pass the persona's id to get its assigned `(backend, model)`; pass null
/// for the app-wide client. Personas without an assignment resolve to exactly
/// the same target as null, so the family is a superset of the old behavior.
///
/// A family and not a mutable client on purpose: the client is *built* with
/// or without a fallback, so no code path can silently switch backend — the
/// property that makes the failover toggle trustworthy.
///
/// This is also THE override point in tests. Overriding [llmClientProvider]
/// alone no longer fakes agent runs — those resolve per persona and would
/// still reach a real endpoint.
final llmClientForAgentProvider = Provider.family<OllamaService, String?>((
  ref,
  agentId,
) {
  // Solo i campi che il client legge. Prima guardava le impostazioni
  // intere: accendere la voce o aggiungere una cartella di progetti
  // ricostruiva client, runner e chat, e staccava un compito agente a metà.
  ref.watch(
    extendedSettingsProvider.select((s) {
      // DS4's model reaches the client only through the target, and only
      // where DS4 answers (engine or reserve): a pick in its card's menu
      // changes `ds4Model` alone, and the client kept asking for the old
      // id (review, 2026-11-20). The resolved models say it exactly.
      final target = _targetFor(s, agentId);
      return (
        s.aiBackendPreset,
        s.ollamaEndpoint,
        s.ollamaModelName,
        s.customModelName,
        s.aiFallbackBackend,
        s.aiFallbackModel,
        s.aiFailoverEnabled,
        agentId == null
            ? null
            : (
                s.agentModelOverrides[agentId]?.backendId,
                s.agentModelOverrides[agentId]?.model,
              ),
        target.model,
        target.fallbackModel,
      );
    }),
  );
  final settings = ref.read(extendedSettingsProvider);
  final target = _targetFor(settings, agentId);
  // Failover disabled = the client is BUILT without a fallback, so no code
  // path can silently switch backend (isAnyBackendAvailable then reflects
  // the primary only, for free).
  final failover = settings.aiFailoverEnabled;
  // Una persona col suo modello che risponde dal suo motore non è un
  // passaggio alla riserva: prima ogni client diceva chi aveva risposto, e
  // il HUD, la testata della chat e il gauge delle metriche annunciavano
  // «Motore di riserva attivo» mentre il motore globale era su. Solo chi
  // parte dal motore globale può dirlo, e i suoi passaggi alla riserva
  // sono veri: chi non ha un'assegnazione, chi ne ha una sullo stesso
  // motore e chi ne ha una inutilizzabile, che ricade sul globale. Contare
  // solo l'esserci di un'assegnazione taceva anche questi.
  final followsGlobal = target.baseUrl == settings.aiTarget.baseUrl;
  return OllamaService(
    baseUrl: target.baseUrl,
    model: target.model,
    fallbackBaseUrl: failover ? target.fallbackBaseUrl : null,
    fallbackModel: failover ? target.fallbackModel : null,
    // The meter the chip and the task card read: the provider's instance,
    // so a test that overrides it sees this client's calls.
    activity: ref.read(inferenceActivityProvider),
    onServed: followsGlobal
        ? (url) {
            // Fire-and-forget: a rebuilt/disposed container must never fail
            // a completed model request.
            try {
              ref.read(activeBackendUrlProvider.notifier).state = url;
            } catch (_) {}
          }
        : null,
    // Every persona's hand-over counts: the routing view shows the last
    // one, whoever made it. Fire-and-forget, like onServed.
    onFailover: (event) {
      try {
        ref.read(lastFailoverProvider.notifier).record(event);
      } catch (_) {}
    },
    // Every parameter group a backend made the transport give up, whoever
    // asked: a refusal is never silent. Fire-and-forget, like onFailover.
    onParamsRejected: (rejection) {
      try {
        ref.read(paramsRejectedProvider.notifier).record(rejection);
      } catch (_) {}
    },
  );
});

/// Where [agentId]'s requests go with [s]: the one resolution the client
/// is built from and rebuilt by.
LocalAiTarget _targetFor(ExtendedAppSettings s, String? agentId) =>
    LocalAiPresets.resolveForAgent(
      ds4ModelId: s.ds4ModelId,
      agentId: agentId,
      overrides: s.agentModelOverrides,
      presetId: s.aiBackendPreset,
      customEndpoint: s.ollamaEndpoint,
      ollamaModel: s.ollamaModelName,
      customModelName: s.customModelName,
      fallbackBackendId: s.aiFallbackBackend,
      fallbackModel: s.aiFallbackModel,
    );

/// The app-wide local-LLM client — the family's null case.
///
/// Every feature that talks to a model without acting as a specific persona
/// (AI chat, automation suggestions) must watch this instead of building its
/// own `OllamaService`.
final llmClientProvider = Provider<OllamaService>(
  (ref) => ref.watch(llmClientForAgentProvider(null)),
);

/// Base URL of the backend that served the most recent reply (null before
/// the first one). Drives the header's active-backend chip.
final activeBackendUrlProvider = StateProvider<String?>((ref) => null);

/// Per-backend reachability: the primary is always probed; `fallback` is
/// null when the resolved preset configures none OR failover is disabled
/// (the UI renders the latter as a gray "off" dot — it distinguishes the
/// two via the settings value it already watches).
/// Ogni quanto si ri-sondano i due backend. Iniettabile per i test.
final backendStatusRefreshProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 15),
);

final backendStatusProvider = FutureProvider<({bool primary, bool? fallback})>((
  ref,
) async {
  // Come llmAvailabilityProvider: DS4 si avvia a richiesta e può salire
  // DOPO l'app. Una sonda sola all'avvio congelava i due pallini per tutta
  // la sessione — il HUD continuava a dire «DS4 non risponde» con DS4 su.
  // I lettori usano valueOrNull, che tiene il valore precedente durante il
  // rinfresco: nessun lampeggio.
  final timer = Timer(
    ref.watch(backendStatusRefreshProvider),
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);

  final settings = ref.watch(extendedSettingsProvider);
  final service = ref.watch(llmClientProvider);
  // The resolved TARGET, not the (failover-gated) client: the dot must
  // exist even when the toggle is off, so the user sees "disabled", not
  // "down".
  final target = settings.aiTarget;
  final primary = await service.probe(service.baseUrl);
  bool? fallback;
  final fallbackUrl = target.fallbackBaseUrl;
  if (fallbackUrl != null && settings.aiFailoverEnabled) {
    fallback = await service.probe(fallbackUrl);
  }
  return (primary: primary, fallback: fallback);
});

/// Whether ANY configured backend (primary or failover) answers.
/// UI gates (chat input, send button) must use this, not the primary-only
/// check: with the ds4 preset selected but the server off, the ollama
/// fallback still serves requests.
/// How often the availability probe re-runs. Injectable for tests.
final llmAvailabilityRefreshProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 8),
);

final llmAvailabilityProvider = FutureProvider<bool>((ref) async {
  // Self-healing: DS4 is started on demand (ds4ctl) and can come up AFTER
  // the app. A one-shot probe would freeze `false` and keep the composer
  // disabled for the whole session — the "dead chat input" bug. Readers use
  // valueOrNull, which keeps the previous value during a refresh: no flicker.
  final timer = Timer(
    ref.watch(llmAvailabilityRefreshProvider),
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);
  final service = ref.watch(llmClientProvider);
  return service.isAnyBackendAvailable();
});

/// Whether the current preset + settings are complete enough to chat
/// (endpoint/model present where the preset does not pin them).
final llmConfiguredProvider = Provider<bool>((ref) {
  final settings = ref.watch(extendedSettingsProvider);
  return LocalAiPresets.isConfigured(
    presetId: settings.aiBackendPreset,
    customEndpoint: settings.ollamaEndpoint,
    ollamaModel: settings.ollamaModelName,
    customModelName: settings.customModelName,
  );
});
