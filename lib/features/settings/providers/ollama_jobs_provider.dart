import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/local_ai_installer.dart';
import '../../../core/services/local_ai_presets.dart';
import 'ds4_providers.dart';
import 'engines_live_provider.dart';
import 'extended_settings_provider.dart';
import 'machine_providers.dart';
import 'model_downloads_provider.dart';
import 'ollama_service_providers.dart';

/// Di quale lavoro parla [OllamaJobsState.log]: uno scaricamento si legge in
/// «Modelli di Ollama», un'installazione in «Installazione di Ollama».
enum OllamaJob { install, download }

/// Quello che la scheda AI ha chiesto a Ollama e non è ancora finito, o il
/// suo esito.
class OllamaJobsState {
  const OllamaJobsState({
    this.downloadingModel,
    this.failedDownload,
    this.installing = false,
    this.log,
    this.lastJob,
  });

  /// Il modello che si sta scaricando: girano insieme «Scarica …» fra i
  /// pulsanti di installazione e la riga consigliata da cui è partito.
  final String? downloadingModel;

  /// Il modello il cui ultimo scaricamento è fallito: la sua riga fra i
  /// consigliati lo dice, l'esito completo resta in [log].
  final String? failedDownload;

  /// Installazione o aggiornamento di Ollama in corso.
  final bool installing;

  /// L'output dell'ultima installazione o dell'ultimo scaricamento: si
  /// legge sotto i pulsanti che l'hanno prodotto.
  final String? log;

  /// Il lavoro di cui parla [log]: lo scaricamento sotto «Modelli di
  /// Ollama», l'installazione sotto «Installazione di Ollama»; null per una
  /// nota della scheda ([OllamaJobs.setLog]).
  final OllamaJob? lastJob;

  bool get isDownloading => downloadingModel != null;

  /// [_keep] lascia il campo com'è: null vuol dire «svuota».
  OllamaJobsState copyWith({
    Object? downloadingModel = _keep,
    Object? failedDownload = _keep,
    bool? installing,
    Object? log = _keep,
    Object? lastJob = _keep,
  }) => OllamaJobsState(
    downloadingModel: identical(downloadingModel, _keep)
        ? this.downloadingModel
        : downloadingModel as String?,
    failedDownload: identical(failedDownload, _keep)
        ? this.failedDownload
        : failedDownload as String?,
    installing: installing ?? this.installing,
    log: identical(log, _keep) ? this.log : log as String?,
    lastJob: identical(lastJob, _keep) ? this.lastJob : lastJob as OllamaJob?,
  );
}

const Object _keep = Object();

/// Scaricamenti e installazioni di Ollama, fuori dalla scheda AI.
///
/// Prima vivevano nello State della scheda: TabBarView la smonta appena si
/// passa a un'altra scheda, e un pull finito dopo non attivava il modello,
/// non rileggeva gli installati, e la scheda riaperta offriva di nuovo
/// «Scarica» mentre il primo pull girava ancora. Non autoDispose apposta:
/// deve durare più della scheda che l'ha avviato.
class OllamaJobs extends Notifier<OllamaJobsState> {
  AppLocalizations get _t => ref.read(appL10nProvider);

  @override
  OllamaJobsState build() => const OllamaJobsState();

  /// I messaggi della scheda che non sono un lavoro: «serve il nome», «lo
  /// serve DS4».
  void setLog(String text) => state = state.copyWith(log: text, lastJob: null);

  /// Scarica [model] con l'API di Ollama (`/api/pull`); true se è riuscito.
  ///
  /// Uno alla volta per tutta l'app: passa dallo stesso posto degli altri
  /// scaricamenti (modelDownloadsProvider), e con quello occupato lo dice e
  /// non parte. Anche fra una scheda e quella riaperta: sono gigabyte, e il
  /// secondo sovrascriverebbe l'esito del primo. Con [activate] il modello
  /// diventa quello attivo, ma solo se a servirlo è Ollama nel momento in
  /// cui il pull finisce: il pull riempie l'Ollama di questa macchina, e
  /// con DS4, Qwen o un server personalizzato la chat fallirebbe come col
  /// tocco che lo salvava subito. Il disco si controlla prima, come per
  /// ogni scaricamento: con [expectedBytes] (il peso del consigliato) più
  /// 2 GB di margine; senza, un nome scritto a mano, il solo margine.
  Future<bool> download(
    String model, {
    required bool activate,
    int? expectedBytes,
  }) async {
    if (state.isDownloading) return false;
    final running = ref.read(modelDownloadsProvider).running;
    if (running != null) {
      state = state.copyWith(
        log: _t.ojBusy(running.label),
        lastJob: OllamaJob.download,
      );
      return false;
    }
    state = state.copyWith(
      downloadingModel: model,
      failedDownload: null,
      log: _t.ojDownloading(model),
      lastJob: OllamaJob.download,
    );

    DownloadOutcome outcome;
    try {
      outcome = await ref
          .read(modelDownloadsProvider.notifier)
          .pullOllama(model, expectedBytes: expectedBytes ?? 0);
    } catch (e) {
      // Un errore qui terrebbe «Scaricamento…» acceso per tutta la
      // sessione: lo stato non muore più con la scheda.
      outcome = DownloadOutcome(ok: false, reason: '$e');
    }
    // Il modello della chat cambia solo se Ollama è ancora in uso alla fine
    // del pull: lo dice anche l'esito, come il suo pulsante («Scarica e
    // usa»). Prima diceva solo «Scaricato», e il messaggio dopo rispondeva
    // un altro modello.
    final settings = ref.read(extendedSettingsProvider);
    final uses =
        outcome.ok &&
        activate &&
        LocalAiPresets.parse(settings.aiBackendPreset) == LocalAiBackend.ollama;
    state = state.copyWith(
      downloadingModel: null,
      failedDownload: outcome.ok || outcome.cancelled ? null : model,
      lastJob: OllamaJob.download,
      log: outcome.ok
          ? uses
                ? _t.ojDownloadedUsed(model)
                : _t.ojDownloaded(model)
          : outcome.cancelled
          ? _t.ojCancelled(model)
          : _t.ojFailed(model, outcome.reason ?? _t.ojNoReason),
    );
    if (!outcome.ok) return false;

    // Gli installati li rilegge già il pull riuscito (pullOllama): il
    // modello appena scaricato compare subito nel menu.
    if (uses) {
      await ref
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(ollamaModelName: model));
    }
    return true;
  }

  /// Installa o aggiorna Ollama, poi gli richiede se risponde: appena
  /// installato, i pulsanti d'installazione lasciano il posto ad «Aggiorna
  /// Ollama».
  ///
  /// Non mentre si scarica un modello: l'installazione riavvia il demone,
  /// e il pull si fermerebbe a metà. Lo dice, e non parte.
  Future<void> install(LocalAiInstallMethod method) async {
    if (state.installing) return;
    final running = ref.read(modelDownloadsProvider).running;
    if (running != null) {
      state = state.copyWith(
        log: _t.ojBusy(running.label),
        lastJob: OllamaJob.install,
      );
      return;
    }
    state = state.copyWith(
      installing: true,
      log: _t.ojInstalling,
      lastJob: OllamaJob.install,
    );

    LocalAiCommandResult result;
    try {
      result = await ref
          .read(localAiInstallerProvider)
          .installOllama(method: method);
    } catch (e) {
      result = LocalAiCommandResult(exitCode: -1, output: '$e');
    }
    state = state.copyWith(
      installing: false,
      lastJob: OllamaJob.install,
      log: result.output.isEmpty
          ? _t.ojInstalled('${result.exitCode}')
          : result.output,
    );
    ref.invalidate(ollamaReachableProvider);
    // «Installazione di Ollama» reads the engines' probe, and, Ollama down,
    // its unit: both asked again, so a fresh install is seen at once. Only
    // when something reads them, as the engine controller does: in a debug
    // build `ref.invalidate` builds the provider it is given, and a unit
    // nobody shows would run systemctl for nothing.
    for (final read in <ProviderBase<Object?>>[
      ollamaUnitProvider,
      enginesLiveProvider,
    ]) {
      if (ref.exists(read)) ref.invalidate(read);
    }
    // An update changes what a reader may need («Serve Ollama 0.12.7»).
    ref.invalidate(ollamaVersionProvider);
  }
}

final ollamaJobsProvider = NotifierProvider<OllamaJobs, OllamaJobsState>(
  OllamaJobs.new,
);
