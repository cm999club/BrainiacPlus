import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/graph/source_graph.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/graph/source_graph_scanner.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/utils/relative_time.dart';
import '../../../dashboard/controllers/projects_provider.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/widgets/settings_action.dart';
import '../../../settings/widgets/settings_card.dart';
import '../../../settings/widgets/settings_section_label.dart';
import '../../../settings/widgets/settings_spacing.dart';
import '../../../settings/widgets/settings_switch_row.dart';
import '../../../settings/widgets/settings_text.dart';
import '../../../settings/widgets/settings_warning.dart';
import '../../../settings/widgets/status_pill.dart';
import '../../services/agent_workspace.dart';
import '../obsidian_app.dart';
import '../vault_exporter.dart';
import '../vault_manifest.dart';
import '../vault_opt_ins.dart';
import '../vault_plan.dart';
import '../vault_settings.dart';
import '../vault_sync.dart';
import '../vault_text.dart';
import '../vault_writer.dart';
import 'obsidian_first_open_sheet.dart';

// The «VAULT OBSIDIAN» section of Impostazioni → Strumenti (F6 spec §10,
// §3.1, §9.3, §16 commit 20). Off, it is the switch and its sentence. On:
// the folder with «Cambia…»; before the vault exists, the checks of §3.1,
// each with its sentence, and «Crea il vault»; once it exists, the status
// from the manifest and the last report, the problems in the words of §10
// (a tap lists their paths), «Apri in Obsidian», «Rigenera» and «Apri la
// cartella»; under them the four opt-ins (§11), and the code layer
// project by project, folded until asked for (§12). The pointer to
// Osservabilità is text: it lives in another tab, Sistema. Not on
// Android (D16). «Apri in Obsidian» goes the one way of commit 21
// ([openInObsidian]). Changing an opt-in or a project's code layer is a
// full export: the queue listens to the settings (vault_sync.dart).
// «Riprendi le note dell'app», «Ripristina le viste», a board's
// «Ripristina» and «Rimetti le note tolte» ask first, listing the paths,
// then go through the queue ([VaultSyncController.recover]): the changed
// files are copied to `.brainiac-vault/backup/` before they are written
// again. «Togli le note dell'app» (§16 commit 27) asks first, turns the
// vault off — no export after it writes the notes again — and removes,
// through the queue, what the app wrote and nobody changed
// ([VaultSyncController.removeAppNotes]); with the vault off, the card then
// says what went and what is left.

/// How the manifest reads, for the card.
enum VaultCardManifest {
  missing,

  /// Not there, but the app's journal is ([holdsVaultRecords]): a vault
  /// whose manifest the next export rebuilds by adoption (§13).
  lost,
  unreadable,
  loaded,
}

/// What the card shows of the vault's folder: read off the UI thread, from
/// the manifest only — never a note.
class VaultCardDisk {
  const VaultCardDisk({
    this.folder = false,
    this.occupied = false,
    this.manifest = VaultCardManifest.missing,
    this.memory,
    this.otherMemory = false,
    this.notes = 0,
    this.views = 0,
    this.boards = 0,
    this.gone = const [],
    this.index,
    this.exportedAt,
  });

  /// The folder is there.
  final bool folder;

  /// Something that is not a folder is there.
  final bool occupied;

  final VaultCardManifest manifest;

  /// The memory the manifest names.
  final String? memory;

  /// It is not this instance's (D11).
  final bool otherMemory;

  /// The app's notes, views and boards still where the manifest has them.
  final int notes;
  final int views;
  final int boards;

  /// The app's files the user removed (§8.3), sorted.
  final List<String> gone;

  /// The index's path in the vault, unless it is gone.
  final String? index;

  final DateTime? exportedAt;

  bool get isVault => manifest != VaultCardManifest.missing;
}

/// What the card shows of the vault at [root], whose instance records into
/// [memory]. Reads the manifest and nothing else; never throws.
VaultCardDisk readVaultCardDisk(String root, {String? memory}) {
  switch (FileSystemEntity.typeSync(root)) {
    case FileSystemEntityType.directory:
      break;
    case FileSystemEntityType.notFound:
      return const VaultCardDisk();
    default:
      return const VaultCardDisk(occupied: true);
  }
  switch (readVaultManifest(root)) {
    case ManifestMissing() when holdsVaultRecords(root):
      return const VaultCardDisk(
        folder: true,
        manifest: VaultCardManifest.lost,
      );
    case ManifestMissing():
      return const VaultCardDisk(folder: true);
    case ManifestUnreadable():
      return const VaultCardDisk(
        folder: true,
        manifest: VaultCardManifest.unreadable,
      );
    case ManifestLoaded(:final manifest):
      var notes = 0;
      var views = 0;
      var boards = 0;
      String? index;
      final gone = <String>[];
      for (final MapEntry(key: path, value: entry)
          in manifest.entries.entries) {
        if (entry.gone) {
          gone.add(path);
          continue;
        }
        if (entry.kind == 'home') index = path;
        final lower = path.toLowerCase();
        if (lower.endsWith('.md')) {
          notes++;
        } else if (lower.endsWith('.base')) {
          views++;
        } else if (lower.endsWith('.canvas')) {
          boards++;
        }
      }
      return VaultCardDisk(
        folder: true,
        manifest: VaultCardManifest.loaded,
        memory: manifest.memory,
        otherMemory:
            memory != null &&
            resolveMemoryPath(manifest.memory) != resolveMemoryPath(memory),
        notes: notes,
        views: views,
        boards: boards,
        gone: gone..sort(),
        index: index,
        exportedAt: manifest.exportedAt,
      );
  }
}

/// Reads [VaultCardDisk] in an isolate: a seam for the tests.
final vaultCardDiskReaderProvider =
    Provider<Future<VaultCardDisk> Function(String root, String? memory)>(
      (ref) =>
          (root, memory) =>
              Isolate.run(() => readVaultCardDisk(root, memory: memory)),
    );

/// The vault at a folder, read again after every export.
final vaultCardDiskProvider = FutureProvider.autoDispose
    .family<VaultCardDisk, String>((ref, root) {
      ref.watch(vaultSyncProvider.select((s) => s.at));
      return ref.watch(vaultCardDiskReaderProvider)(
        root,
        ref.watch(vaultMemoryPathProvider),
      );
    });

/// What the checks of §3.1 need to know of this instance.
class VaultRootContext {
  const VaultRootContext({
    required this.home,
    required this.memory,
    this.projectRoots = const [],
    this.projects = const [],
    this.agentWorkspace,
    this.flatpak = false,
  });

  final String home;
  final String memory;
  final List<String> projectRoots;
  final List<String> projects;
  final String? agentWorkspace;

  /// Obsidian is the Flatpak: the folder must be one it sees.
  final bool flatpak;
}

/// This instance's [VaultRootContext]: the dashboard's projects and roots,
/// the agents' folder, the memory, the Flatpak — read again whenever the
/// card opens again, or the window comes back to the front with the card
/// open, so a Flatpak installed meanwhile is known.
final vaultRootContextProvider = FutureProvider.autoDispose<VaultRootContext>((
  ref,
) async {
  final places = await ref.watch(vaultPlacesFutureProvider.future);
  final projects = await ref.watch(workspaceProjectsProvider.future);
  final extra = ref.watch(
    extendedSettingsProvider.select((s) => s.projectRoots),
  );
  return VaultRootContext(
    home: places.home,
    memory: ref.watch(vaultMemoryPathProvider) ?? '',
    projectRoots: effectiveProjectRoots(home: places.home, extra: extra),
    projects: [for (final project in projects) project.path],
    agentWorkspace: resolveAgentWorkspace(null, home: places.home).root,
    flatpak: isFlatpakObsidian(
      home: places.home,
      environment: places.environment,
    ),
  );
});

/// Whether the folder can be a new vault (§3.1), asked again after every
/// export.
final vaultRootCheckProvider = FutureProvider.autoDispose
    .family<VaultRootCheck, String>((ref, root) async {
      ref.watch(vaultSyncProvider.select((s) => s.at));
      final context = await ref.watch(vaultRootContextProvider.future);
      return checkVaultRoot(
        root,
        home: context.home,
        memory: context.memory,
        projectRoots: context.projectRoots,
        projects: context.projects,
        agentWorkspace: context.agentWorkspace,
        flatpak: context.flatpak,
        rules: ref.watch(vaultRootRulesProvider),
      );
    });

/// How «Cambia…» asks for a folder: the system's dialog; null when it is
/// dismissed. A seam, so no test opens a real one.
final vaultFolderPickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () => FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Cartella del vault',
      ),
);

/// «Now», for «aggiornato 2 min fa»: a seam for the tests.
final vaultClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The rows of the opt-ins (§10): key, title and sentence of each.
const Map<VaultOptIn, (String, String, String)> vaultOptInRows = {
  VaultOptIn.requests: (
    'vault.requests',
    'Testo delle richieste',
    'Le prime 80 lettere di ciò che hai chiesto, in ogni esecuzione.',
  ),
  VaultOptIn.commands: (
    'vault.commands',
    'Comandi',
    'La prima riga di ogni comando, al più 120 caratteri; mai il resto (un '
        'heredoc porta il contenuto dei file).',
  ),
  VaultOptIn.errors: (
    'vault.errors',
    'Testo degli errori',
    'La prima riga dell\'errore di un\'esecuzione fallita, al più 200 '
        'caratteri: può contenere indirizzi e risposte di un server.',
  ),
  VaultOptIn.projectMemory: (
    'vault.memory',
    'Memoria dei progetti',
    'Il testo di .brainiac/memory.md nella nota del progetto, al più 4.000 '
        'caratteri; senza, un link al file.',
  ),
};

/// Whether [optIn] is on in [s].
bool vaultOptInOn(VaultSettings s, VaultOptIn optIn) => switch (optIn) {
  VaultOptIn.requests => s.requests,
  VaultOptIn.commands => s.commands,
  VaultOptIn.errors => s.errors,
  VaultOptIn.projectMemory => s.projectMemory,
};

/// [s] with [optIn] turned [on].
VaultSettings _withOptIn(VaultSettings s, VaultOptIn optIn, bool on) =>
    switch (optIn) {
      VaultOptIn.requests => s.copyWith(requests: on),
      VaultOptIn.commands => s.copyWith(commands: on),
      VaultOptIn.errors => s.copyWith(errors: on),
      VaultOptIn.projectMemory => s.copyWith(projectMemory: on),
    };

/// What a project's code layer would bring, before it is on (§12).
class VaultCodeCount {
  const VaultCodeCount({this.files, this.truncated = false});

  /// Its code and test files, as the layer counts them
  /// ([vaultCodeLayerFiles]); null when the folder could not be scanned.
  final int? files;

  /// The scan stopped at its ceiling ([SourceGraph.defaultMaxFiles]).
  final bool truncated;

  /// Whether the layer would take it: counted, and at most [limit] files.
  bool fits(int limit) => !truncated && files != null && files! <= limit;
}

/// The code and test files of each of [projects], scanned as the export
/// scans them: a file of a project inside another is that project's. Reads
/// the disk: off the UI thread ([vaultCodeCountReaderProvider]).
Map<String, VaultCodeCount> countVaultCodeFiles(List<String> projects) {
  final roots = [for (final project in projects) p.posix.normalize(project)];
  VaultCodeCount count(String root) {
    final SourceGraph scan;
    try {
      scan = scanSourceGraphSync(root);
    } on FileSystemException {
      return const VaultCodeCount();
    }
    if (scan.truncated) return const VaultCodeCount(truncated: true);
    return VaultCodeCount(files: vaultCodeLayerFiles(scan, root, roots).length);
  }

  return {
    for (final (i, project) in projects.indexed) project: count(roots[i]),
  };
}

/// Why a project's switch is off limits, in the words of §10; null when it
/// fits.
String? vaultCodeCountSentence(
  VaultCodeCount count, {
  VaultLimits limits = const VaultLimits(),
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final most = itNumber(limits.codeFilesPerProject);
  if (count.truncated) {
    return t.obTooManyMore(itNumber(SourceGraph.defaultMaxFiles), most);
  }
  final files = count.files;
  if (files == null) return t.obFolderUnreadable;
  if (files > limits.codeFilesPerProject) {
    return t.obTooMany(itNumber(files), most);
  }
  return null;
}

/// Counts the files of projects in an isolate: a seam for the tests.
final vaultCodeCountReaderProvider =
    Provider<Future<Map<String, VaultCodeCount>> Function(List<String>)>(
      (ref) =>
          (projects) => Isolate.run(() => countVaultCodeFiles(projects)),
    );

/// One project the code section lists.
class VaultCodeRow {
  const VaultCodeRow(this.name, this.path);

  final String name;

  /// Its folder, normalised.
  final String path;
}

/// The projects the code section lists, by name: the dashboard's, and the
/// layer's it no longer has — so they can still be turned off — never the
/// agents' sandbox.
final vaultCodeRowsProvider = FutureProvider.autoDispose<List<VaultCodeRow>>((
  ref,
) async {
  final places = await ref.watch(vaultPlacesFutureProvider.future);
  final projects = await ref.watch(workspaceProjectsProvider.future);
  final layer = ref.watch(vaultSettingsProvider.select((s) => s.codeProjects));
  final sandbox = p.normalize(
    resolveAgentWorkspace(null, home: places.home).root,
  );
  final rows = <String, VaultCodeRow>{};
  for (final project in projects) {
    final path = p.normalize(project.path);
    if (path != sandbox) rows[path] = VaultCodeRow(project.name, path);
  }
  for (final path in layer) {
    rows.putIfAbsent(path, () => VaultCodeRow(p.basename(path), path));
  }
  return rows.values.toList()..sort((a, b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.path.compareTo(b.path);
  });
});

/// The counts of the projects whose folders are the lines of the key: the
/// same folders are counted once while the section is open.
final vaultCodeCountsProvider = FutureProvider.autoDispose
    .family<Map<String, VaultCodeCount>, String>(
      (ref, folders) =>
          ref.watch(vaultCodeCountReaderProvider)(folders.split('\n')),
    );

/// The status line (§10): «57 note · 3 viste · 1 board · aggiornato 2 min
/// fa»; without an export known, no «aggiornato». A week or more ago it is
/// the local day, whatever [at] is in: the manifest's time is UTC.
String vaultStatusLine(
  VaultCardDisk disk, {
  DateTime? at,
  DateTime? now,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  return [
    t.obNotes(disk.notes),
    t.obViews(disk.views),
    t.obBoards(disk.boards),
    if (at != null)
      t.obUpdated(
        formatRelativeTime(
          at.toLocal(),
          now: now,
          words: l10n == null ? const RelativeWords() : relativeWordsOf(t),
        ),
      ),
  ].join(' · ');
}

/// «rete7», «rete7 e bp», «a, b e c».
String _names(List<String> names, AppLocalizations t) => names.length < 2
    ? names.join()
    : t.obListAnd(names.sublist(0, names.length - 1).join(', '), names.last);

/// One problem of the vault, in the words of §10.
class VaultProblem {
  const VaultProblem(
    this.kind,
    this.text, {
    this.paths = const [],
    this.action,
    this.onAction,
    this.error = false,
  });

  /// Its key: `vault.problem.<kind>`.
  final String kind;
  final String text;

  /// What a tap lists.
  final List<String> paths;

  /// The button it offers, if any.
  final String? action;
  final VoidCallback? onAction;

  /// A failure (red), not something to know (amber).
  final bool error;
}

/// What a problem's button asks back (§10).
enum VaultRecoveryKind {
  /// «Riprendi le note dell'app».
  notes,

  /// «Ripristina le viste».
  views,

  /// A board's «Ripristina».
  boards,

  /// «Rimetti le note tolte».
  removed,
}

/// The problems a vault has: from its manifest ([disk]) and the queue's
/// last export ([sync]), each only when there is one. [home] writes
/// memories with `~`. [onRecover] is what the buttons of the changed and
/// removed files do; null, they wait.
List<VaultProblem> vaultProblems(
  VaultCardDisk disk,
  VaultSyncState sync, {
  required String home,
  String? memory,
  VoidCallback? onRelink,
  void Function(VaultRecoveryKind kind, List<String> paths)? onRecover,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  VoidCallback? recover(VaultRecoveryKind kind, List<String> paths) =>
      onRecover == null ? null : () => onRecover(kind, paths);
  final report = sync.report;
  final problems = <VaultProblem>[];
  if (disk.otherMemory) {
    final theirs = disk.memory == null
        ? '…'
        : tildePath(p.dirname(disk.memory!), home);
    final ours = memory == null
        ? ''
        : t.obThisUses(tildePath(p.dirname(memory), home));
    problems.add(
      VaultProblem(
        'otherMemory',
        t.obOtherMemory(theirs, ours),
        action: t.obRelinkAction,
        onAction: onRelink,
      ),
    );
  }
  switch (disk.manifest) {
    case VaultCardManifest.unreadable:
      problems.add(VaultProblem('manifest', t.obManifestUnreadable));
    case VaultCardManifest.lost:
      problems.add(VaultProblem('manifest', t.obManifestLost));
    case VaultCardManifest.missing || VaultCardManifest.loaded:
      break;
  }
  if (sync.error case final error?) {
    problems.add(
      VaultProblem('failed', t.obExportFailedErr(error), error: true),
    );
  }
  if (report != null) {
    switch (report.status) {
      case VaultExportStatus.busy:
        problems.add(VaultProblem('busy', t.obBusy));
      case VaultExportStatus.failed:
        if (sync.error == null) {
          problems.add(
            VaultProblem(
              'failed',
              t.obExportFailed,
              paths: [for (final e in report.errors) e.toString()],
              error: true,
            ),
          );
        }
      case VaultExportStatus.exported ||
          VaultExportStatus.otherMemory ||
          VaultExportStatus.missingRoot ||
          VaultExportStatus.refused ||
          VaultExportStatus.notVault:
        break;
    }
    if (report.status == VaultExportStatus.exported &&
        report.errors.isNotEmpty) {
      final n = report.errors.length;
      problems.add(
        VaultProblem(
          'errors',
          t.obNotWritten(n),
          paths: [for (final e in report.errors) e.toString()],
          error: true,
        ),
      );
    }
    if (report.changedNotes case final notes when notes.isNotEmpty) {
      problems.add(
        VaultProblem(
          'changed',
          t.obChanged(notes.length),
          paths: notes,
          action: t.obRecoverNotes,
          onAction: recover(VaultRecoveryKind.notes, notes),
        ),
      );
    }
    for (final optIn in VaultOptIn.values) {
      final kept = report.keptText[optIn];
      if (kept == null || kept.isEmpty) continue;
      final what = t.obKeptWhat(optIn.name);
      problems.add(
        VaultProblem(
          'text.${optIn.name}',
          t.obKeptText(what, kept.length),
          paths: kept,
        ),
      );
    }
    if (report.changedViews case final views when views.isNotEmpty) {
      problems.add(
        VaultProblem(
          'views',
          t.obViewsChanged(views.length),
          paths: views,
          action: t.obRestoreViews,
          onAction: recover(VaultRecoveryKind.views, views),
        ),
      );
    }
    if (report.changedBoards case final boards when boards.isNotEmpty) {
      final names = [
        for (final board in boards) p.basenameWithoutExtension(board),
      ];
      problems.add(
        VaultProblem(
          'board',
          t.obBoardFixed(_names(names, t), names.length),
          paths: boards,
          action: t.commonRestore,
          onAction: recover(VaultRecoveryKind.boards, boards),
        ),
      );
    }
    if (report.foreign case final foreign when foreign.isNotEmpty) {
      problems.add(
        VaultProblem('foreign', t.obForeign(foreign.length), paths: foreign),
      );
    }
    if (report.notRecovered case final lost when lost.isNotEmpty) {
      problems.add(
        VaultProblem(
          'notRecovered',
          t.obNotRecovered(lost.length),
          paths: lost,
        ),
      );
    }
  }
  if (disk.gone.isNotEmpty) {
    final n = disk.gone.length;
    problems.add(
      VaultProblem(
        'gone',
        t.obGone(n),
        paths: disk.gone,
        action: t.obPutBackAction,
        onAction: recover(VaultRecoveryKind.removed, disk.gone),
      ),
    );
  }
  if (sync.codeIssues.isNotEmpty) {
    problems.add(
      VaultProblem(
        'code',
        [
          for (final issue in sync.codeIssues)
            vaultCodeIssueSentence(issue, name: p.basename(issue.project)),
        ].join('\n'),
      ),
    );
  }
  return problems;
}

/// What «Togli le note dell'app» did, in one sentence (§16 commit 27).
/// [home] writes another memory with `~`.
String vaultRemovalSentence(
  VaultRemovalReport removal, {
  String? home,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  // «3 note, 2 viste e 1 board»; empty when nothing went.
  final what = _names([
    if (removal.removedNotes case final notes when notes.isNotEmpty)
      t.obNotes(notes.length),
    if (removal.removedViews case final views when views.isNotEmpty)
      t.obViews(views.length),
    if (removal.removedBoards case final boards when boards.isNotEmpty)
      t.obBoards(boards.length),
  ], t);
  switch (removal.status) {
    case VaultRemovalStatus.removed:
      final dirs = removal.removedDirs.length;
      if (what.isEmpty) {
        return dirs == 0 ? t.obNothingToRemove : t.obRemovedDirs(dirs);
      }
      return dirs == 0
          ? t.obRemoved(what)
          : t.obRemovedAnd(what, t.obEmptyFolders(dirs));
    case VaultRemovalStatus.noManifest:
      return t.obNoManifest;
    case VaultRemovalStatus.unreadable:
      return t.obRemovalUnreadable;
    case VaultRemovalStatus.otherMemory:
      final whose = switch ((removal.otherMemory, home)) {
        (final memory?, final home?) =>
          ' (${tildePath(p.dirname(memory), home)})',
        _ => '',
      };
      return t.obOtherMemoryNoRemove(whose);
    case VaultRemovalStatus.busy:
      return t.obRemovalBusy;
    case VaultRemovalStatus.failed:
      return t.obRemovalFailed;
    case VaultRemovalStatus.missingRoot:
      // Gone during the removal: what went before it did is said.
      return what.isEmpty ? t.obRootGone : t.obRootGoneMid(what);
  }
}

/// How a hidden entry the removal left is said.
String _hiddenWords(String name, AppLocalizations t) => switch (name) {
  '.obsidian' => t.obHiddenObsidian,
  '.trash' => t.obHiddenTrash,
  '$vaultHiddenDir/backup' => t.obHiddenBackup(vaultHiddenDir),
  vaultHiddenDir => t.obHiddenRegistry(vaultHiddenDir),
  _ => name,
};

/// What «Togli le note dell'app» left, row by row (§16 commit 27): what the
/// disk refused, with «Riprova» ([onRetry]); the files the user changed,
/// theirs once the removal is complete; the user's files; the app's
/// folders that are not empty; what starts with a dot. A tap lists the
/// paths.
List<VaultProblem> vaultRemovalLeft(
  VaultRemovalReport removal, {
  VoidCallback? onRetry,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  String issue(VaultIssue e) => e.path.isEmpty ? e.message : '$e';
  final rows = <VaultProblem>[];
  switch (removal.status) {
    case VaultRemovalStatus.removed when removal.errors.isNotEmpty:
      final n = removal.errors.length;
      rows.add(
        VaultProblem(
          'left.errors',
          t.obNotRemoved(n),
          paths: [for (final e in removal.errors) issue(e)],
          action: t.commonRetry,
          onAction: onRetry,
          error: true,
        ),
      );
    case VaultRemovalStatus.failed:
      rows.add(
        VaultProblem(
          'left.errors',
          removal.errors.isEmpty ? t.obDontKnow : issue(removal.errors.first),
          paths: [for (final e in removal.errors.skip(1)) issue(e)],
          action: t.commonRetry,
          onAction: onRetry,
          error: true,
        ),
      );
    case VaultRemovalStatus.busy:
      rows.add(
        VaultProblem(
          'left.busy',
          t.obRetryWhenDone,
          action: t.commonRetry,
          onAction: onRetry,
        ),
      );
    default:
      break;
  }
  if (removal.status != VaultRemovalStatus.removed) return rows;
  final mine = removal.complete;
  if (removal.changed case final changed when changed.isNotEmpty) {
    final n = changed.length;
    rows.add(
      VaultProblem(
        'left.changed',
        mine ? t.obLeftChangedMine(n) : t.obLeftChanged(n),
        paths: changed,
      ),
    );
  }
  if (removal.foreign case final foreign when foreign.isNotEmpty) {
    rows.add(
      VaultProblem(
        'left.foreign',
        t.obLeftForeign(foreign.length),
        paths: foreign,
      ),
    );
  }
  if (removal.keptDirs case final dirs when dirs.isNotEmpty) {
    rows.add(VaultProblem('left.dirs', t.obLeftDirs(dirs.length), paths: dirs));
  }
  if (removal.hidden case final hidden when hidden.isNotEmpty) {
    rows.add(
      VaultProblem(
        'left.hidden',
        t.obLeftHidden(
          _names([for (final name in hidden) _hiddenWords(name, t)], t),
          hidden.length,
        ),
        paths: hidden,
      ),
    );
  }
  return rows;
}

/// The section: its gap, its label and its card — nothing where there is
/// no vault (Android, D16). One line in tools_tab.dart.
class VaultSettingsSection extends ConsumerWidget {
  /// False under a group header that already says where the card is
  /// (Strumenti → PROGETTI E MEMORIA): no «VAULT OBSIDIAN» of its own, and
  /// the gap between two cards of a group, not the one before a group.
  final bool label;

  const VaultSettingsSection({super.key, this.label = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(vaultSupportedProvider)) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label) ...[
          const SizedBox(height: SettingsSpacing.groupGap),
          SettingsSectionLabel(context.l10n.obSectionCaps),
        ] else
          const SizedBox(height: SettingsSpacing.cardGap),
        const VaultSettingsCard(),
      ],
    );
  }
}

/// The card itself (§10).
class VaultSettingsCard extends ConsumerWidget {
  const VaultSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(vaultSettingsProvider);
    final removal = ref.watch(
      vaultSyncProvider.select((s) => s.removing || s.removal != null),
    );
    return SettingsCard(
      padding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchRow(
            key: const ValueKey('vault.switch'),
            title: context.l10n.obTitle,
            subtitle: context.l10n.obSubtitle,
            icon: AppIcons.vault,
            value: settings.enabled,
            onChanged: (on) => _toggle(ref, on),
          ),
          if (settings.enabled)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 16),
              child: _VaultBody(),
            )
          else if (removal)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 16),
              child: _RemovalResult(),
            ),
        ],
      ),
    );
  }

  /// On, with the vault there (its manifest, or the journal of one whose
  /// manifest was lost): a full export (§8.5).
  Future<void> _toggle(WidgetRef ref, bool on) async {
    await ref
        .read(vaultSettingsProvider.notifier)
        .update((s) => s.copyWith(enabled: on));
    if (!on) return;
    final places = await ref.read(vaultPlacesNowProvider)();
    final root = ref.read(vaultSettingsProvider).rootIn(places.documents);
    if (holdsVaultRecords(root)) {
      unawaited(ref.read(vaultSyncProvider.notifier).regenerate());
    }
  }
}

class _VaultBody extends ConsumerStatefulWidget {
  const _VaultBody();

  @override
  ConsumerState<_VaultBody> createState() => _VaultBodyState();
}

class _VaultBodyState extends ConsumerState<_VaultBody> {
  /// The card left open while Obsidian is installed in a terminal: back to
  /// the window, it asks again whether Obsidian is there and whether it is
  /// the Flatpak. Open, it would keep the answers it had (they are asked
  /// again only when no screen shows them).
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _askAgain);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _askAgain() {
    if (!mounted) return;
    ref.invalidate(obsidianInstalledProvider);
    ref.invalidate(vaultRootContextProvider);
  }

  @override
  Widget build(BuildContext context) {
    final places = ref.watch(vaultPlacesFutureProvider).valueOrNull;
    if (places == null) {
      return Text(context.l10n.obFindingDocs, style: SettingsText.helper);
    }
    final settings = ref.watch(vaultSettingsProvider);
    final root = settings.rootIn(places.documents);
    final disk = ref.watch(vaultCardDiskProvider(root)).valueOrNull;
    final sync = ref.watch(vaultSyncProvider);

    final Widget state;
    if (disk == null) {
      state = Text(context.l10n.obChecking, style: SettingsText.helper);
    } else if (disk.isVault) {
      state = _VaultState(root: root, disk: disk, home: places.home);
    } else {
      // Chosen or created, and nothing is there any more: the app does not
      // recreate it on its own (§3.1). A folder picked in the dialog
      // exists, so a chosen one that does not was there.
      final missing = !disk.folder && !disk.occupied && settings.root != null;
      state = _FirstTime(
        root: root,
        missing: missing,
        refusal: _refusalOf(sync),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.obFolder, style: SettingsText.fieldLabel),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                tildePath(root, places.home),
                key: const ValueKey('vault.folder'),
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
            SettingsAction(
              key: const ValueKey('vault.change'),
              label: context.l10n.obChange,
              icon: AppIcons.folderOpen,
              weight: ActionWeight.quiet,
              onPressed: sync.running ? null : () => _pick(ref),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(context.l10n.obYourFolder, style: SettingsText.helper),
        const SizedBox(height: 14),
        state,
        const SizedBox(height: 18),
        const _OptIns(),
        const SizedBox(height: 14),
        const _CodeSection(),
        const SizedBox(height: 16),
        Text(
          context.l10n.obPointer(context.l10n.spObservability),
          key: const ValueKey('vault.pointer'),
          style: SettingsText.helper,
        ),
      ],
    );
  }

  /// The sentence of the last «Crea il vault» refused.
  static String? _refusalOf(VaultSyncState sync) =>
      sync.report?.status == VaultExportStatus.refused
      ? sync.report?.refusal
      : null;

  /// «Cambia…»: the folder chosen; an existing vault of the app is
  /// exported into at once (a full export, §8.5).
  Future<void> _pick(WidgetRef ref) async {
    final picked = await ref.read(vaultFolderPickerProvider)();
    if (picked == null || !p.isAbsolute(picked)) return;
    final root = p.normalize(picked);
    await ref
        .read(vaultSettingsProvider.notifier)
        .update((s) => s.copyWith(root: root));
    if (holdsVaultRecords(root)) {
      unawaited(ref.read(vaultSyncProvider.notifier).regenerate());
    }
  }
}

/// «Crea il vault» or «Ricrea la cartella»; once made, the folder is the
/// chosen one, so a folder gone later reads «non c'è più».
Future<void> _create(WidgetRef ref, String root) async {
  final report = await ref.read(vaultSyncProvider.notifier).create();
  if (report?.status != VaultExportStatus.exported) return;
  if (ref.read(vaultSettingsProvider).root != root) {
    await ref
        .read(vaultSettingsProvider.notifier)
        .update((s) => s.copyWith(root: root));
  }
}

/// Before the vault exists — or once its folder has gone ([missing]): the
/// checks of §3.1, then «Crea il vault» or «Ricrea la cartella».
class _FirstTime extends ConsumerWidget {
  const _FirstTime({required this.root, this.missing = false, this.refusal});

  final String root;
  final bool missing;
  final String? refusal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final check = ref.watch(vaultRootCheckProvider(root)).valueOrNull;
    final running = ref.watch(vaultSyncProvider.select((s) => s.running));
    final sentence = check?.sentence ?? refusal;
    final create = check != null && check.ok && !running
        ? () => _create(ref, root)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (missing) ...[
          _ProblemList([
            VaultProblem(
              'missing',
              context.l10n.obMissing,
              action: context.l10n.obRecreate,
              onAction: create,
              error: true,
            ),
          ]),
          const SizedBox(height: 10),
        ],
        if (sentence != null) ...[
          SettingsWarning(sentence, key: const ValueKey('vault.check')),
          const SizedBox(height: 10),
        ],
        if (!missing)
          Align(
            alignment: Alignment.centerLeft,
            child: SettingsAction(
              key: const ValueKey('vault.create'),
              label: context.l10n.obCreate,
              icon: AppIcons.createFolder,
              weight: ActionWeight.primary,
              busy: running,
              onPressed: create,
            ),
          ),
      ],
    );
  }
}

/// The vault there: status, problems, actions.
class _VaultState extends ConsumerWidget {
  const _VaultState({
    required this.root,
    required this.disk,
    required this.home,
  });

  final String root;
  final VaultCardDisk disk;
  final String home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(vaultSyncProvider);
    final memory = ref.watch(vaultMemoryPathProvider);
    final installed = ref.watch(obsidianInstalledProvider).valueOrNull;
    final now = ref.watch(vaultClockProvider)();
    final problems = vaultProblems(
      disk,
      sync,
      home: home,
      memory: memory,
      onRelink: sync.running ? null : () => _relink(context, ref, memory),
      onRecover: sync.running
          ? null
          : (kind, paths) => _recover(context, ref, kind, paths),
      l10n: context.l10n,
    );
    final report = sync.report;
    // The counts and the time come from the manifest (§10): none without.
    final loaded = disk.manifest == VaultCardManifest.loaded;
    // «Togli» goes by the manifest: with it lost it would turn the vault
    // off and remove nothing, and the export that rebuilds it would not run.
    final lost = disk.manifest == VaultCardManifest.lost;
    final (tone, state) = switch (report) {
      _ when problems.any((x) => x.error) => (StatusTone.error, 'failed'),
      _ when disk.otherMemory || report?.status == VaultExportStatus.busy => (
        StatusTone.warning,
        'stopped',
      ),
      // Lost or unreadable: the next export rebuilds it (the problem row).
      _ when !loaded => (StatusTone.warning, 'rebuild'),
      null when disk.exportedAt == null => (StatusTone.idle, 'never'),
      _ => (StatusTone.ok, 'ok'),
    };
    final label = context.l10n.obStatus(state);
    final index = disk.index;
    final canOpen = installed == true && index != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(label: label, tone: tone),
            if (loaded)
              Text(
                // When the vault was last written: an export that wrote
                // nothing (busy, failed, another memory's) leaves it.
                vaultStatusLine(
                  disk,
                  at: disk.exportedAt,
                  now: now,
                  l10n: context.l10n,
                ),
                key: const ValueKey('vault.status'),
                style: SettingsText.helper,
              ),
          ],
        ),
        if (problems.isNotEmpty) ...[
          const SizedBox(height: 12),
          _ProblemList(problems),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SettingsAction(
              key: const ValueKey('vault.open'),
              label: context.l10n.obOpenObsidian,
              icon: AppIcons.vault,
              weight: ActionWeight.primary,
              // The one way to Obsidian (§9.2): a vault it does not know
              // yet gets the sheet that says how to open it once.
              onPressed: canOpen
                  ? () => openInObsidian(context, ref, index)
                  : null,
            ),
            SettingsAction(
              key: const ValueKey('vault.openFolder'),
              label: context.l10n.projectOpenFolder,
              icon: AppIcons.folderOpen,
              weight: ActionWeight.quiet,
              onPressed: () => ref.read(folderOpenerProvider)(root),
            ),
          ],
        ),
        if (installed == false) ...[
          const SizedBox(height: 6),
          Text(
            context.l10n.obNoObsidian,
            key: const ValueKey('vault.openReason'),
            style: SettingsText.helper,
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            SettingsAction(
              key: const ValueKey('vault.regenerate'),
              label: sync.running
                  ? context.l10n.ppRunning
                  : context.l10n.obRegenerate,
              icon: AppIcons.refresh,
              busy: sync.running,
              onPressed: () =>
                  ref.read(vaultSyncProvider.notifier).regenerate(),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10n.obRegenerateSub,
                style: SettingsText.helper,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            SettingsAction(
              key: const ValueKey('vault.remove'),
              label: context.l10n.obRemoveNotes,
              icon: AppIcons.delete,
              weight: ActionWeight.quiet,
              // Another memory's vault, or one whose manifest was lost:
              // nothing would go, and the vault would be turned off for
              // nothing.
              onPressed: sync.running || disk.otherMemory || lost
                  ? null
                  : () => _removeAppNotes(context, ref),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                lost
                    ? context.l10n.obRemoveAfterRegen
                    : context.l10n.obRemoveSub,
                style: SettingsText.helper,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// «Togli le note dell'app» (§16 commit 27): a confirmation that says
  /// what goes and what stays; then the vault off — so no export writes
  /// the notes again — and the removal, through the queue.
  Future<void> _removeAppNotes(BuildContext context, WidgetRef ref) async {
    final t = context.l10n;
    final what = _names([
      if (disk.notes > 0) t.obNotes(disk.notes),
      if (disk.views > 0) t.obViews(disk.views),
      if (disk.boards > 0) t.obBoards(disk.boards),
    ], t);
    final folder = tildePath(root, home);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('vault.remove.dialog'),
        title: Text(t.obRemoveQ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                what.isEmpty
                    ? t.obRemoveBodyAll(folder)
                    : t.obRemoveBody(folder, what),
              ),
              const SizedBox(height: 10),
              Text(t.obRemoveStays),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.commonCancel),
          ),
          TextButton(
            key: const ValueKey('vault.remove.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t.obRemoveConfirm),
          ),
        ],
      ),
    );
    if (yes != true) return;
    // Read before the vault goes off: this widget goes with it.
    final settings = ref.read(vaultSettingsProvider.notifier);
    final sync = ref.read(vaultSyncProvider.notifier);
    await settings.update((s) => s.copyWith(enabled: false));
    await sync.removeAppNotes();
  }

  /// «Collega questo vault a questa memoria», after a confirmation that
  /// says what it changes (§8.6).
  Future<void> _relink(
    BuildContext context,
    WidgetRef ref,
    String? memory,
  ) async {
    final t = context.l10n;
    final theirs = disk.memory == null
        ? t.obOtherMemoryName
        : tildePath(p.dirname(disk.memory!), home);
    final ours = memory == null
        ? t.obThisInstance
        : tildePath(p.dirname(memory), home);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.obRelinkQ),
        content: Text(t.obRelinkBody(ours, theirs)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.commonCancel),
          ),
          TextButton(
            key: const ValueKey('vault.relink.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t.srcLink),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await ref.read(vaultSyncProvider.notifier).relink();
  }

  /// A problem's button (§10): a confirmation that lists [paths] and says
  /// what happens to them, then the export that does it.
  Future<void> _recover(
    BuildContext context,
    WidgetRef ref,
    VaultRecoveryKind kind,
    List<String> paths,
  ) async {
    final t = context.l10n;
    final n = paths.length;
    final backup = t.obBackup(n);
    final (title, body, action) = switch (kind) {
      VaultRecoveryKind.notes => (t.obRecoverNotesQ(n), backup, t.obRecover),
      VaultRecoveryKind.views => (
        t.obRestoreViewsQ(n),
        backup,
        t.commonRestore,
      ),
      VaultRecoveryKind.boards => (
        t.obRestoreBoardsQ(n),
        backup,
        t.commonRestore,
      ),
      VaultRecoveryKind.removed => (
        t.obPutBackQ(n),
        t.obPutBackBody(n),
        t.obPutBack,
      ),
    };
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('vault.recover.dialog'),
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(body),
              const SizedBox(height: 12),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final path in paths)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(path, style: SettingsText.detail),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.commonCancel),
          ),
          TextButton(
            key: const ValueKey('vault.recover.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (yes != true) return;
    final asked = paths.toSet();
    final removed = kind == VaultRecoveryKind.removed;
    await ref
        .read(vaultSyncProvider.notifier)
        .recover(
          putBack: removed ? asked : const {},
          takeBack: removed ? const {} : asked,
        );
  }
}

/// After «Togli le note dell'app», with the vault off: what went, what is
/// left, «Apri la cartella» — and «Riprova» when it did not finish.
class _RemovalResult extends ConsumerWidget {
  const _RemovalResult();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(vaultSyncProvider);
    final removal = sync.removal;
    if (removal == null || sync.removing) {
      return Text(
        context.l10n.obRemoving,
        key: const ValueKey('vault.removal'),
        style: SettingsText.helper,
      );
    }
    final places = ref.watch(vaultPlacesFutureProvider).valueOrNull;
    final root = places == null
        ? null
        : ref.watch(vaultSettingsProvider).rootIn(places.documents);
    final left = vaultRemovalLeft(
      removal,
      onRetry: sync.running
          ? null
          : () => ref.read(vaultSyncProvider.notifier).removeAppNotes(),
      l10n: context.l10n,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          vaultRemovalSentence(removal, home: places?.home, l10n: context.l10n),
          key: const ValueKey('vault.removal'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        if (left.isNotEmpty) ...[
          const SizedBox(height: 10),
          _ProblemList(left, prefix: 'vault'),
        ] else if (removal.complete) ...[
          const SizedBox(height: 4),
          Text(context.l10n.obNothingLeft, style: SettingsText.helper),
        ],
        if (root != null &&
            removal.status != VaultRemovalStatus.missingRoot) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: SettingsAction(
              key: const ValueKey('vault.removal.openFolder'),
              label: context.l10n.projectOpenFolder,
              icon: AppIcons.folderOpen,
              weight: ActionWeight.quiet,
              onPressed: () => ref.read(folderOpenerProvider)(root),
            ),
          ),
        ],
      ],
    );
  }
}

/// The four opt-ins (§10, §11), set in under the switch, and what turning
/// them off does.
class _OptIns extends ConsumerWidget {
  const _OptIns();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(vaultSettingsProvider);
    final notifier = ref.read(vaultSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.obPrivacy, style: SettingsText.fieldLabel),
        for (final MapEntry(key: optIn, value: (k, _, _))
            in vaultOptInRows.entries)
          SettingsSwitchRow(
            key: ValueKey(k),
            title: context.l10n.obOptInTitle(optIn.name),
            subtitle: context.l10n.obOptInBody(optIn.name),
            value: vaultOptInOn(settings, optIn),
            onChanged: (on) => notifier.update((s) => _withOptIn(s, optIn, on)),
            padding: const EdgeInsets.fromLTRB(16, 10, 0, 10),
          ),
        Padding(
          padding: const EdgeInsets.only(left: 16, top: 2),
          child: Text(context.l10n.obOptInsNote, style: SettingsText.helper),
        ),
      ],
    );
  }
}

/// The code layer (§12), folded: open, a switch for each project with its
/// code and test files; past the ceiling, off limits with the count. A
/// project already on can always be turned off.
class _CodeSection extends ConsumerStatefulWidget {
  const _CodeSection();

  @override
  ConsumerState<_CodeSection> createState() => _CodeSectionState();
}

class _CodeSectionState extends ConsumerState<_CodeSection> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(
      vaultSettingsProvider.select((s) => s.codeProjects.length),
    );
    final header = Semantics(
      button: true,
      expanded: _open,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('vault.code'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    _open ? AppIcons.chevronDown : AppIcons.chevronRight,
                    size: 14,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.obCodeNotes,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(context.l10n.obCodeSub, style: SettingsText.helper),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  context.l10n.obCodeProjects(on),
                  style: SettingsText.detail,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [header, if (_open) const _CodeProjects()],
    );
  }
}

class _CodeProjects extends ConsumerWidget {
  const _CodeProjects();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(vaultCodeRowsProvider).valueOrNull;
    if (rows == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 0, 6),
        child: Text(context.l10n.obFindingProjects, style: SettingsText.helper),
      );
    }
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 0, 6),
        child: Text(context.l10n.obNoProjects, style: SettingsText.helper),
      );
    }
    final counts = ref
        .watch(
          vaultCodeCountsProvider([for (final r in rows) r.path].join('\n')),
        )
        .valueOrNull;
    final layer = ref.watch(
      vaultSettingsProvider.select((s) => s.codeProjects),
    );
    final notifier = ref.read(vaultSettingsProvider.notifier);
    const limits = VaultLimits();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, row) in rows.indexed)
          () {
            final count = counts?[row.path];
            final on = layer.contains(row.path);
            final files = count?.files;
            final title = switch (count) {
              null => '${row.name} · …',
              VaultCodeCount(truncated: true) => context.l10n.obCodeTooMany(
                row.name,
                itNumber(SourceGraph.defaultMaxFiles),
              ),
              _ when files != null => context.l10n.obCodeFiles(
                row.name,
                itNumber(files),
              ),
              _ => row.name,
            };
            final why = count == null
                ? null
                : vaultCodeCountSentence(
                    count,
                    limits: limits,
                    l10n: context.l10n,
                  );
            return SettingsSwitchRow(
              key: ValueKey('vault.code.$i'),
              title: title,
              subtitle: why,
              value: on,
              onChanged:
                  on || (count?.fits(limits.codeFilesPerProject) ?? false)
                  ? (v) => notifier.update(
                      (s) => s.withCodeProject(row.path, on: v),
                    )
                  : null,
              padding: const EdgeInsets.fromLTRB(22, 8, 0, 8),
            );
          }(),
      ],
    );
  }
}

class _ProblemList extends StatelessWidget {
  const _ProblemList(this.problems, {this.prefix = 'vault.problem'});

  final List<VaultProblem> problems;

  /// The keys' first part: `<prefix>.<kind>`, `<prefix>.<kind>.action`.
  final String prefix;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, problem) in problems.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        _ProblemRow(
          problem,
          prefix: prefix,
          key: ValueKey('$prefix.${problem.kind}'),
        ),
      ],
    ],
  );
}

/// One problem: its sentence, a tap to list its paths, its button.
class _ProblemRow extends StatefulWidget {
  const _ProblemRow(this.problem, {required this.prefix, super.key});

  final VaultProblem problem;
  final String prefix;

  @override
  State<_ProblemRow> createState() => _ProblemRowState();
}

class _ProblemRowState extends State<_ProblemRow> {
  var _open = false;

  /// How many paths the list shows before «e altri N».
  static const _shown = 12;

  @override
  Widget build(BuildContext context) {
    final problem = widget.problem;
    final color = problem.error ? SettingsText.errorColor : HudTheme.amber;
    final paths = problem.paths;
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            problem.error ? AppIcons.error : AppIcons.warning,
            size: 14,
            color: problem.error ? HudTheme.danger : HudTheme.amber,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            problem.text,
            style: TextStyle(color: color, fontSize: 12.5, height: 1.4),
          ),
        ),
        if (paths.isNotEmpty)
          Icon(
            _open ? AppIcons.chevronDown : AppIcons.chevronRight,
            size: 14,
            color: Colors.white.withValues(alpha: 0.6),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (paths.isEmpty)
          line
        else
          Semantics(
            button: true,
            expanded: _open,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: line,
              ),
            ),
          ),
        if (_open && paths.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 22, top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final path in paths.take(_shown))
                  Text(path, style: SettingsText.detail),
                if (paths.length > _shown)
                  Text(
                    context.l10n.obAndMore(paths.length - _shown),
                    style: SettingsText.detail,
                  ),
              ],
            ),
          ),
        if (problem.action case final action?)
          Padding(
            padding: const EdgeInsets.only(left: 14, top: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SettingsAction(
                key: ValueKey('${widget.prefix}.${problem.kind}.action'),
                label: action,
                weight: ActionWeight.secondary,
                onPressed: problem.onAction,
              ),
            ),
          ),
      ],
    );
  }
}
