import 'hardware_detection_service.dart';
import 'local_ai_presets.dart';

/// Model recommendation rating
enum ModelRecommendationRating {
  optimal, // Perfectly fits hardware
  good, // Works well
  acceptable, // Will work but slower
  minimal, // Barely fits
  unsuitable, // Not recommended
}

/// Available Ollama models with metadata
class OllamaModelInfo {
  final String name;
  final String displayName;
  final String description;
  final double? sizeGB;
  final int? vramRequiredMB;
  final List<String> tags;
  final ModelRecommendationRating rating;
  final String reason;
  final bool isQuantized;
  final String quantization; // q4, q5, fp16, etc.

  /// Which backends serve this model. `null` means every backend (the
  /// default for all pre-existing entries — this field is additive and
  /// opt-in, see docs/superpowers/specs/2026-07-24-settings-ai-models-design.md).
  final Set<LocalAiBackend>? backends;

  OllamaModelInfo({
    required this.name,
    required this.displayName,
    required this.description,
    this.sizeGB,
    this.vramRequiredMB,
    required this.tags,
    required this.rating,
    required this.reason,
    this.isQuantized = false,
    this.quantization = '',
    this.backends,
  });

  /// Whether this model is served by [backend]. `backends == null` means
  /// "available for every backend" (the default for the whole pre-existing
  /// catalog) — except llama.cpp, which serves exactly the one GGUF qwenctl
  /// loaded, so only entries naming it explicitly belong to it.
  bool availableFor(LocalAiBackend backend) => backends == null
      ? backend != LocalAiBackend.llamacpp
      : backends!.contains(backend);

  /// L'etichetta del voto. Parole, non emoji: il colore del badge dice
  /// già il tono, la parola dice il fatto.
  String get ratingIcon {
    switch (rating) {
      case ModelRecommendationRating.optimal:
        return 'Ideale';
      case ModelRecommendationRating.good:
        return 'Buono';
      case ModelRecommendationRating.acceptable:
        return 'Accettabile';
      case ModelRecommendationRating.minimal:
        return 'Al limite';
      case ModelRecommendationRating.unsuitable:
        return 'Sconsigliato';
    }
  }

  /// Get color representation
  String get ratingColor {
    switch (rating) {
      case ModelRecommendationRating.optimal:
        return '#10B981'; // Green
      case ModelRecommendationRating.good:
        return '#3B82F6'; // Blue
      case ModelRecommendationRating.acceptable:
        return '#F59E0B'; // Amber
      case ModelRecommendationRating.minimal:
        return '#EF4444'; // Red
      case ModelRecommendationRating.unsuitable:
        return '#6B7280'; // Gray
    }
  }

  @override
  String toString() => '$displayName ($name) - $vramRequiredMB MB - $sizeGB GB';
}

/// Service for suggesting optimal models based on hardware
class ModelSuggestionsService {
  static final _instance = ModelSuggestionsService._();
  final HardwareDetectionService _hardwareService = HardwareDetectionService();

  factory ModelSuggestionsService() {
    return _instance;
  }

  ModelSuggestionsService._();

  /// Known Ollama models with metadata
  static final _modelDatabase = <OllamaModelInfo>[
    // Minuscoli: sotto 1 GB di pesi, circa 1 GB di memoria
    OllamaModelInfo(
      name: 'tinyllama:latest',
      displayName: 'TinyLLaMA',
      description: 'Leggerissimo, per macchine con poca memoria',
      sizeGB: 0.64,
      vramRequiredMB: 1024,
      tags: ['tiny', 'lightweight', 'fast'],
      rating: ModelRecommendationRating.optimal,
      reason: 'Per macchine con poche risorse',
      isQuantized: true,
      quantization: 'q4',
    ),
    // Piccoli: 2-5 GB (Mistral 7B pesa 4,4 GB, non i 2,7 di prima)
    OllamaModelInfo(
      name: 'mistral:latest',
      displayName: 'Mistral 7B',
      description: 'Equilibrio fra velocità e qualità',
      sizeGB: 4.4,
      vramRequiredMB: 5120,
      tags: ['small', 'balanced', 'popular'],
      rating: ModelRecommendationRating.good,
      reason: 'Buon equilibrio fra velocità e qualità',
      isQuantized: true,
      quantization: 'q4',
    ),
    OllamaModelInfo(
      name: 'neural-chat:latest',
      displayName: 'Neural Chat',
      description: 'Pensato per la conversazione',
      sizeGB: 4.1,
      vramRequiredMB: 5120,
      tags: ['chat', 'conversation', 'small'],
      rating: ModelRecommendationRating.good,
      reason: 'Adatto alla chat',
      isQuantized: true,
      quantization: 'q4',
    ),
    OllamaModelInfo(
      name: 'orca-mini:latest',
      displayName: 'Orca Mini',
      description: 'Piccolo, addestrato a seguire istruzioni',
      sizeGB: 2.0,
      vramRequiredMB: 2560,
      tags: ['small', 'instruction', 'lightweight'],
      rating: ModelRecommendationRating.good,
      reason: 'Leggero, segue istruzioni',
      isQuantized: true,
      quantization: 'q4',
    ),
    // Medium models (3-8GB)
    OllamaModelInfo(
      name: 'llama3.1:8b',
      displayName: 'Llama 3.1 8B',
      description: 'Llama 3.1, buona qualità',
      sizeGB: 4.9,
      vramRequiredMB: 5632,
      tags: ['medium', 'llama', 'popular'],
      rating: ModelRecommendationRating.good,
      reason: 'Solido, per uso generale',
      isQuantized: true,
      quantization: 'q4',
    ),
    OllamaModelInfo(
      name: 'llama2:latest',
      displayName: 'Llama 2 7B',
      description: 'La generazione Llama precedente',
      sizeGB: 3.8,
      vramRequiredMB: 4608,
      tags: ['medium', 'llama', 'stable'],
      rating: ModelRecommendationRating.good,
      reason: 'Stabile e affidabile',
      isQuantized: true,
      quantization: 'q4',
    ),
    OllamaModelInfo(
      name: 'zephyr:latest',
      displayName: 'Zephyr 7B',
      description: 'Mistral addestrato a seguire istruzioni',
      sizeGB: 4.1,
      vramRequiredMB: 5120,
      tags: ['medium', 'instruction', 'chat'],
      rating: ModelRecommendationRating.good,
      reason: 'Segue bene le istruzioni',
      isQuantized: true,
      quantization: 'q4',
    ),
    // Grandi: 40-75 GB, oltre una GPU da 32 (prima si dicevano da 16-24)
    OllamaModelInfo(
      name: 'llama3.1:70b',
      displayName: 'Llama 3.1 70B',
      description: 'Grande e capace',
      sizeGB: 42.5,
      vramRequiredMB: 44032,
      tags: ['large', 'powerful', 'llama'],
      rating: ModelRecommendationRating.acceptable,
      reason: 'Chiede circa 43 GB: oltre una GPU da 32',
      isQuantized: true,
      quantization: 'q4',
    ),
    OllamaModelInfo(
      name: 'mistral-large:latest',
      displayName: 'Mistral Large 2 (123B)',
      description: 'Molto capace, molto pesante',
      sizeGB: 73.2,
      vramRequiredMB: 71680,
      tags: ['large', 'powerful', 'mistral'],
      rating: ModelRecommendationRating.acceptable,
      reason: 'Chiede circa 70 GB: gira in gran parte sulla CPU',
      isQuantized: true,
      quantization: 'q4',
    ),
    // Very large (15GB+)
    OllamaModelInfo(
      name: 'llama3.1:405b',
      displayName: 'Llama 3.1 405B',
      description: 'Enorme: fuori portata per una workstation',
      sizeGB: 243,
      vramRequiredMB: 235520,
      tags: ['xlarge', 'research', 'powerful'],
      rating: ModelRecommendationRating.minimal,
      reason: 'Chiede circa 230 GB: oltre ogni workstation',
      isQuantized: true,
      quantization: 'q4_K_M',
    ),
    // Specialized models
    OllamaModelInfo(
      name: 'codegemma:latest',
      displayName: 'CodeGemma',
      description: 'Specializzato nel codice',
      sizeGB: 5.0,
      vramRequiredMB: 5632,
      tags: ['code', 'specialized', 'programming'],
      rating: ModelRecommendationRating.good,
      reason: 'Per lavori sul codice',
      isQuantized: true,
      quantization: 'q4',
    ),
    OllamaModelInfo(
      name: 'deepseek-coder:latest',
      displayName: 'DeepSeek Coder',
      description: 'Modello per il codice',
      sizeGB: 0.8,
      vramRequiredMB: 1536,
      tags: ['code', 'specialized', 'advanced'],
      rating: ModelRecommendationRating.good,
      reason: 'Scrive e analizza codice',
      isQuantized: true,
      quantization: 'q4',
    ),
    // Codice, 13-14B: quantizzati a 4 bit come il resto della libreria
    // Ollama, non fp16 (prima l'etichetta diceva fp16 su pesi da 4 bit).
    OllamaModelInfo(
      name: 'qwen2.5-coder:14b',
      displayName: 'Qwen 2.5 Coder 14B',
      description: 'Modello per il codice di Alibaba, molto capace',
      sizeGB: 9.0,
      vramRequiredMB: 10240,
      tags: ['code', 'specialized', 'large'],
      rating: ModelRecommendationRating.optimal,
      reason: 'Fra i migliori per il codice in locale',
      isQuantized: true,
      quantization: 'q4_K_M',
    ),
    OllamaModelInfo(
      name: 'codellama:13b',
      displayName: 'Code Llama 13B',
      description: 'Code Llama 13B di Meta, per il codice',
      sizeGB: 7.4,
      vramRequiredMB: 8192,
      tags: ['code', 'specialized', 'large'],
      rating: ModelRecommendationRating.good,
      reason: 'Codice solido, più contesto del 7B',
      isQuantized: true,
      quantization: 'q4_0',
    ),
    // DS4 (DwarfStar) — served by the local DS4 server, not Ollama. DS4's
    // /v1/models reports no size/VRAM field at all (verified live), so these
    // are honest nulls, not a guess — see the design spec's "Decisions".
    OllamaModelInfo(
      name: 'deepseek-v4-flash',
      displayName: 'DeepSeek V4 Flash',
      description:
          'La variante veloce di DeepSeek V4, servita da DS4 (DwarfStar)',
      sizeGB: null,
      vramRequiredMB: null,
      tags: const ['ds4', 'reasoning'],
      rating: ModelRecommendationRating.good,
      reason: 'DS4 non dichiara la dimensione',
      backends: {LocalAiBackend.ds4},
    ),
    OllamaModelInfo(
      name: 'deepseek-v4-pro',
      displayName: 'DeepSeek V4 Pro',
      description:
          'La variante di qualità più alta di DeepSeek V4, servita da DS4',
      sizeGB: null,
      vramRequiredMB: null,
      tags: const ['ds4', 'reasoning'],
      rating: ModelRecommendationRating.good,
      reason: 'DS4 non dichiara la dimensione',
      backends: {LocalAiBackend.ds4},
    ),
    OllamaModelInfo(
      name: 'glm-5.2',
      displayName: 'GLM 5.2',
      description:
          'GLM 5.2 con supporto ROCm (aggiunto in ds4 il 2026-07-24): va '
          'cambiato il GGUF che carica ds4-server',
      sizeGB: null,
      vramRequiredMB: null,
      tags: const ['ds4', 'new'],
      rating: ModelRecommendationRating.good,
      reason:
          'Non ancora caricato: per usarlo cambia il GGUF che serve ds4-server',
      backends: {LocalAiBackend.ds4},
    ),
    // llama.cpp via ~/ai/scripts/qwenctl. Numbers measured on the R9700
    // (2026-10-01): 17.56 GB GGUF, ~26 GB VRAM with a 64K context and MTP,
    // ~67 tok/s decode with MTP-3 (29 without), ~1,100 tok/s prefill,
    // native tool calls.
    OllamaModelInfo(
      name: LocalAiPresets.llamacppModel,
      displayName: 'Qwen3.8 27B',
      description:
          'Programmatore locale veloce su llama.cpp (unsloth UD-Q4_K_XL, '
          'MTP): ~25× più veloce di DS4, vicino a DS4 nei test da agente',
      sizeGB: 17.56,
      vramRequiredMB: 26000,
      tags: const ['llamacpp', 'coding', 'tools'],
      rating: ModelRecommendationRating.optimal,
      reason: 'Misurato su questa R9700: ~67 tok/s; mentre gira DS4 è fermo',
      isQuantized: true,
      quantization: 'UD-Q4_K_XL',
      backends: {LocalAiBackend.llamacpp},
    ),
  ];

  /// Get all available models
  List<OllamaModelInfo> getAllModels() {
    return List.from(_modelDatabase);
  }

  /// I modelli consigliati per questo hardware, dal più capace che ci sta.
  Future<List<OllamaModelInfo>> getRecommendedModels({int limit = 5}) async {
    final hardware = await _hardwareService.getHardwareInfo();
    return byFit(_rateModels(hardware)).take(limit).toList();
  }

  /// Tutto il catalogo, valutato per questo hardware e ordinato allo
  /// stesso modo.
  Future<List<OllamaModelInfo>> getAllModelsRated() async {
    final hardware = await _hardwareService.getHardwareInfo();
    return byFit(_rateModels(hardware));
  }

  /// Prima il voto, poi — a parità di voto — il modello più grande.
  ///
  /// L'ordine era quello del catalogo, che comincia dai più piccoli: su
  /// una macchina da 121 GB con una GPU da 32 il primo consiglio era
  /// TinyLLaMA. Fra i modelli che stanno comodi, il più grande è il più
  /// capace.
  static List<OllamaModelInfo> byFit(List<OllamaModelInfo> rated) =>
      [...rated]..sort((a, b) {
        final byRating = a.rating.index.compareTo(b.rating.index);
        if (byRating != 0) return byRating;
        return (b.vramRequiredMB ?? 0).compareTo(a.vramRequiredMB ?? 0);
      });

  /// GB leggibili, alla italiana: «0,5», «16», «200».
  ///
  /// Pubblico perché la scheda del modello nelle impostazioni stampava i
  /// GB col punto («41.0 GB») mentre i consigli qui sotto usano la virgola.
  static String formatGb(int mb) {
    final gb = mb / 1024;
    return gb >= 10
        ? gb.round().toString()
        : gb.toStringAsFixed(1).replaceAll('.', ',');
  }

  /// Quanto sta comodo un modello che chiede [requiredMB], e perché.
  ///
  /// Con una GPU il metro è la sua memoria: un modello che ci sta tutto
  /// risponde veloce, uno che la supera gira in parte sulla CPU. Prima il
  /// metro era solo la RAM, e su questa macchina ogni modello sotto i
  /// 42 GB risultava «Optimal — Perfect fit for your 84GB available».
  static (ModelRecommendationRating, String) rateFit(
    int requiredMB,
    HardwareInfo hw,
  ) {
    final ram = hw.availableForModel;
    final vram = hw.gpuMemoryMB;
    final hasVram = vram != null && vram > 0;
    // Un margine per il contesto e per il resto di chi usa la scheda.
    final fast = hasVram ? (vram * 0.9).toInt() : ram;

    if (requiredMB > ram * 1.5) {
      return (
        ModelRecommendationRating.unsuitable,
        'Troppo grande: servono ${formatGb(requiredMB)} GB, qui ne restano '
            '${formatGb(ram)}',
      );
    }
    if (requiredMB > ram) {
      return (
        ModelRecommendationRating.minimal,
        'Al limite: supera i ${formatGb(ram)} GB liberi, rischio di swap',
      );
    }
    if (requiredMB > fast) {
      return (
        ModelRecommendationRating.acceptable,
        hw.unifiedMemory
            ? 'Supera la parte di memoria che la GPU può usare '
                  '(${formatGb(vram!)} GB su ${formatGb(hw.totalMemoryMB)} di '
                  'memoria unificata): più lento'
            : 'Supera la VRAM (${formatGb(vram!)} GB): una parte gira sulla '
                  'CPU, più lento',
      );
    }
    if (requiredMB < fast * 0.1) {
      return (
        ModelRecommendationRating.good,
        hasVram
            ? 'Piccolo per questa GPU: veloce, ma ne usa una parte minima'
            : 'Piccolo per questa macchina: veloce, ma lascia capacità '
                  'inutilizzata',
      );
    }
    return (
      ModelRecommendationRating.optimal,
      hw.unifiedMemory && hasVram
          ? 'Sta nella memoria che la GPU può usare (${formatGb(vram)} GB su '
                '${formatGb(hw.totalMemoryMB)} di memoria unificata): risposte '
                'veloci'
          : hasVram
          ? 'Sta tutto nella GPU (${formatGb(vram)} GB di VRAM): risposte veloci'
          : 'Sta comodo nei ${formatGb(ram)} GB disponibili',
    );
  }

  /// Rate models based on hardware
  List<OllamaModelInfo> _rateModels(HardwareInfo hardware) {
    return _modelDatabase.map((model) {
      final requiredMem = model.vramRequiredMB;

      if (requiredMem == null) {
        // Can't hardware-rate what has no reported requirement (e.g. DS4
        // entries) — a neutral, honest "good" beats a fabricated verdict.
        return OllamaModelInfo(
          name: model.name,
          displayName: model.displayName,
          description: model.description,
          sizeGB: model.sizeGB,
          vramRequiredMB: null,
          tags: model.tags,
          rating: ModelRecommendationRating.good,
          reason: 'Questo backend non dichiara quanta memoria serve',
          isQuantized: model.isQuantized,
          quantization: model.quantization,
          backends: model.backends,
        );
      }

      final (rating, reason) = rateFit(requiredMem, hardware);

      return OllamaModelInfo(
        name: model.name,
        displayName: model.displayName,
        description: model.description,
        sizeGB: model.sizeGB,
        vramRequiredMB: model.vramRequiredMB,
        tags: model.tags,
        rating: rating,
        reason: reason,
        isQuantized: model.isQuantized,
        quantization: model.quantization,
        backends: model.backends,
      );
    }).toList();
  }

  /// Get hardware summary for display
  Future<String> getHardwareSummary() async {
    final hw = await _hardwareService.getHardwareInfo();
    return '${hw.totalMemoryMB ~/ 1024}GB RAM • ${hw.cpuCores} CPU cores • ${hw.osName} ${hw.osVersion}';
  }
}
