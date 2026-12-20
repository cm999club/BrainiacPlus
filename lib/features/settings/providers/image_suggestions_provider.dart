import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/image_engine/comfy_templates.dart';
import '../../../core/image_engine/hf_hub.dart';
import '../../../core/image_engine/hugging_bay.dart';
import '../../../core/image_engine/image_functions.dart';
import '../../../core/image_engine/image_suggestions.dart';
import '../../../core/image_engine/io/hf_transport.dart';
import '../../../core/image_engine/io/image_engine_cache.dart';
import '../../../core/image_engine/model_types.dart';
import '../../../core/model_catalog/fit.dart';
import '../../../core/model_catalog/image_catalog.dart';
import '../../../core/model_catalog/machine_profile.dart';
import '../../../core/model_catalog/model_catalog_entry.dart';
import '../../../core/model_catalog/recipe_state.dart';
import 'image_engine_providers.dart';
import 'image_models_providers.dart';
import 'machine_providers.dart';
import 'model_downloads_provider.dart' show hfHubClientProvider;

// «Modelli consigliati» (spec 2026-11-23-image-engine-deck, §12 and §16):
// the catalog's recipes, ComfyUI's workflows, Hugging Face, unsloth and
// Hugging Bay, merged into rows rated on this machine now.
//
// Two steps. The first asks the sources and keeps what they said in
// ~/.brainiac/image_engine/suggestions.json: it reads only public things
// (the catalog, ComfyUI's templates, the sources' own replies), never the
// models folder, the GPU or the machine, so no request says what is on the
// disk or what the machine is (§12.5). The second rates and ranks the rows
// with the GPU and the disk of this moment, and asks nothing.

/// Hugging Bay's search (spec §16): anonymous, read-only, on the transport
/// of Hugging Face (`User-Agent: BrainiacPlus`, no redirect followed, at
/// most 4 MB). Tests hand in a fake (`imageFakes`).
final huggingBayClientProvider = Provider<HuggingBayClient>(
  (ref) => HuggingBayClient(get: hfGet),
);

/// «Aggiorna»: a bump asks every source again, however young what they
/// said is.
final imageSuggestionsRefresh = StateProvider<int>((ref) => 0);

/// The clock of the suggestions: the age of what the sources said, and
/// «Nuovo». Tests fix it.
final suggestionsClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The most requests one refresh makes, Hugging Face's and Hugging Bay's
/// together (spec §12.5).
const suggestionsRequestBudget = 40;

/// How long what a source said is used as it is (spec §12.5).
const suggestionsMaxAge = Duration(hours: 24);

/// The cache's file, in `~/.brainiac/image_engine/`.
const suggestionsCacheFile = 'suggestions.json';

/// What one source brought to a snapshot (spec §12.5): «Hugging Face:
/// aggiornato alle 10:32», «Hugging Bay: non risponde (restano i dati di
/// ieri)».
class SourceStatus {
  const SourceStatus({
    required this.source,
    this.readAt,
    this.failed = false,
    this.fromCache = false,
  });

  final SuggestionSource source;

  /// When what it shows was read, the oldest part of it; null when it shows
  /// nothing. The catalog's is the day it was checked, ComfyUI's the read of
  /// its templates.
  final DateTime? readAt;

  /// It was asked and did not answer, or answered nothing usable: ComfyUI
  /// gave no templates and the cache holds none; one request of the others
  /// failed.
  final bool failed;

  /// Some of what it shows was read before this snapshot: still young
  /// enough, or kept because a request failed («i dati di ieri»).
  final bool fromCache;
}

/// The rows of «Modelli consigliati» at one look.
class SuggestionsSnapshot {
  const SuggestionsSnapshot({
    required this.ranked,
    required this.lookOnly,
    required this.sources,
  });

  /// The pipelines and their GGUF versions with how they fit now, grouped
  /// by function in the order of [ImageFunction]; each group as
  /// [rankSuggestions] orders it: one per family, the ready ones gone
  /// (they belong to «Funzioni»), the unsuitable last. Every row's sizes
  /// are known. A pipeline's row with a GGUF version carries it too
  /// ([ImageSuggestion.variant] and its other quants, ruling R32), so the
  /// full model's row still offers it when it wins the family. The small
  /// card's two or three are `rankSuggestions(ranked, readyIds: const {})`.
  final List<(ImageSuggestion, FitVerdict)> ranked;

  /// The repositories only to look at (§12.2): public, at least 20 likes,
  /// never `not-for-all-audiences` or gated, the more known first. Never
  /// rated and never downloaded: their [ImageSuggestion.downloadBytes] is
  /// null (unknown, never «0 GB») and their peak 0.
  final List<ImageSuggestion> lookOnly;

  /// One per [SuggestionSource], in that order.
  final List<SourceStatus> sources;
}

/// The suggestions on this machine now: what the sources said (asked at
/// most every [suggestionsMaxAge], or at «Aggiorna», at most
/// [suggestionsRequestBudget] requests a time), rated with the GPU of this
/// moment and the files on the disk. Rebuilt as the GPU and the disk
/// change, which asks nothing.
final imageSuggestionsProvider =
    FutureProvider.autoDispose<SuggestionsSnapshot>((ref) async {
      final data = ref.watch(_suggestionsDataProvider.future);
      final profile = ref.watch(machineProfileProvider.future);
      final folder = ref.watch(modelFolderIndexProvider.future);
      final now = ref.watch(gpuNowProvider);
      final comfy = ref.watch(comfyFactsProvider);
      final recipes = ref.watch(recipeStatesProvider).valueOrNull;
      final clock = ref.watch(suggestionsClockProvider);
      ModelFolderIndex index;
      try {
        index = await folder;
      } on Exception {
        // A folder that cannot be read holds nothing ready.
        index = const ModelFolderIndex(rootExists: false);
      }
      return _snapshotOf(
        await data,
        profile: await profile,
        now: now,
        comfy: comfy,
        recipes: recipes,
        index: index,
        today: clock(),
      );
    });

// ---- What the sources said ---------------------------------------------------

/// What Hugging Face and Hugging Bay said, for the pipelines the catalog and
/// ComfyUI's templates offer. It watches nothing of the machine: the GPU
/// and the disk never change a request.
final _suggestionsDataProvider = FutureProvider.autoDispose<_Data>((ref) async {
  final templatesRead = ref.watch(comfyTemplatesProvider.future);
  final factsRead = ref.watch(comfyNodeFactsProvider.future);
  final refresh = ref.watch(imageSuggestionsRefresh);
  final hub = ref.watch(hfHubClientProvider);
  final bay = ref.watch(huggingBayClientProvider);
  final cache = ref.watch(imageEngineCacheProvider);
  final clock = ref.watch(suggestionsClockProvider);
  final memo = ref.watch(_memoProvider);
  var alive = true;
  ref.onDispose(() => alive = false);
  final templates = await _quietly(templatesRead);
  final facts = await _quietly(factsRead);
  // One gathering at a time: a build that comes while another asks waits
  // for it, then finds what it brought in the cache.
  for (var running = memo.running; running != null; running = memo.running) {
    await running;
  }
  if (refresh != memo.refreshSeen) {
    memo
      ..refreshSeen = refresh
      ..bumped = true
      ..askedSinceBump.clear();
  }
  final done = Completer<void>();
  memo.running = done.future;
  try {
    return await _gather(
      templates: templates,
      facts: facts,
      hub: hub,
      bay: bay,
      cache: cache,
      now: clock(),
      memo: memo,
      alive: () => alive,
    );
  } finally {
    memo.running = null;
    done.complete();
  }
});

/// What lives as long as the app: the last «Aggiorna» served, the requests
/// made since it, and the gathering under way.
class _Memo {
  int refreshSeen = 0;

  /// «Aggiorna» was pressed at least once: what was not asked since is old.
  bool bumped = false;
  final askedSinceBump = <String>{};
  Future<void>? running;
}

final _memoProvider = Provider<_Memo>((ref) => _Memo());

/// [future]'s value; null when it fails: a source that fails never stops
/// the others.
Future<T?> _quietly<T>(Future<T?> future) async {
  try {
    return await future;
  } on Exception {
    return null;
  }
}

// ---- The pipelines -----------------------------------------------------------

/// One file of a pipeline: a recipe's, pinned and sized, or a workflow's,
/// sized once Hugging Face says.
class _File {
  const _File({
    required this.folder,
    required this.name,
    required this.repo,
    required this.revision,
    required this.repoPath,
    this.bytes,
  });

  /// The models folder ComfyUI reads it from.
  final String folder;

  /// Its name, the last segment.
  final String name;

  /// «owner/name» on huggingface.co, as the recipe or the workflow says.
  final String repo;
  final String revision;
  final String repoPath;
  final int? bytes;

  bool get diffusion => modelTypeOfFolder(folder) == ModelType.diffusion;

  /// Its place as ComfyUI reads it: the folder pair and the name.
  String get pairKey => '${pairHead(folder)}/$name';

  /// The `paths-info` request that sizes it.
  String get pathsKey => '$repo@$revision';

  _File sized(int bytes) => _File(
    folder: folder,
    name: name,
    repo: repo,
    revision: revision,
    repoPath: repoPath,
    bytes: bytes,
  );
}

/// A recipe of the catalog, a workflow of ComfyUI, or both when their files
/// are the same by name and folder (spec §10.1).
class _Pipeline {
  _Pipeline({this.template, this.recipe, required this.files});

  final ComfyTemplate? template;
  final ModelCatalogEntry? recipe;

  /// The recipe's, sized, when there is a recipe; the workflow's otherwise.
  final List<_File> files;

  String get id {
    final r = recipe;
    return r != null ? 'recipe:${r.id}' : 'comfy:${template!.name}';
  }

  ImageFunction get function {
    final t = template;
    return t != null
        ? functionOf(t.category, t.tags)
        : functionOfPurpose(recipe!.purpose);
  }

  /// The file Hugging Face is asked about: its diffusion model, else its
  /// checkpoint, else its first. Null for a recipe without files.
  _File? get main =>
      files.where((f) => f.diffusion).firstOrNull ??
      files.where((f) => f.folder == 'checkpoints').firstOrNull ??
      files.firstOrNull;
}

/// [m] as a file of a pipeline.
_File _recipeFile(ModelFile m) => _File(
  folder: m.folder,
  name: m.fileName,
  repo: m.repo,
  revision: m.revision,
  repoPath: m.repoPath,
  bytes: m.bytes,
);

/// Whether [t] can be suggested: its workflow read (never one known from
/// the index alone), run here alone (§10.1), and every file of it one the
/// app can download (§12.2).
bool _offerable(ComfyTemplate t, NodeFacts? facts) =>
    t.workflowRead &&
    isLocalTemplate(t, facts) &&
    t.files.isNotEmpty &&
    t.files.every((f) => f.downloadable);

/// A set of files as one string: their places, sorted.
String _setKey(Iterable<String> pairKeys) =>
    (pairKeys.toList()..sort()).join('\n');

/// The pipelines the suggestions may show: the workflows ComfyUI offers, the
/// most used first (`usage`, as ComfyUI counts), each merged with the
/// recipe that has the same files; then the recipes no workflow matches, in
/// the catalog's order. A workflow with the same files as one before it is
/// left out. Only public facts choose them.
List<_Pipeline> _pipelinesOf(TemplatesSnapshot? snapshot, NodeFacts? facts) {
  final templates = [
    for (final t in snapshot?.templates ?? const <ComfyTemplate>[])
      if (_offerable(t, facts)) t,
  ];
  templates.sort((a, b) {
    final used = b.usage.compareTo(a.usage);
    return used != 0 ? used : a.name.compareTo(b.name);
  });
  final recipes = recipeEntries;
  final recipeOf = <String, ModelCatalogEntry>{
    for (final r in recipes)
      if (r.files.isNotEmpty)
        _setKey([for (final m in r.files) _recipeFile(m).pairKey]): r,
  };
  final merged = <String>{};
  final seen = <String>{};
  final out = <_Pipeline>[];
  for (final t in templates) {
    final key = _setKey([
      for (final f in t.files) '${pairHead(f.directory)}/${f.name}',
    ]);
    if (!seen.add(key)) continue;
    final recipe = recipeOf[key];
    if (recipe != null) {
      merged.add(recipe.id);
      out.add(
        _Pipeline(
          template: t,
          recipe: recipe,
          files: [for (final m in recipe.files) _recipeFile(m)],
        ),
      );
    } else {
      out.add(
        _Pipeline(
          template: t,
          files: [
            for (final f in t.files)
              _File(
                folder: f.directory,
                name: f.name,
                repo: f.repo!,
                revision: f.revision!,
                repoPath: f.repoPath!,
              ),
          ],
        ),
      );
    }
  }
  for (final r in recipes) {
    if (merged.contains(r.id)) continue;
    out.add(
      _Pipeline(recipe: r, files: [for (final m in r.files) _recipeFile(m)]),
    );
  }
  return out;
}

// ---- The requests ------------------------------------------------------------

/// The tasks of Hugging Face asked of each author (§12.5).
const _hfTags = [
  'text-to-image',
  'image-to-image',
  'text-to-video',
  'image-to-video',
];

const _comfyOrg = 'Comfy-Org';
const _unsloth = 'unsloth';

/// Of the budget, what is kept for the trees of unsloth: the pipelines take
/// the rest first.
const _treeReserve = 6;

/// How many requests are under way at once.
const _atOnce = 4;

/// How long the cache keeps what a request the plan no longer makes said.
const _keepUnplanned = Duration(days: 7);

/// Never shown, never linked (§12.4).
const _nfaa = 'not-for-all-audiences';

/// The schema of [suggestionsCacheFile].
const _schema = 1;

/// One request of a refresh, by its key in the cache.
sealed class _Ask {
  const _Ask();

  String get key;
  SuggestionSource get source;
}

/// `api/models?author=…&pipeline_tag=…`.
final class _ListAsk extends _Ask {
  const _ListAsk(this.author, this.tag);

  final String author;
  final String tag;

  @override
  String get key => 'list:$author:$tag';

  @override
  SuggestionSource get source => author == _unsloth
      ? SuggestionSource.unsloth
      : SuggestionSource.huggingFace;
}

/// Hugging Bay's search of [task].
final class _BayAsk extends _Ask {
  const _BayAsk(this.task);

  final String task;

  @override
  String get key => 'hb:$task';

  @override
  SuggestionSource get source => SuggestionSource.huggingBay;
}

/// A pipeline's repository, by the id its recipe or workflow names.
final class _RepoAsk extends _Ask {
  const _RepoAsk(this.id);

  final String id;

  @override
  String get key => 'repo:$id';

  @override
  SuggestionSource get source => SuggestionSource.huggingFace;
}

/// The sizes of the files the shown pipelines declare in one repository.
final class _PathsAsk extends _Ask {
  const _PathsAsk(this.repo, this.revision, this.paths);

  final String repo;
  final String revision;

  /// Sorted.
  final List<String> paths;

  @override
  String get key => 'paths:$repo@$revision';

  @override
  SuggestionSource get source => SuggestionSource.huggingFace;
}

/// The files of the unsloth repository that holds a pipeline's GGUF
/// versions.
final class _TreeAsk extends _Ask {
  const _TreeAsk(this.repo);

  final String repo;

  @override
  String get key => 'tree:$repo';

  @override
  SuggestionSource get source => SuggestionSource.unsloth;
}

/// The requests of a refresh before the trees, and the pipelines shown.
class _Plan {
  const _Plan(this.pipelines, this.asks);

  /// In the order of [_pipelinesOf]: every recipe, and the workflows the
  /// budget sizes.
  final List<_Pipeline> pipelines;
  final List<_Ask> asks;
}

/// What a refresh asks (§12.5), the same whatever the disk holds: the eight
/// lists of Hugging Face and the searches of Hugging Bay; then, pipeline by
/// pipeline in [_pipelinesOf]'s order, its repository and the sizes of its
/// files (one `paths-info` per repository, for every pipeline that uses
/// it), as long as the budget lets the whole pipeline in, [_treeReserve]
/// kept for the trees. A workflow left out is not shown; a recipe is shown
/// anyway, its files pinned in the catalog.
_Plan _planOf(TemplatesSnapshot? templates, NodeFacts? facts) {
  final asks = <_Ask>[
    for (final author in [_comfyOrg, _unsloth])
      for (final tag in _hfTags) _ListAsk(author, tag),
    for (final task in hbTasks) _BayAsk(task),
  ];
  var room = suggestionsRequestBudget - asks.length - _treeReserve;
  final repos = <String>{};
  final paths = <String, ({String repo, String revision, Set<String> paths})>{};
  final shown = <_Pipeline>[];
  for (final p in _pipelinesOf(templates, facts)) {
    final mainRepo = p.main?.repo;
    final sized = p.recipe == null ? p.files : const <_File>[];
    final newPaths = {
      for (final f in sized)
        if (!paths.containsKey(f.pathsKey)) f.pathsKey,
    };
    final cost =
        (mainRepo != null && !repos.contains(mainRepo) ? 1 : 0) +
        newPaths.length;
    if (cost > room) {
      if (p.recipe != null) shown.add(p);
      continue;
    }
    room -= cost;
    if (mainRepo != null) repos.add(mainRepo);
    for (final f in sized) {
      paths
          .putIfAbsent(
            f.pathsKey,
            () => (repo: f.repo, revision: f.revision, paths: <String>{}),
          )
          .paths
          .add(f.repoPath);
    }
    shown.add(p);
  }
  return _Plan(shown, [
    ...asks,
    for (final id in repos) _RepoAsk(id),
    for (final r in paths.values)
      _PathsAsk(r.repo, r.revision, r.paths.toList()..sort()),
  ]);
}

/// The unsloth repositories of the lists, each once, never one tagged
/// `not-for-all-audiences` nor another author's.
List<HfRepoSummary> _unslothOf(Map<String, List<HfRepoSummary>> lists) {
  final seen = <String>{};
  return [
    for (final tag in _hfTags)
      for (final r in lists['$_unsloth:$tag'] ?? const <HfRepoSummary>[])
        if (r.id.toLowerCase().startsWith('$_unsloth/') &&
            !r.tags.contains(_nfaa) &&
            seen.add(r.id.toLowerCase()))
          r,
  ];
}

/// The unsloth repository of [p]'s GGUF versions (§12.3, ruling R28: the
/// first that [linkedUnslothRepos] links), with [p]'s one diffusion model
/// and the bases it was linked by: those of its repository [hf], and that
/// repository's own ids, so a file served from the original links too.
/// Null without [hf] or with one never shown (private, or tagged
/// `not-for-all-audiences`), for a pipeline with no or several diffusion
/// models, or one already in GGUF.
({_File model, List<String> bases, HfRepoSummary repo})? _unslothLink(
  _Pipeline p,
  HfRepoSummary? hf,
  List<HfRepoSummary> unsloth,
) {
  if (hf == null || hf.private || hf.tags.contains(_nfaa)) return null;
  final models = [
    for (final f in p.files)
      if (f.diffusion) f,
  ];
  if (models.length != 1) return null;
  final model = models.single;
  if (model.name.toLowerCase().endsWith('.gguf')) return null;
  final bases = {...hf.baseModels, model.repo, hf.id}.toList();
  final linked = linkedUnslothRepos(
    fileName: model.name,
    fileRepoBaseModels: bases,
    unslothRepos: unsloth,
  );
  return linked.isEmpty
      ? null
      : (model: model, bases: bases, repo: linked.first);
}

// ---- The cache ---------------------------------------------------------------

/// What one request said, and when.
class _Entry {
  const _Entry({required this.at, required this.data, this.asked});

  final DateTime at;

  /// The reply as JSON, in the shape the source gives it.
  final Object? data;

  /// The paths a `paths-info` asked: a later one asking more is not
  /// answered by it.
  final List<String>? asked;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'asked': ?asked,
    'data': data,
  };

  static _Entry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final at = raw['at'];
    final when = at is String ? DateTime.tryParse(at) : null;
    if (when == null || !raw.containsKey('data')) return null;
    final asked = raw['asked'];
    return _Entry(
      at: when,
      data: raw['data'],
      asked: asked is List ? [for (final a in asked) '$a'] : null,
    );
  }
}

/// The entries of the cache by request key; none when the file is missing
/// or is no cache of this schema.
Future<Map<String, _Entry>> _readCache(ImageEngineCache cache) async {
  final text = await cache.read(suggestionsCacheFile);
  if (text == null) return {};
  final Object? root;
  try {
    root = jsonDecode(text);
  } on FormatException {
    return {};
  }
  if (root is! Map || root['schema'] != _schema) return {};
  final entries = root['entries'];
  if (entries is! Map) return {};
  return {
    for (final MapEntry(:key, :value) in entries.entries)
      if (key is String) key: ?_Entry.fromJson(value),
  };
}

/// Writes [entries] (temp file, then rename); a disk that refuses keeps
/// nothing, and what was read still counts.
Future<void> _writeCache(
  ImageEngineCache cache,
  Map<String, _Entry> entries,
) async {
  final text = jsonEncode({
    'schema': _schema,
    'entries': {
      for (final MapEntry(:key, :value) in entries.entries) key: value.toJson(),
    },
  });
  try {
    await cache.write(suggestionsCacheFile, text);
  } on FileSystemException {
    // Not kept: asked again next time.
  }
}

/// [r] as Hugging Face describes a repository, so [HfHubClient.parseRepo]
/// reads it back the same. `gated` and `private` are written whatever they
/// are: one missing reads true. The licence and the bases go in as tags
/// when the tags do not hold them.
Map<String, Object?> _repoJson(HfRepoSummary r) {
  bool hasBase(String base) => r.tags.any(
    (t) =>
        t.startsWith('base_model:') &&
        t.substring(t.lastIndexOf(':') + 1) == base,
  );
  final license = r.license;
  return {
    'id': r.id,
    'downloads': r.downloads,
    'likes': r.likes,
    'trendingScore': r.trendingScore,
    'gated': r.gated,
    'private': r.private,
    'lastModified': ?r.lastModified?.toUtc().toIso8601String(),
    'pipeline_tag': ?r.pipelineTag,
    'tags': [
      ...r.tags,
      if (license != null && !r.tags.any((t) => t.startsWith('license:')))
        'license:$license',
      for (final base in r.baseModels)
        if (!hasBase(base)) 'base_model:$base',
    ],
  };
}

/// [f] as `tree` and `paths-info` describe a file.
Map<String, Object?> _fileJson(HfFileInfo f) => {
  'type': 'file',
  'path': f.path,
  'size': f.bytes,
  if (f.sha256 case final sha?) 'lfs': {'oid': sha},
};

/// [a] as Hugging Bay describes a model: `upstreamAccess` written whatever
/// it is.
Map<String, Object?> _bayJson(HbArtifact a) => {
  'repo': a.repo,
  'task': ?a.task,
  'license': ?a.license,
  'downloadCount': a.downloads,
  'stars': a.stars,
  'upstreamAccess': a.gated ? 'gated' : 'open',
  'repoBytes': ?a.repoBytes,
};

/// [ask] asked of its source, its reply as JSON; null when there is none.
Future<Object?> _askOf(_Ask ask, HfHubClient hub, HuggingBayClient bay) async {
  try {
    switch (ask) {
      case _ListAsk(:final author, :final tag):
        final repos = await hub.list(author: author, pipelineTag: tag);
        return repos == null ? null : [for (final r in repos) _repoJson(r)];
      case _BayAsk(:final task):
        final rows = await bay.search(task: task);
        return rows == null ? null : [for (final a in rows) _bayJson(a)];
      case _RepoAsk(:final id):
        final repo = await hub.repo(id);
        return repo == null ? null : _repoJson(repo);
      case _PathsAsk(:final repo, :final revision, :final paths):
        final files = await hub.pathsInfo(repo, revision, paths);
        return files == null
            ? null
            : [for (final f in files.values) _fileJson(f)];
      case _TreeAsk(:final repo):
        final files = await hub.tree(repo, 'main');
        return files == null ? null : [for (final f in files) _fileJson(f)];
    }
  } on Exception {
    return null;
  }
}

// ---- The gathering -----------------------------------------------------------

/// What the sources said, read as the snapshot needs it.
class _Data {
  _Data({
    required this.pipelines,
    required this.templates,
    required this.facts,
    required this.lists,
    required this.bay,
    required this.repos,
    required this.trees,
    required this.paths,
    required this.statuses,
  });

  final List<_Pipeline> pipelines;
  final TemplatesSnapshot? templates;
  final NodeFacts? facts;

  /// By «author:tag».
  final Map<String, List<HfRepoSummary>> lists;

  /// By task.
  final Map<String, List<HbArtifact>> bay;

  /// By the id asked.
  final Map<String, HfRepoSummary> repos;

  /// By repository.
  final Map<String, List<HfFileInfo>> trees;

  /// By «repo@revision», then by path.
  final Map<String, Map<String, HfFileInfo>> paths;

  /// Hugging Face's, unsloth's and Hugging Bay's.
  final Map<SuggestionSource, SourceStatus> statuses;
}

/// One refresh: the plan's requests whose cached reply is missing, older
/// than [suggestionsMaxAge] or older than the last «Aggiorna», asked
/// [_atOnce] at a time; then the trees of the unsloth repositories the
/// replies link, in the budget left. A request that fails keeps the cache's
/// older reply. What came is written back to the cache.
Future<_Data> _gather({
  required TemplatesSnapshot? templates,
  required NodeFacts? facts,
  required HfHubClient hub,
  required HuggingBayClient bay,
  required ImageEngineCache cache,
  required DateTime now,
  required _Memo memo,
  required bool Function() alive,
}) async {
  final plan = _planOf(templates, facts);
  final stored = await _readCache(cache);
  final got = <String, _Entry>{};
  // Asked, and no answer: the cache's older reply stands, when there is one.
  final failed = <String>{};
  var made = 0;

  bool young(_Ask ask) {
    final e = stored[ask.key];
    if (e == null) return false;
    if (memo.bumped && !memo.askedSinceBump.contains(ask.key)) return false;
    if (e.at.isAfter(now) || now.difference(e.at) >= suggestionsMaxAge) {
      return false;
    }
    if (ask is _PathsAsk) {
      final asked = e.asked;
      return asked != null && asked.toSet().containsAll(ask.paths);
    }
    return e.data is Map || e.data is List;
  }

  // Young enough in the cache, not asked; nor once the build is gone or
  // the budget spent.
  Future<void> run(_Ask ask) async {
    if (young(ask) || !alive() || made >= suggestionsRequestBudget) return;
    made++;
    memo.askedSinceBump.add(ask.key);
    final data = await _askOf(ask, hub, bay);
    if (data == null) {
      failed.add(ask.key);
      return;
    }
    got[ask.key] = _Entry(
      at: now,
      data: data,
      asked: ask is _PathsAsk ? ask.paths : null,
    );
  }

  // What a key holds now, read; and which keys hold something usable.
  final usable = <String>{};
  T? read<T>(_Ask ask, T? Function(String json) parse) {
    final e = got[ask.key] ?? stored[ask.key];
    if (e == null) return null;
    final value = parse(jsonEncode(e.data));
    if (value != null) usable.add(ask.key);
    return value;
  }

  await _inTurns(plan.asks, run);

  final lists = <String, List<HfRepoSummary>>{};
  final bayRows = <String, List<HbArtifact>>{};
  final repos = <String, HfRepoSummary>{};
  final paths = <String, Map<String, HfFileInfo>>{};
  for (final ask in plan.asks) {
    switch (ask) {
      case _ListAsk(:final author, :final tag):
        if (read(ask, HfHubClient.parseList) case final v?) {
          lists['$author:$tag'] = v;
        }
      case _BayAsk(:final task):
        if (read(ask, _parseBay) case final v?) {
          bayRows[task] = v;
        }
      case _RepoAsk(:final id):
        if (read(ask, HfHubClient.parseRepo) case final v?) repos[id] = v;
      case _PathsAsk(:final repo, :final revision):
        if (read(ask, HfHubClient.parsePathsInfo) case final v?) {
          paths['$repo@$revision'] = v;
        }
      case _TreeAsk():
        break;
    }
  }

  // The trees: the first linked repository of each shown pipeline, in its
  // order, as long as the budget lasts.
  final unsloth = _unslothOf(lists);
  final treeRoom = suggestionsRequestBudget - plan.asks.length;
  final treeAsks = <_TreeAsk>[];
  for (final p in plan.pipelines) {
    if (treeAsks.length >= treeRoom) break;
    final main = p.main;
    final link = _unslothLink(
      p,
      main == null ? null : repos[main.repo],
      unsloth,
    );
    if (link == null || treeAsks.any((t) => t.repo == link.repo.id)) {
      continue;
    }
    treeAsks.add(_TreeAsk(link.repo.id));
  }
  await _inTurns(treeAsks, run);
  final trees = <String, List<HfFileInfo>>{
    for (final ask in treeAsks) ask.repo: ?read(ask, HfHubClient.parseTree),
  };

  final asked = [...plan.asks, ...treeAsks];
  if (got.isNotEmpty) {
    final planned = {for (final a in asked) a.key};
    await _writeCache(cache, {
      for (final MapEntry(:key, :value) in stored.entries)
        if (planned.contains(key) ||
            (!value.at.isAfter(now) &&
                now.difference(value.at) < _keepUnplanned))
          key: value,
      ...got,
    });
  }

  SourceStatus statusOf(SuggestionSource source) {
    var silent = false;
    var fromCache = false;
    DateTime? readAt;
    for (final ask in asked) {
      if (ask.source != source) continue;
      if (failed.contains(ask.key)) silent = true;
      if (!usable.contains(ask.key)) continue;
      final e = got[ask.key] ?? stored[ask.key]!;
      if (!got.containsKey(ask.key)) fromCache = true;
      if (readAt == null || e.at.isBefore(readAt)) readAt = e.at;
    }
    return SourceStatus(
      source: source,
      readAt: readAt?.toLocal(),
      failed: silent,
      fromCache: fromCache,
    );
  }

  return _Data(
    pipelines: plan.pipelines,
    templates: templates,
    facts: facts,
    lists: lists,
    bay: bayRows,
    repos: repos,
    trees: trees,
    paths: paths,
    statuses: {
      for (final source in const [
        SuggestionSource.huggingFace,
        SuggestionSource.unsloth,
        SuggestionSource.huggingBay,
      ])
        source: statusOf(source),
    },
  );
}

/// Hugging Bay's rows of a cached search: [json] is their list.
List<HbArtifact>? _parseBay(String json) {
  final Object? rows;
  try {
    rows = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (rows is! List) return null;
  return HuggingBayClient.parseSearch(jsonEncode({'rows': rows}));
}

/// [asks] through [run], [_atOnce] at a time, in their order.
Future<void> _inTurns<A extends _Ask>(
  List<A> asks,
  Future<void> Function(A) run,
) async {
  final queue = asks.iterator;
  Future<void> worker() async {
    while (queue.moveNext()) {
      await run(queue.current);
    }
  }

  await Future.wait([for (var i = 0; i < _atOnce; i++) worker()]);
}

// ---- The snapshot ------------------------------------------------------------

const _videoFunctions = {
  ImageFunction.textToVideo,
  ImageFunction.imageToVideo,
  ImageFunction.videoTools,
};

/// The function of a task of Hugging Face or Hugging Bay.
ImageFunction _functionOfTask(String? task) => switch (task) {
  'text-to-image' => ImageFunction.textToImage,
  'image-to-image' => ImageFunction.editImage,
  'text-to-video' => ImageFunction.textToVideo,
  'image-to-video' => ImageFunction.imageToVideo,
  'text-to-audio' => ImageFunction.audio,
  'image-to-3d' => ImageFunction.threeD,
  _ => ImageFunction.other,
};

/// [p]'s files with their sizes: a recipe's as the catalog pins them, a
/// workflow's as Hugging Face said them; null when one is unknown.
List<_File>? _sizedFiles(
  _Pipeline p,
  Map<String, Map<String, HfFileInfo>> paths,
) {
  if (p.recipe != null) return p.files;
  final out = <_File>[];
  for (final f in p.files) {
    final info = paths[f.pathsKey]?[f.repoPath];
    if (info == null) return null;
    out.add(f.sized(info.bytes));
  }
  return out;
}

/// [t] with each declared file's size from [files] (ruling R17: a file of
/// another size on the disk is not it, and the conflict shows).
ComfyTemplate _withSizes(ComfyTemplate t, List<_File> files) {
  final bytes = {for (final f in files) f.pairKey: f.bytes};
  return t.copyWithWorkflow(
    files: [
      for (final f in t.files)
        TemplateFile(
          name: f.name,
          directory: f.directory,
          url: f.url,
          bytes: bytes['${pairHead(f.directory)}/${f.name}'],
        ),
    ],
    nodeTypes: t.nodeTypes,
  );
}

/// [a] for its stars only: Hugging Bay's row of a base model, whose gate
/// is not the repository's that names it.
HbArtifact _starsOnly(HbArtifact a) => a.gated
    ? HbArtifact(
        repo: a.repo,
        task: a.task,
        license: a.license,
        downloads: a.downloads,
        stars: a.stars,
        repoBytes: a.repoBytes,
      )
    : a;

/// Whether [index] holds a file called [name] in [folder]'s pair, at
/// [bytes].
bool _onDisk(ModelFolderIndex index, String folder, String name, int bytes) =>
    index.inFolder(folder).any((f) => f.fileName == name && f.bytes == bytes);

double _popularityOf(ImageSuggestion s) => popularity(
  hfDownloads: s.hf?.downloads ?? 0,
  hfLikes: s.hf?.likes ?? 0,
  hbStars: s.hb?.stars ?? 0,
  templateUsage: s.template?.usage ?? 0,
);

/// The rows of [d] on this machine: each pipeline whose sizes are known,
/// its GGUF version when unsloth has one that fits the GPU, both rated
/// with [now] and [profile]; the ready ones (by [index] and [recipes]) out
/// of the ranking; the rest of the lists only to look at.
SuggestionsSnapshot _snapshotOf(
  _Data d, {
  required MachineProfile profile,
  required GpuNow? now,
  required ComfyFacts? comfy,
  required List<RecipeState>? recipes,
  required ModelFolderIndex index,
  required DateTime today,
}) {
  final software = SoftwareFacts(comfy: comfy);
  final roomNow = now?.roomBytes ?? 0;
  final vram = profile.usableGpu?.vramBytes ?? 0;
  final recipeReady = {
    for (final s in recipes ?? const <RecipeState>[])
      if (s.ready) s.recipe.id,
  };
  final hbByRepo = <String, HbArtifact>{};
  for (final task in hbTasks) {
    for (final a in d.bay[task] ?? const <HbArtifact>[]) {
      hbByRepo.putIfAbsent(a.repo.toLowerCase(), () => a);
    }
  }
  // Hugging Bay's row of a repository: of one of [own], its ids, as it is;
  // else of one of [bases], its base models, for its stars only. A public
  // repackage of a gated original downloads anonymously: the base's gate
  // is never its own.
  HbArtifact? hbOf(Iterable<String?> own, [Iterable<String> bases = const []]) {
    for (final id in own) {
      final a = id == null ? null : hbByRepo[id.toLowerCase()];
      if (a != null) return a;
    }
    for (final id in bases) {
      final a = hbByRepo[id.toLowerCase()];
      if (a != null) return _starsOnly(a);
    }
    return null;
  }

  // Every repository Hugging Face described, by its id and by the id it
  // was asked under: whether one is gated or private (ruling R33).
  final described = <String, HfRepoSummary>{
    for (final list in d.lists.values)
      for (final r in list) r.id.toLowerCase(): r,
    for (final MapEntry(:key, :value) in d.repos.entries) ...{
      key.toLowerCase(): value,
      value.id.toLowerCase(): value,
    },
  };

  final unsloth = _unslothOf(d.lists);
  final rated = <(ImageSuggestion, FitVerdict)>[];
  final readyIds = <String>{};
  // The repositories already a row, or hidden: never also only to look at.
  final taken = <String>{};
  void add(ImageSuggestion s, {required bool ready}) {
    rated.add((
      s,
      fitOf(entryOf(s), profile, now, software: software, installed: ready),
    ));
    if (ready) readyIds.add(s.id);
  }

  for (final p in d.pipelines) {
    final main = p.main;
    final hf = main == null ? null : d.repos[main.repo];
    if (main != null && hf != null && (hf.tags.contains(_nfaa) || hf.private)) {
      // Never shown, nor its repository only to look at.
      taken
        ..add(hf.id.toLowerCase())
        ..add(main.repo.toLowerCase());
      continue;
    }
    final files = _sizedFiles(p, d.paths);
    if (files == null) continue;
    final t = p.template;
    final template = t == null ? null : _withSizes(t, files);
    final recipe = p.recipe;
    final function = p.function;
    final video = _videoFunctions.contains(function);
    final hb = hbOf([hf?.id, main?.repo], hf?.baseModels ?? const []);
    final date = template?.date;
    // Its GGUF version (§12.3): the biggest quantization that fits now,
    // else the biggest that fits at rest; the others in its menu. The
    // pipeline's row offers it beside the full model (ruling R32), and it
    // is a row of its own, which the family shows instead when it fits
    // better or is better known.
    final link = _unslothLink(p, hf, unsloth);
    final tree = link == null ? null : d.trees[link.repo.id];
    final options = link == null || tree == null
        ? const <GgufVariant>[]
        : ggufVariantsFor(
            fileName: link.model.name,
            fileRepoBaseModels: link.bases,
            unslothRepos: unsloth,
            ggufFiles: {link.repo.id: tree},
          );
    int needOf(GgufVariant v) => templatePeakVram([
      for (final f in files)
        (folder: f.folder, bytes: f.diffusion ? v.bytes : f.bytes!),
    ], video: video);
    final pick = pickQuant(
      options,
      needOf: needOf,
      roomNow: roomNow,
      vram: vram,
    );
    final otherQuants = [
      if (pick != null)
        for (final o in options)
          if (!identical(o, pick)) o,
    ];
    final pipeline = ImageSuggestion(
      id: p.id,
      kind: SuggestionKind.pipeline,
      function: function,
      title: recipe?.title ?? template!.title,
      maker:
          recipe?.maker ??
          (template != null && template.models.isNotEmpty
              ? template.models.first
              : null) ??
          hf?.id,
      sources: {
        if (recipe != null) SuggestionSource.catalog,
        if (template != null) SuggestionSource.comfy,
        if (hf != null) SuggestionSource.huggingFace,
        if (pick != null) SuggestionSource.unsloth,
        if (hb != null) SuggestionSource.huggingBay,
      },
      template: template,
      recipe: recipe,
      variant: pick,
      otherQuants: otherQuants,
      hf: hf,
      hb: hb,
      downloadBytes:
          recipe?.downloadBytes ??
          files.fold<int>(0, (sum, f) => sum + f.bytes!),
      peakVramBytes:
          recipe?.peakVramBytes ??
          templatePeakVram([
            for (final f in files) (folder: f.folder, bytes: f.bytes!),
          ], video: video),
      licence: recipe?.licence ?? licenceOf(hf?.license),
      date: date,
      isNew: isNewSince(date, today),
    );
    // Nothing to download: ready, or every file on the disk with some only
    // in a subfolder, which ComfyUI's loader offers by its path (ruling
    // R58): the page «Funzioni» says where they are.
    final ready = recipe != null
        ? recipeReady.contains(recipe.id)
        : const {
            TemplateReadiness.ready,
            TemplateReadiness.inSubfolder,
          }.contains(
            templateStateOf(
              template!,
              index,
              facts: d.facts,
              comfyVersion: comfy?.version,
            ).readiness,
          );
    add(pipeline, ready: ready);
    if (hf != null) taken.add(hf.id.toLowerCase());
    if (main != null) taken.add(main.repo.toLowerCase());

    if (link == null || pick == null) continue;
    final others = [
      for (final f in files)
        if (!f.diffusion) f,
    ];
    final unslothRepo = link.repo;
    final variantHb =
        hbOf([unslothRepo.id], unslothRepo.baseModels) ??
        (hb == null ? null : _starsOnly(hb));
    // Its other files (encoder, VAE…) come from their own repositories:
    // one gated or private gates the GGUF version too (ruling R33), as
    // Hugging Face describes it, or Hugging Bay's row of that very
    // repository. Its diffusion model's is not one of them: the quant
    // replaces that file.
    bool gatedOnBay(String id) => hbByRepo[id.toLowerCase()]?.gated ?? false;
    final filesGated = others.any((f) {
      final r = described[f.repo.toLowerCase()];
      return gatedOnBay(f.repo) ||
          (r != null && (r.gated || r.private || gatedOnBay(r.id)));
    });
    final pipelineLicence = pipeline.licence;
    final variant = ImageSuggestion(
      id: 'gguf:${p.id}',
      kind: SuggestionKind.variant,
      function: function,
      title: pipeline.title,
      maker: unslothRepo.id,
      sources: {
        ...pipeline.sources,
        SuggestionSource.huggingFace,
        SuggestionSource.unsloth,
        if (variantHb != null) SuggestionSource.huggingBay,
      },
      template: template,
      recipe: recipe,
      variant: pick,
      otherQuants: otherQuants,
      hf: unslothRepo,
      hb: variantHb,
      downloadBytes: pick.bytes + others.fold<int>(0, (s, f) => s + f.bytes!),
      peakVramBytes: needOf(pick),
      // The same weights, quantized: the pipeline's licence, as read (a
      // recipe's by hand), gated when its files are.
      licence: filesGated && !pipelineLicence.gated
          ? ModelLicence(
              pipelineLicence.name,
              use: pipelineLicence.use,
              euExcluded: pipelineLicence.euExcluded,
              gated: true,
            )
          : pipelineLicence,
      date: unslothRepo.lastModified,
      isNew: isNewSince(unslothRepo.lastModified, today),
    );
    // Ready: one of its quantizations and the pipeline's other files on
    // the disk.
    final variantReady =
        others.every((f) => _onDisk(index, f.folder, f.name, f.bytes!)) &&
        options.any(
          (o) => _onDisk(index, 'unet', o.path.split('/').last, o.bytes),
        );
    add(variant, ready: variantReady);
    taken.add(unslothRepo.id.toLowerCase());
  }

  final byFunction = <ImageFunction, List<(ImageSuggestion, FitVerdict)>>{};
  for (final r in rated) {
    (byFunction[r.$1.function] ??= []).add(r);
  }
  final ranked = [
    for (final f in ImageFunction.values)
      ...rankSuggestions(
        byFunction[f] ?? const <(ImageSuggestion, FitVerdict)>[],
        readyIds: readyIds,
      ),
  ];

  // The rest of Hugging Face's lists, only to look at (§12.2). Hugging
  // Bay's names count only when Hugging Face lists them too (§16).
  final lookOnly = <ImageSuggestion>[];
  for (final author in [_comfyOrg, _unsloth]) {
    for (final tag in _hfTags) {
      for (final r in d.lists['$author:$tag'] ?? const <HfRepoSummary>[]) {
        final id = r.id.toLowerCase();
        if (!taken.add(id) || r.gated || !lookWorthy(r)) continue;
        final hb = hbOf([r.id]);
        lookOnly.add(
          ImageSuggestion(
            id: 'hf:${r.id}',
            kind: SuggestionKind.lookOnly,
            function: _functionOfTask(r.pipelineTag ?? tag),
            title: r.id,
            maker: r.id,
            sources: {
              SuggestionSource.huggingFace,
              if (id.startsWith('$_unsloth/')) SuggestionSource.unsloth,
              if (hb != null) SuggestionSource.huggingBay,
            },
            hf: r,
            hb: hb,
            peakVramBytes: 0,
            licence: licenceOf(r.license),
            date: r.lastModified,
            isNew: isNewSince(r.lastModified, today),
          ),
        );
      }
    }
  }
  lookOnly.sort((a, b) {
    final known = _popularityOf(b).compareTo(_popularityOf(a));
    return known != 0 ? known : a.id.compareTo(b.id);
  });

  final templates = d.templates;
  return SuggestionsSnapshot(
    ranked: ranked,
    lookOnly: lookOnly,
    sources: [
      SourceStatus(
        source: SuggestionSource.catalog,
        readAt: DateTime.parse(imageCatalogCheckedOn),
      ),
      SourceStatus(
        source: SuggestionSource.comfy,
        readAt: templates?.readAt,
        failed: templates == null,
        fromCache: templates?.fromCache ?? false,
      ),
      for (final source in const [
        SuggestionSource.huggingFace,
        SuggestionSource.unsloth,
        SuggestionSource.huggingBay,
      ])
        d.statuses[source]!,
    ],
  );
}
