import 'model_maker.dart';

/// The GGUF that `~/ai/scripts/qwenctl` loads for the llama.cpp engine,
/// chosen in Settings → Motore and passed to the script as
/// `QWEN_MODEL=<name>`.
///
/// The names are qwenctl's contract (`case "${QWEN_MODEL:-normale}"`): do
/// not rename them. The alias stays `qwen3.8-27b` with either file:
/// llama-server with one model answers to any model name.
///
/// Every spec is a measurement or a fact of the file, with its date:
/// - normale: unsloth's UD-Q4_K_XL (17 559 178 144 bytes), ~26.0 GB
///   (24.2 GiB) of VRAM with the 64k context and the MTP draft; decode
///   52–67 tok/s across the October–November measurements (qwenctl's
///   notes).
/// - abliterated: huihui-ai's Huihui-Qwen3.8-27B-abliterated, UD-Q5_K_XL
///   (20 673 612 704 bytes, SHA-256 a6ff5208…12b6 verified, revision
///   c4b90228), layers 17–52 ablated, MTP layer kept; started on
///   2026-11-20: ready in 18 s, 28.8 GB (26.8 GiB) of VRAM, 47 and 59 tok/s
///   on two short Italian prompts.
/// - turbo: DavidAU's Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-Heretic-
///   Uncensored-NEO-CODER-MAX-MTP, Q6_K with imatrix (24 033 703 456 bytes,
///   SHA-256 ac011aab…23a5 verified, revision 36116c48): tuned and merged in
///   stages, decensored with Heretic, MTP layer at Q8_0, output tensor at
///   BF16. Chosen by the user on 2026-11-20 («proprio questo») and started
///   that evening: ready in 12 s, 33.2 GB (30.9 GiB) of VRAM after three
///   requests (33.1 right after loading; about 1 GB of the card stays
///   free), 34–44 tok/s (33.9 on a short answer, 41.0 on 1488 tokens of
///   code, 43.9 on a tool call). Its refusals are DavidAU's figures, not
///   measured here: 0 in 100 after Heretic, 11 in 100 in the final test.
///   The card held more that evening than in the morning: 2.4 GB with Qwen
///   off, 29.9 GB with abliterated (28.8 in the morning).
/// - qwen4: unsloth's Qwen4-35B-A3B (MoE, 3B active) UD-Q4_K_XL, revision
///   85a51187, two parts (24 719 106 144 + 11 520 258 240 bytes, SHA-256
///   verified); the second is the n-gram «engram» table, which qwenctl keeps
///   in RAM (`-ot per_layer_token_embd=CPU`, +11.5 GB of RAM). Needs
///   llama.cpp ≥ b12969 (architecture `qwen4exp`): qwenctl runs the official
///   b13046 in `~/ai/llama.cpp/current` since 2026-12-08. Its template takes
///   only `reasoning_effort` xhigh|high|low|off (medium is a 500), so qwenctl
///   starts it with `--reasoning-effort low`. Measured 2026-12-08: ready in
///   3 s, 30.1 GB (28.0 GiB) of VRAM after two prompts, 78–84 tok/s with the
///   MTP draft (60–67 without), a tool call answered in 0.47 s.
enum QwenModel {
  normale(
    label: 'Normale',
    ggufFile: 'Qwen3.8-27B-UD-Q4_K_XL.gguf',
    modelName: 'Qwen3.8-27B',
    quantization: 'UD-Q4_K_XL',
    fileSize: '17,6 GB',
    vramBytes: 26000000000,
    context: '64k token',
    speed: '52–67 tok/s',
    speedMeasured: 'ottobre–novembre',
    referenceSpeed: '52–67 tok/s (misurato a ottobre–novembre)',
    referenceTokPerSec: 59.5,
    mtpDraft: '3 token',
    refusals: "sì, come l'originale",
    refusalsBrief: null,
    license: 'Apache-2.0',
    provenance: null,
    credits: [
      (ModelMaker.qwen, 'Qwen3.8-27B · Qwen'),
      (ModelMaker.unsloth, 'quantizzato da unsloth'),
    ],
    badge: null,
    summary: 'Qwen3.8-27B · UD-Q4_K_XL · 24,2 GB VRAM · 52–67 tok/s',
  ),
  abliterated(
    label: 'Abliterated',
    ggufFile: 'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
    modelName: 'Huihui-Qwen3.8-27B-abliterated',
    quantization: 'UD-Q5_K_XL',
    fileSize: '20,7 GB',
    vramBytes: 28800000000,
    context: '64k token',
    speed: '47–59 tok/s',
    speedMeasured: '20 novembre',
    referenceSpeed: '47–59 tok/s (misurato il 20 novembre)',
    referenceTokPerSec: 53,
    mtpDraft: '3 token',
    refusals: 'no, strati 17–52 ablati',
    refusalsBrief: 'senza rifiuti',
    license: 'Apache-2.0',
    provenance: 'revisione c4b90228, SHA-256 verificato',
    credits: [
      (ModelMaker.qwen, 'Qwen3.8-27B'),
      (ModelMaker.huihui, 'abliterato da huihui-ai'),
      (ModelMaker.unsloth, 'base unsloth'),
    ],
    badge: ModelMaker.huihui,
    summary: 'Huihui abliterated · UD-Q5_K_XL · 26,8 GB VRAM · senza rifiuti',
  ),
  turbo(
    label: 'Turbo',
    ggufFile:
        'Qwen3.8-27B-TurboFCFusion-735-882-Here-Uncen-NEO-CODER-MAX-MTP-Q6_K.gguf',
    modelName:
        'Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-Heretic-Uncensored-'
        'NEO-CODER-MAX-MTP',
    quantization: 'Q6_K',
    fileSize: '24,0 GB',
    vramBytes: 33200000000,
    context: '64k token',
    speed: '34–44 tok/s',
    speedMeasured: '20 novembre',
    referenceSpeed: '34–44 tok/s (misurato il 20 novembre)',
    referenceTokPerSec: 39,
    mtpDraft: '3 token',
    refusals: 'pochi, 11 su 100 secondo DavidAU',
    refusalsBrief: 'pochi rifiuti',
    license: 'Apache-2.0',
    provenance: 'revisione 36116c48, SHA-256 verificato',
    credits: [
      (ModelMaker.qwen, 'Qwen3.8-27B'),
      (ModelMaker.davidau, 'messo a punto, fuso e quantizzato da DavidAU'),
    ],
    badge: ModelMaker.davidau,
    summary: 'DavidAU TURBO · Q6_K · 30,9 GB VRAM · pochi rifiuti',
  ),
  qwen4(
    label: 'Qwen4',
    ggufFile: 'Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf',
    modelName: 'Qwen4-35B-A3B',
    quantization: 'UD-Q4_K_XL',
    fileSize: '36,2 GB',
    vramBytes: 30100000000,
    context: '64k token',
    speed: '78–84 tok/s',
    speedMeasured: '8 dicembre',
    referenceSpeed: '78–84 tok/s (misurato il giorno 8 dicembre)',
    referenceTokPerSec: 81,
    mtpDraft: '3 token',
    refusals: "sì, come l'originale",
    refusalsBrief: null,
    license: 'Apache-2.0',
    provenance: 'revisione 85a51187, SHA-256 verificato',
    credits: [
      (ModelMaker.qwen, 'Qwen4-35B-A3B · Qwen'),
      (ModelMaker.unsloth, 'quantizzato da unsloth'),
    ],
    badge: null,
    summary: 'Qwen4-35B-A3B · MoE 3B attivi · 28,0 GB VRAM · 78–84 tok/s',
  );

  const QwenModel({
    required this.label,
    required this.ggufFile,
    required this.modelName,
    required this.quantization,
    required this.fileSize,
    required this.vramBytes,
    required this.context,
    required this.speed,
    required this.speedMeasured,
    required this.referenceSpeed,
    required this.referenceTokPerSec,
    required this.mtpDraft,
    required this.refusals,
    required this.refusalsBrief,
    required this.license,
    required this.provenance,
    required this.credits,
    required this.badge,
    required this.summary,
  });

  /// The name in the menu.
  final String label;

  /// The name in Ollama's list, where [label] alone («Normale») would not
  /// say of what.
  String get listName => switch (this) {
    normale => 'Qwen3.8-27B',
    abliterated => 'Qwen3.8-27B Abliterated',
    turbo => 'Qwen3.8-27B Turbo',
    qwen4 => 'Qwen4-35B-A3B',
  };

  /// The file qwenctl loads, as `/props` names it at the end of
  /// `model_path`.
  final String ggufFile;
  final String modelName;
  final String quantization;
  final String fileSize;

  /// The VRAM in use on the card with this GGUF loaded, with the 64k
  /// context and the MTP draft that qwenctl gives it: `mem_info_vram_used`
  /// of the whole card (34.2 GB), in decimal bytes rounded to 0.1 GB as
  /// measured on 2026-11-20. One number per GGUF: [vram] says it in the
  /// menu, and the room left to Ollama beside Qwen follows it
  /// (`gpuBlockFor`).
  final int vramBytes;

  /// [vramBytes] in the menu's words, in the units the app uses for memory
  /// (the GPU page's meter, Ollama's sizes): GiB written «GB», «~24,2 GB»
  /// for the 26.0 GB measured. One convention, so Settings and the GPU page
  /// give Qwen the same figure (the user's choice, 2026-11-20).
  String get vram =>
      '~${(vramBytes / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',')} GB';

  final String context;
  final String speed;

  /// When [speed] was measured.
  final String speedMeasured;

  /// [speed] said as a measurement, with its date: the speed row of Qwen's
  /// tile while no live average is there. Hand-written for its Italian
  /// («a ottobre–novembre», «il 20 novembre»); a test keeps it on [speed]
  /// and [speedMeasured].
  final String referenceSpeed;

  /// The middle of [speed], tokens per second: the GPU-time estimate of the
  /// model parameters while no live average is there.
  final double referenceTokPerSec;
  final String mtpDraft;

  /// Whether it refuses what its original refuses: only when
  /// [refusalsBrief] has nothing to say.
  bool get refuses => refusalsBrief == null;

  /// The «Rifiuti» row of the menu.
  final String refusals;

  /// [refusals] in two words, for the sentences that name the GGUF (the
  /// pinned note: «Caricato: … (turbo, pochi rifiuti)») and the end of
  /// [summary]; null when it refuses as its original does.
  final String? refusalsBrief;
  final String license;

  /// Where the file comes from, when it was checked; null otherwise.
  final String? provenance;

  /// Who made what, in the order the menu shows them.
  final List<(ModelMaker, String)> credits;

  /// The maker of the variant, drawn on the corner of the Qwen logo.
  final ModelMaker? badge;

  /// One line of specs, under the name in the closed menu.
  final String summary;

  /// Lenient parse for persisted settings: unknown or null = [normale].
  static QwenModel parse(String? name) =>
      values.firstWhere((m) => m.name == name, orElse: () => normale);

  /// The entry whose [ggufFile] ends [path] (`/props` → `model_path`); null
  /// for no path or a GGUF outside the list (started from a terminal).
  static QwenModel? fromModelPath(String? path) {
    if (path == null || path.isEmpty) return null;
    final file = path.split('/').last;
    for (final m in values) {
      if (m.ggufFile == file) return m;
    }
    return null;
  }
}
