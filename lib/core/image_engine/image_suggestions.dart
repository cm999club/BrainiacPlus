/// The suggestions of the image engine (spec 2026-11-23-image-engine-deck,
/// §12 and §15): a row, with the facts of every source that names it; the
/// GGUF versions of unsloth, linked to a pipeline by two proofs; the VRAM
/// a workflow needs; the licence of a Hugging Face id; and the order of
/// «Modelli consigliati».
///
/// Pure Dart, table-tested: the replies of ComfyUI, Hugging Face and
/// Hugging Bay arrive here already read (the provider fetches and merges
/// them), and nothing here touches a file, a process or a socket. The
/// rows say facts only, never «il migliore».
library;

import 'dart:math' as math;

import '../model_catalog/figures.dart';
import '../model_catalog/fit.dart';
import '../model_catalog/machine_profile.dart';
import '../model_catalog/model_catalog_entry.dart';
import 'comfy_templates.dart';
import 'hf_hub.dart';
import 'hugging_bay.dart';
import 'image_functions.dart';
import 'model_types.dart';

/// Where the facts of a suggestion come from (§12.1).
enum SuggestionSource {
  catalog('Catalogo della app'),
  comfy('ComfyUI'),
  huggingFace('Hugging Face'),
  unsloth('unsloth'),
  huggingBay('Hugging Bay');

  const SuggestionSource(this.label);
  final String label;
}

/// What a suggestion lets the user do (§12.2).
enum SuggestionKind {
  /// A recipe of the catalog or a workflow of ComfyUI: its files can be
  /// downloaded.
  pipeline,

  /// A pipeline with unsloth's GGUF file in place of its diffusion model
  /// (§12.3).
  variant,

  /// Only to look at: the facts and «Apri su Hugging Face». The app would
  /// know neither the folder nor the node for its files.
  lookOnly,
}

/// One GGUF file of unsloth for a pipeline's diffusion model.
class GgufVariant {
  const GgufVariant({
    required this.repo,
    required this.path,
    required this.quant,
    required this.bytes,
    required this.baseModel,
  });

  /// «unsloth/Z-Image-Turbo-GGUF».
  final String repo;

  /// Its path inside [repo]: «z-image-turbo-Q6_K.gguf».
  final String path;

  /// One of [quantOrder].
  final String quant;
  final int bytes;

  /// The `base_model` [repo] shares with the original file's repository,
  /// the most specific when several link: «Tongyi-MAI/Z-Image-Turbo».
  final String baseModel;
}

/// One row of «Modelli consigliati».
class ImageSuggestion {
  const ImageSuggestion({
    required this.id,
    required this.kind,
    required this.function,
    required this.title,
    this.maker,
    required this.sources,
    this.template,
    this.recipe,
    this.variant,
    this.otherQuants = const [],
    this.hf,
    this.hb,
    this.downloadBytes,
    required this.peakVramBytes,
    this.estimate = true,
    required this.licence,
    this.date,
    this.isNew = false,
  });

  /// Unique among the suggestions: the id of its entry ([entryOf]) and the
  /// one `readyIds` names ([rankSuggestions]).
  final String id;
  final SuggestionKind kind;
  final ImageFunction function;

  /// Its name, as its source writes it.
  final String title;

  /// A name `modelBrandOf` reads for the row's logo; null where none.
  final String? maker;

  /// Every source that names it: «ComfyUI · Hugging Face · unsloth».
  final Set<SuggestionSource> sources;

  /// The workflow of ComfyUI it is.
  final ComfyTemplate? template;

  /// The recipe of the app's catalog it is.
  final ModelCatalogEntry? recipe;

  /// The quantization of unsloth it brings ([SuggestionKind.variant]), and
  /// the others its menu offers. A pipeline's row carries its GGUF version
  /// here too, offered beside the full model (ruling R32): [kind], not
  /// this field, says which the row is.
  final GgufVariant? variant;
  final List<GgufVariant> otherQuants;

  /// The Hugging Face repository of its files: downloads, likes, gated.
  final HfRepoSummary? hf;

  /// Its row in Hugging Bay: its stars.
  final HbArtifact? hb;

  /// What a download brings to the disk; null when no source says.
  final int? downloadBytes;

  /// The VRAM it needs at its peak.
  final int peakVramBytes;

  /// [peakVramBytes] is an estimate («stima») until a trial measures it.
  final bool estimate;
  final ModelLicence licence;

  /// The day it came out or last changed.
  final DateTime? date;

  /// [date] is fewer than 60 days old ([isNewSince]): «Nuovo: 23 ottobre».
  final bool isNew;

  /// The family a list keeps one of: the first model its workflow names
  /// («Wan2.2»), else its recipe's family, else its id. Compared without
  /// case and punctuation ([normalizedName]), so the catalog's
  /// `z-image-turbo` and ComfyUI's «Z-Image-Turbo» are one family.
  String get familyKey {
    final models = template?.models ?? const <String>[];
    final key = normalizedName(
      models.isNotEmpty ? models.first : recipe?.familyKey ?? id,
    );
    return key.isEmpty ? id : key;
  }
}

/// What the files of a workflow need of VRAM at their peak, as estimated
/// in §15: the biggest text encoder, or the sum of the rest the GPU holds
/// at once (diffusion models, checkpoints, VAE, LoRA, upscalers,
/// ControlNet and guides), whichever is more; plus 1,5 GiB, and 3 GiB
/// more for a video. A file's type is its folder's ([modelTypeOfFolder]):
/// vision and audio encoders and the other folders are not counted.
int templatePeakVram(
  List<({String folder, int bytes})> files, {
  required bool video,
}) {
  var encoder = 0;
  var rest = 0;
  for (final file in files) {
    switch (modelTypeOfFolder(file.folder)) {
      case ModelType.textEncoder:
        encoder = math.max(encoder, file.bytes);
      case ModelType.diffusion ||
          ModelType.checkpoint ||
          ModelType.vae ||
          ModelType.lora ||
          ModelType.upscaler ||
          ModelType.control:
        rest += file.bytes;
      case ModelType.vision || ModelType.audio || ModelType.other || null:
        break;
    }
  }
  return math.max(encoder, rest) + _peakMargin + (video ? _videoMargin : 0);
}

/// 1,5 GiB: what a workflow takes beyond its weights (§15).
const _peakMargin = gib * 3 ~/ 2;

/// A video's frames, 3 GiB more.
const _videoMargin = 3 * gib;

final _notLetterOrDigit = RegExp('[^a-z0-9]');

/// [s] in lowercase, letters and digits only: «Wan2.2-TI2V-5B» is
/// `wan22ti2v5b` (§12.3).
String normalizedName(String s) =>
    s.toLowerCase().replaceAll(_notLetterOrDigit, '');

/// The quantizations a GGUF version may have, biggest first (§12.3).
const quantOrder = ['Q8_0', 'Q6_K', 'Q5_K_M', 'Q4_K_M'];

/// The repositories of [unslothRepos] that hold the GGUF versions of
/// [fileName], a pipeline's diffusion model, by both proofs of §12.3:
/// 1. a `base_model` of the unsloth repository is among
///    [fileRepoBaseModels], those of the repository [fileName] comes from;
/// 2. that base's name, normalized, is in [fileName]'s, normalized and
///    without its extension (`wan22ti2v5b` in `wan22ti2v5bfp16`).
///
/// The most specific first: the longest base name both proofs link
/// (Z-Image-Turbo before Z-Image, whose name is inside it), then the order
/// of [unslothRepos]. A gated or private repository is left out: the app
/// could not download it. Only these need their files (`tree`) read.
List<HfRepoSummary> linkedUnslothRepos({
  required String fileName,
  required List<String> fileRepoBaseModels,
  required List<HfRepoSummary> unslothRepos,
}) => [
  for (final link in _links(fileName, fileRepoBaseModels, unslothRepos))
    link.repo,
];

/// The GGUF versions of unsloth of [fileName] (§12.3): the quantizations
/// of [quantOrder], in that order, among the files ([ggufFiles], by
/// repository id) of the first of [linkedUnslothRepos]. None when no
/// repository is linked, or when its files are not given or hold none of
/// them: a less specific repository is never taken instead, its base
/// being another model.
List<GgufVariant> ggufVariantsFor({
  required String fileName,
  required List<String> fileRepoBaseModels,
  required List<HfRepoSummary> unslothRepos,
  required Map<String, List<HfFileInfo>> ggufFiles,
}) {
  final links = _links(fileName, fileRepoBaseModels, unslothRepos);
  if (links.isEmpty) return const [];
  final (:repo, :base) = links.first;
  final files = ggufFiles[repo.id];
  if (files == null) return const [];
  return [
    for (final quant in quantOrder)
      if (_quantFile(files, quant) case final f?)
        GgufVariant(
          repo: repo.id,
          path: f.path,
          quant: quant,
          bytes: f.bytes,
          baseModel: base,
        ),
  ];
}

/// The one link rule of [linkedUnslothRepos] and [ggufVariantsFor]: every
/// repository both proofs link, with its most specific linked base, the
/// longest base name first, then in the order of [unslothRepos]. A name
/// with no letter or digit links nothing: the empty name is in every
/// file's.
List<({HfRepoSummary repo, String base})> _links(
  String fileName,
  List<String> fileRepoBaseModels,
  List<HfRepoSummary> unslothRepos,
) {
  final file = normalizedName(_stem(fileName));
  final fileBases = {for (final b in fileRepoBaseModels) b.toLowerCase()};
  final links = <({HfRepoSummary repo, String base, int nameLength, int at})>[];
  for (final (at, repo) in unslothRepos.indexed) {
    if (repo.gated || repo.private) continue;
    String? best;
    var longest = 0;
    for (final base in repo.baseModels) {
      final name = normalizedName(base.substring(base.lastIndexOf('/') + 1));
      if (name.length > longest &&
          fileBases.contains(base.toLowerCase()) &&
          file.contains(name)) {
        best = base;
        longest = name.length;
      }
    }
    if (best != null) {
      links.add((repo: repo, base: best, nameLength: longest, at: at));
    }
  }
  links.sort((a, b) {
    final specific = b.nameLength.compareTo(a.nameLength);
    return specific != 0 ? specific : a.at.compareTo(b.at);
  });
  return [for (final l in links) (repo: l.repo, base: l.base)];
}

/// The last segment of [name] without its extension («.safetensors»): the
/// base's name is looked for in the name alone, never across the dot.
String _stem(String name) {
  final base = name.substring(name.lastIndexOf('/') + 1);
  final dot = base.lastIndexOf('.');
  return dot > 0 && _extension.hasMatch(base.substring(dot + 1))
      ? base.substring(0, dot)
      : base;
}

final _extension = RegExp(r'^[A-Za-z]+$');

/// The first of [files] whose name ends with `-<quant>.gguf` (or `_`,
/// `.`): the quantization named whole, so Q6_K_XL is no Q6_K and IQ4_K_M
/// no Q4_K_M.
HfFileInfo? _quantFile(List<HfFileInfo> files, String quant) {
  final tail = '${quant.toLowerCase()}.gguf';
  for (final f in files) {
    final name = f.path.substring(f.path.lastIndexOf('/') + 1).toLowerCase();
    if (name.length <= tail.length || !name.endsWith(tail)) continue;
    final before = name[name.length - tail.length - 1];
    if (before == '-' || before == '_' || before == '.') return f;
  }
  return null;
}

/// The quantization of [options] the row offers first (§12.3): the
/// biggest in [quantOrder] whose need ([needOf]) fits [roomNow], else the
/// biggest that fits a GPU of [vram] at rest ([gpuFitShare], as [fitOf]
/// says «Ci sta a motore fermo»); null when none fits the GPU.
GgufVariant? pickQuant(
  List<GgufVariant> options, {
  required int Function(GgufVariant) needOf,
  required int roomNow,
  required int vram,
}) {
  final biggestFirst = [...options]..sort(_biggestFirst);
  GgufVariant? atRest;
  for (final v in biggestFirst) {
    final need = needOf(v);
    if (need > gpuFitShare * vram) continue;
    if (need <= roomNow) return v;
    atRest ??= v;
  }
  return atRest;
}

int _biggestFirst(GgufVariant a, GgufVariant b) {
  final order = _quantIndex(a.quant).compareTo(_quantIndex(b.quant));
  return order != 0 ? order : b.bytes.compareTo(a.bytes);
}

int _quantIndex(String quant) {
  final i = quantOrder.indexOf(quant);
  return i < 0 ? quantOrder.length : i;
}

/// How known a suggestion is (§12.4): `log10(1 + downloads on Hugging
/// Face) + 0,5·log10(1 + likes) + 0,5·log10(1 + stars on Hugging Bay)
/// + 0,3·log10(1 + the workflow's usage)`. A count below zero is zero.
double popularity({
  int hfDownloads = 0,
  int hfLikes = 0,
  int hbStars = 0,
  int templateUsage = 0,
}) =>
    _log10p(hfDownloads) +
    0.5 * _log10p(hfLikes) +
    0.5 * _log10p(hbStars) +
    0.3 * _log10p(templateUsage);

double _log10p(int n) => math.log(1 + math.max(0, n)) / math.ln10;

double _popularityOf(ImageSuggestion s) => popularity(
  hfDownloads: s.hf?.downloads ?? 0,
  hfLikes: s.hf?.likes ?? 0,
  hbStars: s.hb?.stars ?? 0,
  templateUsage: s.template?.usage ?? 0,
);

/// The licence of a Hugging Face `license:` id, by its row's chip (§21):
/// apache-2.0, mit and bsd are free; cc-by-nc* is «non commerciale»; every
/// other id has conditions: other, unknown, and OpenRAIL in all its names
/// (`openrail++`, `creativeml-openrail-m`…), whose use has limits, as the
/// catalog labels SD 1.5 and SDXL. The app does not judge the use. No id
/// at all is a licence nobody said: [LicenceUse.unknown], «licenza non
/// letta», never «con condizioni». Its name, the chip's tooltip, is the
/// id, or «sconosciuta» without one.
ModelLicence licenceOf(String? hfLicense) {
  final id = hfLicense?.trim() ?? '';
  if (id.isEmpty) {
    return const ModelLicence('sconosciuta', use: LicenceUse.unknown);
  }
  final l = id.toLowerCase();
  if (l == 'apache-2.0' || l == 'mit' || l == 'bsd' || l.startsWith('bsd-')) {
    return ModelLicence(id);
  }
  if (l.startsWith('cc-by-nc')) {
    return ModelLicence(id, use: LicenceUse.nonCommercial);
  }
  return ModelLicence(id, use: LicenceUse.conditional);
}

/// [s] as a ComfyUI entry of the catalog, so `fitOf`, `FitPill` and
/// `CatalogRow` rate it as they rate a recipe: its id, title, maker, size
/// and peak; no files (they are downloaded pinned at the click); tier
/// «Equilibrato»; the purpose of its function, «Uso generale» for a
/// function no purpose names.
///
/// What holds back «Usa» comes along: the oldest ComfyUI its workflow (or
/// recipe) runs on, the loaders of its recipe, ComfyUI-GGUF's for a GGUF
/// version's row ([SuggestionKind.variant]; a pipeline's row that only
/// offers one keeps its own). A repository gated on Hugging Face or
/// Hugging Bay makes the licence gated: «Serve un account Hugging Face:
/// la app non ne usa» (§12.4).
ModelCatalogEntry entryOf(ImageSuggestion s) {
  final gatedRepo = s.hf?.gated == true || s.hb?.gated == true;
  final licence = gatedRepo && !s.licence.gated
      ? ModelLicence(
          s.licence.name,
          use: s.licence.use,
          euExcluded: s.licence.euExcluded,
          gated: true,
        )
      : s.licence;
  final bytes = s.downloadBytes ?? 0;
  return ModelCatalogEntry(
    id: s.id,
    title: s.title,
    maker: s.maker,
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.balanced,
    purpose: switch (s.function) {
      ImageFunction.textToImage => ModelPurpose.textToImage,
      ImageFunction.editImage => ModelPurpose.editing,
      ImageFunction.textToVideo => ModelPurpose.textToVideo,
      _ => ModelPurpose.general,
    },
    downloadBytes: bytes,
    weightsBytes: bytes,
    peakVramBytes: s.peakVramBytes,
    minComfy: s.template?.minComfy ?? s.recipe?.minComfy,
    comfyNodes: s.kind == SuggestionKind.variant
        ? const {'UnetLoaderGGUF'}
        : s.recipe?.comfyNodes ?? const {},
    licence: licence,
    family: s.familyKey,
    sources: const [],
    checkedOn: '',
  );
}

/// What keeps [s] from running on this machine's ComfyUI now, by [comfy]'s
/// facts of this moment: [fitOf]'s use blocker («Serve il nodo
/// ComfyUI-GGUF», «Serve ComfyUI 0.48.0 o più nuovo (hai 0.46.0)»); null
/// when nothing does. A row's verdict comes from a snapshot rated now and
/// then, perhaps before ComfyUI's facts were read («ComfyUI è spento») or
/// before a repair: what a row says of running is asked here instead.
String? useBlockerOf(
  ImageSuggestion s,
  MachineProfile profile,
  ComfyFacts comfy,
) => fitOf(
  entryOf(s),
  profile,
  null,
  software: SoftwareFacts(comfy: comfy),
).useBlocker;

/// The suggestions of [rated] as the page lists them (§12.4): the ready
/// ones ([readyIds]) and those never shown dropped; by how they fit
/// ([fitRank]: «Ci sta adesso» > «Adesso lento» > «a motore fermo» >
/// «Lento», the unsuitable in the last class); then the more
/// [popularity]; then the smaller download, an unknown size after a known
/// one; then the id. One per family ([ImageSuggestion.familyKey]): the
/// first wins. The ready ones go before families are counted, so a
/// family's next suggestion still shows.
List<(ImageSuggestion, FitVerdict)> rankSuggestions(
  List<(ImageSuggestion, FitVerdict)> rated, {
  required Set<String> readyIds,
}) {
  final kept = [
    for (final r in rated)
      if (r.$2.listed && !readyIds.contains(r.$1.id)) r,
  ];
  kept.sort((a, b) {
    final (sa, va) = a;
    final (sb, vb) = b;
    final rank = fitRank(va.fit).compareTo(fitRank(vb.fit));
    if (rank != 0) return rank;
    final popular = _popularityOf(sb).compareTo(_popularityOf(sa));
    if (popular != 0) return popular;
    final da = sa.downloadBytes;
    final db = sb.downloadBytes;
    if (da != db) {
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    }
    return sa.id.compareTo(sb.id);
  });
  final families = <String>{};
  return [
    for (final r in kept)
      if (families.add(r.$1.familyKey)) r,
  ];
}

/// Whether [date] is fewer than 60 days before [now]: «Nuovo» (§12.4).
bool isNewSince(DateTime? date, DateTime now) =>
    date != null && now.difference(date) < const Duration(days: 60);

/// Whether a repository only to look at is worth a row (§12.2, §12.4): at
/// least 20 likes, public, and never one tagged `not-for-all-audiences`.
bool lookWorthy(HfRepoSummary r) =>
    r.likes >= 20 && !r.private && !r.tags.contains('not-for-all-audiences');
