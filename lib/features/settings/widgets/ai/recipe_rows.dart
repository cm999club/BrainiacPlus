import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/image_engine/comfy_templates.dart' show NodeFacts;
import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/model_catalog/machine_profile.dart';
import '../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../core/model_catalog/recipe_state.dart';
import '../../../../core/services/comfyui_client.dart';
import '../../../../core/services/engine_live.dart';
import '../../../../core/services/image_models_catalog.dart';
import '../../../../core/theme/app_icons.dart';
import '../../models/extended_settings.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/image_engine_providers.dart';
import '../../providers/image_models_providers.dart';
import '../../providers/image_trial_controller.dart';
import '../../providers/machine_providers.dart';
import '../../providers/model_downloads_provider.dart';
import '../../providers/ollama_jobs_provider.dart';
import '../../providers/reader_vram_provider.dart' show ReaderMeasure;
import '../settings_action.dart';
import '../settings_text.dart';
import 'catalog_row.dart';
import 'gpu_block_note.dart';
import 'image_engine/trial_panel.dart';
import 'model_params/param_controls.dart';
import 'model_rating_colors.dart' show inUseLabelColor;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// One recipe of the card with how it fits this machine now.
typedef _Rated = (ModelCatalogEntry, FitVerdict);

/// The line under a recipe whose text encoder is a vision-language model:
/// it reads images inside ComfyUI, never for the chat. The reader is named
/// by its card, never by where it stands: these rows are also on the page
/// «Funzioni di ComfyUI», where no reader is (ruling R35).
const vlmEncoderNote =
    'Il suo encoder è un modello che vede (Qwen-VL): in ComfyUI può scrivere '
    'un prompt da una foto. Per la chat usa il lettore di «Leggere le '
    'immagini».';

/// «Ricette», on the page «Funzioni di ComfyUI» (spec
/// 2026-11-20-images-settings, where they were in «Creare immagini»): the
/// ComfyUI pipelines of the curated catalog, each with its state from the
/// disk and from ComfyUI's loaders ([recipeStatesProvider]), how it fits
/// this machine now ([fitOf], with ComfyUI's own facts and what a trial
/// measured of it), its licence chip and its action. The ones whose files
/// are all on the disk first, then up to three more; the rest under
/// «Mostra tutti (N)», where the ones that do not suit stand with their
/// reason.
///
/// A download only on a click whose label names what is missing
/// («Scarica i mancanti · 19 GB»), through the one slot of the app
/// ([modelDownloadsProvider]): its progress and «Annulla» on its row, a
/// failure left there, «Riprova» when it can resume. A recipe that fits
/// only once the GPU is free brings the one button that frees it
/// ([GpuBlockNote]): «Ferma DS4», or «Libera la VRAM di ComfyUI».
///
/// A ready recipe has «Usa» — an image recipe only: a video recipe is not
/// the app's image model (ruling R41) — and «Prova» (spec §14), through the
/// app's one trial controller: while its own trial runs, «Ferma la prova»
/// and how it goes; once it ended, how, until the next. The image is on
/// the big card of ComfyUI, whichever button started the trial
/// ([TrialPanel]).
class RecipeRows extends ConsumerStatefulWidget {
  const RecipeRows({super.key});

  @override
  ConsumerState<RecipeRows> createState() => _RecipeRowsState();
}

class _RecipeRowsState extends ConsumerState<RecipeRows> {
  /// What the last «Ferma …» or «Togli …» said.
  ({bool ok, String message})? _freed;

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    // Nothing to rate on until the machine is read.
    if (profile == null) return const SizedBox.shrink();
    final read = ref.watch(recipeStatesProvider);
    final states = read.valueOrNull;
    if (states == null) {
      return Text(
        read.hasError ? context.l10n.rrCantRead : context.l10n.rrReading,
        style: SettingsText.helper,
      );
    }
    final now = ref.watch(gpuNowProvider);
    final software = SoftwareFacts(comfy: ref.watch(comfyFactsProvider));
    // What a trial measured takes the place of the estimate (spec §14.2).
    final measures = ref.watch(recipeVramProvider);
    final stateOf = {for (final s in states) s.recipe.id: s};
    // Every file on the disk: ready, or waiting only for ComfyUI to see it.
    // Either way nothing is left to download, and the row comes first. A
    // file not read (its folder read only in part) is not known to be.
    final onDiskIds = {
      for (final s in states)
        if (s.files.isNotEmpty && s.missing.isEmpty && s.notRead.isEmpty)
          s.recipe.id,
    };
    final rated = <_Rated>[
      for (final s in states)
        (
          s.recipe,
          fitOf(
            s.recipe,
            profile,
            now,
            software: software,
            measuredVramBytes: measures[s.recipe.id],
            installed: onDiskIds.contains(s.recipe.id),
          ),
        ),
    ];
    final suitable = [
      for (final r in rated)
        if (r.$2.listed && r.$2.suitable) r,
    ];
    final unsuitable = [
      for (final r in rated)
        if (r.$2.listed && !r.$2.suitable) r,
    ];
    if (suitable.isEmpty && unsuitable.isEmpty) return const SizedBox.shrink();

    _Rated ratedOf(ModelCatalogEntry e) =>
        rated.firstWhere((r) => identical(r.$1, e));
    final picked = suggestionsFor(
      rated,
      installedIds: onDiskIds,
      gpuHeld: now?.holder != null,
      take: onDiskIds.length + 3,
    );
    // The ones on the disk first, then up to three to download.
    final top = [
      for (final e in picked)
        if (onDiskIds.contains(e.id)) ratedOf(e),
      ...[
        for (final e in picked)
          if (!onDiskIds.contains(e.id)) ratedOf(e),
      ].take(3),
    ];
    final rest = [
      for (final r in suitable)
        if (!top.any((t) => identical(t.$1, r.$1))) r,
    ];
    final holder = now?.holder;
    // Null for a program the app does not run: it never stops one. ComfyUI
    // holding the GPU brings «Libera la VRAM di ComfyUI».
    final block = holder == null ? null : freeingBlockFor(holder);
    bool atRest(List<_Rated> rows) =>
        rows.any((r) => r.$2.fit == Fit.fitsWhenStopped);
    final noteOnTop = block != null && atRest(top);
    final noteInAll = block != null && !noteOnTop && atRest(rest);

    // What a row adds once one shown above it is downloaded.
    final order = [...top, ...rest, ...unsuitable];
    final after = <String, String>{};
    for (var i = 0; i < order.length; i++) {
      final state = stateOf[order[i].$1.id]!;
      for (var j = 0; j < i; j++) {
        final line = afterLine(state, stateOf[order[j].$1.id]!);
        if (line != null) {
          after[state.recipe.id] = line;
          break;
        }
      }
    }

    final root = ImageModelsCatalog.defaultRoot();
    final index = ref.watch(modelFolderIndexProvider).valueOrNull;
    // What a trial's plan reads (as the trial controller does): the files
    // the loaders list, only from ComfyUI as the image engine at an address
    // the loopback rule takes, and the nodes of this ComfyUI.
    final (backend, endpoint) = ref.watch(
      extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
    );
    final loaderNames =
        backend == ExtendedAppSettings.imageBackendComfyui &&
            ComfyUiClient.refusalFor(endpoint) == null
        ? ref.watch(comfyLoadersProvider(endpoint)).valueOrNull?.names
        : null;
    final nodes = ref.watch(comfyNodeFactsProvider);
    final c = _RowContext(
      inUseId: recipeForImageModel(
        ref.watch(extendedSettingsProvider.select((s) => s.imageModel)),
      )?.id,
      root: root,
      rootExists: index?.rootExists ?? true,
      rootIsLink: index?.rootIsLink ?? false,
      diskFree: ref.watch(diskFreeProvider(root)).valueOrNull,
      gpuShortName: profile.usableGpu?.shortName,
      after: after,
      trial: ref.watch(imageTrialProvider),
      index: index,
      loaderNames: loaderNames,
      nodesRead: nodes.hasValue || nodes.hasError,
      nodes: nodes.valueOrNull,
    );
    Widget rowOf(_Rated r) => _row(r, stateOf[r.$1.id]!, c);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.rrRecipes,
          style: TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        for (final r in top) ...[rowOf(r), const SizedBox(height: 6)],
        if (noteOnTop) _gpuNote(block),
        ParamExpansion(
          id: 'image.recipes.all',
          title: context.l10n.rrShowAll(
            '${suitable.length + unsuitable.length}',
          ),
          children: [
            for (final r in rest) ...[rowOf(r), const SizedBox(height: 6)],
            if (noteInAll) _gpuNote(block),
            if (unsuitable.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(context.l10n.rrUnsuitable, style: SettingsText.fieldLabel),
              const SizedBox(height: 6),
              for (final r in unsuitable) ...[
                rowOf(r),
                const SizedBox(height: 6),
              ],
            ],
            Text(
              context.l10n.rrCheckedOn(checkedOnIt(imageCatalogCheckedOn)),
              style: SettingsText.detail,
            ),
          ],
        ),
      ],
    );
  }

  Widget _row(_Rated rated, RecipeState state, _RowContext c) {
    final (recipe, fit) = rated;
    final key = ModelDownloads.recipeKey(recipe.id);
    final downloads = ref.watch(modelDownloadsProvider);
    final running = downloads.running;
    final job = running?.key == key ? running : null;
    final missing = sizeGb(state.missingBytes);

    Widget? action;
    Widget? trial;
    var trialLines = const <Widget>[];
    String? blocker;
    // A recipe that does not suit has its reason in its pill, and nothing
    // to do; one without files (gated) has nothing to fetch either.
    if (fit.suitable && state.files.isNotEmpty) {
      if (state.ready) {
        if (c.inUseId == recipe.id) {
          action = Semantics(
            label: context.l10n.rrInUse(recipe.title),
            excludeSemantics: true,
            child: Text(
              context.l10n.machineInUse,
              style: TextStyle(
                // As «In uso» of the readers: a quarter lighter, for the
                // row.
                color: Color.lerp(inUseLabelColor, Colors.white, 0.25),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
        } else if (recipe.purpose != ModelPurpose.textToVideo) {
          // The app's image model makes images (ruling R41): a video
          // recipe has «Prova» only.
          blocker = fit.useBlocker;
          final use = blocker == null ? () => _use(recipe) : null;
          action = _named(
            context.l10n.rrUseRecipe(recipe.title),
            use,
            SettingsAction(
              label: context.l10n.rrUse,
              weight: ActionWeight.quiet,
              onPressed: use,
            ),
          );
        }
        (trial, trialLines) = _trial(recipe, fit, c, said: blocker);
      } else if (state.missing.isNotEmpty && job == null) {
        final installing = ref.watch(
          ollamaJobsProvider.select((j) => j.installing),
        );
        final inTheWay = state.conflict;
        blocker = c.rootIsLink
            ? context.l10n.rrRootLink(c.root)
            : !c.rootExists
            ? context.l10n.rrRootMissing(c.root)
            // Never overwritten: the others would download, then this one
            // would stop the recipe, at every try.
            // Where it sits, which may be where ComfyUI reads first (C5).
            : inTheWay != null
            ? context.l10n.rrInTheWay(
                '${inTheWay.conflict}',
                inTheWay.conflictIn ?? inTheWay.file.folder,
              )
            : fit.downloadBlocker ??
                  diskVerdict(
                    missingBytes: state.missingBytes,
                    freeBytes: c.diskFree,
                  ) ??
                  (running != null
                      ? context.l10n.rrOtherDownload(running.label)
                      : installing
                      ? context.l10n.rrOllamaInstalling
                      : null);
        // The .part of an interrupted try waits on the disk.
        final again = downloads.resumable.contains(key);
        final onPressed = blocker == null ? () => _fetch(recipe, state) : null;
        action = _named(
          again
              ? context.l10n.rrRetryTitle(recipe.title, missing)
              : context.l10n.rrFetchTitle(recipe.title, missing),
          onPressed,
          SettingsAction(
            label: again
                ? context.l10n.rrRetry(missing)
                : context.l10n.rrFetch(missing),
            icon: again ? AppIcons.refresh : AppIcons.download,
            onPressed: onPressed,
          ),
        );
      }
    }

    final after = c.after[recipe.id];
    final total = job?.totalBytes;
    return CatalogRow(
      key: ValueKey('image.recipe.row.${recipe.id}'),
      entry: recipe,
      name: recipe.title,
      fit: fit,
      // A trial's measure: the whole of it ran in the GPU.
      measured: fit.measured
          ? ReaderMeasure(totalBytes: fit.needBytes, gpuBytes: fit.needBytes)
          : null,
      gpuShortName: c.gpuShortName,
      sizeSource: 'Hugging Face',
      action: action,
      secondary: trial,
      // A folder that was not read says nothing of what it holds.
      underLine: state.files.isEmpty || !c.rootExists ? null : state.headline,
      blocker: blocker,
      progressLine: job?.progressLineAt(ref.read(downloadClockProvider)()),
      progress: total == null || total <= 0
          ? null
          : (job!.doneBytes / total).clamp(0.0, 1.0),
      onCancel: job == null
          ? null
          : () => ref.read(modelDownloadsProvider.notifier).cancel(),
      failure: downloads.failures[key],
      note: downloads.notes[key],
      details: [
        ...trialLines,
        if (after != null) ...[
          const SizedBox(height: 4),
          Text(after, style: catalogRowDetail),
        ],
        if (recipe.vlmEncoder) ...[
          const SizedBox(height: 4),
          Text(context.l10n.rrVlmNote, style: catalogRowDetail),
        ],
        // A file that came some other way left its .part in the app's
        // downloads folder: room taken for nothing, said and removable.
        if (state.leftoverBytes > 0 && job == null) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                context.l10n.rrLeftover(sizeGb(state.leftoverBytes)),
                style: catalogRowDetail,
              ),
              _named(
                context.l10n.rrDropLeftover(recipe.title),
                running == null ? () => _dropLeftovers(state) : null,
                SettingsAction(
                  label: context.l10n.omDelete,
                  icon: AppIcons.delete,
                  weight: ActionWeight.quiet,
                  onPressed: running == null
                      ? () => _dropLeftovers(state)
                      : null,
                ),
              ),
            ],
          ),
        ],
        if (state.files.isNotEmpty)
          // Its own see-through Material: the row's tinted box would hide
          // the expander's ink, and Material says so.
          Material(
            type: MaterialType.transparency,
            child: ParamExpansion(
              id: 'image.recipe.${recipe.id}.files',
              title: context.l10n.rrFiles('${state.files.length}'),
              children: [
                for (final f in state.files)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      _fileLine(f, context.l10n),
                      style: catalogRowDetail,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// «Prova» of a ready recipe, and the lines it adds under the row (spec
  /// §14.2). One trial at a time for the whole app: while this recipe's
  /// trial runs, «Ferma la prova» and how it goes; while another runs,
  /// «Prova» waits. Once its trial ended, how, until the next. It waits,
  /// and says why, for what «Usa» waits for ([FitVerdict.useBlocker]),
  /// then by [trialCheckOf]; never twice what the row says already: the
  /// blocker of «Usa» ([said]), or the GPU note under the list.
  (Widget, List<Widget>) _trial(
    ModelCatalogEntry recipe,
    FitVerdict fit,
    _RowContext c, {
    String? said,
  }) {
    final trial = c.trial;
    final ours = trial.recipeId == recipe.id;
    final key = ValueKey('image.recipe.${recipe.id}.trial');
    final lineKey = ValueKey('image.recipe.${recipe.id}.trial.line');
    if (trialUnderWay(trial.phase) && ours) {
      void stop() => unawaited(ref.read(imageTrialProvider.notifier).stop());
      return (
        _named(
          context.l10n.rrStopTrialOf(recipe.title),
          stop,
          SettingsAction(
            key: key,
            label: context.l10n.rrStopTrial,
            icon: AppIcons.circleStop,
            weight: ActionWeight.quiet,
            onPressed: stop,
          ),
        ),
        [
          const SizedBox(height: 4),
          Text(
            trialLineOf(trial, context.l10n) ?? context.l10n.trialUnderWay,
            key: lineKey,
            style: catalogRowDetail,
          ),
        ],
      );
    }
    final software = fit.useBlocker;
    final check = trialUnderWay(trial.phase)
        ? TrialCheck.waits
        : software != null
        ? TrialCheck.because(software)
        : trialCheckOf(fit: fit, plan: c.planOf(recipe, context.l10n));
    final go = check.canRun ? () => _try(recipe) : null;
    final ended = ours ? trialLineOf(trial, context.l10n) : null;
    final why = check.why;
    return (
      _named(
        context.l10n.rrTryTitle(recipe.title),
        go,
        SettingsAction(
          key: key,
          label: context.l10n.rtTry,
          icon: AppIcons.flaskConical,
          weight: ActionWeight.quiet,
          onPressed: go,
        ),
      ),
      [
        if (ended != null) ...[
          const SizedBox(height: 4),
          Text(
            ended,
            key: lineKey,
            style: trial.phase == TrialPhase.failed
                ? catalogRowError
                : catalogRowDetail,
          ),
        ],
        if (why != null && why != said) ...[
          const SizedBox(height: 4),
          Text(
            why,
            key: ValueKey('image.recipe.${recipe.id}.trial.why'),
            style: catalogRowWarning,
          ),
        ],
      ],
    );
  }

  /// «Prova»: [recipe] through the app's one trial controller, which goes
  /// on when the page closes.
  void _try(ModelCatalogEntry recipe) =>
      unawaited(ref.read(imageTrialProvider.notifier).run(recipe));

  /// «vae/ae.safetensors · 0,3 GB · c'è», «… · manca», «… · non letto» (its
  /// folder read only in part), or why it cannot go there.
  static String _fileLine(RecipeFileState f, AppLocalizations t) {
    final what = f.onDisk
        ? t.rrPresent
        : f.conflict ?? (f.notRead ? t.rrNotRead : t.rrMissing);
    return '${f.file.folder}/${f.file.path} · ${sizeGb(f.file.bytes)} GB · '
        '$what';
  }

  /// [child] read as [label] (the recipe it is for, with the size): one
  /// node, its tap the button's.
  Widget _named(String label, VoidCallback? onPressed, Widget child) =>
      Semantics(
        label: label,
        button: true,
        enabled: onPressed != null,
        onTap: onPressed,
        excludeSemantics: true,
        child: child,
      );

  Widget _gpuNote(GpuBlock block) {
    final freed = _freed;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GpuBlockNote(
            block: block,
            onStart: () => setState(() => _freed = null),
            onResult: (result) {
              if (mounted) setState(() => _freed = result);
            },
          ),
          if (freed != null)
            Text(
              freed.message,
              style: freed.ok
                  ? SettingsText.detail
                  : TextStyle(color: SettingsText.errorColor, fontSize: 12),
            ),
        ],
      ),
    );
  }

  /// The recipe becomes the image model: `recipe:<id>`.
  void _use(ModelCatalogEntry recipe) {
    final settings = ref.read(extendedSettingsProvider);
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(imageModel: 'recipe:${recipe.id}'));
  }

  /// «Elimina»: the `.part`s of files already on the disk go, and the
  /// folder and its disk are read again.
  void _dropLeftovers(RecipeState state) => dropLeftovers(ref, state.leftovers);

  /// Fetches only what is missing, into ComfyUI's models folder.
  void _fetch(ModelCatalogEntry recipe, RecipeState state) {
    unawaited(
      ref
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(
            recipe,
            missing: state.missing,
            root: ImageModelsCatalog.defaultRoot(),
          ),
    );
  }
}

/// What every row of the card reads the same.
class _RowContext {
  const _RowContext({
    required this.inUseId,
    required this.root,
    required this.rootExists,
    required this.rootIsLink,
    required this.diskFree,
    required this.gpuShortName,
    required this.after,
    required this.trial,
    required this.index,
    required this.loaderNames,
    required this.nodesRead,
    required this.nodes,
  });

  /// The app's one trial: the last, or the one under way.
  final TrialState trial;

  /// What the plan of a trial reads ([trialPlanOf]): the models folder,
  /// the files the loaders list, and this ComfyUI's nodes once they are
  /// read ([nodesRead]; null then: ComfyUI did not say).
  final ModelFolderIndex? index;
  final Map<String, Set<String>>? loaderNames;
  final bool nodesRead;
  final NodeFacts? nodes;

  /// The trial of [recipe] on this machine; null while ComfyUI's nodes are
  /// still being read.
  TrialPlan? planOf(ModelCatalogEntry recipe, [AppLocalizations? l10n]) =>
      nodesRead
      ? trialPlanOf(
          recipe,
          index: index,
          loaderNames: loaderNames,
          nodes: nodes,
          l10n: l10n,
        )
      : null;

  /// The recipe the saved image model stands for.
  final String? inUseId;

  /// ComfyUI's models folder, where the files go.
  final String root;

  /// The app never creates it: without it nothing downloads.
  final bool rootExists;

  /// It is a link, which the app never follows.
  final bool rootIsLink;

  /// Free bytes on its disk; null when unread.
  final int? diskFree;
  final String? gpuShortName;

  /// Per recipe, what it adds after one shown above it.
  final Map<String, String> after;
}
