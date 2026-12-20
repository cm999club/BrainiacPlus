import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_templates.dart';
import '../../../../../core/image_engine/image_functions.dart';
import '../../../../../core/image_engine/image_suggestions.dart';
import '../../../../../core/model_catalog/figures.dart';
import '../../../../../core/model_catalog/fit.dart';
import '../../../../../core/model_catalog/machine_profile.dart';
import '../../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../../core/model_catalog/recipe_state.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../../providers/machine_providers.dart';
import '../../../providers/model_downloads_provider.dart';
import '../catalog_row.dart';
import '../model_params/param_controls.dart';
import 'row_download.dart';

/// The functions whose workflows make video: 3 GB more at their peak
/// (spec 2026-11-23-image-engine-deck, §15).
const videoFunctions = {
  ImageFunction.textToVideo,
  ImageFunction.imageToVideo,
  ImageFunction.videoTools,
};

/// One built-in workflow of ComfyUI on this machine, as the page
/// «Funzioni» lists it (spec §10.3).
class TemplateFacts {
  const TemplateFacts({
    required this.state,
    required this.suggestion,
    required this.function,
    this.fit,
    this.comfyVersion,
  });

  /// Where it stands, judged with the sizes Hugging Face said when it said
  /// them: a file of another size on the disk is not it.
  final TemplateState state;

  /// The row as `CatalogRow` rates it ([entryOf]): its maker, its licence,
  /// what its files weigh and its peak.
  final ImageSuggestion suggestion;
  final ImageFunction function;

  /// How it fits now; null while one of its files has no known size: no
  /// pill rather than a made-up one.
  final FitVerdict? fit;

  /// The ComfyUI it was judged against: «(hai 0.46.0)».
  final String? comfyVersion;

  ComfyTemplate get template => state.template;

  bool get ready => state.readiness == TemplateReadiness.ready;

  /// What a download of its missing files would bring: «fino a» its own
  /// size while Hugging Face has not said theirs.
  DownloadNeed get need => needOfTemplateFiles(state, upTo: template.sizeBytes);
}

/// [t] on this machine (spec §10.3 and §15): its state with [index], [facts]
/// and [comfyVersion], the sizes taken from [sized] (the same workflow as
/// the suggestions sized it from Hugging Face's `paths-info`) when there;
/// its pill only when every file's size is known, from Hugging Face or from
/// the file on the disk; its licence and repository from [known] (its
/// suggestion), else its licence from [recipeLicence] (the app's recipe
/// with the same files: a ready workflow is never among the suggestions),
/// else «licenza non letta» ([licenceOf] without an id).
TemplateFacts templateFactsOf(
  ComfyTemplate t, {
  required ModelFolderIndex index,
  required NodeFacts? facts,
  required String? comfyVersion,
  ComfyTemplate? sized,
  ImageSuggestion? known,
  ModelLicence? recipeLicence,
  MachineProfile? profile,
  GpuNow? now,
  SoftwareFacts software = const SoftwareFacts(),
}) {
  final template = sized != null && sized.workflowRead ? sized : t;
  final state = templateStateOf(
    template,
    index,
    facts: facts,
    comfyVersion: comfyVersion,
  );
  final function = functionOf(t.category, t.tags);
  final sizes = <({String folder, int bytes})>[];
  for (final f in template.files) {
    final bytes = f.bytes ?? _bytesOnDisk(index, f);
    if (bytes == null) break;
    sizes.add((folder: f.directory, bytes: bytes));
  }
  final allKnown =
      template.workflowRead &&
      template.files.isNotEmpty &&
      sizes.length == template.files.length;
  final suggestion = ImageSuggestion(
    id: 'comfy:${t.name}',
    kind: SuggestionKind.pipeline,
    function: function,
    title: t.title,
    maker: makerOf(t),
    sources: known?.sources ?? const {SuggestionSource.comfy},
    template: template,
    // A GGUF version's repository is unsloth's, not the workflow's.
    hf: known?.kind == SuggestionKind.pipeline ? known?.hf : null,
    hb: known?.kind == SuggestionKind.pipeline ? known?.hb : null,
    downloadBytes: allKnown
        ? sizes.fold<int>(0, (sum, f) => sum + f.bytes)
        : null,
    peakVramBytes: allKnown
        ? templatePeakVram(sizes, video: videoFunctions.contains(function))
        : 0,
    licence: known?.licence ?? recipeLicence ?? licenceOf(null),
    date: t.date,
  );
  return TemplateFacts(
    state: state,
    suggestion: suggestion,
    function: function,
    fit: allKnown && profile != null
        ? fitOf(
            entryOf(suggestion),
            profile,
            now,
            software: software,
            installed: state.readiness == TemplateReadiness.ready,
          )
        : null,
    comfyVersion: comfyVersion,
  );
}

/// The first model [t] names, for its logo; null when it names none
/// («None» is how ComfyUI's index says none).
String? makerOf(ComfyTemplate t) =>
    t.models.where((m) => m.trim().isNotEmpty && m != 'None').firstOrNull;

/// The size of [f]'s file on the disk, by its name in its folder pair.
int? _bytesOnDisk(ModelFolderIndex index, TemplateFile f) => index
    .inFolder(f.directory)
    .where((x) => x.relPath == f.name || x.relPath.endsWith('/${f.name}'))
    .firstOrNull
    ?.bytes;

/// Where the files of [s] that ComfyUI does not find by their name sit, and
/// how to use them (ruling R58): «Il file c'è in diffusion_models/wan22/:
/// in ComfyUI sceglilo nel caricatore»; for more, «2 file ci sono in
/// sottocartelle (diffusion_models/wan22/, vae/wan/): in ComfyUI sceglili
/// nel caricatore». Null when there is none.
String? subfolderLine(TemplateState s, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final copies = s.inSubfolder;
  if (copies.isEmpty) return null;
  if (copies.length == 1) return t.irOneInSubfolder(copies.single.folder);
  final folders = {for (final c in copies) c.folder}.join(', ');
  return t.irManyInSubfolders(folders, copies.length);
}

/// «1 file non letto: la cartella loras ha più di 400 file, la app ne
/// legge 400» for the files of [s] in a folder read only in part (ruling
/// R61, [notReadLine]); null when there is none.
String? notReadLineOf(TemplateState s) =>
    s.notRead.isEmpty ? null : notReadLine(s.notRead.length, s.notReadIn);

/// The row's state, the worst that holds (spec §10.3).
String stateLine(TemplateFacts f, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final s = f.state;
  return switch (s.readiness) {
    TemplateReadiness.ready => t.irReady,
    TemplateReadiness.inSubfolder => subfolderLine(s, t)!,
    TemplateReadiness.filesNotRead => notReadLineOf(s)!,
    TemplateReadiness.missingFiles => needLine(f.need, t)!,
    TemplateReadiness.missingNode => t.irNeedsNode('${s.missingNode}'),
    TemplateReadiness.unread => t.irUnread,
    TemplateReadiness.tooOld => t.irTooOld(
      '${f.template.minComfy}',
      '${f.comfyVersion}',
    ),
  };
}

/// A preview's place while there is none: the kind of file it makes.
class _NoPreview extends StatelessWidget {
  const _NoPreview({
    required this.video,
    this.cover = false,
    this.height = templateCoverHeight,
  });

  final bool video;
  final bool cover;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: cover ? double.infinity : 64,
    height: cover ? height : 64,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Icon(
      video ? AppIcons.fileVideo : AppIcons.fileImage,
      size: cover ? 36 : 22,
      color: Colors.white38,
    ),
  );
}

/// How tall a preview is on a tile of a grid.
const templateCoverHeight = 150.0;

/// One workflow of ComfyUI on the page «Funzioni» (spec §10.4): its preview
/// (64 px, from ComfyUI, kept in memory), its title as ComfyUI writes it,
/// its maker's logo, its state, its pill and its licence as `CatalogRow`
/// draws them; «Scarica i mancanti · 19,4 GB» through the one slot of the
/// app, pinned at the click, and «Apri in ComfyUI».
///
/// A file the app does not download, or one whose place another file of
/// the same name holds, gets no «Scarica»: the row says why, and ComfyUI
/// opens the workflow. A file on the disk only in a subfolder is never
/// downloaded again: the row says where it is and to pick it in ComfyUI's
/// loader ([subfolderLine]).
class TemplateRow extends ConsumerWidget {
  const TemplateRow({
    super.key,
    required this.facts,
    this.preview = true,
    this.cover = false,
  });

  final TemplateFacts facts;

  /// Whether ComfyUI answers now: only then is its preview asked.
  final bool preview;

  /// A tile of a grid: the preview big on top ([templateCoverHeight]), not
  /// 64 px beside the name.
  final bool cover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = facts.template;
    final state = facts.state;
    final key = ModelDownloads.filesKey('comfy:${t.name}');
    final downloads = ref.watch(modelDownloadsProvider);
    final running = downloads.running;
    final job = running?.key == key ? running : null;
    final root = ref.watch(imageModelsFolderProvider).path;
    final fit = facts.fit;
    final download = rowDownload(
      ref,
      key: key,
      need: facts.need,
      suits: fit == null || fit.suitable,
      label: context.l10n.irDownloadMissing,
      spoken: context.l10n.irDownloadMissingOf(t.title),
      spokenAgain: context.l10n.irRetryTitle(t.title),
      fetch: () => _fetch(ref, key, root),
      l10n: context.l10n,
    );

    final s = facts.suggestion;
    final known = s.downloadBytes;
    final extraMissing = state.readiness == TemplateReadiness.missingFiles
        ? null
        : needLine(facts.need, context.l10n);
    // Files not read, or copies in subfolders, beside a worse state: said
    // under it.
    final extraNotRead = state.readiness == TemplateReadiness.filesNotRead
        ? null
        : notReadLineOf(state);
    final extraSubfolder = state.readiness == TemplateReadiness.inSubfolder
        ? null
        : subfolderLine(state, context.l10n);
    final total = job?.totalBytes;
    return CatalogRow(
      key: ValueKey('image.template.row.${t.name}'),
      entry: entryOf(s),
      name: t.title,
      fit: fit,
      gpuShortName: ref
          .watch(machineProfileProvider)
          .valueOrNull
          ?.usableGpu
          ?.shortName,
      sizeSource: 'Hugging Face',
      showSize: known != null,
      sizeLabel: known == null ? null : '${vramGb(known)} GB',
      leading: cover
          ? null
          : TemplatePreview(
              name: t.name,
              video: videoFunctions.contains(facts.function),
              ask: preview,
            ),
      cover: cover
          ? TemplatePreview(
              name: t.name,
              video: videoFunctions.contains(facts.function),
              ask: preview,
              cover: true,
            )
          : null,
      subtitle: _kindLine(t),
      underLine: stateLine(facts, context.l10n),
      blocker: download.blocker,
      action: download.action,
      secondary: openInComfyAction(ref, t, context.l10n),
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
        if (extraMissing != null) ...[
          const SizedBox(height: 4),
          Text(extraMissing, style: catalogRowDetail),
        ],
        if (extraNotRead != null) ...[
          const SizedBox(height: 4),
          Text(extraNotRead, style: catalogRowDetail),
        ],
        if (extraSubfolder != null) ...[
          const SizedBox(height: 4),
          Text(extraSubfolder, style: catalogRowDetail),
        ],
        if (state.int8) ...[
          const SizedBox(height: 4),
          Text(context.l10n.irInt8, style: catalogRowDetail),
        ],
        if (t.files.isNotEmpty)
          // Its own see-through Material: the row's tinted box would hide
          // the expander's ink.
          Material(
            type: MaterialType.transparency,
            child: ParamExpansion(
              id: 'image.template.${t.name}.files',
              title: context.l10n.irFiles(t.files.length),
              children: [
                for (final f in t.files)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      _fileLine(f, state, context.l10n),
                      style: catalogRowDetail,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// The models the workflow names («Wan2.2 · Wan»), else its category in
  /// ComfyUI's index.
  static String _kindLine(ComfyTemplate t) {
    final models = [
      for (final m in t.models)
        if (m.trim().isNotEmpty && m != 'None') m,
    ];
    return models.isEmpty ? t.category : models.join(' · ');
  }

  /// «diffusion_models/z_image_turbo_bf16.safetensors · 11,5 GB · manca»;
  /// a copy in a subfolder, «c'è in diffusion_models/wan22/: sceglilo nel
  /// caricatore»; another file of the name in its way, «esiste già un … diverso
  /// in unet», with the folder it sits in.
  static String _fileLine(
    TemplateFile f,
    TemplateState state,
    AppLocalizations t,
  ) {
    final bytes = f.bytes;
    final size = bytes == null ? '' : ' · ${vramGb(bytes)} GB';
    final copy = state.inSubfolder.where((c) => c.file == f).firstOrNull;
    final otherIn = state.conflictIn[f];
    final what = copy != null
        ? t.irFileInSubfolder(copy.folder)
        : state.notRead.contains(f)
        ? t.irFileNotRead
        : !state.missing.contains(f)
        ? t.irFileThere
        : state.conflicts.contains(f)
        ? (otherIn == null
              ? t.irFileOther(f.name)
              : t.irFileOtherIn(f.name, otherIn))
        : f.downloadable
        ? t.irFileMissing
        : t.irFileNotOurs;
    return '${f.directory}/${f.name}$size · $what';
  }

  /// Fetches the missing files into ComfyUI's models folder [root], each
  /// pinned to a commit at the click (spec §13.1): its folder, its name,
  /// and where the workflow says it comes from.
  void _fetch(WidgetRef ref, String key, String root) {
    final t = facts.template;
    unawaited(
      ref.read(modelDownloadsProvider.notifier).fetchPinned(key, t.title, [
        for (final f in facts.state.missing) pinOfTemplateFile(f),
      ], root: root),
    );
  }
}

/// A workflow's preview, from ComfyUI (`/templates/<name>-1.webp`): 64 px
/// beside a row, or the whole width of a tile, [templateCoverHeight] tall
/// ([cover]); still on its first frame (the video ones are animated). While
/// there is none, [fallback], else the kind of file it makes.
class TemplatePreview extends ConsumerWidget {
  const TemplatePreview({
    super.key,
    required this.name,
    required this.video,
    required this.ask,
    this.cover = false,
    this.coverHeight = templateCoverHeight,
    this.fallback,
    this.badge,
  });

  final String name;
  final bool video;

  /// Whether to ask ComfyUI for it: only while it answers.
  final bool ask;
  final bool cover;

  /// How tall it is as a [cover]: a strip of examples is lower.
  final double coverHeight;
  final Widget? fallback;

  /// Over the image, at its bottom left, only when there is one: «Esempio
  /// da ComfyUI».
  final String? badge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final none =
        fallback ?? _NoPreview(video: video, cover: cover, height: coverHeight);
    final bytes = ask
        ? ref.watch(comfyTemplateThumbnailProvider(name)).valueOrNull
        : null;
    if (bytes == null) return none;
    final image = Image.memory(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      key: ValueKey('image.template.thumb.$name'),
      width: cover ? double.infinity : 64,
      height: cover ? coverHeight : 64,
      cacheWidth: cover ? 640 : 128,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => none,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      // A paused image shows its first frame and stops there.
      child: TickerMode(
        enabled: false,
        child: switch (badge) {
          final badge? when cover => Stack(
            children: [
              image,
              Positioned(left: 8, bottom: 8, child: CoverBadge(badge)),
            ],
          ),
          _ => image,
        },
      ),
    );
  }
}

/// A small dark pill over a preview: where the image comes from.
class CoverBadge extends StatelessWidget {
  const CoverBadge(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.62),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 11),
    ),
  );
}
