import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../../core/services/bookkeeping_io.dart' show appHomeDir;

import 'vault_code_notes.dart';
import 'vault_ledger.dart';
import 'vault_lock.dart';
import 'vault_manifest.dart';
import 'vault_plan.dart';
import 'vault_writer.dart';

// One export, off the UI thread (F6 spec §8.7), into a dedicated vault
// (§3.1, D8, D18). Pure Dart (D20).
//
// The UI thread takes only the snapshot ([VaultInput]); the plan, the
// fingerprints and the writes run in `Isolate.run`. A new vault is created
// only on «Crea il vault», after [checkVaultRoot]; a vault whose folder has
// gone is not recreated on its own.

/// Why a folder cannot be a new vault (§3.1).
enum VaultRootProblem {
  /// A relative path: it would depend on where the app was launched from.
  notAbsolute,
  temporary,
  insideProjects,
  insideGit,
  insideVault,
  flatpakHidden,
  notAFolder,
  notEmpty,
  otherMemory,
}

/// The card's sentence for each problem but [VaultRootProblem.otherMemory],
/// which names the two memories.
const Map<VaultRootProblem, String> vaultRootSentences = {
  VaultRootProblem.notAbsolute: 'Serve il percorso intero della cartella.',
  VaultRootProblem.temporary:
      'È una cartella temporanea: Obsidian non la vede e sparirebbe al '
      'riavvio.',
  VaultRootProblem.insideProjects:
      'Gli agenti scrivono qui: scegli una cartella fuori dai progetti.',
  VaultRootProblem.insideGit:
      'È dentro un repository git: finirebbe in git status.',
  VaultRootProblem.insideVault:
      'È dentro un vault Obsidian che usi già. Per ora il vault di '
      'BrainiacPlus è una cartella sua: scegline una fuori.',
  VaultRootProblem.flatpakHidden: 'Obsidian non la vedrebbe.',
  VaultRootProblem.notAFolder: 'È un file, non una cartella.',
  VaultRootProblem.notEmpty: 'Ci sono già dei file tuoi.',
};

/// What [checkVaultRoot] found.
class VaultRootCheck {
  const VaultRootCheck.ok()
    : problem = null,
      sentence = null,
      otherMemory = null;

  const VaultRootCheck._(this.problem, this.sentence, {this.otherMemory});

  final VaultRootProblem? problem;

  /// The card's words for [problem].
  final String? sentence;

  /// The memory the folder's manifest names, for
  /// [VaultRootProblem.otherMemory].
  final String? otherMemory;

  bool get ok => problem == null;

  factory VaultRootCheck._of(VaultRootProblem problem) =>
      VaultRootCheck._(problem, vaultRootSentences[problem]);
}

/// The folders the checks know about the machine, as seams for the tests.
class VaultRootRules {
  const VaultRootRules({
    this.temporary = const ['/tmp', '/var/tmp', '/run/user'],
    this.flatpakVisible = const ['/media', '/mnt', '/run/media'],
  });

  /// Emptied at a reboot, and hidden from the Flatpak (§1.5).
  final List<String> temporary;

  /// What the Flatpak sees besides `$HOME` (§1.5).
  final List<String> flatpakVisible;
}

/// The hidden entries a new vault may already have (§3.1).
const Set<String> _allowedInNewVault = {'.obsidian', vaultHiddenDir, '.trash'};

/// Whether [path] can be a new vault for the memory at [memory], each
/// refusal with its sentence (§3.1). Checked in this order: a relative
/// path; a temporary folder; the agents' folders; a git repository below
/// `$HOME` (a `$HOME` that is a repository of dotfiles does not count); an
/// Obsidian vault the user already has (D18); with the Flatpak, a resolved
/// path it does not see; a file; a folder with files of the user's; a
/// vault of another memory (D11). Reads the disk, never writes it.
VaultRootCheck checkVaultRoot(
  String path, {
  required String home,
  required String memory,
  Iterable<String> projectRoots = const [],
  Iterable<String> projects = const [],
  String? agentWorkspace,
  bool flatpak = false,
  VaultRootRules rules = const VaultRootRules(),
}) {
  if (!p.isAbsolute(path)) {
    return VaultRootCheck._of(VaultRootProblem.notAbsolute);
  }
  final given = p.normalize(path);
  final resolved = _resolvePartial(given);
  final both = {given, resolved};
  bool atOrUnder(String root, String x) =>
      p.equals(root, x) || p.isWithin(root, x);
  bool anyUnder(Iterable<String> roots) =>
      roots.any((root) => both.any((x) => atOrUnder(p.normalize(root), x)));
  Set<String> withResolved(Iterable<String> paths) => {
    for (final x in paths) ...{p.normalize(x), _resolvePartial(p.normalize(x))},
  };

  if (anyUnder(rules.temporary)) {
    return VaultRootCheck._of(VaultRootProblem.temporary);
  }
  if (anyUnder(withResolved([...projectRoots, ...projects, ?agentWorkspace]))) {
    return VaultRootCheck._of(VaultRootProblem.insideProjects);
  }

  final homes = withResolved([home]);
  for (final x in both) {
    for (final h in homes) {
      for (var dir = x; p.isWithin(h, dir); dir = p.dirname(dir)) {
        if (_exists(p.join(dir, '.git'))) {
          return VaultRootCheck._of(VaultRootProblem.insideGit);
        }
      }
    }
  }

  final hasManifest = _exists(vaultManifestPath(given));
  for (final x in both) {
    for (var dir = x; ; dir = p.dirname(dir)) {
      // The folder itself may be a vault of BrainiacPlus (it has the
      // manifest); a vault around it never is ours (D18).
      final ours = dir == x && hasManifest;
      if (!ours && _exists(p.join(dir, '.obsidian'))) {
        return VaultRootCheck._of(VaultRootProblem.insideVault);
      }
      if (p.dirname(dir) == dir) break;
    }
  }

  if (flatpak &&
      !withResolved([
        home,
        ...rules.flatpakVisible,
      ]).any((root) => atOrUnder(root, resolved))) {
    return VaultRootCheck._of(VaultRootProblem.flatpakHidden);
  }

  switch (FileSystemEntity.typeSync(given)) {
    case FileSystemEntityType.notFound:
      return const VaultRootCheck.ok();
    case FileSystemEntityType.directory:
      break;
    default:
      return VaultRootCheck._of(VaultRootProblem.notAFolder);
  }
  if (!hasManifest) {
    final List<FileSystemEntity> children;
    try {
      children = Directory(given).listSync(followLinks: false);
    } on FileSystemException {
      return VaultRootCheck._of(VaultRootProblem.notEmpty);
    }
    if (children.any((c) => !_allowedInNewVault.contains(p.basename(c.path)))) {
      return VaultRootCheck._of(VaultRootProblem.notEmpty);
    }
    return const VaultRootCheck.ok();
  }
  if (readVaultManifest(given) case ManifestLoaded(
    :final manifest,
  ) when resolveMemoryPath(manifest.memory) != resolveMemoryPath(memory)) {
    return VaultRootCheck._(
      VaultRootProblem.otherMemory,
      'Questo vault è della memoria di '
      '${tildePath(p.dirname(manifest.memory), home)}; questa istanza usa '
      '${tildePath(p.dirname(resolveMemoryPath(memory)), home)}.',
      otherMemory: manifest.memory,
    );
  }
  return const VaultRootCheck.ok();
}

/// [path] with `$HOME` written `~`.
String tildePath(String path, String home) {
  final h = p.normalize(home);
  if (p.equals(h, path)) return '~';
  return p.isWithin(h, path) ? '~/${p.relative(path, from: h)}' : path;
}

bool _exists(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) !=
    FileSystemEntityType.notFound;

/// [path] with the links of its longest existing part resolved: where the
/// folder is, or will be once created.
String _resolvePartial(String path) {
  var head = path;
  final tail = <String>[];
  while (true) {
    try {
      return p.joinAll([Directory(head).resolveSymbolicLinksSync(), ...tail]);
    } on FileSystemException {
      final parent = p.dirname(head);
      if (parent == head) return path;
      tail.insert(0, p.basename(head));
      head = parent;
    }
  }
}

/// One export: where, from what, and whether it creates the vault.
class VaultRequest {
  const VaultRequest({
    required this.root,
    required this.input,
    this.create = false,
    this.relink = false,
    this.flatpak = false,
    this.projectRoots = const [],
    this.rules = const VaultRootRules(),
    this.locking = const VaultLocking(),
    this.recovery = const VaultRecovery(),
    this.appHome,
  });

  /// The caller's app home (`appHomeDir()`): the export's isolate starts
  /// with the default one, so the export sets it first and every read in
  /// there (project files, token files, the off-limits check) uses the
  /// caller's. Null: the value the caller has when it calls [exportVault].
  final String? appHome;

  /// The vault's folder, as the user chose it.
  final String root;

  final VaultInput input;

  /// «Crea il vault»: check the folder and create it. Otherwise a folder
  /// that is not there is not recreated, and one without the app's records
  /// is not written ([VaultExportStatus.notVault]).
  final bool create;

  /// «Collega questo vault a questa memoria» (§8.6): before the export,
  /// the manifest names [VaultInput.memory].
  final bool relink;

  /// Obsidian is the Flatpak: the folder must be one it sees.
  final bool flatpak;

  /// The dashboard's project roots (`~/sviluppo`, `agent_workspace`).
  final List<String> projectRoots;

  final VaultRootRules rules;
  final VaultLocking locking;

  /// What the user asked to have back (§10): «Rimetti», «Riprendi»,
  /// «Ripristina».
  final VaultRecovery recovery;
}

/// [request]'s export in its own isolate (§8.7).
Future<VaultReport> exportVault(VaultRequest request) {
  final home = request.appHome ?? appHomeDir();
  return Isolate.run(() {
    // First thing: this isolate's app home is the caller's, not `$HOME`.
    appHomeDir = () => home;
    return exportVaultNow(request);
  });
}

/// [request]'s export on this thread: what [exportVault] runs.
VaultReport exportVaultNow(VaultRequest request) {
  final input = request.input;
  final root = request.root;
  if (request.create) {
    final check = checkVaultRoot(
      root,
      home: input.home,
      memory: input.memory,
      projectRoots: request.projectRoots,
      projects: [for (final project in input.projects) project.path],
      agentWorkspace: input.agentWorkspace,
      flatpak: request.flatpak,
      rules: request.rules,
    );
    if (check.problem == VaultRootProblem.otherMemory) {
      return VaultReport(
        status: VaultExportStatus.otherMemory,
        otherMemory: check.otherMemory,
        refusal: check.sentence,
      );
    }
    if (!check.ok) {
      return VaultReport(
        status: VaultExportStatus.refused,
        refusal: check.sentence,
      );
    }
    try {
      Directory(root).createSync(recursive: true);
    } on FileSystemException catch (e) {
      return VaultReport(
        status: VaultExportStatus.failed,
        errors: [VaultIssue(root, e.osError?.message ?? e.message)],
      );
    }
  } else if (FileSystemEntity.typeSync(root) !=
      FileSystemEntityType.directory) {
    return const VaultReport(status: VaultExportStatus.missingRoot);
  }
  if (request.relink) {
    switch (relinkVaultMemory(
      root,
      memory: input.memory,
      locking: request.locking,
    )) {
      case VaultRelinkResult.relinked || VaultRelinkResult.noManifest:
        break;
      case VaultRelinkResult.busy:
        return const VaultReport(status: VaultExportStatus.busy);
      case VaultRelinkResult.failed:
        return VaultReport(
          status: VaultExportStatus.failed,
          errors: [
            VaultIssue(
              p.relative(vaultManifestPath(root), from: root),
              'non si aggiorna',
            ),
          ],
        );
    }
  }
  final disk = readVaultDisk(input);
  return applyVaultPlan(
    root,
    memory: input.memory,
    plan: (manifest) => planVault(input, manifest, disk: disk),
    create: request.create,
    locking: request.locking,
    preseed: vaultPreseed(),
    recovery: request.recovery,
  );
}

/// What [input]'s plan needs of the disk ([vaultDiskNeeds]), read on this
/// thread — the export's isolate: each project's folder, the scans of the
/// projects the runs wrote in, the sandbox's global memory, the usage
/// ledger. The text of a memory only with «Memoria dei progetti».
VaultDisk readVaultDisk(VaultInput input) {
  final needs = vaultDiskNeeds(input);
  final memoryText = input.options.projectMemory;
  return VaultDisk(
    projects: {
      for (final path in needs.projects)
        path: readVaultProjectDisk(
          path,
          scan: needs.scan.contains(path),
          memoryText: memoryText,
        ),
    },
    sandbox: switch (needs.sandbox) {
      final sandbox? => readVaultProjectDisk(
        sandbox,
        memoryText: memoryText,
        rulesAndSkills: false,
      ),
      null => null,
    },
    ledger: switch (input.ledger) {
      final ledger? => readLedgerRows(ledger),
      null => const [],
    },
  );
}
