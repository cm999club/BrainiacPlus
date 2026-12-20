import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_templates.dart';
import '../../../../../core/model_catalog/figures.dart';
import '../../../../../core/model_catalog/fit.dart';
import '../../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../../core/model_catalog/recipe_state.dart';
import '../../../../../core/services/comfyui_client.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../../providers/machine_providers.dart';
import '../../../providers/model_downloads_provider.dart';
import '../../../providers/ollama_jobs_provider.dart';
import '../../settings_action.dart';

// The one download decision of every row of the image engine's pages
// (spec 2026-11-23-image-engine-deck, §10.3 and §13): a workflow of
// ComfyUI, a suggestion's pipeline, a GGUF version of unsloth. What the
// disk has of a row's files comes from one rule each: [templateStateOf]
// for a workflow's files (and its [fileOnDisk] and [placeTaken] for a file
// with a place of its own), [recipeStateOf] for a recipe's. The rows only
// say what [downloadDecision] decides.

/// What a row's download would bring now.
class DownloadNeed {
  const DownloadNeed({
    this.missing = 0,
    this.notOurs = 0,
    this.inTheWay,
    this.inTheWayIn,
    this.bytes = 0,
    this.upTo,
    this.notRead,
  });

  /// How many of its files are not on the disk.
  final int missing;

  /// How many of those the app does not download.
  final int notOurs;

  /// The first missing one whose place another file holds, by its name:
  /// the app never writes over it.
  final String? inTheWay;

  /// The folder of the file in [inTheWay]'s way, as the row names it
  /// («unet», «vae», «unet/Z-Image-Turbo-GGUF»): where ComfyUI reads it
  /// first, which may not be the folder the workflow declares (C2).
  final String? inTheWayIn;

  /// What the missing files weigh; null while one has no known size.
  final int? bytes;

  /// The most they weigh when [bytes] is not known: the workflow's own
  /// size, «fino a 19,4 GB».
  final int? upTo;

  /// A file with a place of its own not found in a folder read only in
  /// part ([needOfPlace], ruling R61), in the words of [notReadLine]: it
  /// is not downloaded, and with nothing missing the row says why.
  final String? notRead;
}

/// What a workflow's missing files would bring, as [templateStateOf] judged
/// them in [state]: only those [only] keeps (a GGUF version keeps the
/// pipeline's files but its diffusion model); [upTo] is the workflow's own
/// size, said while one size is unknown.
DownloadNeed needOfTemplateFiles(
  TemplateState state, {
  bool Function(TemplateFile file)? only,
  int? upTo,
}) {
  final missing = [
    for (final f in state.missing)
      if (only == null || only(f)) f,
  ];
  final inTheWay = state.conflicts
      .where((f) => only == null || only(f))
      .firstOrNull;
  final known = missing.every((f) => f.bytes != null);
  return DownloadNeed(
    missing: missing.length,
    notOurs: missing.where((f) => !f.downloadable).length,
    inTheWay: inTheWay?.name,
    inTheWayIn: inTheWay == null ? null : state.conflictIn[inTheWay],
    bytes: known ? missing.fold<int>(0, (sum, f) => sum + f.bytes!) : null,
    upTo: upTo,
  );
}

/// What a recipe's [files] would bring, as [recipeStateOf] judged them:
/// what is left of the missing ones (a `.part` already counts), the first
/// whose place another file holds, and the files not read
/// ([DownloadNeed.notRead], ruling R61), which are never downloaded.
DownloadNeed needOfRecipeFiles(Iterable<RecipeFileState> files) {
  // A file not read (its folder read only in part) is not downloaded.
  final missing = [
    for (final f in files)
      if (!f.onDisk && !f.notRead) f,
  ];
  final unread = [
    for (final f in files)
      if (f.notRead) f,
  ];
  final inTheWay = missing.where((f) => f.conflict != null).firstOrNull;
  return DownloadNeed(
    missing: missing.length,
    inTheWay: inTheWay?.file.fileName,
    inTheWayIn: inTheWay?.conflictIn ?? inTheWay?.file.folder,
    bytes: missing.fold<int>(0, (sum, f) => sum + f.bytesLeft),
    notRead: unread.isEmpty
        ? null
        : notReadLine(unread.length, {for (final f in unread) ...f.notReadIn}),
  );
}

/// What one file of [bytes] with a place of its own, [destPath] inside
/// [folder] (a GGUF version in `unet/<repository>/`), would bring: on the
/// disk by name anywhere in its pair ([fileOnDisk]), in the way only at
/// that place ([placeTaken]); not found in a folder read only in part, not
/// read ([DownloadNeed.notRead]), and not downloaded.
DownloadNeed needOfPlace(
  ModelFolderIndex index, {
  required String folder,
  required String destPath,
  required int bytes,
}) {
  final name = destPath.split('/').last;
  if (fileOnDisk(index, folder: folder, name: name, bytes: bytes)) {
    return const DownloadNeed();
  }
  final cut = index.cutOf(folder);
  final taken = placeTaken(index, folder: folder, destPath: destPath);
  if (cut.isNotEmpty && !taken) {
    return DownloadNeed(notRead: notReadLine(1, cut));
  }
  final slash = destPath.lastIndexOf('/');
  return DownloadNeed(
    missing: 1,
    inTheWay: taken ? name : null,
    inTheWayIn: !taken
        ? null
        : slash < 0
        ? folder
        : '$folder/${destPath.substring(0, slash)}',
    bytes: bytes,
  );
}

/// [needs] as one download: their files together, the first in the way,
/// their bytes (unknown when one is).
DownloadNeed needOfAll(Iterable<DownloadNeed> needs) {
  var missing = 0;
  var notOurs = 0;
  String? inTheWay;
  String? inTheWayIn;
  String? notRead;
  int? bytes = 0;
  for (final n in needs) {
    missing += n.missing;
    notOurs += n.notOurs;
    if (inTheWay == null && n.inTheWay != null) {
      inTheWay = n.inTheWay;
      inTheWayIn = n.inTheWayIn;
    }
    notRead ??= n.notRead;
    final b = n.bytes;
    bytes = bytes == null || b == null ? null : bytes + b;
  }
  return DownloadNeed(
    missing: missing,
    notOurs: notOurs,
    inTheWay: inTheWay,
    inTheWayIn: inTheWayIn,
    bytes: bytes,
    notRead: notRead,
  );
}

/// What [n] weighs, in words: «19,4 GB», or «fino a 19,4 GB» while one size
/// is unknown; null when neither is known.
String? needSizeWords(DownloadNeed n, [AppLocalizations? l10n]) {
  final bytes = n.bytes;
  if (bytes != null) return '${vramGb(bytes)} GB';
  final upTo = n.upTo;
  return upTo != null && upTo > 0
      ? (l10n ?? italianL10n).irUpTo(vramGb(upTo))
      : null;
}

/// «Mancano 2 file · 19,4 GB», «Manca 1 file · fino a 8,7 GB», «Mancano 3
/// file»; null when nothing is missing.
String? needLine(DownloadNeed n, [AppLocalizations? l10n]) {
  if (n.missing == 0) return null;
  final head = (l10n ?? italianL10n).irMissingFiles(n.missing);
  final words = needSizeWords(n, l10n);
  return words == null ? head : '$head · $words';
}

/// The one decision of every row that downloads, in this order:
/// 1. nothing said, nothing offered while the disk is not read yet ([need]
///    null), or this row downloads now ([running]); nothing is missing,
///    nothing offered, and why when a file is not read
///    ([DownloadNeed.notRead]);
/// 2. a missing file the app does not download: why, no «Scarica»;
/// 3. a place another file holds: why, and in which folder, no
///    «Scarica»;
/// 4. a pick that does not suit ([suits] false): nothing (its pill says
///    why);
/// 5. no size to say: why, no «Scarica» (the app downloads only saying
///    how much);
/// 6. else «Scarica» with its size [words], held back by what [wait] says
///    of the known bytes.
({String? words, String? blocker}) downloadDecision(
  DownloadNeed? need, {
  required bool running,
  required bool suits,
  required String? Function(int? bytes) wait,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (need == null || running) return (words: null, blocker: null);
  if (need.missing == 0) return (words: null, blocker: need.notRead);
  if (need.notOurs > 0) {
    return (
      words: null,
      blocker: need.notOurs == 1 ? t.irNotOursOne : t.irNotOursMany,
    );
  }
  if (need.inTheWay case final name?) {
    // Where it sits, as the recipe rows say it (C2): the file line names
    // the folder the workflow declares, which may not be that one.
    final folder = need.inTheWayIn;
    return (
      words: null,
      blocker: folder == null
          ? t.irInTheWay(name)
          : t.irInTheWayIn(name, folder),
    );
  }
  if (!suits) return (words: null, blocker: null);
  final words = needSizeWords(need, t);
  if (words == null) {
    return (words: null, blocker: t.irSizeUnknown);
  }
  return (words: words, blocker: wait(need.bytes));
}

/// Why a download of [missingBytes] into [root] waits now, in the order of
/// the recipes' rows: the models folder, the disk, the one slot of the app;
/// null when it can start.
String? downloadWait({
  required ModelFolderIndex? index,
  required String root,
  required int? diskFree,
  required int? missingBytes,
  required DownloadJob? running,
  required bool installing,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (index?.rootIsLink ?? false) return t.irRootLink(root);
  if (index != null && !index.rootExists) return t.irNoRoot(root);
  if (missingBytes != null) {
    final noRoom = diskVerdict(missingBytes: missingBytes, freeBytes: diskFree);
    if (noRoom != null) return noRoom;
  }
  if (running != null) return t.irOtherDownload(running.label);
  if (installing) return t.irOtherDownload(t.irOllamaInstall);
  return null;
}

/// A row's download as [downloadDecision] decides it: its action, «[label]
/// · 19,4 GB» («Riprova · 19,4 GB» when its `.part` waits), read by Orca as
/// «[spoken] · 19,4 GB» («[spokenAgain] · …»), [fetch] on a click; and the
/// line that says why it waits or is not there. [key] is the row's in the
/// one slot of the app.
({Widget? action, String? blocker}) rowDownload(
  WidgetRef ref, {
  required String key,
  required DownloadNeed? need,
  required bool suits,
  required String label,
  required String spoken,
  required String spokenAgain,
  required VoidCallback fetch,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final downloads = ref.watch(modelDownloadsProvider);
  final folder = ref.watch(imageModelsFolderProvider);
  final index = ref.watch(modelFolderIndexProvider).valueOrNull;
  final diskFree = ref.watch(diskFreeProvider(folder.path)).valueOrNull;
  final installing = ref.watch(ollamaJobsProvider.select((j) => j.installing));
  final decided = downloadDecision(
    need,
    running: downloads.running?.key == key,
    suits: suits,
    l10n: t,
    wait: (bytes) => downloadWait(
      index: index,
      root: folder.path,
      diskFree: diskFree,
      missingBytes: bytes,
      running: downloads.running,
      installing: installing,
      l10n: t,
    ),
  );
  final words = decided.words;
  if (words == null) return (action: null, blocker: decided.blocker);
  final again = downloads.resumable.contains(key);
  final onPressed = decided.blocker == null ? fetch : null;
  return (
    action: namedAction(
      again ? '$spokenAgain · $words' : '$spoken · $words',
      onPressed,
      SettingsAction(
        label: again ? t.irRetry(words) : '$label · $words',
        icon: again ? AppIcons.refresh : AppIcons.download,
        onPressed: onPressed,
      ),
    ),
    blocker: decided.blocker,
  );
}

/// «Apri in ComfyUI» for the workflow [t]: ComfyUI's page with it open
/// ([comfyTemplateUrl]); null without a workflow, for a name ComfyUI does
/// not serve, or an address the app refuses.
Widget? openInComfyAction(
  WidgetRef ref,
  ComfyTemplate? t, [
  AppLocalizations? l10n,
]) {
  final words = l10n ?? italianL10n;
  final endpoint = ref.watch(
    extendedSettingsProvider.select((s) => s.imageEndpoint),
  );
  if (t == null ||
      !ComfyUiClient.templateName.hasMatch(t.name) ||
      ComfyUiClient.refusalFor(endpoint) != null) {
    return null;
  }
  final url = comfyTemplateUrl(endpoint, t.name);
  void openIt() => unawaited(ref.read(comfyPageOpenerProvider)(url));
  return namedAction(
    words.irOpenTitleInComfy(t.title),
    openIt,
    SettingsAction(
      label: words.irOpenInComfy,
      icon: AppIcons.externalLink,
      weight: ActionWeight.quiet,
      onPressed: openIt,
    ),
  );
}

/// A workflow's file, pinned at the click (spec §13.1): where the workflow
/// says it comes from, into its folder under its name. Only for a file the
/// app downloads ([TemplateFile.downloadable]).
PinRequest pinOfTemplateFile(TemplateFile f) => PinRequest(
  folder: f.directory,
  destPath: f.name,
  repo: f.repo!,
  revision: f.revision!,
  repoPath: f.repoPath!,
);

/// A recipe's file, pinned again at the click: the catalog's place and
/// revision.
PinRequest pinOfModelFile(ModelFile m) => PinRequest(
  folder: m.folder,
  destPath: m.path,
  repo: m.repo,
  revision: m.revision,
  repoPath: m.repoPath,
);

/// [child] read as [label] (what it does and to what, with the size): one
/// node, its tap the button's.
Widget namedAction(String label, VoidCallback? onPressed, Widget child) =>
    Semantics(
      label: label,
      button: true,
      enabled: onPressed != null,
      onTap: onPressed,
      excludeSemantics: true,
      child: child,
    );
