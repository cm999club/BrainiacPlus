/// The model parameters (spec 2026-10-20-model-params, its «UI» section):
/// what their sections share.
///
/// «Come risponde, uso per uso» ([ProfileSummary]) stays in the group COME
/// RISPONDE of Impostazioni → Motore; the editor «Profilo: nome del profilo»
/// ([ProfileEditor]), «Avanzato per motore», «Anteprima della richiesta» and
/// «Prova sul motore» live on the page Impostazioni → Motore → Parametri del
/// modello (`ModelParamsPage`, spec 2026-11-19-settings-ia), with the summary
/// on top as the choice of profile. They meet here: which profile the editor
/// is open on (a tap on a row of the summary chooses it, and on the tab opens
/// the page on it), how a change is written, and the speed an estimate uses.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/engine_profiles.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../models/extended_settings.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/model_params_provider.dart';
import 'profile_figures.dart';

/// The profile the editor is open on. A row of the summary sets it.
final selectedModelProfileProvider = StateProvider<ModelProfileId>(
  (ref) => ModelProfileId.chat,
);

/// The call of the selected profile that the preview and the probe are about
/// (a profile has several: the research asks questions, reads notes and
/// writes the text). Null until one is chosen; [previewUseProvider] is what
/// they read.
final selectedModelCallProvider = StateProvider<ModelUse?>((ref) => null);

/// The call the preview and the probe show: the chosen one when it belongs to
/// the profile that is selected, else the first of that profile — choosing
/// another profile never leaves a call of the old one behind.
final previewUseProvider = Provider<ModelUse>((ref) {
  final id = ref.watch(selectedModelProfileProvider);
  final chosen = ref.watch(selectedModelCallProvider);
  if (chosen != null && chosen.profile == id) return chosen;
  final calls = ref.watch(modelProfilesProvider).profileFor(id).calls.keys;
  return calls.isEmpty
      ? ModelUse.values.firstWhere((u) => u.profile == id)
      : calls.first;
});

/// The speed an estimate uses, per engine: Qwen's average since its server
/// started when `/metrics` answers, else the measured reference (Qwen's is
/// its GGUF's, from [qwenSpecsModelProvider]), else none (R10: never the
/// per-scrape gauge that is gone). It moves with the live probe, so the
/// minutes in the summary follow the machine.
final engineSpeedProvider = Provider.autoDispose<TokPerSec>((ref) {
  final qwen = ref.watch(
    enginesLiveProvider.select((live) => live.valueOrNull?.qwen),
  );
  final qwenModel = ref.watch(qwenSpecsModelProvider);
  return (engine) =>
      EngineProfile.tokPerSec(engine, qwen, qwenModel: qwenModel);
});

/// Writes a change of profile [id]: [change] gets the profile as it is now
/// and returns the new one. Everything else — the other profiles, the
/// engines, every key this build does not know — is left as it is.
///
/// It goes through `extendedSettingsProvider`, like every other setting, so
/// it is saved and survives a reload; the calls read the profiles from there
/// at every call (R8), so nothing is rebuilt.
Future<void> updateModelProfile(
  WidgetRef ref,
  ModelProfileId id,
  ModelProfile Function(ModelProfile current) change,
) => updateModelProfileIn(
  ProviderScope.containerOf(ref.context, listen: false),
  id,
  change,
);

/// The same, from a container: for what outlives the widget that started it
/// (the «Annulla» of a message, which stays on screen after the editor is
/// gone).
Future<void> updateModelProfileIn(
  ProviderContainer container,
  ModelProfileId id,
  ModelProfile Function(ModelProfile current) change,
) {
  final settings = container.read(extendedSettingsProvider);
  final profiles = settings.modelProfiles;
  return container
      .read(extendedSettingsProvider.notifier)
      .setSettings(
        settings.copyWith(
          modelProfiles: profiles.withProfile(
            id,
            change(profiles.profileFor(id)),
          ),
        ),
      );
}

/// Writes a change of the tuning of [engine] («Avanzato per motore»):
/// [change] gets the tuning as it is now and returns the new one. The
/// profiles, the other engines and every key this build does not know stay as
/// they are.
Future<void> updateEngineTuning(
  WidgetRef ref,
  LocalAiBackend engine,
  EngineTuning Function(EngineTuning current) change,
) => _updateProfiles(
  ProviderScope.containerOf(ref.context, listen: false),
  (profiles) => profiles.withEngine(engine, change(profiles.engineFor(engine))),
);

/// Writes what «Personalizzato» speaks (D13).
Future<void> updateCustomDialect(WidgetRef ref, CustomDialect dialect) =>
    _updateProfiles(
      ProviderScope.containerOf(ref.context, listen: false),
      (profiles) => profiles.withCustomDialect(dialect),
    );

Future<void> _updateProfiles(
  ProviderContainer container,
  ModelProfiles Function(ModelProfiles current) change,
) {
  final settings = container.read(extendedSettingsProvider);
  return container
      .read(extendedSettingsProvider.notifier)
      .setSettings(
        settings.copyWith(modelProfiles: change(settings.modelProfiles)),
      );
}

/// Where a request for [engine] would go, and as which model: the route the
/// app takes now (the primary, then the reserve while failover is on) when it
/// passes through [engine], else the engine's own address. Null when there is
/// none to say — «Personalizzato» without an address.
///
/// The preview names the model with it, and the probe sends to it.
({String url, String model})? engineTargetOf(
  ExtendedAppSettings settings,
  LocalAiBackend engine,
) {
  final target = settings.aiTarget;
  final model = target.model?.trim() ?? '';
  if (LocalAiPresets.backendForUrl(target.baseUrl) == engine) {
    return (url: target.baseUrl, model: model);
  }
  final reserveUrl = target.fallbackBaseUrl;
  if (settings.aiFailoverEnabled &&
      reserveUrl != null &&
      LocalAiPresets.backendForUrl(reserveUrl) == engine) {
    final reserve = target.fallbackModel?.trim() ?? '';
    return (url: reserveUrl, model: reserve.isEmpty ? model : reserve);
  }
  return switch (engine) {
    LocalAiBackend.llamacpp => (
      url: LocalAiPresets.llamacppBaseUrl,
      model: LocalAiPresets.llamacppModel,
    ),
    LocalAiBackend.ds4 => (
      url: LocalAiPresets.ds4BaseUrl,
      model: settings.ds4ModelId,
    ),
    LocalAiBackend.ollama => (
      url: LocalAiPresets.ollamaBaseUrl,
      model: settings.ollamaModelName?.trim() ?? '',
    ),
    // Personalizzato asks for its own model (since 2026-11-21).
    LocalAiBackend.custom =>
      (settings.ollamaEndpoint?.trim().isEmpty ?? true)
          ? null
          : (
              url: settings.ollamaEndpoint!.trim(),
              model: settings.customModelName?.trim() ?? '',
            ),
  };
}
