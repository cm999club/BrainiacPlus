/// What one curated image model is, needs and weighs: the rows of
/// «Leggere le immagini» and «Creare immagini» (spec
/// 2026-11-20-images-settings, «Modello dei dati»).
///
/// Pure Dart: Settings, the chat and `tool/model_catalog_check.dart` read
/// the same entries. Nothing here touches a file, a process or a socket.
library;

import 'figures.dart';

/// What a model does with images.
enum ImageJob { readImages, makeImages, both }

/// Where a model runs. A projector (the vision part llama.cpp loads beside
/// a GGUF) waits for the user's answer to question 1: no entry uses it yet.
enum ModelRuntime { ollama, llamacppProjector, comfyui }

/// How heavy a model is, in the words of its row.
enum ModelTier {
  light('Leggero'),
  balanced('Equilibrato'),
  best('Massima qualità');

  const ModelTier(this.label);
  final String label;
}

/// What a model is good at, in the words of its row.
enum ModelPurpose {
  general('Uso generale'),
  documents('Documenti e schermate'),
  textToImage('Da testo a immagine'),
  editing('Modifica e riferimenti'),
  textToVideo('Da testo a video');

  const ModelPurpose(this.label);
  final String label;
}

/// The accelerators a model's files can run on.
enum Accel { rocm, cuda, metal, vulkan, cpu }

/// What a licence lets the user do. [unknown]: no source said which licence
/// it is; the app read none, and claims no conditions it never saw.
enum LicenceUse { free, conditional, nonCommercial, unknown }

/// A model's licence, as its row shows it.
class ModelLicence {
  const ModelLicence(
    this.name, {
    this.use = LicenceUse.free,
    this.euExcluded = false,
    this.gated = false,
  });

  /// The licence's own name («Apache-2.0», «FLUX.1 [dev] Non-Commercial
  /// License»): the chip's tooltip.
  final String name;
  final LicenceUse use;

  /// The licence grants nothing to people living in the EU (Llama 3.2
  /// Vision's multimodal rights).
  final bool euExcluded;

  /// The files sit behind a Hugging Face account the app never uses.
  final bool gated;

  /// The chip of the row; none for a plainly free licence.
  String? get chip => switch (use) {
    LicenceUse.nonCommercial => 'non commerciale',
    LicenceUse.conditional => 'licenza con condizioni',
    LicenceUse.unknown => 'licenza non letta',
    LicenceUse.free => null,
  };
}

/// One file of a ComfyUI recipe, pinned to a revision of a Hugging Face
/// repository and checked by its SHA-256.
class ModelFile {
  const ModelFile({
    required this.folder,
    required this.path,
    required this.repo,
    required this.revision,
    required this.repoPath,
    required this.bytes,
    required this.sha256,
    this.sharedKey,
  });

  /// The models folder ComfyUI reads it from (one of [allowedModelFolders]).
  final String folder;

  /// Where the app writes it, relative to [folder], with '/' separators.
  final String path;

  /// «owner/name» on huggingface.co.
  final String repo;

  /// The 40-hex commit the file is read at: never a branch name.
  final String revision;

  /// Its path inside [repo].
  final String repoPath;
  final int bytes;
  final String sha256;

  /// Set on a file more than one recipe uses (`qwen_3_4b`, FLUX's `ae`): the
  /// same key always means the same bytes, downloaded once.
  final String? sharedKey;

  /// The pinned `resolve` address on huggingface.co.
  Uri get url =>
      Uri.https('huggingface.co', '/$repo/resolve/$revision/$repoPath');

  /// The last segment of [path].
  String get fileName => path.split('/').last;
}

/// One model of the curated catalog.
class ModelCatalogEntry {
  const ModelCatalogEntry({
    required this.id,
    required this.title,
    this.maker,
    required this.job,
    required this.runtime,
    required this.tier,
    required this.purpose,
    this.ollamaTag,
    this.files = const [],
    required this.downloadBytes,
    required this.weightsBytes,
    required this.peakVramBytes,
    this.cpuViable = false,
    this.accels = const {
      Accel.rocm,
      Accel.cuda,
      Accel.metal,
      Accel.vulkan,
      Accel.cpu,
    },
    this.minCudaCompute,
    this.minOllama,
    this.minComfy,
    this.comfyNodes = const {},
    required this.licence,
    this.sameWeightsAs,
    this.family,
    this.suggest = true,
    this.vlmEncoder = false,
    required this.sources,
    required this.checkedOn,
  });

  final String id;
  final String title;

  /// A name `modelBrandOf` reads for the row's logo; null where no logo
  /// exists.
  final String? maker;
  final ImageJob job;
  final ModelRuntime runtime;
  final ModelTier tier;
  final ModelPurpose purpose;

  /// The tag Ollama pulls, for an Ollama reader.
  final String? ollamaTag;

  /// A recipe's files; empty for an Ollama reader.
  final List<ModelFile> files;

  /// What a download brings to the disk: the registry's exact layer sum for
  /// a reader, the sum of [files] for a recipe.
  final int downloadBytes;

  /// What the weights take on disk once there.
  final int weightsBytes;

  /// The VRAM it needs at its peak: an estimate until measured.
  final int peakVramBytes;

  /// A reader that still answers, slowly, with part of it on the CPU.
  final bool cpuViable;
  final Set<Accel> accels;

  /// The CUDA compute capability its kernels need (nvfp4: 10.0).
  final double? minCudaCompute;
  final String? minOllama;
  final String? minComfy;

  /// The ComfyUI nodes its workflow loads it with.
  final Set<String> comfyNodes;
  final ModelLicence licence;

  /// The weights of another engine's model (`llamacpp:qwen3.8-27b`): two
  /// copies of the same weights are never offered.
  final String? sameWeightsAs;

  /// The family suggestions keep one of; [id] when null.
  final String? family;

  /// False for a superseded model: shown only once installed.
  final bool suggest;

  /// Its text encoder is a vision-language model (Qwen-Image's Qwen2.5-VL).
  final bool vlmEncoder;

  /// Where its facts come from: https URLs, as strings (a const list cannot
  /// hold a [Uri]).
  final List<String> sources;

  /// The day its sizes, hashes and licence were checked.
  final String checkedOn;

  /// A reader Ollama has that the catalog does not know («llava:13b»),
  /// rated by the same rule from what Ollama says it weighs: the weights
  /// plus 1,5 GiB of context and projector at peak, a CPU reader up to
  /// 12 GiB. Never part of `imageCatalog`; no source, no check date, a
  /// licence nobody read.
  factory ModelCatalogEntry.installedReader(String name, int sizeBytes) {
    final colon = name.indexOf(':');
    final family = colon < 0 ? name : name.substring(0, colon);
    return ModelCatalogEntry(
      id: 'ollama:$name',
      title: name,
      maker: family,
      job: ImageJob.readImages,
      runtime: ModelRuntime.ollama,
      tier: ModelTier.balanced,
      purpose: ModelPurpose.general,
      ollamaTag: name,
      downloadBytes: sizeBytes,
      weightsBytes: sizeBytes,
      peakVramBytes: sizeBytes + (1.5 * gib).round(),
      cpuViable: sizeBytes <= 12 * gib,
      licence: const ModelLicence('sconosciuta'),
      family: family,
      sources: const [],
      checkedOn: '',
    );
  }

  /// A cloud tag: Ollama forwards it to someone else's server.
  bool get isCloud {
    final tag = ollamaTag;
    return tag != null && (tag.contains(':cloud') || tag.contains('-cloud'));
  }

  String get familyKey => family ?? id;
}

/// The ComfyUI folders a recipe file may land in.
const allowedModelFolders = {
  'checkpoints',
  'diffusion_models',
  'unet',
  'text_encoders',
  'clip',
  'vae',
  'loras',
  // Spec 2026-11-23-image-engine-deck §13.3: the other folders ComfyUI
  // reads weights from. Never custom_nodes (code), configs, diffusers or
  // huggingface (whole repositories).
  'upscale_models',
  'latent_upscale_models',
  'controlnet',
  'model_patches',
  'style_models',
  'clip_vision',
  'audio_encoders',
  'vae_approx',
  'embeddings',
  'background_removal',
  'frame_interpolation',
  'detection',
  'optical_flow',
  'geometry_estimation',
};

/// The only file types the app downloads: weights, never code.
const allowedModelExtensions = {'.safetensors', '.gguf'};

/// Whether [text] holds a control character (U+0000 to U+001F, U+007F):
/// never in the name or the folder of a file the app writes. dart:io cuts
/// a path at a NUL, so «x.ckpt\u0000.safetensors» would be written as
/// x.ckpt: the extension checked would not be the one written.
bool hasControlCharacter(String text) =>
    text.codeUnits.any((c) => c < 0x20 || c == 0x7f);

/// Why a file whose name or folder [hasControlCharacter] is never
/// downloaded.
const controlCharacterRefusal =
    'Il nome del file ha un carattere di controllo: non lo scarico';

/// Whether a download may come from (or be redirected to) [host]: exactly
/// huggingface.co, or a name under `.hf.co` (its CDN). Look-alikes such as
/// `hf.co.evil.com`, `evilhf.co` or `cdn-lfs.huggingface.co` are refused.
bool allowedDownloadHost(String host) =>
    host == 'huggingface.co' || host.endsWith('.hf.co');
