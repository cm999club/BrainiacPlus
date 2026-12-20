import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'vault_fingerprint.dart';
import 'vault_lock.dart';
import 'vault_manifest.dart';
import 'vault_opt_ins.dart';

// Applying a plan to the vault (F6 spec §8.3, D4). Pure Dart (D20): it runs
// in the export's isolate.
//
// The app writes only what it wrote and nobody changed since. «Changed» is
// decided on the ownership fingerprint (§8.2): what Obsidian does on its own
// — re-serialising a `.base`, updating links after a rename — leaves a file
// the app's. A note the user renamed or moved is followed; one the user
// changed is theirs and is left alone; what the app did not write is never
// touched, unless it is certainly the app's: a file the journal names with
// its bytes, one identical to the plan, an empty one (a link clicked in
// Obsidian creates it).
//
// Only the memory the manifest names writes its vault, and only one writer
// at a time (§8.6, D11): another memory's export writes nothing at all, and
// one that finds the lock held by a live writer gives up after one wait.
//
// A vault the app creates — no manifest, no `.obsidian/` in its folder or
// above — gets the preseed in `.obsidian/` once (§7, D9); from then on
// `.obsidian/` is Obsidian's and the user's, never written and never in the
// manifest, which records only `preseeded`.
//
// One export, in order: `tmp/` emptied → the preseed of a new vault → the
// journal replayed (an export cut short) and the manifest saved — a new
// vault's too, before any note → the fingerprints of an older build's
// manifest brought to this build's, saved → renames followed → the plan,
// built on the manifest's frozen names → writes → the code notes the plan
// removes, when intact (§8.4) → empty folders of the app removed → the
// manifest, with the plan's scans. An archive note of the app that still
// holds the text of an opt-in now off loses its blocks (§8.4). On request
// (§10, §13), a note the user removed is written again, and a file the
// user changed is first copied to `.brainiac-vault/backup/<minute>/` with
// its path, then written again: the app's from there. Every
// write goes to `tmp/`, then a flushed line in the journal, then a re-check
// of the target, then the rename: an export cut short at any point leaves a
// vault the next one understands.
//
// «Togli le note dell'app» (§16 commit 27, [removeVaultNotes]) goes by the
// same proof: a file of the manifest that is still the app's goes — checked,
// moved aside into `tmp/`, checked again — then the app's folders left
// empty, then its bookkeeping. What the user changed, what the app did not
// write, `.obsidian/` and the copies in `backup/` stay.

/// One file a plan wants in the vault.
class PlannedFile {
  const PlannedFile({
    required this.path,
    required this.kind,
    required this.source,
    required this.text,
    this.touched,
    this.runs,
  });

  /// Its path in the vault: relative, POSIX, outside the hidden folders.
  final String path;

  /// One of [vaultEntryKinds].
  final String kind;

  /// What in the memory it comes from: the key of its frozen name (D6).
  final String source;

  /// What it holds.
  final String text;

  /// For a `file` or `code` note: a run wrote the file.
  final bool? touched;

  /// For a recap: the runs it counts.
  final List<String>? runs;
}

/// Why the code layer of a project was held back in one export (§8.4,
/// §12).
enum VaultCodeProblem {
  /// The project's folder could not be scanned: nothing removed.
  scanFailed,

  /// The scan stopped at its ceiling: no code note written, none removed.
  truncated,

  /// The scan has less than half the files of the last trustworthy one (a
  /// disk half unmounted, a branch switched): the notes of what it lists
  /// are written, none removed.
  shrunk,

  /// More code and test files than a project may bring: refused, nothing
  /// written, nothing removed.
  tooManyFiles,

  /// A project new to the layer would take the vault past its notes:
  /// refused, nothing written.
  tooManyNotes,
}

/// A project whose code layer one export held back, and why.
class VaultCodeIssue {
  const VaultCodeIssue(
    this.project,
    this.problem, {
    this.files,
    this.previous,
    this.limit,
  });

  /// The project's folder.
  final String project;
  final VaultCodeProblem problem;

  /// The scan's files ([VaultCodeProblem.shrunk]), or its code and test
  /// files ([VaultCodeProblem.tooManyFiles]).
  final int? files;

  /// The files of the last trustworthy scan ([VaultCodeProblem.shrunk]).
  final int? previous;

  /// The ceiling that refused it ([VaultCodeProblem.tooManyFiles],
  /// [VaultCodeProblem.tooManyNotes]).
  final int? limit;

  @override
  String toString() => '$project: ${problem.name}';
}

/// What an export does to the code layer besides writing its notes (§8.4).
class VaultCodeChanges {
  const VaultCodeChanges({
    this.remove = const {},
    this.scans,
    this.verdicts,
    this.issues = const [],
  });

  /// The `code` notes the plan no longer has that go when intact, by path:
  /// their project left the layer, or their file left a trustworthy scan.
  /// One the user changed stays and leaves the manifest; anything that is
  /// not an untouched `code` note of the app is refused.
  final Set<String> remove;

  /// The manifest's `scans` from this export on; null keeps them.
  final Map<String, int>? scans;

  /// The manifest's `verdicts` from this export on; null keeps them.
  final Map<String, VaultCodeVerdict>? verdicts;

  /// The projects held back, for the report.
  final List<VaultCodeIssue> issues;
}

/// What one export writes, and what it does to the code layer.
class VaultWork {
  const VaultWork({
    required this.files,
    this.code = const VaultCodeChanges(),
    this.withheld = const {},
  });

  final List<PlannedFile> files;
  final VaultCodeChanges code;

  /// The opt-ins that are off (§8.4): their blocks leave the intact notes
  /// of the archive too, which [files] does not have; a changed note that
  /// still holds one is counted ([VaultReport.keptText]).
  final Set<VaultOptIn> withheld;
}

/// The plan of one export, built on the manifest as the export found it —
/// journal replayed, renames followed — so a name the manifest froze is the
/// name the plan uses.
typedef VaultPlanBuilder = VaultWork Function(VaultManifest manifest);

/// The frozen path of every source in [manifest] (D6), gone ones included:
/// a note the user removed keeps its name, and nothing new takes it.
Map<String, String> frozenPathsOf(VaultManifest manifest) {
  final paths = manifest.entries.keys.toList()..sort();
  return {for (final path in paths) manifest.entries[path]!.source: path};
}

/// What the user asked to have back (§10, §13), by path, as the
/// confirmation listed them. Only the app's files are concerned: a path the
/// manifest does not have — a file of the user's — is never touched.
class VaultRecovery {
  const VaultRecovery({this.putBack = const {}, this.takeBack = const {}});

  /// «Rimetti le note tolte»: the app's notes the user removed, written
  /// again where they were.
  final Set<String> putBack;

  /// «Riprendi le note dell'app», «Ripristina le viste», a board's
  /// «Ripristina»: the app's files the user changed, copied to the backup
  /// with their paths, then written again.
  final Set<String> takeBack;
}

/// Test seams of [applyVaultPlan].
class VaultWriterHooks {
  const VaultWriterHooks({
    this.beforeRecheck,
    this.afterRename,
    this.beforeRemove,
    this.afterRemove,
  });

  /// Runs between a write's journal line and the re-check of its target:
  /// where a save the user makes in Obsidian may land.
  final void Function(String path)? beforeRecheck;

  /// Runs after each rename, with how many there have been: where an
  /// export can be cut short.
  final void Function(String path, int renames)? afterRename;

  /// Runs between the check of a file «Togli le note dell'app» removes and
  /// its move aside: where a save the user makes may land.
  final void Function(String path)? beforeRemove;

  /// Runs after a file «Togli le note dell'app» removed has gone: where the
  /// vault's folder may be moved before the next one is checked.
  final void Function(String path)? afterRemove;
}

/// A note the export followed to where the user renamed or moved it.
class VaultFollowed {
  const VaultFollowed(this.from, this.to);

  final String from;
  final String to;

  @override
  String toString() => '$from → $to';
}

/// Something the disk or the plan refused, with the path it is about.
class VaultIssue {
  const VaultIssue(this.path, this.message);

  final String path;
  final String message;

  @override
  String toString() => '$path: $message';
}

/// How the export found the manifest.
enum VaultManifestState {
  loaded,

  /// None: a new vault, or one whose manifest was removed. Rebuilt by
  /// adoption.
  missing,

  /// One this app does not read. Rebuilt by adoption, and the card says so.
  unreadable,
}

/// Whether an export ran.
enum VaultExportStatus {
  exported,

  /// The vault is another memory's ([VaultReport.otherMemory]): nothing
  /// written.
  otherMemory,

  /// Another writer holds the lock: nothing written.
  busy,

  /// The disk refused even the lock: nothing written, the errors say why.
  failed,

  /// The vault's folder is not there, and the app does not recreate it on
  /// its own (§3.1): nothing written. Or it went during the export (moved
  /// or deleted): the export stopped there, and [VaultReport.written] says
  /// what reached it before; the journal it took along has those writes.
  missingRoot,

  /// The folder chosen for a new vault is not one ([VaultReport.refusal]
  /// says why): nothing written.
  refused,

  /// The folder holds none of the app's records ([holdsVaultRecords]) and
  /// the export does not create a vault: only «Crea il vault» makes one
  /// (§3.1). «Togli le note dell'app» emptied it — maybe in another
  /// instance, after this export's request was made (§19.4): nothing
  /// written.
  notVault,
}

/// What one export did. Paths are the vault's, in the order they came up.
class VaultReport {
  const VaultReport({
    this.status = VaultExportStatus.exported,
    this.otherMemory,
    this.refusal,
    this.written = const [],
    this.same = const [],
    this.changed = const [],
    this.foreign = const [],
    this.gone = const [],
    this.followed = const [],
    this.adopted = const [],
    this.removedDirs = const [],
    this.removed = const [],
    this.released = const [],
    this.codeIssues = const [],
    this.preseeded = const [],
    this.keptText = const {},
    this.putBack = const [],
    this.takenBack = const [],
    this.backup,
    this.notRecovered = const [],
    this.errors = const [],
    this.manifestState = VaultManifestState.loaded,
    this.manifestProblem,
    this.ms = 0,
  });

  final VaultExportStatus status;

  /// The memory the vault's manifest names, when it is not this one.
  final String? otherMemory;

  /// Why the folder cannot be a new vault, in the card's words.
  final String? refusal;

  /// Files whose bytes the app wrote.
  final List<String> written;

  /// Planned files that already were as planned.
  final List<String> same;

  /// The app's files the user changed: left alone (D4).
  final List<String> changed;

  /// Files at a planned path that are not the app's: left alone, and the
  /// plan does not write there.
  final List<String> foreign;

  /// The app's files the user removed, and no rename was found for: not
  /// written again until the user asks.
  final List<String> gone;

  final List<VaultFollowed> followed;

  /// Files taken in as the app's: from the journal, identical to the plan,
  /// or empty.
  final List<String> adopted;

  /// Empty folders of the app, removed.
  final List<String> removedDirs;

  /// The app's intact code notes removed (§8.4).
  final List<String> removed;

  /// The app's code notes the plan removed and the user had changed: left
  /// where they are, and no longer in the manifest — the user's.
  final List<String> released;

  /// The projects whose code layer this export held back.
  final List<VaultCodeIssue> codeIssues;

  /// The files of `.obsidian/` a new vault got (§7).
  final List<String> preseeded;

  /// The notes the user changed that still hold the text of an opt-in that
  /// is off, by opt-in (§8.4, §10): the app does not touch them.
  final Map<VaultOptIn, List<String>> keptText;

  /// The notes «Rimetti le note tolte» wrote again.
  final List<String> putBack;

  /// The files «Riprendi» or «Ripristina» wrote again, the user's version
  /// in [backup].
  final List<String> takenBack;

  /// Where this export copied the files it took back, as a vault path
  /// (`.brainiac-vault/backup/<AAAA-MM-GG HH.MM>`); null when it took none.
  final String? backup;

  /// Files asked back that cannot be written again: their source is no
  /// longer in the memory (the archive, D5). A changed one is left as it is
  /// and leaves the manifest — the user's; a removed one leaves it too.
  final List<String> notRecovered;

  final List<VaultIssue> errors;

  final VaultManifestState manifestState;

  /// Why the manifest did not read, when it did not.
  final String? manifestProblem;

  /// How long the export took.
  final int ms;

  /// How many files the app wrote.
  int get writes => written.length;

  /// The changed notes, views and boards apart: the card names them
  /// differently (§10).
  List<String> get changedNotes => _withExtension(changed, '.md');
  List<String> get changedViews => _withExtension(changed, '.base');
  List<String> get changedBoards => _withExtension(changed, '.canvas');

  static List<String> _withExtension(List<String> paths, String ext) => [
    for (final path in paths)
      if (path.toLowerCase().endsWith(ext)) path,
  ];
}

/// Applies the plan [plan] builds to the vault at [root] (§8.3) — its
/// files, and its removals of the code layer (§8.4), and what [recovery]
/// asks back (§10) — for the
/// memory at [memory] (a new or rebuilt manifest names it, resolved); a
/// new vault first gets [preseed] in `.obsidian/`, by file name. Only
/// with [create] («Crea il vault») is a folder without the app's records
/// made a vault; checked again under the lock, so an export that waited
/// on «Togli le note dell'app» does not write back what it removed. A
/// vault whose manifest names another memory is not touched, nor one whose
/// lock another writer holds ([VaultReport.status]). Never throws for what
/// the disk refuses: that is in [VaultReport.errors], and the manifest and
/// the journal stay consistent. Anything else — a bug, a crash — leaves what
/// the journal recorded for the next export, and the lock released.
VaultReport applyVaultPlan(
  String root, {
  required String memory,
  required VaultPlanBuilder plan,
  bool create = false,
  VaultWriterHooks hooks = const VaultWriterHooks(),
  DateTime Function() clock = DateTime.now,
  VaultLocking locking = const VaultLocking(),
  Map<String, String> preseed = const {},
  VaultRecovery recovery = const VaultRecovery(),
}) {
  final watch = Stopwatch()..start();
  final resolved = resolveMemoryPath(memory);
  VaultReport refused(VaultExportStatus status, {String? other}) => VaultReport(
    status: status,
    otherMemory: other,
    ms: watch.elapsedMilliseconds,
  );
  bool notVault() => !create && !holdsVaultRecords(root);

  if (FileSystemEntity.typeSync(root) != FileSystemEntityType.directory) {
    return refused(VaultExportStatus.missingRoot);
  }
  // Read only: a folder that is not a vault of the app, or is another
  // memory's, does not even get a lock (nor the hidden folder it lives in).
  if (notVault()) return refused(VaultExportStatus.notVault);
  if (_otherMemoryOf(root, resolved) case final other?) {
    return refused(VaultExportStatus.otherMemory, other: other);
  }
  final VaultLock lock;
  switch (VaultLock.acquire(root, memory: resolved, locking: locking)) {
    case VaultLockHeld(lock: final held):
      lock = held;
    case VaultLockBusy():
      return refused(VaultExportStatus.busy);
    case VaultLockFailed(:final message):
      // «Togli le note dell'app» took `.brainiac-vault/` along while this
      // export waited for its lock: not a disk that refuses.
      if (notVault()) return refused(VaultExportStatus.notVault);
      return VaultReport(
        status: VaultExportStatus.failed,
        errors: [VaultIssue('$vaultHiddenDir/lock', message)],
        ms: watch.elapsedMilliseconds,
      );
  }
  try {
    // Again under the lock: another instance may have emptied it with
    // «Togli le note dell'app», or linked it, meanwhile.
    if (notVault()) return refused(VaultExportStatus.notVault);
    if (_otherMemoryOf(root, resolved) case final other?) {
      return refused(VaultExportStatus.otherMemory, other: other);
    }
    final export = _Export(root, resolved, hooks, clock, preseed, recovery);
    try {
      export.open();
      export
        ..apply(plan(export.manifest))
        ..finish();
    } on _VaultRootGone {
      // Moved or deleted meanwhile: not made again where it was (§3.1).
      return export.rootGoneReport(watch.elapsedMilliseconds);
    }
    return export.report(watch.elapsedMilliseconds);
  } finally {
    lock.release();
  }
}

/// The vault's folder went during an export or a removal.
class _VaultRootGone implements Exception {
  const _VaultRootGone();
}

/// The memory the manifest at [root] names, when it is not [resolved].
String? _otherMemoryOf(String root, String resolved) =>
    switch (readVaultManifest(root)) {
      ManifestLoaded(:final manifest)
          when resolveMemoryPath(manifest.memory) != resolved =>
        manifest.memory,
      _ => null,
    };

/// [path] made absolute and normalised, its links resolved: the file's
/// when it exists, else its folder's. Two names of one memory give one
/// path (D11).
String resolveMemoryPath(String path) {
  final abs = p.normalize(p.absolute(path));
  try {
    return File(abs).resolveSymbolicLinksSync();
  } on FileSystemException {
    // Not there yet: its folder may be.
  }
  try {
    return p.join(
      Directory(p.dirname(abs)).resolveSymbolicLinksSync(),
      p.basename(abs),
    );
  } on FileSystemException {
    return abs;
  }
}

/// What «Collega questo vault a questa memoria» did.
enum VaultRelinkResult {
  relinked,

  /// No manifest to relink: nothing changed.
  noManifest,

  /// Another writer holds the lock: nothing changed.
  busy,

  /// The disk refused: the manifest is as it was.
  failed,
}

/// «Collega questo vault a questa memoria» (§8.6): the manifest of the
/// vault at [root] names [memory] from now on. Only that field changes,
/// under the lock. Never throws.
VaultRelinkResult relinkVaultMemory(
  String root, {
  required String memory,
  VaultLocking locking = const VaultLocking(),
}) {
  if (readVaultManifest(root) is! ManifestLoaded) {
    return VaultRelinkResult.noManifest;
  }
  final resolved = resolveMemoryPath(memory);
  final VaultLock lock;
  switch (VaultLock.acquire(root, memory: resolved, locking: locking)) {
    case VaultLockHeld(lock: final held):
      lock = held;
    case VaultLockBusy():
      return VaultRelinkResult.busy;
    case VaultLockFailed():
      return VaultRelinkResult.failed;
  }
  try {
    final read = readVaultManifest(root);
    if (read is! ManifestLoaded) return VaultRelinkResult.noManifest;
    saveVaultManifest(root, read.manifest.copyWith(memory: resolved));
    return VaultRelinkResult.relinked;
  } on FileSystemException {
    return VaultRelinkResult.failed;
  } finally {
    lock.release();
  }
}

/// What «Togli le note dell'app» did (§16 commit 27).
enum VaultRemovalStatus {
  /// It ran: the app's intact files and its empty folders went. With
  /// [VaultRemovalReport.errors], some are still there, and so is the
  /// manifest, for another try.
  removed,

  /// No manifest: nothing in the folder is provably the app's. Nothing
  /// removed.
  noManifest,

  /// A manifest this app does not read: nothing removed.
  unreadable,

  /// The vault is another memory's ([VaultRemovalReport.otherMemory]):
  /// nothing removed.
  otherMemory,

  /// Another writer holds the lock: nothing removed.
  busy,

  /// The disk refused even the lock, or the removal broke: the errors say
  /// why.
  failed,

  /// The vault's folder is not there, or went during the removal:
  /// [VaultRemovalReport.removed] says what went before it did.
  missingRoot,
}

/// What «Togli le note dell'app» removed, and what it left. Paths are the
/// vault's, sorted.
class VaultRemovalReport {
  const VaultRemovalReport({
    this.status = VaultRemovalStatus.removed,
    this.otherMemory,
    this.removed = const [],
    this.removedDirs = const [],
    this.changed = const [],
    this.foreign = const [],
    this.keptDirs = const [],
    this.hidden = const [],
    this.errors = const [],
    this.ms = 0,
  });

  final VaultRemovalStatus status;

  /// The memory the vault's manifest names, when it is not this one.
  final String? otherMemory;

  /// The app's files still as it wrote them: removed.
  final List<String> removed;

  /// The app's folders left empty: removed, deepest first.
  final List<String> removedDirs;

  /// The app's files the user changed, or something that is not a file at
  /// their path: left. Once the removal is [complete], they are the user's.
  final List<String> changed;

  /// The files the app did not write, outside the hidden folders: left.
  final List<String> foreign;

  /// The app's folders that still hold something: left.
  final List<String> keptDirs;

  /// What is left in the vault's folder that starts with a dot: `.obsidian`,
  /// `.trash`, what is still in `.brainiac-vault/` (the copies in `backup`),
  /// or `.brainiac-vault` itself while the removal is not [complete].
  final List<String> hidden;

  /// What the disk refused: those files are still there.
  final List<VaultIssue> errors;

  /// How long it took.
  final int ms;

  /// Nothing of the app's is left: its files, its manifest and its journal
  /// are gone, and the folder is no longer a vault of the app.
  bool get complete => status == VaultRemovalStatus.removed && errors.isEmpty;

  /// The removed notes, views and boards apart: the card counts them.
  List<String> get removedNotes => VaultReport._withExtension(removed, '.md');
  List<String> get removedViews => VaultReport._withExtension(removed, '.base');
  List<String> get removedBoards =>
      VaultReport._withExtension(removed, '.canvas');
}

/// «Togli le note dell'app» (§16 commit 27): removes from the vault at
/// [root] the files its manifest says the app wrote and that are still as
/// it wrote them — by the ownership fingerprint (§8.2), so links Obsidian
/// updated after a rename do not keep a note — then the app's folders left
/// empty. A file the user changed stays, and so does anything the app did
/// not write, `.obsidian/`, `.trash/` and the copies in
/// `.brainiac-vault/backup/`. A file is checked, moved aside into `tmp/`
/// and checked again before it goes: a save the user makes meanwhile goes
/// back where it was. The finished writes of an export cut short (the
/// journal) are the app's too; a note the user moved is not followed — only
/// the manifest's paths are removed. Once nothing of the app's is left,
/// its journal, `tmp/` and manifest go too, and the folder is no longer a
/// vault of the app; when the disk refused something, the manifest keeps
/// what is left, for another try. Only for the memory the manifest names
/// (D11), under the lock (§8.6). A vault folder that goes meanwhile stops
/// it ([VaultRemovalStatus.missingRoot]), with what went before. Never
/// throws for what the disk refuses.
VaultRemovalReport removeVaultNotes(
  String root, {
  required String memory,
  VaultWriterHooks hooks = const VaultWriterHooks(),
  DateTime Function() clock = DateTime.now,
  VaultLocking locking = const VaultLocking(),
}) {
  final watch = Stopwatch()..start();
  VaultRemovalReport refused(
    VaultRemovalStatus status, {
    String? other,
    List<VaultIssue> errors = const [],
  }) => VaultRemovalReport(
    status: status,
    otherMemory: other,
    errors: errors,
    ms: watch.elapsedMilliseconds,
  );
  if (FileSystemEntity.typeSync(root) != FileSystemEntityType.directory) {
    return refused(VaultRemovalStatus.missingRoot);
  }
  final resolved = resolveMemoryPath(memory);
  VaultManifest? found;
  (VaultRemovalStatus, String?)? refusal() {
    switch (readVaultManifest(root)) {
      case ManifestMissing():
        return (VaultRemovalStatus.noManifest, null);
      case ManifestUnreadable():
        return (VaultRemovalStatus.unreadable, null);
      case ManifestLoaded(:final manifest)
          when resolveMemoryPath(manifest.memory) != resolved:
        return (VaultRemovalStatus.otherMemory, manifest.memory);
      case ManifestLoaded(:final manifest):
        found = manifest;
        return null;
    }
  }

  // Read only: a folder without a manifest of this memory does not even
  // get a lock (nor the hidden folder the lock lives in).
  if (refusal() case (final status, final other)) {
    return refused(status, other: other);
  }
  final VaultLock lock;
  switch (VaultLock.acquire(root, memory: resolved, locking: locking)) {
    case VaultLockHeld(lock: final held):
      lock = held;
    case VaultLockBusy():
      return refused(VaultRemovalStatus.busy);
    case VaultLockFailed(:final message):
      return refused(
        VaultRemovalStatus.failed,
        errors: [VaultIssue('$vaultHiddenDir/lock', message)],
      );
  }
  final _Export removal;
  try {
    // Again under the lock: another instance may have linked it meanwhile.
    if (refusal() case (final status, final other)) {
      return refused(status, other: other);
    }
    removal = _Export(
      root,
      resolved,
      hooks,
      clock,
      const {},
      const VaultRecovery(),
    );
    try {
      removal
        ..openForRemoval(found!)
        ..removeAppFiles();
    } on _VaultRootGone {
      // Moved or deleted meanwhile: what went before it did is said.
      return removal.rootGoneRemovalReport(watch.elapsedMilliseconds);
    }
  } finally {
    lock.release();
  }
  removal.dropHiddenDirWhenEmpty();
  return removal.removalReport(watch.elapsedMilliseconds);
}

/// Obsidian's folder in a vault: the app writes it once, at creation.
const String obsidianDir = '.obsidian';

/// How often the manifest is saved during an export, in writes.
const int _saveEvery = 100;

/// The kinds of file a rename can be followed for.
const List<String> _vaultExtensions = ['.md', '.base', '.canvas'];

String _extensionOf(String path) {
  final lower = path.toLowerCase();
  for (final ext in _vaultExtensions) {
    if (lower.endsWith(ext)) return ext;
  }
  return '';
}

/// Where each of [olds] — missing notes with one ownership fingerprint,
/// twins — went among [news], the files outside the manifest with that
/// fingerprint. Obsidian moves or renames one note or one folder at a
/// time, so a note keeps most of its path: the folders it starts with and
/// those it ends with, its name among them. An old and a new are paired
/// when each is the other's only best — the one that keeps the most of
/// the other's path; a tie pairs neither, and an old left unpaired is
/// gone (§8.3).
Map<String, String> pairTwinsByPath(List<String> olds, List<String> news) {
  int kept(String a, String b) {
    final x = a.split('/'), y = b.split('/');
    final most = x.length < y.length ? x.length : y.length;
    var head = 0;
    while (head < most && x[head] == y[head]) {
      head++;
    }
    var tail = 0;
    while (head + tail < most &&
        x[x.length - 1 - tail] == y[y.length - 1 - tail]) {
      tail++;
    }
    return head + tail;
  }

  // The one of [among] that keeps the most of [path], or null on a tie.
  String? onlyBest(String path, List<String> among) {
    String? best;
    var score = -1, ties = 0;
    for (final other in among) {
      final s = kept(path, other);
      if (s > score) {
        best = other;
        score = s;
        ties = 1;
      } else if (s == score) {
        ties++;
      }
    }
    return ties == 1 ? best : null;
  }

  return {
    for (final old in olds)
      if (onlyBest(old, news) case final now? when onlyBest(now, olds) == old)
        old: now,
  };
}

/// Whether [path] is one a plan may write: relative, POSIX, normalised,
/// nothing hidden on the way, nothing above the vault.
bool _isPlannable(String path) {
  if (path.isEmpty || p.posix.isAbsolute(path) || path.contains('\\')) {
    return false;
  }
  if (p.posix.normalize(path) != path) return false;
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.' || part == '..' || part.startsWith('.')) {
      return false;
    }
  }
  return true;
}

/// Only spaces, tabs and line breaks: what Obsidian leaves when a link to
/// a note that is not there is clicked.
bool _blank(List<int> bytes) =>
    bytes.every((b) => b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D);

enum _Type { absent, file, other }

/// What is at a path of the vault.
sealed class _Disk {
  const _Disk();
}

class _Absent extends _Disk {
  const _Absent();
}

/// A folder, a link, or a file behind a folder that is a link: never
/// written through.
class _NotPlain extends _Disk {
  const _NotPlain();
}

class _Bytes extends _Disk {
  const _Bytes(this.bytes);
  final List<int> bytes;
}

/// What a write expects to find at its target when it re-checks it.
sealed class _Expect {
  const _Expect();
}

/// Nothing there, or only blanks.
class _ExpectFree extends _Expect {
  const _ExpectFree();
}

/// The app's file, with this ownership fingerprint.
class _ExpectOwn extends _Expect {
  const _ExpectOwn(this.own);
  final String own;
}

class _Export {
  _Export(
    this.root,
    this.memory,
    this.hooks,
    this.clock,
    this.preseed,
    this.recovery,
  ) : journal = VaultJournal(root);

  final String root;
  final String memory;
  final VaultWriterHooks hooks;
  final DateTime Function() clock;
  final Map<String, String> preseed;
  final VaultRecovery recovery;
  final VaultJournal journal;

  late VaultManifest _base;
  late Map<String, VaultEntry> _entries;
  late Set<String> _dirs;

  var _state = VaultManifestState.loaded;
  String? _problem;
  var _renames = 0;
  var _tmpFiles = 0;

  final _written = <String>[];
  final _same = <String>[];
  final _changed = <String>[];
  final _foreign = <String>[];
  final _followed = <VaultFollowed>[];
  final _adopted = <String>[];
  final _removedDirs = <String>[];
  final _removed = <String>[];
  final _released = <String>[];
  var _codeIssues = const <VaultCodeIssue>[];
  var _withheld = const <VaultOptIn>{};
  final _keptText = <VaultOptIn, List<String>>{};
  final _putBack = <String>[];
  final _takenBack = <String>[];
  final _notRecovered = <String>[];
  String? _backup;
  final _preseeded = <String>[];
  final _errors = <VaultIssue>[];

  /// The manifest as it stands now.
  VaultManifest get manifest =>
      _base.copyWith(entries: Map.unmodifiable(_entries), dirs: _sortedDirs());

  List<String> _sortedDirs() => _dirs.toList()..sort();

  String _abs(String path) => p.join(root, path);

  // ── Opening ─────────────────────────────────────────────────────────

  void open() {
    _emptyTmp();
    switch (readVaultManifest(root)) {
      case ManifestLoaded(:final manifest):
        _base = manifest;
      case ManifestMissing():
        _state = VaultManifestState.missing;
        _base = VaultManifest(memory: memory, createdAt: clock().toUtc());
      case ManifestUnreadable(:final reason):
        _state = VaultManifestState.unreadable;
        _problem = reason;
        _base = VaultManifest(memory: memory, createdAt: clock().toUtc());
    }
    _entries = Map.of(_base.entries);
    _dirs = {..._base.dirs};
    if (_state == VaultManifestState.missing && !_base.preseeded) _preseed();
    // A vault without a manifest gets one before its first note (§8.3): an
    // export cut short, or a last save the disk refuses, leaves a folder
    // that is still a vault of the app.
    _replayJournal(save: _state == VaultManifestState.missing);
    _refreshFingerprints();
    _followRenames();
  }

  /// A new vault's `.obsidian/` (§7): only when there is none in the
  /// vault's folder or above it — the folder may have been opened in
  /// Obsidian already, or be inside a vault of the user's. Each file goes
  /// through `tmp/` and is renamed into place; one already there is never
  /// replaced. The manifest says `preseeded` once all of them are there,
  /// and it is saved right after, before any note, so it happens once.
  void _preseed() {
    if (preseed.isEmpty || _obsidianAtOrAbove()) return;
    final names = preseed.keys.toList();
    try {
      Directory(_abs(obsidianDir)).createSync();
      for (final name in names) {
        final target = File(_abs('$obsidianDir/$name'));
        final tmp = File(
          p.join(_makeTmp().path, 'preseed-$pid-${_tmpFiles++}.part'),
        );
        tmp.writeAsBytesSync(utf8.encode(preseed[name]!), flush: true);
        if (FileSystemEntity.typeSync(target.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          tmp.deleteSync();
          continue;
        }
        tmp.renameSync(target.path);
        _preseeded.add('$obsidianDir/$name');
      }
    } on FileSystemException catch (e) {
      _errors.add(VaultIssue(obsidianDir, _message(e)));
    }
    if (_preseeded.length == names.length) {
      _base = _base.copyWith(preseeded: true);
    }
  }

  /// Whether the vault's folder, or a folder above it — by the path given
  /// or by the one its links resolve to — has a `.obsidian/`.
  bool _obsidianAtOrAbove() {
    final starts = {p.normalize(p.absolute(root))};
    try {
      starts.add(Directory(root).resolveSymbolicLinksSync());
    } on FileSystemException {
      // Not there: the path as given is all there is.
    }
    for (final start in starts) {
      for (var dir = start; ; dir = p.dirname(dir)) {
        if (FileSystemEntity.typeSync(
              p.join(dir, obsidianDir),
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound) {
          return true;
        }
        if (p.dirname(dir) == dir) break;
      }
    }
    return false;
  }

  void _emptyTmp() {
    final tmp = Directory(vaultTmpDir(root));
    try {
      if (!tmp.existsSync()) return;
      for (final child in tmp.listSync(followLinks: false)) {
        child.deleteSync(recursive: true);
      }
    } on FileSystemException catch (e) {
      _errors.add(VaultIssue('$vaultHiddenDir/tmp', e.message));
    }
  }

  /// The writes an export cut short finished: their files still have the
  /// bytes the journal recorded, so they are the app's (§8.3). The
  /// manifest is saved when there were some, or when [save] says so.
  void _replayJournal({bool save = false}) {
    final List<VaultJournalEntry> lines;
    try {
      lines = journal.read();
    } on FileSystemException catch (e) {
      _errors.add(VaultIssue('$vaultHiddenDir/journal.jsonl', e.message));
      return;
    }
    if (lines.isEmpty) {
      if (save) _save();
      return;
    }
    final before = Map.of(_entries);
    final replayed = replayJournal(
      manifest,
      lines.where((l) => _isPlannable(l.path)),
      rawOnDisk: (path) => rawOfVaultFile(root, path),
    );
    _entries = Map.of(replayed.entries);
    for (final line in lines) {
      final now = _entries[line.path];
      if (now != null && before[line.path]?.raw != now.raw) {
        if (!_adopted.contains(line.path)) _adopted.add(line.path);
      }
    }
    _save();
  }

  /// The fingerprints of a manifest an older build wrote, brought to this
  /// build's (§8.2, §19.2): what `own` reduces has changed, and a file the
  /// change concerns — a note of the shipped F6 with a Markdown link to the
  /// vault — would otherwise read as the user's, never written again,
  /// though nobody touched it. Every entry of such a manifest is marked
  /// with the version it was computed by ([VaultEntry.ownVersion]). One
  /// whose file still has the bytes it recorded, or its `own` by either
  /// version, is the app's: it gets this build's `own`. One that cannot be
  /// checked — its file not there, or changed — keeps its mark, and is
  /// tried again at every export; the renames match it by its version. A
  /// manifest rebuilt from the journal alone (§13) has lines of a version
  /// nobody recorded: they are checked as the oldest. The manifest is saved
  /// before anything is written (§8.3).
  void _refreshFingerprints() {
    final old = _state == VaultManifestState.loaded ? _base.fingerprints : 1;
    var changed = false;
    if (old < vaultFingerprintVersion) {
      changed =
          _entries.isNotEmpty || _base.fingerprints < vaultFingerprintVersion;
      _entries.updateAll(
        (_, entry) =>
            entry.ownVersion == null ? entry.copyWith(ownVersion: old) : entry,
      );
      _base = _base.copyWith(fingerprints: vaultFingerprintVersion);
    }
    final marked = [
      for (final MapEntry(key: path, value: entry) in _entries.entries)
        if (entry.ownVersion != null && _isPlannable(path)) path,
    ]..sort();
    for (final path in marked) {
      final entry = _entries[path]!;
      final List<int> bytes;
      try {
        if (_read(path) case _Bytes(bytes: final read)) {
          bytes = read;
        } else {
          continue;
        }
      } on FileSystemException {
        // Read again by the plan, which says what the disk refuses.
        continue;
      }
      final have = fingerprintBytes(path, bytes);
      if (have.raw == entry.raw) {
        _entries[path] = entry.copyWith(fingerprints: have);
      } else if (have.own == entry.own ||
          fingerprintBytes(path, bytes, version: entry.ownVersion!).own ==
              entry.own) {
        // Obsidian rewrote it, the app's still: only `own` was the old one.
        _entries[path] = entry.copyWith(
          fingerprints: VaultFingerprints(
            raw: entry.raw,
            content: entry.content,
            own: have.own,
          ),
        );
      } else {
        continue;
      }
      changed = true;
    }
    if (changed) _save();
  }

  /// Every entry whose file is no longer where the manifest has it looks
  /// for it among the vault's files outside the manifest: one with its
  /// extension and its ownership fingerprint is where it went; none, or
  /// more than one, and it is gone. Twins — several missing entries with
  /// one fingerprint, as the same file in two projects of the same shape
  /// has — are told apart by their paths ([pairTwinsByPath]). An entry an
  /// older build computed ([VaultEntry.ownVersion]) is looked for by its
  /// version's fingerprint, and follows with this build's.
  void _followRenames() {
    final missing = [
      for (final MapEntry(key: path, value: entry) in _entries.entries)
        if (!entry.gone && _typeOf(path) == _Type.absent) path,
    ]..sort();
    if (missing.isEmpty) return;

    String key(String ext, String own) => '$ext\u0000$own';
    final wanted = <String, List<String>>{};
    for (final path in missing) {
      wanted
          .putIfAbsent(key(_extensionOf(path), _entries[path]!.own), () => [])
          .add(path);
    }
    final extensions = {for (final path in missing) _extensionOf(path)};
    final versions = {
      for (final path in missing)
        _entries[path]!.ownVersion ?? vaultFingerprintVersion,
    };
    final found = <String, List<String>>{};
    final ownNow = <String, String>{};
    for (final path in _vaultFiles()) {
      if (_entries.containsKey(path)) continue;
      final ext = _extensionOf(path);
      if (!extensions.contains(ext)) continue;
      final List<int> bytes;
      try {
        bytes = File(_abs(path)).readAsBytesSync();
      } on FileSystemException {
        continue;
      }
      ownNow[path] = fingerprintBytes(path, bytes).own;
      final owns = {
        for (final version in versions)
          version == vaultFingerprintVersion
              ? ownNow[path]!
              : fingerprintBytes(path, bytes, version: version).own,
      };
      final keys = [
        for (final own in owns)
          if (wanted.containsKey(key(ext, own))) key(ext, own),
      ];
      // By one version one entry's, by the other another's (twins, one
      // of them checked already): it is neither's.
      if (keys.length != 1) continue;
      found.putIfAbsent(keys.single, () => []).add(path);
    }
    for (final MapEntry(key: k, value: olds) in wanted.entries) {
      final news = found[k] ?? const <String>[];
      final to = olds.length == 1
          ? {if (news.length == 1) olds.single: news.single}
          : pairTwinsByPath(olds, news);
      for (final old in olds) {
        final now = to[old];
        if (now == null) {
          _entries[old] = _entries[old]!.copyWith(gone: true);
          continue;
        }
        final entry = _entries.remove(old)!;
        _entries[now] = entry.ownVersion == null
            ? entry
            : entry.copyWith(
                fingerprints: VaultFingerprints(
                  raw: entry.raw,
                  content: entry.content,
                  own: ownNow[now]!,
                ),
              );
        _followed.add(VaultFollowed(old, now));
      }
    }
  }

  /// The vault's files outside its hidden folders, as vault paths, sorted.
  List<String> _vaultFiles() {
    final out = <String>[];
    void walk(Directory dir, String rel) {
      final List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } on FileSystemException {
        return;
      }
      for (final child in children) {
        final name = p.basename(child.path);
        if (name.startsWith('.')) continue;
        final path = rel.isEmpty ? name : '$rel/$name';
        if (child is Directory) {
          walk(child, path);
        } else if (child is File) {
          out.add(path);
        }
      }
    }

    walk(Directory(root), '');
    return out..sort();
  }

  // ── Applying ────────────────────────────────────────────────────────

  void apply(VaultWork work) {
    _withheld = work.withheld;
    final files = work.files;
    final remove = work.code.remove;
    final planned = <String>{};
    for (final f in files) {
      if (!_isPlannable(f.path) || !vaultEntryKinds.contains(f.kind)) {
        _errors.add(VaultIssue(f.path, 'not a path or a kind a plan writes'));
        continue;
      }
      if (!planned.add(f.path)) {
        _errors.add(VaultIssue(f.path, 'planned twice'));
        continue;
      }
      try {
        _applyOne(f);
      } on FileSystemException catch (e) {
        _errors.add(VaultIssue(f.path, _message(e)));
      }
    }
    final archive = _entries.keys.where((k) => !planned.contains(k)).toList()
      ..sort();
    for (final path in archive) {
      try {
        if (remove.contains(path)) {
          _removeCode(path);
        } else {
          _checkArchive(path);
        }
      } on FileSystemException catch (e) {
        _errors.add(VaultIssue(path, _message(e)));
      }
    }
    for (final path in remove.where(planned.contains).toList()..sort()) {
      _errors.add(VaultIssue(path, 'planned and removed: kept'));
    }
    if (work.code.scans case final scans?) {
      _base = _base.copyWith(scans: Map.unmodifiable(scans));
    }
    if (work.code.verdicts case final verdicts?) {
      _base = _base.copyWith(verdicts: Map.unmodifiable(verdicts));
    }
    _codeIssues = List.unmodifiable(work.code.issues);
  }

  /// A code note the plan no longer has and removes (§8.4): gone when it
  /// is still the app's; one the user changed stays where it is and leaves
  /// the manifest. Only an untouched `code` note of the app is removed:
  /// a note a run wrote is the archive's (D5), anything else is refused.
  void _removeCode(String path) {
    final entry = _entries[path]!;
    if (entry.kind != 'code' || entry.touched == true) {
      _errors.add(VaultIssue(path, 'not a code note the app may remove'));
      _checkArchive(path);
      return;
    }
    switch (_read(path)) {
      case _Absent():
        _entries.remove(path);
      case _NotPlain():
        _entries.remove(path);
        _released.add(path);
      case _Bytes(:final bytes):
        if (fingerprintBytes(path, bytes).own != entry.own) {
          _entries.remove(path);
          _released.add(path);
          return;
        }
        File(_abs(path)).deleteSync();
        _entries.remove(path);
        _removed.add(path);
        if (_removed.length % _saveEvery == 0) _save();
    }
  }

  /// One planned file, by the table of §8.3.
  void _applyOne(PlannedFile f) {
    final entry = _entries[f.path];
    if (entry != null && entry.source != f.source) {
      _errors.add(
        VaultIssue(f.path, 'the manifest has it for ${entry.source}'),
      );
      return;
    }
    final want = fingerprintText(f.path, f.text);
    final disk = _read(f.path);

    switch (disk) {
      case _NotPlain():
        (entry != null && !entry.gone ? _changed : _foreign).add(f.path);
      case _Absent():
        if (entry == null) {
          _write(f, want, const _ExpectFree());
        } else if (!entry.gone) {
          // It went between the renames and now.
          _entries[f.path] = entry.copyWith(gone: true);
        } else if (recovery.putBack.contains(f.path)) {
          // «Rimetti le note tolte».
          if (_write(f, want, const _ExpectFree())) _putBack.add(f.path);
        }
      case _Bytes(:final bytes):
        final have = fingerprintBytes(f.path, bytes);
        if (entry != null && entry.gone && have.own == entry.own) {
          // Put back by the user, the app's bytes: the app's again.
          _ownedByApp(f, want, have);
        } else if (entry != null && !entry.gone) {
          if (have.own == entry.own) {
            _ownedByApp(f, want, have);
          } else if (have.content == want.content) {
            _entries[f.path] = _entryOf(f, have);
            _adopted.add(f.path);
          } else if (recovery.takeBack.contains(f.path)) {
            _takeBack(f, want, have, bytes);
          } else {
            _changedByUser(f.path, bytes);
          }
        } else if (_blank(bytes)) {
          _write(f, want, const _ExpectFree(), adopting: true);
        } else if (have.content == want.content) {
          _entries[f.path] = _entryOf(f, have);
          _adopted.add(f.path);
        } else {
          _foreign.add(f.path);
        }
    }
  }

  /// [f]'s file is the app's: rewritten when the plan means something
  /// else, otherwise only its fingerprints and facts recorded.
  void _ownedByApp(
    PlannedFile f,
    VaultFingerprints want,
    VaultFingerprints have,
  ) {
    if (have.content == want.content) {
      _entries[f.path] = _entryOf(f, have);
      _same.add(f.path);
    } else {
      _write(f, want, _ExpectOwn(have.own));
    }
  }

  VaultEntry _entryOf(PlannedFile f, VaultFingerprints fp) => VaultEntry(
    kind: f.kind,
    source: f.source,
    raw: fp.raw,
    content: fp.content,
    own: fp.own,
    touched: f.touched == true || (_entries[f.path]?.touched ?? false)
        ? true
        : f.touched,
    runs: f.runs,
  );

  /// An entry the plan no longer has: the archive (D5). It is not
  /// rewritten — its source is gone — but a change to it is the user's.
  /// Asked back, it cannot be written again: it leaves the manifest.
  void _checkArchive(String path) {
    final entry = _entries[path]!;
    final disk = _read(path);
    if (entry.gone) {
      if (disk case _Bytes(
        :final bytes,
      ) when fingerprintBytes(path, bytes).own == entry.own) {
        _entries[path] = entry.copyWith(gone: false);
      } else if (disk is _Absent && recovery.putBack.contains(path)) {
        _letGo(path);
      }
      return;
    }
    switch (disk) {
      case _Absent():
        _entries[path] = entry.copyWith(gone: true);
      case _NotPlain():
        if (recovery.takeBack.contains(path)) {
          _letGo(path);
        } else {
          _changed.add(path);
        }
      case _Bytes(:final bytes):
        final have = fingerprintBytes(path, bytes);
        if (have.own != entry.own) {
          if (recovery.takeBack.contains(path)) {
            _letGo(path);
          } else {
            _changedByUser(path, bytes);
          }
        } else if (_withoutWithheld(path, bytes) case final text?) {
          // The app's, with the text of an opt-in now off: out it goes.
          _write(
            PlannedFile(
              path: path,
              kind: entry.kind,
              source: entry.source,
              text: text,
              touched: entry.touched,
              runs: entry.runs,
            ),
            fingerprintText(path, text),
            _ExpectOwn(have.own),
          );
        } else if (have.raw != entry.raw) {
          _entries[path] = entry.copyWith(fingerprints: have);
        }
    }
  }

  /// An archive file asked back that the app cannot write again (its
  /// source is no longer in the memory): out of the manifest, the file
  /// left as it is — the user's.
  void _letGo(String path) {
    _entries.remove(path);
    _notRecovered.add(path);
  }

  /// «Riprendi» / «Ripristina» (§10): [f]'s file, which the user changed
  /// ([bytes]), copied to this export's backup folder with its path, then
  /// written as the plan has it. A backup the disk refuses leaves the file
  /// the user's, with the reason in the report.
  void _takeBack(
    PlannedFile f,
    VaultFingerprints want,
    VaultFingerprints have,
    List<int> bytes,
  ) {
    try {
      final copy = p.join(_backupDir(), f.path);
      makeVaultDir(root, p.dirname(copy));
      File(_abs(copy)).writeAsBytesSync(bytes, flush: true);
    } on FileSystemException catch (e) {
      _errors.add(VaultIssue(f.path, 'backup: ${_message(e)}'));
      _changedByUser(f.path, bytes);
      return;
    }
    if (_write(f, want, _ExpectOwn(have.own))) _takenBack.add(f.path);
  }

  /// This export's backup folder, as a vault path: the local minute, with
  /// « (2)», « (3)» when one of that minute is already there.
  String _backupDir() {
    if (_backup case final backup?) return backup;
    final t = clock().toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final name =
        '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}.${two(t.minute)}';
    var dir = '$vaultHiddenDir/backup/$name';
    for (
      var n = 2;
      FileSystemEntity.typeSync(_abs(dir), followLinks: false) !=
          FileSystemEntityType.notFound;
      n++
    ) {
      dir = '$vaultHiddenDir/backup/$name ($n)';
    }
    return _backup = dir;
  }

  /// [bytes], the note at [path], without the blocks of the opt-ins that
  /// are off; null when it holds none, or is not a note in UTF-8.
  String? _withoutWithheld(String path, List<int> bytes) {
    if (_withheld.isEmpty || _extensionOf(path) != '.md') return null;
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return null;
    }
    final out = withoutVaultOptIns(text, _withheld);
    return out == text ? null : out;
  }

  /// The app's file at [path], changed by the user: left alone and counted
  /// — for the opt-ins that are off and whose text it still holds, too.
  void _changedByUser(String path, List<int> bytes) {
    _changed.add(path);
    if (_withheld.isEmpty || _extensionOf(path) != '.md') return;
    final text = utf8.decode(bytes, allowMalformed: true);
    for (final optIn in VaultOptIn.values) {
      if (_withheld.contains(optIn) && holdsVaultOptIn(text, optIn)) {
        _keptText.putIfAbsent(optIn, () => []).add(path);
      }
    }
  }

  /// What kind of thing is at [path], without reading it: nothing, a
  /// file, or something never written through — a folder, a link, a file
  /// behind a folder that is a link.
  _Type _typeOf(String path) {
    var rel = '';
    for (final part in p.posix.split(p.posix.dirname(path))) {
      if (part == '.') continue;
      rel = rel.isEmpty ? part : '$rel/$part';
      switch (FileSystemEntity.typeSync(_abs(rel), followLinks: false)) {
        case FileSystemEntityType.notFound:
          return _Type.absent;
        case FileSystemEntityType.directory:
          continue;
        default:
          return _Type.other;
      }
    }
    return switch (FileSystemEntity.typeSync(_abs(path), followLinks: false)) {
      FileSystemEntityType.notFound => _Type.absent,
      FileSystemEntityType.file => _Type.file,
      _ => _Type.other,
    };
  }

  /// What is at [path], its bytes when it is a file.
  _Disk _read(String path) => switch (_typeOf(path)) {
    _Type.absent => const _Absent(),
    _Type.other => const _NotPlain(),
    _Type.file => _Bytes(File(_abs(path)).readAsBytesSync()),
  };

  /// Writes [f]: its bytes in `tmp/`, flushed; a line in the journal,
  /// flushed; the target re-checked against [expect]; the rename. A save
  /// the user made before the re-check wins: then false.
  bool _write(
    PlannedFile f,
    VaultFingerprints want,
    _Expect expect, {
    bool adopting = false,
  }) {
    _ensureRoot();
    final tmp = File(
      p.join(vaultTmpDir(root), 'note-$pid-${_tmpFiles++}.part'),
    );
    var renamed = false;
    try {
      _makeTmp();
      tmp.writeAsBytesSync(utf8.encode(f.text), flush: true);
      journal.append(
        VaultJournalEntry(
          path: f.path,
          kind: f.kind,
          source: f.source,
          raw: want.raw,
          content: want.content,
          own: want.own,
          touched: _entryOf(f, want).touched,
          runs: f.runs,
        ),
      );
      hooks.beforeRecheck?.call(f.path);
      if (!_stillAsExpected(f, expect)) return false;
      _makeParents(f.path);
      tmp.renameSync(_abs(f.path));
      renamed = true;
    } finally {
      if (!renamed) {
        try {
          if (tmp.existsSync()) tmp.deleteSync();
        } on FileSystemException {
          // Emptied at the start of the next export.
        }
      }
    }
    _renames++;
    _entries[f.path] = _entryOf(f, want);
    _written.add(f.path);
    if (adopting) _adopted.add(f.path);
    hooks.afterRename?.call(f.path, _renames);
    if (_renames % _saveEvery == 0) _save();
    return true;
  }

  /// Whether [f]'s target is still what the write was decided on; when it
  /// is not, the change is counted where it belongs.
  bool _stillAsExpected(PlannedFile f, _Expect expect) {
    final now = _read(f.path);
    switch (expect) {
      case _ExpectFree():
        switch (now) {
          case _Absent():
            return true;
          case _Bytes(:final bytes) when _blank(bytes):
            return true;
          default:
            _foreign.add(f.path);
            return false;
        }
      case _ExpectOwn(:final own):
        switch (now) {
          case _Bytes(:final bytes)
              when fingerprintBytes(f.path, bytes).own == own:
            return true;
          case _Absent():
            _entries[f.path] = _entries[f.path]!.copyWith(gone: true);
            return false;
          default:
            _changed.add(f.path);
            return false;
        }
    }
  }

  /// Creates the folders on the way to [path], recording the ones the app
  /// created.
  void _makeParents(String path) {
    var rel = '';
    for (final part in p.posix.split(p.posix.dirname(path))) {
      if (part == '.') continue;
      rel = rel.isEmpty ? part : '$rel/$part';
      final dir = Directory(_abs(rel));
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        dir.createSync();
        _dirs.add(rel);
      }
    }
  }

  // ── Finishing ───────────────────────────────────────────────────────

  void finish() {
    _removeEmptyDirs();
    _base = _base.copyWith(exportedAt: clock().toUtc());
    _save();
  }

  /// The app's folders left empty go, deepest first; any other folder
  /// stays, empty or not (§8.4).
  void _removeEmptyDirs() {
    int depth(String d) => '/'.allMatches(d).length;
    final sorted = _dirs.toList()
      ..sort((a, b) {
        final byDepth = depth(b).compareTo(depth(a));
        return byDepth != 0 ? byDepth : a.compareTo(b);
      });
    for (final rel in sorted) {
      final dir = Directory(_abs(rel));
      if (!_isPlainDir(rel)) {
        // Gone, something else in its place, a link on the way, or not a
        // path of the vault: no longer the app's.
        _dirs.remove(rel);
        continue;
      }
      try {
        if (dir.listSync(followLinks: false).isEmpty) {
          dir.deleteSync();
          _dirs.remove(rel);
          _removedDirs.add(rel);
        }
      } on FileSystemException catch (e) {
        _errors.add(VaultIssue(rel, _message(e)));
      }
    }
  }

  /// Whether [rel] is a folder of the vault reached through folders only:
  /// a path a plan may write, no link on the way, not a link itself.
  bool _isPlainDir(String rel) {
    if (!_isPlannable(rel)) return false;
    var at = '';
    for (final part in rel.split('/')) {
      at = at.isEmpty ? part : '$at/$part';
      if (FileSystemEntity.typeSync(_abs(at), followLinks: false) !=
          FileSystemEntityType.directory) {
        return false;
      }
    }
    return true;
  }

  // ── Removing («Togli le note dell'app») ────────────────────────────

  /// The vault as a removal finds it: `tmp/` emptied, the journal of an
  /// export cut short replayed — its finished writes are the app's too —
  /// and an older build's fingerprints brought to this build's.
  void openForRemoval(VaultManifest manifest) {
    _emptyTmp();
    _base = manifest;
    _entries = Map.of(manifest.entries);
    _dirs = {...manifest.dirs};
    _replayJournal();
    _refreshFingerprints();
  }

  /// Every file of the manifest still as the app wrote it goes, then the
  /// app's folders left empty; then, when the disk refused nothing, the
  /// bookkeeping — otherwise the manifest keeps what is left. A vault whose
  /// folder goes meanwhile stops the removal ([_VaultRootGone]): its notes
  /// would read as ones the user removed, and its bookkeeping as gone.
  void removeAppFiles() {
    for (final path in _entries.keys.toList()..sort()) {
      if (!_isPlannable(path)) {
        // Not a path the app writes (a manifest edited by hand): never
        // touched, and forgotten.
        _entries.remove(path);
        continue;
      }
      _ensureRoot();
      try {
        _removeIfApp(path);
      } on FileSystemException catch (e) {
        // The folder that went, not the disk, when it is no longer there.
        _ensureRoot();
        _errors.add(VaultIssue(path, _message(e)));
      }
    }
    _removeEmptyDirs();
    _ensureRoot();
    if (_errors.isEmpty) {
      _dropBookkeeping();
    } else {
      _save();
    }
  }

  /// The file at [path] goes when it is still the app's: checked, moved
  /// aside into `tmp/`, checked again, deleted. One the user changed — or
  /// something that is not a file — stays; a save that lands between the
  /// two checks goes back.
  void _removeIfApp(String path) {
    final entry = _entries[path]!;
    switch (_read(path)) {
      case _Absent():
        // Removed by the user already: nothing to remove.
        _entries.remove(path);
      case _NotPlain():
        _changed.add(path);
      case _Bytes(:final bytes):
        if (fingerprintBytes(path, bytes).own != entry.own) {
          _changed.add(path);
          return;
        }
        hooks.beforeRemove?.call(path);
        final aside = File(
          p.join(_makeTmp().path, 'remove-$pid-${_tmpFiles++}.part'),
        );
        File(_abs(path)).renameSync(aside.path);
        if (fingerprintBytes(path, aside.readAsBytesSync()).own == entry.own) {
          aside.deleteSync();
          _entries.remove(path);
          _removed.add(path);
          hooks.afterRemove?.call(path);
          return;
        }
        _restoreAside(path, aside);
        _changed.add(path);
    }
  }

  /// [aside], a file the user saved while it was being removed, back at
  /// [path]; when something new is there already, into the backup folder
  /// with its path. Never left in `tmp/`, which every export empties.
  void _restoreAside(String path, File aside) {
    if (_typeOf(path) == _Type.absent) {
      try {
        aside.renameSync(_abs(path));
        return;
      } on FileSystemException {
        // Its folder went meanwhile: the backup keeps it.
      }
    }
    final copy = p.join(_backupDir(), path);
    makeVaultDir(root, p.dirname(copy));
    aside.renameSync(_abs(copy));
  }

  /// Nothing of the app's is left: its journal, `tmp/` and manifest go —
  /// the manifest last, so a removal cut short still has one. The copies in
  /// `backup/` stay.
  void _dropBookkeeping() {
    try {
      final journalFile = File(journal.path);
      if (journalFile.existsSync()) journalFile.deleteSync();
      final tmp = Directory(vaultTmpDir(root));
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      final manifestFile = File(vaultManifestPath(root));
      if (manifestFile.existsSync()) manifestFile.deleteSync();
    } on FileSystemException catch (e) {
      _errors.add(VaultIssue(vaultHiddenDir, _message(e)));
      _save();
    }
  }

  /// After a complete removal, once the lock is released: the app's hidden
  /// folder goes when nothing is left in it.
  void dropHiddenDirWhenEmpty() {
    if (_errors.isNotEmpty) return;
    final dir = Directory(p.join(root, vaultHiddenDir));
    try {
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) ==
              FileSystemEntityType.directory &&
          dir.listSync(followLinks: false).isEmpty) {
        dir.deleteSync();
      }
    } on FileSystemException {
      // It stays: the report says so.
    }
  }

  /// A removal the vault's folder left: what went before it did, the files
  /// the user had changed, and what the disk refused. What is left went
  /// with the folder.
  VaultRemovalReport rootGoneRemovalReport(int ms) => VaultRemovalReport(
    status: VaultRemovalStatus.missingRoot,
    removed: List.unmodifiable(_removed),
    removedDirs: List.unmodifiable(_removedDirs),
    changed: List.unmodifiable(_changed.toList()..sort()),
    errors: List.unmodifiable(_errors),
    ms: ms,
  );

  /// What the removal did, and what is left in the vault.
  VaultRemovalReport removalReport(int ms) {
    final ours = _entries.keys.toSet();
    return VaultRemovalReport(
      removed: List.unmodifiable(_removed),
      removedDirs: List.unmodifiable(_removedDirs),
      changed: List.unmodifiable(_changed.toList()..sort()),
      foreign: List.unmodifiable([
        for (final path in _vaultFiles())
          if (!ours.contains(path)) path,
      ]),
      keptDirs: List.unmodifiable(_sortedDirs()),
      hidden: List.unmodifiable(_hiddenLeft()),
      errors: List.unmodifiable(_errors),
      ms: ms,
    );
  }

  /// What starts with a dot in the vault's folder; of the app's own hidden
  /// folder, once nothing of the app's is left, what is still in it.
  List<String> _hiddenLeft() {
    final out = <String>[];
    try {
      for (final child in Directory(root).listSync(followLinks: false)) {
        final name = p.basename(child.path);
        if (!name.startsWith('.')) continue;
        if (name == vaultHiddenDir && _errors.isEmpty && child is Directory) {
          for (final inner in child.listSync(followLinks: false)) {
            out.add('$vaultHiddenDir/${p.basename(inner.path)}');
          }
        } else {
          out.add(name);
        }
      }
    } on FileSystemException {
      // The folder does not list: nothing to say.
    }
    return out..sort();
  }

  /// Saves the manifest, flushed, and empties the journal whose writes it
  /// now holds. A disk that refuses keeps both as they were; a vault whose
  /// folder has gone stops the export.
  void _save() {
    _ensureRoot();
    try {
      saveVaultManifest(root, manifest);
    } on FileSystemException catch (e) {
      _errors.add(VaultIssue('$vaultHiddenDir/manifest.json', _message(e)));
      return;
    }
    try {
      journal.truncate();
    } on FileSystemException catch (e) {
      // The manifest holds the journal's writes: replaying them is harmless.
      _errors.add(VaultIssue('$vaultHiddenDir/journal.jsonl', _message(e)));
    }
  }

  static String _message(FileSystemException e) {
    final os = e.osError?.message;
    return os == null || os.isEmpty ? e.message : '${e.message}: $os';
  }

  /// Throws [_VaultRootGone] when the vault's folder is no longer there —
  /// moved or deleted during the export: nothing more is written, and the
  /// folder is not made again where it was (§3.1).
  void _ensureRoot() {
    if (FileSystemEntity.typeSync(root) != FileSystemEntityType.directory) {
      throw const _VaultRootGone();
    }
  }

  /// `tmp/`, made where missing — never the vault's folder ([makeVaultDir]).
  Directory _makeTmp() => makeVaultDir(root, p.join(vaultHiddenDir, 'tmp'));

  /// An export the vault's folder left: what reached it before it went, and
  /// what the disk refused.
  VaultReport rootGoneReport(int ms) => VaultReport(
    status: VaultExportStatus.missingRoot,
    written: List.unmodifiable(_written),
    errors: List.unmodifiable(_errors),
    ms: ms,
  );

  VaultReport report(int ms) {
    final gone = [
      for (final MapEntry(key: path, value: entry) in _entries.entries)
        if (entry.gone) path,
    ]..sort();
    return VaultReport(
      written: List.unmodifiable(_written),
      same: List.unmodifiable(_same),
      changed: List.unmodifiable(_changed),
      foreign: List.unmodifiable(_foreign),
      gone: List.unmodifiable(gone),
      followed: List.unmodifiable(_followed),
      adopted: List.unmodifiable(_adopted),
      removedDirs: List.unmodifiable(_removedDirs),
      removed: List.unmodifiable(_removed),
      released: List.unmodifiable(_released),
      codeIssues: _codeIssues,
      preseeded: List.unmodifiable(_preseeded),
      keptText: Map.unmodifiable({
        for (final optIn in VaultOptIn.values)
          if (_keptText[optIn] case final paths?)
            optIn: List<String>.unmodifiable(paths),
      }),
      putBack: List.unmodifiable(_putBack),
      takenBack: List.unmodifiable(_takenBack),
      backup: _takenBack.isEmpty ? null : _backup,
      notRecovered: List.unmodifiable(_notRecovered),
      errors: List.unmodifiable(_errors),
      manifestState: _state,
      manifestProblem: _problem,
      ms: ms,
    );
  }
}
