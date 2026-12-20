import 'inference_telemetry_service.dart';
import 'local_ai_presets.dart';
import 'qwen_model.dart';

/// What each local engine is, in the user's words: what serves the model,
/// where the model lives, how it computes, how fast it goes, what starting
/// it costs and how much of the GPU it takes.
///
/// The settings showed four segments with a one-line tooltip each, and on
/// 2026-10-12 the user asked whether Qwen and Ollama differ in architecture
/// and whether Qwen reads experts from the SSD. These are the answers, kept
/// next to each other so they can be compared. Measured on this machine
/// (R9700, 32 GB) — see
/// docs/superpowers/specs/2026-10-12-ai-engines-routing-design.md.
class EngineProfile {
  final LocalAiBackend backend;

  /// The server, and who starts it.
  final String server;

  /// The model the engine always serves, or null when the user picks it.
  final String? fixedModel;

  /// Where the weights live while it answers.
  final String home;

  /// How it computes, in one line.
  final String architecture;

  /// The last measured speed, said as a measurement; null when there is
  /// none to give, and for Qwen, whose measurement is its GGUF's
  /// (`QwenModel.referenceSpeed`): [speedLine] says it.
  final String? referenceSpeed;

  /// The same measurement as a number, tokens per second, for the GPU-time
  /// estimate of the model parameters: DS4 2,4. Null for Qwen, whose number
  /// is its GGUF's (`QwenModel.referenceTokPerSec`, read by [tokPerSec]),
  /// and where nothing was measured — Ollama has no `/metrics`, a custom
  /// server is unknown — and the estimate then shows tokens only.
  final double? referenceTokPerSec;

  /// What starting it costs.
  final String startCost;

  /// How much of the GPU it takes; null for Qwen, whose share is the one of
  /// its GGUF: [gpuLine] says it.
  final String? gpu;

  /// The paragraph shown under the picker for the engine in use.
  final String explanation;

  /// Started and stopped from the app (ds4ctl, qwenctl).
  final bool startable;

  /// The context window the start script gives the server (D13 of the
  /// live-telemetry design): `qwenctl -c 65536`, `ds4-server.sh --ctx
  /// 100000`. Null where it depends on the model or the VRAM (Ollama) or
  /// on a server we do not start (custom). The card reads it only when
  /// `/slots` and `/props` do not answer.
  final int? serverContextTokens;

  const EngineProfile._({
    required this.backend,
    required this.server,
    required this.fixedModel,
    required this.home,
    required this.architecture,
    required this.referenceSpeed,
    this.referenceTokPerSec,
    required this.startCost,
    required this.gpu,
    required this.explanation,
    this.startable = false,
    this.serverContextTokens,
  });

  static EngineProfile of(LocalAiBackend backend) => switch (backend) {
    LocalAiBackend.ollama => _ollama,
    LocalAiBackend.ds4 => _ds4,
    LocalAiBackend.llamacpp => _qwen,
    LocalAiBackend.custom => _custom,
  };

  static const _ollama = EngineProfile._(
    backend: LocalAiBackend.ollama,
    server: 'Il servizio Ollama: tiene i modelli e li carica quando servono',
    fixedModel: null,
    home: 'In VRAM quando serve, poi la libera',
    architecture: 'Motore llama.cpp (ggml), come Qwen',
    referenceSpeed: null,
    // Not «sempre acceso»: the deck stops and starts its service, and the
    // card shows this line beside «Spento» and «Avvia Ollama» too. True
    // whatever the unit: the service is up in seconds, the model loads at
    // the first message.
    startCost: 'Pochi secondi; carica il modello al primo messaggio',
    gpu: 'Quanto il modello (un 32B: ~20 GB)',
    explanation:
        'Ollama non è un modello: è un gestore. Tiene i modelli GGUF che '
        'hai scaricato, carica nella GPU quello scelto al primo messaggio e '
        'lo toglie dopo qualche minuto di inattività. Calcola con lo stesso '
        'motore di Qwen (llama.cpp/ggml): fra i due cambiano chi gestisce '
        'il modello e quale modello, non il modo di calcolare.',
  );

  static const _ds4 = EngineProfile._(
    backend: LocalAiBackend.ds4,
    server: 'ds4-server, avviato da ds4ctl',
    fixedModel: LocalAiPresets.ds4Model,
    home: 'Esperti letti dall\'SSD a richiesta',
    architecture: 'Mixture-of-Experts, enorme',
    referenceSpeed: '~2,4 tok/s (misurato con DeepSeek V4 Flash)',
    referenceTokPerSec: 2.4,
    startCost: 'Fino a 3 minuti',
    gpu: 'Quasi tutta: non convive con Qwen',
    explanation:
        'DwarfStar (DS4) fa girare pochi modelli grandi, scelti dal menu '
        'della sua card: DeepSeek V4 con ogni build, i GLM di Z.ai con una '
        'build recente (il menu dice cosa carica quella installata), '
        'Qwen3.8 Flash Next solo su Metal e CUDA. Sono Mixture-of-Experts: '
        'fatti di tanti '
        '«esperti», per ogni token ne lavorano solo alcuni. Non entrano nei '
        '32 GB della GPU, quindi ds4-server ne tiene in VRAM una cache di '
        '22 GB e legge gli altri esperti dall\'SSD quando servono. Per '
        'questo è il più capace dei tre e il più lento.',
    startable: true,
    serverContextTokens: 100000,
  );

  static const _qwen = EngineProfile._(
    backend: LocalAiBackend.llamacpp,
    server: 'llama-server (llama.cpp), avviato da qwenctl',
    fixedModel: LocalAiPresets.llamacppModel,
    home: 'Tutto in VRAM, niente SSD',
    architecture: 'Densa da 27B, con bozza MTP',
    referenceSpeed: null,
    startCost: 'Circa un minuto',
    gpu: null,
    explanation:
        'Qwen3.8 27B è un modello denso: ogni token passa per tutti i 27 '
        'miliardi di parametri, e tutti i pesi stanno nella VRAM insieme a '
        '64k di contesto: non legge esperti dall\'SSD, quello lo fa DS4. '
        'Va veloce grazie alla decodifica speculativa MTP: uno strato in '
        'più propone tre token alla volta e il modello li verifica, '
        'tenendone circa sei su dieci.',
    startable: true,
    serverContextTokens: 65536,
  );

  static const _custom = EngineProfile._(
    backend: LocalAiBackend.custom,
    server: 'Un server compatibile con OpenAI, all\'indirizzo che scrivi',
    fixedModel: null,
    home: 'Sul server che indichi',
    architecture: 'Dipende dal server',
    referenceSpeed: null,
    startCost: 'Lo gestisci tu',
    gpu: 'Dipende dal server',
    explanation:
        'Per un server che BrainiacPlus non conosce: basta che parli l\'API '
        'di OpenAI. Non ha riserva: hai chiesto quel server, e se non '
        'risponde la chat lo dice invece di passare altrove.',
  );

  /// How much of the GPU [backend] takes, for its tile. Qwen's is the VRAM
  /// of [qwenModel] — the GGUF it holds, or loads at its next start — with
  /// the 64k context that qwenctl gives it: «~24,5 GB su 32» was the normal
  /// GGUF's, whatever ran.
  static String gpuLine(LocalAiBackend backend, QwenModel qwenModel) =>
      of(backend).gpu ?? '${qwenModel.vram} con 64k di contesto';

  /// The speed to show for [backend]: the average since the server started
  /// from llama.cpp `/metrics` when [qwen] has it, said as «media» — the
  /// source of a number that is not of a live call is in the text (D8,
  /// D17); the «ora X» of before read the per-scrape gauge, which is gone.
  /// Otherwise the measured reference: Qwen's is the one of [qwenModel],
  /// the GGUF it holds or loads at its next start («45–56 tok/s (misurato
  /// il 12/10)» was the normal one's, whatever ran).
  static ({String text, bool live}) speedLine(
    LocalAiBackend backend,
    InferenceTelemetry? qwen, {
    required QwenModel qwenModel,
  }) {
    if (backend == LocalAiBackend.llamacpp && qwen != null) {
      final avg = qwen.averagePredictedTps;
      final prompt = qwen.averagePromptTps;
      if (avg != null) {
        return (
          text:
              'media ${formatRate(avg)} tok/s'
              '${prompt == null ? '' : ' · lettura ${formatRate(prompt)} tok/s'}',
          live: true,
        );
      }
    }
    return (
      text: switch (backend) {
        LocalAiBackend.llamacpp => qwenModel.referenceSpeed,
        LocalAiBackend.ollama => 'Non misurata: Ollama non ha /metrics',
        _ => of(backend).referenceSpeed ?? 'Nessuna misura',
      },
      live: false,
    );
  }

  /// The speed to estimate GPU time with, tokens per second: Qwen's
  /// average since its server started from llama.cpp `/metrics` when
  /// [qwen] has it ([InferenceTelemetry.averagePredictedTps] — the
  /// per-scrape gauge is gone, R10), otherwise the measured reference:
  /// Qwen's is the one of [qwenModel] (`QwenModel.referenceTokPerSec`), the
  /// others' [referenceTokPerSec]. Null for an engine nobody measured.
  static double? tokPerSec(
    LocalAiBackend backend,
    InferenceTelemetry? qwen, {
    required QwenModel qwenModel,
  }) {
    if (backend == LocalAiBackend.llamacpp) {
      return qwen?.averagePredictedTps ?? qwenModel.referenceTokPerSec;
    }
    return of(backend).referenceTokPerSec;
  }

  /// «48» from 10 tok/s up, «2,4» below: the decimal only where it matters
  /// — «1», not «1,0», so no reader's text ever matches `\b0([.,]0)? tok/s`
  /// on a slow but real speed.
  static String formatRate(double rate) => rate >= 10
      ? rate.round().toString()
      : rate
            .toStringAsFixed(1)
            .replaceFirst(RegExp(r'\.0$'), '')
            .replaceAll('.', ',');
}
