/// The models already on this machine that Heretic could work on, as the
/// card lists them (2026-12-19, «caricargli i modelli scaricati già in
/// locale»): the Hugging Face cache, the app's model folders and Heretic's
/// own saved models.
///
/// Pure Dart: what a folder is worth to Heretic and how it fits the GPU.
/// Reading the disk is `io/heretic_model_scan.dart`.
library;

import 'dart:convert';

import 'package:path/path.dart' as p;

import 'heretic_job.dart';

/// Where a model on this machine came from.
enum HereticModelSource {
  /// The Hugging Face cache (`~/.cache/huggingface/hub`): Heretic is given
  /// the repository id and reads it from there.
  hfCache,

  /// A folder of the app's model folders (`~/ai/models`, …) or one the
  /// person chose.
  folder,

  /// A model Heretic saved earlier (`~/ai/heretic/models`).
  heretic,
}

/// What a folder is to Heretic.
enum HereticModelVerdict {
  /// A transformers text model in safetensors: Heretic can work on it.
  usable,

  /// GGUF files only: llama.cpp and Ollama read them, Heretic does not.
  gguf,

  /// Weights of something that is not a text model (an image or audio
  /// model, an embedder).
  notText,

  /// A `config.json` without safetensors weights (`.bin` only, or the
  /// download is not finished).
  noSafetensors,
}

/// How a model fits the GPU while Heretic works on it.
enum HereticFit {
  /// In full precision, with room to spare.
  fits,

  /// Only loaded in 4 bits.
  fourBitOnly,

  /// Not even in 4 bits.
  tooBig,

  /// The GPU is unknown: the card does not guess.
  unknown,
}

/// A model found on this machine.
class HereticLocalModel {
  const HereticLocalModel({
    required this.name,
    required this.path,
    required this.source,
    required this.verdict,
    this.ref,
    this.bytes = 0,
    this.architecture,
    this.dtype,
  });

  /// «Qwen/Qwen3-8B» for the cache, the folder's name otherwise.
  final String name;

  /// The folder of its files (for the cache, the snapshot).
  final String path;
  final HereticModelSource source;
  final HereticModelVerdict verdict;

  /// What Heretic is given; null when it is not [usable].
  final HereticModelRef? ref;

  /// The size of its weights on disk.
  final int bytes;

  /// «Qwen3ForCausalLM».
  final String? architecture;

  /// «bfloat16», «float32» as `config.json` says it.
  final String? dtype;

  bool get usable => verdict == HereticModelVerdict.usable && ref != null;

  /// The size of its weights in 16 bits, what Heretic loads without 4 bits:
  /// a float32 checkpoint is twice its load.
  int get loadBytes => dtype == 'float32' ? bytes ~/ 2 : bytes;
}

const _gib = 1024 * 1024 * 1024;

/// How [model] fits a GPU of [vramBytes].
///
/// Heretic keeps the model and, for each trial, its modified copy's
/// adapters and the activations of a batch of prompts: measured on the
/// author's numbers, about a fifth more than the weights and a GiB for the
/// runtime. In 4 bits (bitsandbytes NF4) the weights take a bit more than
/// a quarter of their 16-bit size.
HereticFit hereticFitOf(HereticLocalModel model, int? vramBytes) {
  if (vramBytes == null || vramBytes <= 0 || model.bytes <= 0) {
    return HereticFit.unknown;
  }
  final load = model.loadBytes;
  if (hereticNeedBytes(load, fourBit: false) <= vramBytes) {
    return HereticFit.fits;
  }
  if (hereticNeedBytes(load, fourBit: true) <= vramBytes) {
    return HereticFit.fourBitOnly;
  }
  return HereticFit.tooBig;
}

/// The VRAM a search on weights of [loadBytes] (16 bits) asks for.
int hereticNeedBytes(int loadBytes, {required bool fourBit}) {
  final weights = fourBit ? (loadBytes * 0.3).round() : loadBytes;
  return (weights * 1.2).round() + _gib;
}

/// The architectures Heretic knows how to change: transformers' causal
/// language models, and the multimodal ones with a language model inside
/// (Gemma 3, Qwen-VL, Mistral 3: «…ForConditionalGeneration»).
bool hereticTextArchitecture(String architecture) =>
    architecture.endsWith('ForCausalLM') ||
    architecture.endsWith('ForConditionalGeneration');

/// What a folder holding [fileNames] (names, not paths), with the text of
/// its `config.json` in [configText] (null when it has none), is to
/// Heretic, and its architecture and dtype.
({HereticModelVerdict verdict, String? architecture, String? dtype})
hereticVerdictOf({
  required String? configText,
  required Iterable<String> fileNames,
}) {
  final names = fileNames.toList();
  final safetensors = names.any((n) => n.endsWith('.safetensors'));
  final gguf = names.any((n) => n.toLowerCase().endsWith('.gguf'));
  if (configText == null) {
    return (
      verdict: gguf
          ? HereticModelVerdict.gguf
          : HereticModelVerdict.noSafetensors,
      architecture: null,
      dtype: null,
    );
  }
  String? architecture;
  String? dtype;
  try {
    final json = jsonDecode(configText);
    if (json is Map) {
      final archs = json['architectures'];
      if (archs is List && archs.isNotEmpty && archs.first is String) {
        architecture = archs.first as String;
      }
      final d = json['torch_dtype'] ?? json['dtype'];
      if (d is String) dtype = d;
      final text = json['text_config'];
      if (dtype == null && text is Map) {
        final td = text['torch_dtype'] ?? text['dtype'];
        if (td is String) dtype = td;
      }
    }
  } on FormatException {
    architecture = null;
  }
  if (architecture == null || !hereticTextArchitecture(architecture)) {
    return (
      verdict: gguf && !safetensors
          ? HereticModelVerdict.gguf
          : HereticModelVerdict.notText,
      architecture: architecture,
      dtype: dtype,
    );
  }
  if (!safetensors) {
    return (
      verdict: gguf
          ? HereticModelVerdict.gguf
          : HereticModelVerdict.noSafetensors,
      architecture: architecture,
      dtype: dtype,
    );
  }
  return (
    verdict: HereticModelVerdict.usable,
    architecture: architecture,
    dtype: dtype,
  );
}

/// The Hugging Face id of a cache folder `models--owner--name`, or null
/// when the folder is not a model of the cache. Hugging Face ids never hold
/// `--`, so the first one splits owner and name.
String? hfIdOfCacheFolder(String folderName) {
  const prefix = 'models--';
  if (!folderName.startsWith(prefix)) return null;
  final rest = folderName.substring(prefix.length);
  final cut = rest.indexOf('--');
  if (cut <= 0 || cut + 2 >= rest.length) return null;
  final id = '${rest.substring(0, cut)}/${rest.substring(cut + 2)}';
  return HereticModelRef.parse(id)?.id;
}

/// The models in the order the card lists them: usable first, by name;
/// within a name the cache before a folder (the same model twice).
List<HereticLocalModel> sortHereticModels(Iterable<HereticLocalModel> all) {
  final list = all.toList();
  int rank(HereticLocalModel m) => m.usable ? 0 : 1;
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    final n = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (n != 0) return n;
    return a.source.index.compareTo(b.source.index);
  });
  return list;
}

/// A short name for a model's folder path: its last two parts.
String hereticShortPath(String path) {
  final parts = p.split(path);
  if (parts.length <= 2) return path;
  return p.joinAll(parts.sublist(parts.length - 2));
}

/// The size of a model's weights as the card writes it: «15,3 GB».
String hereticGb(int bytes) {
  final gb = bytes / 1e9;
  final text = gb >= 100 ? gb.toStringAsFixed(0) : gb.toStringAsFixed(1);
  return '${text.replaceAll('.', ',')} GB';
}

/// What a search can start with, and what stops it: the checklist the card
/// shows above «Avvia la ricerca».
enum HereticBlocker { noModel, modelTooBig, badTrials, gpuBusy, otherRun }

/// The blockers of a search, in the order the card lists them; empty when
/// it can start.
List<HereticBlocker> hereticBlockers({
  required bool hasModel,
  required HereticFit fit,
  required bool fourBit,
  required bool trialsValid,
  required bool gpuHeld,
  required bool otherRun,
}) => [
  if (!hasModel) HereticBlocker.noModel,
  if (hasModel &&
      (fit == HereticFit.tooBig || (fit == HereticFit.fourBitOnly && !fourBit)))
    HereticBlocker.modelTooBig,
  if (!trialsValid) HereticBlocker.badTrials,
  if (gpuHeld) HereticBlocker.gpuBusy,
  if (otherRun) HereticBlocker.otherRun,
];
