import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_templates.dart';
import '../../../../../core/image_engine/image_suggestions.dart';
import '../../../../../core/image_engine/model_types.dart';
import '../../../../../core/model_catalog/figures.dart';
import '../../../../../core/model_catalog/fit.dart';
import '../../../../../core/model_catalog/machine_profile.dart';
import '../../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../../core/model_catalog/recipe_state.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../../providers/machine_providers.dart';
import '../../../providers/model_downloads_provider.dart';
import '../../settings_action.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../catalog_row.dart';
import '../fit_pill.dart';
import 'row_download.dart';
import 'template_row.dart';

/// Where a suggestion's facts come from, in the order of
/// [SuggestionSource]: «ComfyUI · Hugging Face · unsloth».
String sourcesLine(ImageSuggestion s) => [
  for (final source in SuggestionSource.values)
    if (s.sources.contains(source)) source.label,
].join(' · ');

/// A count as the rows write it: «1050», «52 mila», «1,0 M».
String countIt(int n) {
  if (n >= 999500) {
    return '${(n / 1000000).toStringAsFixed(1).replaceAll('.', ',')} M';
  }
  return n >= 10000 ? '${(n / 1000).round()} mila' : '$n';
}

/// The facts of a suggestion, only facts (spec §12.4): «1,0 M download ·
/// 1050 like su Hugging Face · 340 stelle su Hugging Bay · Nuovo: 23
/// ottobre»; null when no source says any.
String? factsLine(ImageSuggestion s, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final hf = s.hf;
  final hb = s.hb;
  final date = s.date;
  final parts = [
    if (hf != null) t.irFacts(countIt(hf.downloads), countIt(hf.likes)),
    if (hb != null && hb.stars > 0) t.irStars(countIt(hb.stars)),
    if (s.isNew && date != null)
      t.irNewOn(
        l10n == null
            ? dayMonthIt(date)
            : t.dayMonth('${date.day}', t.monthName('${date.month}')),
      ),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// «owner/name», as a Hugging Face address may hold it.
final _repoId = RegExp(r'^[A-Za-z0-9][\w.-]*/[A-Za-z0-9][\w.-]*$');

/// The files of [s]'s pipeline by folder and size, for what a GGUF version
/// of it weighs and needs: its recipe's, else its workflow's.
List<({String folder, int? bytes})> _filesOf(ImageSuggestion s) {
  final recipe = s.recipe;
  if (recipe != null) {
    return [for (final m in recipe.files) (folder: m.folder, bytes: m.bytes)];
  }
  return [
    for (final f in s.template?.files ?? const <TemplateFile>[])
      (folder: f.directory, bytes: f.bytes),
  ];
}

bool _diffusion(String folder) =>
    modelTypeOfFolder(folder) == ModelType.diffusion;

/// A row's download: its key in the one slot of the app, what it would
/// bring (null while the disk is not read) and how it fetches; and what a
/// workflow's files the app does not download say: not read, in a folder
/// read only in part ([notReadLineOf]), or on the disk only in a subfolder
/// ([subfolderLine]). Null [note] for none, and for a recipe (its own
/// state says it).
typedef _Download = ({
  String key,
  DownloadNeed? need,
  VoidCallback fetch,
  String? note,
});

/// One row of «Modelli consigliati» (spec §12): the facts of every source
/// that names it, its licence, size and pill as `CatalogRow` draws them
/// (`entry: entryOf(s)`), and what can be done. Every download is decided
/// as a workflow's row decides it ([rowDownload]).
///
/// - A pipeline: «Scarica i mancanti · 19,4 GB» (a recipe's files as the
///   catalog pins them, a workflow's pinned at the click) and «Apri in
///   ComfyUI». When unsloth has a GGUF version of it (ruling R32) a second
///   line offers it: «Anche in GGUF di unsloth · Q8_0 · 8,4 GB», with the
///   menu of its quantizations and «Scarica questa versione · 16,3 GB».
/// - A GGUF version: «Versione GGUF di unsloth · Q6_K · 6,9 GB invece di
///   11,5», the same menu and download.
/// - A repository only to look at: its facts and «Apri su Hugging Face»;
///   no size and no pill, which nobody knows.
///
/// A row that does not suit has its reason in its pill, and nothing to do.
/// A quantization picked in the menu that does not suit has its pill and no
/// download; the menu stays, to pick another. What keeps one that suits
/// from running here, once ComfyUI's facts are read («Serve il nodo
/// ComfyUI-GGUF»), is said under its line; its download stays. Never
/// «Pronta»: a ready pipeline is not suggested.
///
/// As a tile of a grid ([cover]) it opens with an example: the preview its
/// ComfyUI workflow ships, marked «Esempio da ComfyUI», else its maker's
/// logo over the names of the sources that suggested it.
class SuggestionRow extends ConsumerStatefulWidget {
  const SuggestionRow({
    super.key,
    required this.suggestion,
    this.fit,
    this.cover = false,
    this.preview = true,
  });

  final ImageSuggestion suggestion;

  /// How it fits now, as the snapshot rated it; null for a row only to look
  /// at.
  final FitVerdict? fit;

  /// A tile of a grid: an example on top ([SuggestionCover]).
  final bool cover;

  /// Whether ComfyUI answers now: only then is a workflow's preview asked.
  final bool preview;

  @override
  ConsumerState<SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends ConsumerState<SuggestionRow> {
  /// The quantization picked in the menu; null: the one the snapshot
  /// picked. Kept by name: the snapshot is rebuilt with every GPU reading.
  String? _quant;

  @override
  Widget build(BuildContext context) {
    final s = widget.suggestion;
    return switch (s.kind) {
      SuggestionKind.lookOnly => _lookOnly(s),
      SuggestionKind.pipeline => _pipeline(s),
      SuggestionKind.variant => _variant(s),
    };
  }

  Key get _rowKey => ValueKey('image.suggestion.row.${widget.suggestion.id}');

  Widget _lookOnly(ImageSuggestion s) {
    final repo = s.hf?.id ?? s.title;
    Widget? open;
    if (_repoId.hasMatch(repo)) {
      final url = Uri.https('huggingface.co', '/$repo');
      void openIt() => unawaited(ref.read(imageEngineLauncherProvider)(url));
      open = namedAction(
        context.l10n.irOpenRepoOnHf(repo),
        openIt,
        SettingsAction(
          label: context.l10n.irOpenOnHf,
          icon: AppIcons.externalLink,
          weight: ActionWeight.quiet,
          onPressed: openIt,
        ),
      );
    }
    final bytes = s.downloadBytes;
    final facts = factsLine(s, context.l10n);
    return CatalogRow(
      key: _rowKey,
      entry: entryOf(s),
      name: s.title,
      cover: _cover(s),
      fit: null,
      sizeSource: 'Hugging Face',
      // Never rated nor downloaded: a size nobody said is no «0 GB».
      showSize: bytes != null,
      sizeLabel: bytes == null ? null : '${vramGb(bytes)} GB',
      subtitle: sourcesLine(s),
      action: open,
      details: [
        if (facts != null) ...[
          const SizedBox(height: 4),
          Text(facts, style: catalogRowDetail),
        ],
      ],
    );
  }

  Widget _pipeline(ImageSuggestion s) {
    final fit = widget.fit;
    final suits = fit == null || fit.suitable;
    final index = ref.watch(modelFolderIndexProvider).valueOrNull;
    final pipeline = _pipelineDownload(s, index);
    final download = rowDownload(
      ref,
      key: pipeline.key,
      need: pipeline.need,
      suits: suits,
      label: context.l10n.irDownloadMissing,
      spoken: context.l10n.irDownloadMissingOf(s.title),
      spokenAgain: context.l10n.irRetryTitle(s.title),
      fetch: pipeline.fetch,
      l10n: context.l10n,
    );
    final need = pipeline.need;
    return _row(
      s,
      entry: entryOf(s),
      fit: fit,
      // Never «Pronta»: a ready pipeline is not suggested, and one whose
      // files are all here may still miss a node or a newer ComfyUI (its
      // warning says so). A pipeline without files (gated) says nothing.
      // A file not read says so where the download would be (its
      // blocker): never «I file ci sono tutti» then (C1, ruling R61).
      underLine: index == null
          ? context.l10n.irReadingFolder
          : need == null
          ? null
          : needLine(need, context.l10n) ??
                pipeline.note ??
                (_filesOf(s).isEmpty || need.notRead != null
                    ? null
                    : context.l10n.irAllFilesHere),
      warning: _useWarning(s, fit),
      blocker: download.blocker,
      action: download.action,
      secondary: suits
          ? openInComfyAction(ref, s.template, context.l10n)
          : null,
      downloadKey: pipeline.key,
      extra: [if (suits && s.variant != null) _ggufOption(s, index: index)],
    );
  }

  Widget _variant(ImageSuggestion s) {
    final files = _filesOf(s);
    final index = ref.watch(modelFolderIndexProvider).valueOrNull;
    final chosen = _chosen(s);
    final picked = chosen.quant == s.variant?.quant;
    final rated = picked ? s : _asVariant(s, chosen, files);
    final fit = picked ? widget.fit : _rate(rated);
    final original = files
        .where((f) => _diffusion(f.folder))
        .firstOrNull
        ?.bytes;
    final version = _versionDownload(s, chosen, index);
    final download = _versionAction(s, chosen, version, fit);
    return _row(
      s,
      entry: entryOf(rated),
      fit: fit,
      underLine:
          '${context.l10n.irGgufVersion(chosen.quant, vramGb(chosen.bytes))}'
          '${original == null ? '' : context.l10n.irInsteadOf(vramGb(original))}',
      warning: _useWarning(rated, fit),
      blocker: download.blocker,
      action: download.action,
      // The menu always: a pick that does not suit is picked back here.
      secondary: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _quantMenu(s, chosen, files),
          if (widget.fit?.suitable ?? true)
            ?openInComfyAction(ref, s.template, context.l10n),
        ],
      ),
      downloadKey: version.key,
      extra: [
        if (s.template != null) ...[
          const SizedBox(height: 4),
          Text(context.l10n.irUnetLoader, style: catalogRowDetail),
        ],
      ],
    );
  }

  /// What keeps [shown] (the pipeline, or the GGUF version shown) from
  /// running here once its files are on the disk: «Serve il nodo
  /// ComfyUI-GGUF», «Serve ComfyUI 0.48.0 o più nuovo (hai 0.46.0)». Said
  /// as the big card says it, only once ComfyUI's own facts are read:
  /// before, «ComfyUI è spento» would contradict the pill. Judged by those
  /// facts of now ([useBlockerOf]), never by [fit]'s, which the snapshot
  /// may have rated before they were read or before a repair. Only for a
  /// pick that [fit] says suits: one that does not has its reason in its
  /// pill. It never holds the download back: the files are of use once
  /// ComfyUI is repaired.
  String? _useWarning(ImageSuggestion shown, FitVerdict? fit) {
    if (fit == null || !fit.suitable) return null;
    final comfy = ref.watch(comfyFactsProvider);
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    if (comfy == null || profile == null) return null;
    return useBlockerOf(shown, profile, comfy);
  }

  /// The example on top of a tile; null for a row.
  Widget? _cover(ImageSuggestion s) {
    if (!widget.cover) return null;
    final sources = SuggestionCover(suggestion: s);
    final t = s.template;
    if (t == null) return sources;
    return TemplatePreview(
      name: t.name,
      video: videoFunctions.contains(s.function),
      ask: widget.preview,
      cover: true,
      fallback: sources,
      badge: context.l10n.irExampleFrom('ComfyUI'),
    );
  }

  /// The row: `CatalogRow` with [entry], the sources as its second line,
  /// what keeps it from running ([warning], [_useWarning]), the facts and
  /// [extra] under it, and the download of [downloadKey] under way.
  Widget _row(
    ImageSuggestion s, {
    required ModelCatalogEntry entry,
    required FitVerdict? fit,
    required String? underLine,
    required String? warning,
    required String? blocker,
    required Widget? action,
    required Widget? secondary,
    required String downloadKey,
    List<Widget> extra = const [],
  }) {
    final downloads = ref.watch(modelDownloadsProvider);
    final running = downloads.running;
    final job = running?.key == downloadKey ? running : null;
    final facts = factsLine(s, context.l10n);
    final total = job?.totalBytes;
    return CatalogRow(
      key: _rowKey,
      entry: entry,
      name: s.title,
      cover: _cover(s),
      fit: fit,
      gpuShortName: ref
          .watch(machineProfileProvider)
          .valueOrNull
          ?.usableGpu
          ?.shortName,
      sizeSource: 'Hugging Face',
      sizeLabel: '${vramGb(entry.downloadBytes)} GB',
      subtitle: sourcesLine(s),
      underLine: underLine,
      warning: warning,
      blocker: blocker,
      action: action,
      secondary: secondary,
      progressLine: job?.progressLineAt(ref.read(downloadClockProvider)()),
      progress: total == null || total <= 0
          ? null
          : (job!.doneBytes / total).clamp(0.0, 1.0),
      onCancel: job == null
          ? null
          : () => ref.read(modelDownloadsProvider.notifier).cancel(),
      failure: downloads.failures[downloadKey],
      note: downloads.notes[downloadKey],
      details: [
        if (facts != null) ...[
          const SizedBox(height: 4),
          Text(facts, style: catalogRowDetail),
        ],
        ...extra,
      ],
    );
  }

  /// The GGUF version a full model's row offers too (ruling R32): its
  /// line and pill, what keeps it from running ([_useWarning]), the menu
  /// of its quantizations (always) and its own download (only for a pick
  /// that suits).
  Widget _ggufOption(ImageSuggestion s, {required ModelFolderIndex? index}) {
    final files = _filesOf(s);
    final chosen = _chosen(s);
    final asVariant = _asVariant(s, chosen, files);
    final fit = _rate(asVariant);
    final version = _versionDownload(s, chosen, index);
    final download = _versionAction(s, chosen, version, fit);
    final downloads = ref.watch(modelDownloadsProvider);
    final job = downloads.running?.key == version.key
        ? downloads.running
        : null;
    final failure = downloads.failures[version.key];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                context.l10n.irAlsoGguf(chosen.quant, vramGb(chosen.bytes)),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
              if (fit case final fit?) FitPill(fit),
            ],
          ),
          if (s.template != null) ...[
            const SizedBox(height: 2),
            Text(context.l10n.irUnetLoader, style: catalogRowDetail),
          ],
          if (_useWarning(asVariant, fit) case final warning?) ...[
            const SizedBox(height: 4),
            Text(warning, style: catalogRowWarning),
          ],
          if (download.blocker case final blocker?) ...[
            const SizedBox(height: 4),
            Text(blocker, style: catalogRowWarning),
          ],
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [?download.action, _quantMenu(s, chosen, files)],
          ),
          if (job != null) ...[
            const SizedBox(height: 4),
            DownloadProgress(
              line: job.progressLineAt(ref.read(downloadClockProvider)()),
              progress: (job.totalBytes ?? 0) <= 0
                  ? null
                  : (job.doneBytes / job.totalBytes!).clamp(0.0, 1.0),
              onCancel: () =>
                  ref.read(modelDownloadsProvider.notifier).cancel(),
            ),
          ],
          if (failure != null) ...[
            const SizedBox(height: 4),
            Text(failure, style: catalogRowError),
          ],
        ],
      ),
    );
  }

  /// What [s]'s pipeline misses, judged by its own rule: a recipe's files
  /// by [recipeStateOf], a workflow's by [templateStateOf]; unknown while
  /// the disk ([index]) is not read.
  _Download _pipelineDownload(ImageSuggestion s, ModelFolderIndex? index) {
    final root = ref.watch(imageModelsFolderProvider).path;
    final recipe = s.recipe;
    if (recipe != null) {
      final state = index == null ? null : recipeStateOf(recipe, index);
      return (
        key: ModelDownloads.recipeKey(recipe.id),
        need: state == null ? null : needOfRecipeFiles(state.files),
        fetch: () => unawaited(
          ref
              .read(modelDownloadsProvider.notifier)
              .fetchRecipe(recipe, missing: state!.missing, root: root),
        ),
        note: null,
      );
    }
    final key = ModelDownloads.filesKey(s.id);
    final t = s.template;
    final state = t == null || !t.workflowRead || index == null
        ? null
        : templateStateOf(t, index, facts: null, comfyVersion: null);
    return (
      key: key,
      need: state == null
          ? null
          : needOfTemplateFiles(state, upTo: t!.sizeBytes),
      fetch: () => unawaited(
        ref.read(modelDownloadsProvider.notifier).fetchPinned(key, s.title, [
          for (final f in state!.missing) pinOfTemplateFile(f),
        ], root: root),
      ),
      note: state == null ? null : notReadLineOf(state) ?? subfolderLine(state),
    );
  }

  /// What the GGUF version [v] of [s] misses: the quant, in
  /// `unet/<its repository's name>/` (spec §12.3), and the pipeline's other
  /// files, each judged by its own rule; unknown while the disk ([index])
  /// is not read. All pinned at the click. Its download is the quant's own
  /// (review files-orphan-part): a broken Q8_0 leaves «Riprova», its
  /// progress and its failure on Q8_0, not on a Q6_K never started.
  _Download _versionDownload(
    ImageSuggestion s,
    GgufVariant v,
    ModelFolderIndex? index,
  ) {
    final row = s.kind == SuggestionKind.variant ? s.id : 'gguf:${s.id}';
    final key = ModelDownloads.filesKey('$row@${v.repo}/${v.path}');
    if (index == null) {
      return (key: key, need: null, fetch: () {}, note: null);
    }
    final dest = '${v.repo.split('/').last}/${v.path.split('/').last}';
    final gguf = needOfPlace(
      index,
      folder: 'unet',
      destPath: dest,
      bytes: v.bytes,
    );
    var others = const DownloadNeed();
    var pins = <PinRequest>[];
    final recipe = s.recipe;
    final t = s.template;
    if (recipe != null) {
      final files = [
        for (final f in recipeStateOf(recipe, index).files)
          if (!_diffusion(f.file.folder)) f,
      ];
      others = needOfRecipeFiles(files);
      // Never a file not read (a folder read only in part may hold it):
      // the size and the disk check leave it out too (C1, ruling R61).
      pins = [
        for (final f in files)
          if (!f.onDisk && !f.notRead) pinOfModelFile(f.file),
      ];
    } else if (t != null && t.workflowRead) {
      final state = templateStateOf(t, index, facts: null, comfyVersion: null);
      bool kept(TemplateFile f) => !_diffusion(f.directory);
      others = needOfTemplateFiles(state, only: kept);
      pins = [
        for (final f in state.missing)
          if (kept(f) && f.downloadable) pinOfTemplateFile(f),
      ];
    }
    final root = ref.watch(imageModelsFolderProvider).path;
    return (
      key: key,
      need: needOfAll([gguf, others]),
      fetch: () => unawaited(
        ref
            .read(modelDownloadsProvider.notifier)
            .fetchPinned(key, '${s.title} (GGUF ${v.quant})', [
              if (gguf.missing > 0)
                PinRequest(
                  folder: 'unet',
                  destPath: dest,
                  repo: v.repo,
                  revision: 'main',
                  repoPath: v.path,
                ),
              ...pins,
            ], root: root),
      ),
      // Its row says to pick the quant in ComfyUI's GGUF loader already.
      note: null,
    );
  }

  /// «Scarica questa versione · 14,8 GB» for the quant [v] as [fit] rates
  /// it: a pick that does not suit offers no download.
  ({Widget? action, String? blocker}) _versionAction(
    ImageSuggestion s,
    GgufVariant v,
    _Download version,
    FitVerdict? fit,
  ) => rowDownload(
    ref,
    key: version.key,
    need: version.need,
    suits: fit == null || fit.suitable,
    label: context.l10n.irDownloadVersion,
    spoken: context.l10n.irDownloadGgufOf(v.quant, s.title),
    spokenAgain: context.l10n.irRetryGgufOf(v.quant, s.title),
    fetch: version.fetch,
    l10n: context.l10n,
  );

  /// The quantization shown: the one picked in the menu, else the
  /// snapshot's.
  GgufVariant _chosen(ImageSuggestion s) {
    final picked = s.variant!;
    for (final v in [picked, ...s.otherQuants]) {
      if (v.quant == _quant) return v;
    }
    return picked;
  }

  /// The menu of [s]'s quantizations, biggest first, each with its size and
  /// how it fits now.
  Widget _quantMenu(
    ImageSuggestion s,
    GgufVariant chosen,
    List<({String folder, int? bytes})> files,
  ) {
    final options = [s.variant!, ...s.otherQuants]
      ..sort((a, b) {
        final ia = quantOrder.indexOf(a.quant);
        final ib = quantOrder.indexOf(b.quant);
        return (ia < 0 ? quantOrder.length : ia).compareTo(
          ib < 0 ? quantOrder.length : ib,
        );
      });
    return PopupMenuButton<String>(
      key: ValueKey('image.suggestion.quant.${s.id}'),
      tooltip: context.l10n.irChooseQuant,
      color: HudTheme.panel,
      initialValue: chosen.quant,
      onSelected: (quant) => setState(() => _quant = quant),
      itemBuilder: (context) => [
        for (final v in options)
          PopupMenuItem<String>(
            value: v.quant,
            // White on the panel, in both themes: the light theme's own
            // menu text is dark.
            child: Text(
              _quantWords(s, v, files),
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              chosen.quant,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            const SizedBox(width: 4),
            Icon(AppIcons.chevronDown, size: 15, color: Colors.white70),
          ],
        ),
      ),
    );
  }

  /// «Q8_0 · 8,4 GB · ci sta adesso».
  String _quantWords(
    ImageSuggestion s,
    GgufVariant v,
    List<({String folder, int? bytes})> files,
  ) {
    final fit = _rate(_asVariant(s, v, files));
    return '${v.quant} · ${vramGb(v.bytes)} GB'
        '${fit == null ? '' : ' · ${fit.inline}'}';
  }

  /// [s] as its GGUF version [v]: the quant in place of the diffusion model,
  /// the pipeline's other files beside it, its licence (spec §12.3).
  ImageSuggestion _asVariant(
    ImageSuggestion s,
    GgufVariant v,
    List<({String folder, int? bytes})> files,
  ) {
    final ofVariant = s.kind == SuggestionKind.variant;
    return ImageSuggestion(
      id: ofVariant ? s.id : 'gguf:${s.id}',
      kind: SuggestionKind.variant,
      function: s.function,
      title: s.title,
      maker: v.repo,
      sources: {...s.sources, SuggestionSource.unsloth},
      template: s.template,
      recipe: s.recipe,
      variant: v,
      otherQuants: s.otherQuants,
      hf: ofVariant ? s.hf : null,
      hb: ofVariant ? s.hb : null,
      downloadBytes:
          v.bytes +
          files
              .where((f) => !_diffusion(f.folder))
              .fold<int>(0, (sum, f) => sum + (f.bytes ?? 0)),
      peakVramBytes: templatePeakVram([
        for (final f in files)
          (
            folder: f.folder,
            bytes: _diffusion(f.folder) ? v.bytes : f.bytes ?? 0,
          ),
      ], video: videoFunctions.contains(s.function)),
      licence: s.licence,
      date: s.date,
      isNew: s.isNew,
    );
  }

  /// How [s] fits now, rated as the snapshot rates; null before the machine
  /// is read.
  FitVerdict? _rate(ImageSuggestion s) {
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    if (profile == null) return null;
    return fitOf(
      entryOf(s),
      profile,
      ref.watch(gpuNowProvider),
      software: SoftwareFacts(comfy: ref.watch(comfyFactsProvider)),
    );
  }
}

/// The top of a suggestion's tile with no example to show: its maker's
/// logo, big, on the night of the HUD, and the sources that suggested it
/// («ComfyUI», «Hugging Face», «unsloth», «Hugging Bay»), each a pill.
class SuggestionCover extends StatelessWidget {
  const SuggestionCover({super.key, required this.suggestion});

  final ImageSuggestion suggestion;

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    final video = videoFunctions.contains(s.function);
    return Container(
      key: ValueKey('image.suggestion.cover.${s.id}'),
      height: templateCoverHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            HudTheme.indigo.withValues(alpha: 0.30),
            HudTheme.violet.withValues(alpha: 0.18),
          ],
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: ModelMark(
              model: entryOf(s).maker,
              size: 48,
              fallback: Icon(
                video ? AppIcons.fileVideo : AppIcons.fileImage,
                size: 36,
                color: Colors.white38,
              ),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final source in SuggestionSource.values)
                  if (s.sources.contains(source)) CoverBadge(source.label),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
