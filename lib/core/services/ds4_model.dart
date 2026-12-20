import 'dart:convert';

import 'model_maker.dart';

/// Whether DwarfStar runs a model on ROCm, the backend of this machine
/// (AMD R9700), as upstream says.
enum Ds4Rocm { yes, textStreaming, no, unknown }

/// A model DS4 (DwarfStar, antirez/ds4) can load: one download target of
/// its `download_model.sh`, the GGUF file it writes into `gguf/`, and the
/// id `ds4-server` names it by in `/v1/models`.
///
/// DwarfStar is not a general GGUF runner: it loads only the GGUFs the
/// project produces. The numbers come from upstream's `docs/MODELS.md` and
/// `download_model.sh` at `b3f5018`, read on 2026-11-20. The project
/// follows the best open weights and may drop a model when a better one
/// arrives, so the catalog is a snapshot: a file it does not know still
/// shows, by its name.
class Ds4Model {
  /// The `download_model.sh` target.
  final String target;

  /// The id `ds4-server` gives the loaded model in `/v1/models`.
  final String serverId;

  final String label;
  final String quantization;

  /// The GGUF names this model has had, the current release first.
  final List<String> files;
  final String diskSize;
  final String memory;
  final Ds4Rocm rocm;
  final ModelMaker maker;
  final String summary;

  /// The family DS4 loads it as: the GGUF's `general.architecture`, which
  /// `ds4-server` checks by name. A build that does not carry the name
  /// cannot load the model (the July build in ~/ai/ds4 knows only
  /// DeepSeek V4: review, 2026-11-20).
  final String arch;

  const Ds4Model({
    required this.target,
    required this.serverId,
    required this.label,
    required this.quantization,
    required this.files,
    required this.diskSize,
    required this.memory,
    required this.rocm,
    required this.maker,
    required this.summary,
    required this.arch,
  });

  /// DeepSeek V4's family, the one every build loads: DS4 falls back to it
  /// for any architecture it does not name.
  static const defaultArch = 'deepseek4';

  /// Whether a build that loads [archs] loads this model; with [archs]
  /// unknown (null), nothing is ruled out.
  bool loadsWith(Set<String>? archs) =>
      archs == null || arch == defaultArch || archs.contains(arch);

  /// The families of the catalog a DS4 binary can load: the ones it names,
  /// as a string of their own or as the prefix of their GGUF keys
  /// (`glm-dsa.block_count`), and DeepSeek V4 always.
  static Set<String> loadableArchs(List<int> binary) {
    final text = latin1.decode(binary);
    return {
      for (final m in catalog)
        if (m.arch == defaultArch ||
            text.contains('${m.arch}\u0000') ||
            text.contains('${m.arch}.'))
          m.arch,
    };
  }

  /// The command that downloads it, from the DS4 folder.
  String get command => './download_model.sh $target';

  /// What ROCm does with it, in a few words.
  String get rocmLabel => switch (rocm) {
    Ds4Rocm.yes => 'gira su ROCm',
    Ds4Rocm.textStreaming => 'su ROCm solo testo, con SSD streaming',
    Ds4Rocm.no => 'non gira su ROCm (solo Metal e CUDA)',
    Ds4Rocm.unknown => 'ROCm: upstream non lo dice',
  };

  /// The same in a row headed «ROCm», which says the word once: the PNG
  /// review (2026-11-20) read «ROCm gira su ROCm».
  String get rocmShort => switch (rocm) {
    Ds4Rocm.yes => 'sì',
    Ds4Rocm.textStreaming => 'solo testo, con SSD streaming',
    Ds4Rocm.no => 'no (solo Metal e CUDA)',
    Ds4Rocm.unknown => 'upstream non lo dice',
  };

  /// The default: the model `ds4flash.gguf` points to on this machine.
  static const flashQ2 = Ds4Model(
    target: 'ds4f-q2',
    serverId: 'deepseek-v4-flash',
    label: 'DeepSeek V4 Flash',
    quantization: 'Q2 (IQ2_XXS + Q2_K, imatrix)',
    files: [
      'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-'
          'imatrix-0731.gguf',
      // The release before Flash 0731, still on this machine.
      'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-'
          'imatrix.gguf',
    ],
    diskSize: '81 GiB',
    memory: '96–128 GB, o SSD streaming',
    rocm: Ds4Rocm.yes,
    maker: ModelMaker.deepseek,
    summary:
        'Il modello di partenza di DwarfStar; qui gira con lo SSD '
        'streaming.',
    arch: defaultArch,
  );

  static const catalog = <Ds4Model>[
    flashQ2,
    Ds4Model(
      target: 'ds41f-q2',
      serverId: 'deepseek-v4.1-flash',
      label: 'DeepSeek V4.1 Flash',
      quantization: 'Q2 (IQ2_XXS + Q2_K, imatrix)',
      files: ['DeepSeek-V4.1-Flash-1017-IQ2_XXS-Q2_K-imatrix.gguf'],
      diskSize: '341 GiB',
      memory: '128 GB con SSD streaming (189 GiB di tabelle lette dal disco)',
      rocm: Ds4Rocm.textStreaming,
      maker: ModelMaker.deepseek,
      summary: 'La versione 1017 di Flash, con la visione su Metal.',
      arch: 'deepseek41',
    ),
    Ds4Model(
      target: 'pro-q2-imatrix',
      serverId: 'deepseek-v4-pro',
      label: 'DeepSeek V4 PRO',
      quantization: 'Q2 (IQ2_XXS + Q2_K, imatrix)',
      files: [
        'DeepSeek-V4-Pro-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-Instruct-'
            'imatrix-0813.gguf',
      ],
      diskSize: '430 GB',
      memory: '512 GB, o SSD streaming',
      rocm: Ds4Rocm.unknown,
      maker: ModelMaker.deepseek,
      summary: 'Il DeepSeek grande, pensato per 512 GB di memoria.',
      arch: defaultArch,
    ),
    Ds4Model(
      target: 'glm53-q2',
      serverId: 'glm-5.3-flash',
      label: 'GLM 5.3 Flash',
      quantization: 'Q2 (IQ2_XXS + Q2_K, imatrix)',
      files: ['GLM-5.3-Flash-Q2.gguf'],
      diskSize: '90 GiB',
      memory: '128 GB',
      rocm: Ds4Rocm.yes,
      maker: ModelMaker.zai,
      summary: 'Il GLM Flash di Z.ai, con la bozza MTP incorporata.',
      arch: 'glm5-next',
    ),
    Ds4Model(
      target: 'glm-antirez-q2',
      serverId: 'glm-5.2',
      label: 'GLM 5.2',
      quantization: 'Q2_K (esperti Q2_K)',
      files: ['GLM-5.2-UD-Q2_K_RoutedQ2K.gguf'],
      diskSize: '262 GB',
      memory: '256 GB, o SSD streaming',
      rocm: Ds4Rocm.yes,
      maker: ModelMaker.zai,
      summary: 'Il GLM grande di Z.ai, quantizzato da antirez.',
      arch: 'glm-dsa',
    ),
    Ds4Model(
      target: 'qwen38-q2',
      serverId: 'qwen3.8-flash-next',
      label: 'Qwen3.8 Flash Next',
      quantization: 'Q2 (IQ2_XXS + Q2_K)',
      files: ['Qwen3.8-Flash-Next-Q2.gguf'],
      diskSize: '137 GiB',
      memory: '64 GB (95 GiB di n-gram letti dal disco)',
      rocm: Ds4Rocm.no,
      maker: ModelMaker.qwen,
      summary: 'Il Qwen Flash Next, per i Mac da 64 GB.',
      arch: 'qwen4exp',
    ),
  ];

  /// The model a GGUF file is, from its name (a path is fine; case does
  /// not matter); null for a file the catalog does not know.
  static Ds4Model? fromFile(String? fileName) {
    if (fileName == null) return null;
    final base = fileName.trim().split('/').last.toLowerCase();
    if (base.isEmpty) return null;
    for (final m in catalog) {
      if (m.files.any((f) => f.toLowerCase() == base)) return m;
    }
    return null;
  }

  /// The model `ds4-server` names [id] in `/v1/models`.
  static Ds4Model? fromServerId(String? id) {
    if (id == null) return null;
    for (final m in catalog) {
      if (m.serverId == id.trim()) return m;
    }
    return null;
  }
}
