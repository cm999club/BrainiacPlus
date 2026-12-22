import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/l10n.dart';

import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/ollama_install.dart';
import '../../../ai_assistant/controllers/background_agents_provider.dart';
import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../ai_assistant/models/background_task.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/providers/generation_handover.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../controllers/system_health_provider.dart';
import 'jarvis_state.dart';

/// Come si avvia il motore scelto, per la riga del Core quando non risponde.
/// DS4 e Qwen hanno «Avvia» nella loro card in Impostazioni → Motore, e
/// Ollama anche, dove è il servizio di sistema `ollama.service`. Per Ollama
/// qui resta «ollama serve», che accanto al servizio avvierebbe un secondo
/// Ollama: un seguito segnalato a parte (spec 2026-11-21-engine-deck, §3).
/// Un server personalizzato non lo avvia l'app. Su un PC dove Ollama non è
/// mai stato installato ([ollamaInstalled] falso) il consiglio è dove
/// scaricarlo, non come avviarlo.
String presenceStartHint(
  LocalAiBackend backend, {
  AppLocalizations? l10n,
  bool ollamaInstalled = true,
}) {
  final t = l10n ?? italianL10n;
  return switch (backend) {
    LocalAiBackend.ds4 ||
    LocalAiBackend.llamacpp => t.jpStartSettings(t.spEngine),
    LocalAiBackend.ollama when !ollamaInstalled => t.jpInstallOllama,
    LocalAiBackend.ollama => t.jpStartOllama,
    LocalAiBackend.custom => t.jpCheckServer,
  };
}

/// Chi guarda se Ollama è installato: una funzione, così un Ollama
/// installato con l'app aperta si vede al giro dopo; i test la sostituiscono.
final ollamaInstalledProbeProvider = Provider<bool Function()>(
  (ref) => isOllamaInstalled,
);

/// The HUD core's mind-state, derived from the same providers the rest of
/// the app trusts: queue depth, backend reachability, served-vs-primary URL
/// for failover. A dedicated provider so widget tests override PRESENCE
/// directly (the derivation itself is unit-tested in jarvis_state_test)
/// instead of faking a queue, settings storage and an HTTP probe.
final jarvisPresenceProvider = Provider<JarvisPresence>((ref) {
  final tasks = ref.watch(backgroundAgentQueueProvider).tasks;
  final queued = tasks.where((t) => t.status == TaskStatus.queued).length;
  final running = tasks.where((t) => t.status == TaskStatus.running).length;
  final status = ref.watch(backendStatusProvider);
  final settings = ref.watch(extendedSettingsProvider);
  final primary = settings.aiTarget;
  final served = ref.watch(activeBackendUrlProvider);
  final vitals = ref.watch(systemHealthProvider);
  final ambient = ref.watch(ambientListeningProvider);
  final l10n = ref.watch(appL10nProvider);
  return derivePresence(
    backendUp: status.valueOrNull?.primary,
    failover: served != null && !served.startsWith(primary.baseUrl),
    queued: queued,
    running: running,
    backendLabel: LocalAiPresets.labelForUrl(primary.baseUrl),
    fallbackLabel: served == null ? null : LocalAiPresets.labelForUrl(served),
    // La riserva configurata, non quella servita: con il primario giù
    // l'indirizzo servito può essere ancora quello di prima.
    fallbackUp: status.valueOrNull?.fallback,
    reserveLabel: primary.fallbackBaseUrl == null
        ? null
        : LocalAiPresets.labelForUrl(primary.fallbackBaseUrl!),
    startHint: presenceStartHint(
      LocalAiPresets.parse(settings.aiBackendPreset),
      l10n: l10n,
      // Il disco si guarda solo quando il motore non risponde.
      ollamaInstalled:
          status.valueOrNull?.primary == true ||
          ref.read(ollamaInstalledProbeProvider)(),
    ),
    vitals: [for (final verdict in vitals) verdict.line],
    voiceAnswering: ambient == AmbientState.answering,
    voiceEngaged: ambient == AmbientState.engaged,
    // Mentre finisce la risposta in corso il motore è ancora acceso.
    pausedLine: switch (ref.watch(
      generationHandoverProvider.select((s) => (s.phase, s.workbench)),
    )) {
      (HandoverPhase.paused, true) => l10n.jpPausedWorkbench,
      (HandoverPhase.paused, false) => l10n.jpPausedGeneration,
      (HandoverPhase.resuming, _) => l10n.handoverResuming,
      (HandoverPhase.idle || HandoverPhase.pausing, _) => null,
    },
    l10n: l10n,
  );
});
