import 'dart:async';
import 'dart:developer' show log;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/services/project_kind.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../knowledge/graph_recorder.dart';
import '../knowledge/knowledge_graph_controller.dart';
import '../observability/grafana_links.dart';
import '../services/agent_workspace.dart';
import '../services/project_file_io.dart' show gatewayKnownSecrets;
import 'obsidian_app.dart';
import 'vault_exporter.dart';
import 'vault_manifest.dart';
import 'vault_plan.dart';
import 'vault_settings.dart';
import 'vault_writer.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

// When the vault is written (F6 spec §8.5, D12, §16 commit 18): 5 s after
// the last run (a team finishes in a burst), about 20 s after the app
// starts, on «Rigenera» and on «Rimetti», «Riprendi», «Ripristina» (§10),
// and right away for «Apri in Obsidian» (flush).
// One export at a time, at most one waiting: the same queue for all, so a
// lock this process holds is never met by another export of its own
// (vault_lock.dart). «Togli le note dell'app» (§16 commit 27) goes through
// it too: after the export that runs, before anything else, and with the
// vault off — what was waiting to be exported is dropped.
//
// The controller does not watch the memory: it reads it when it exports.
// Watching it would rebuild the controller on every record, and lose the
// timer. After a run the export rescans only that run's project for the
// code layer (`VaultInput.codeScope`); the start, «Rigenera» and a change
// of an opt-in or of a project's code layer rescan every project.
//
// Not pure Dart (D20): it reads providers, path_provider and the clock.
// The export itself runs in an isolate (vault_exporter.dart).

/// How long after the last run the export starts.
const Duration vaultSyncDebounce = Duration(seconds: 5);

/// How long after the app starts the full export runs.
const Duration vaultSyncStartupDelay = Duration(seconds: 20);

/// Starts a timer: a seam, so the tests move the clock.
typedef VaultTimerFactory =
    Timer Function(Duration delay, void Function() callback);

/// One export the queue asks for.
class VaultSyncJob {
  const VaultSyncJob({
    this.scope,
    this.create = false,
    this.relink = false,
    this.putBack = const {},
    this.takeBack = const {},
  });

  /// Every project of the code layer is rescanned.
  const VaultSyncJob.full({
    this.create = false,
    this.relink = false,
    this.putBack = const {},
    this.takeBack = const {},
  }) : scope = null;

  /// The projects whose code layer it rescans (§8.5); null: all.
  final Set<String>? scope;

  /// «Crea il vault» or «Ricrea la cartella»: the folder is checked (§3.1)
  /// and created.
  final bool create;

  /// «Collega questo vault a questa memoria» (§8.6): the manifest names
  /// this instance's memory from now on.
  final bool relink;

  /// «Rimetti le note tolte»: the notes written again ([VaultRecovery]).
  final Set<String> putBack;

  /// «Riprendi», «Ripristina»: the files copied to the backup and written
  /// again ([VaultRecovery]).
  final Set<String> takeBack;

  bool get full => scope == null;

  /// This job and [other] in one export.
  VaultSyncJob merge(VaultSyncJob other) {
    final a = scope;
    final b = other.scope;
    return VaultSyncJob(
      scope: a == null || b == null ? null : {...a, ...b},
      create: create || other.create,
      relink: relink || other.relink,
      putBack: {...putBack, ...other.putBack},
      takeBack: {...takeBack, ...other.takeBack},
    );
  }

  @override
  String toString() => [
    'VaultSyncJob(${full ? 'full' : '$scope'}',
    if (create) ', create',
    if (relink) ', relink',
    if (putBack.isNotEmpty) ', putBack: $putBack',
    if (takeBack.isNotEmpty) ', takeBack: $takeBack',
    ')',
  ].join();
}

/// What the card shows of the queue (§10).
class VaultSyncState {
  const VaultSyncState({
    this.running = false,
    this.report,
    this.at,
    this.codeIssues = const [],
    this.error,
    this.removing = false,
    this.removal,
  });

  /// An export is running: «Rigenera» says «In corso…».
  final bool running;

  /// The last export's report: null until one ran.
  final VaultReport? report;

  /// When it ended.
  final DateTime? at;

  /// What the code layer held back: the last report's, and, for the
  /// projects an export after a run did not rescan, the ones before.
  final List<VaultCodeIssue> codeIssues;

  /// Why the last export broke, when it did; the report before stays.
  final String? error;

  /// «Togli le note dell'app» was asked for and has not finished.
  final bool removing;

  /// What the last «Togli le note dell'app» did; an export after it is the
  /// vault back, and forgets it.
  final VaultRemovalReport? removal;

  VaultSyncState _running() => VaultSyncState(
    running: true,
    report: report,
    at: at,
    codeIssues: codeIssues,
    error: error,
    removing: removing,
    removal: removal,
  );

  VaultSyncState _idle({String? error}) => VaultSyncState(
    report: report,
    at: at,
    codeIssues: codeIssues,
    error: error,
    removing: removing,
    removal: removal,
  );

  VaultSyncState _removingAsked() => VaultSyncState(
    running: running,
    report: report,
    at: at,
    codeIssues: codeIssues,
    error: error,
    removing: true,
    removal: removal,
  );

  VaultSyncState _removed(VaultRemovalReport? removal) => VaultSyncState(
    report: report,
    at: at,
    codeIssues: codeIssues,
    error: error,
    removal: removal,
  );
}

/// The issues of [report], an export of [job], on top of [before]: what an
/// export after a run did not look at keeps what was known of it.
List<VaultCodeIssue> mergeVaultCodeIssues(
  List<VaultCodeIssue> before,
  VaultReport report,
  VaultSyncJob job,
) => [
  ...report.codeIssues,
  for (final issue in before)
    if (!vaultCodeInScope(issue.project, job.scope)) issue,
];

/// The queue of exports. [export] runs one and gives its report, or null
/// when there was nothing to export to; [enabled] says, once the settings
/// are in, whether the vault is on; [remove] runs «Togli le note dell'app»
/// and gives what it did, or null when there was nothing to remove from.
class VaultSyncController extends StateNotifier<VaultSyncState> {
  VaultSyncController({
    required Future<VaultReport?> Function(VaultSyncJob job) export,
    required Future<bool> Function() enabled,
    Future<VaultRemovalReport?> Function()? remove,
    VaultTimerFactory timer = Timer.new,
    Duration debounce = vaultSyncDebounce,
    Duration startupDelay = vaultSyncStartupDelay,
    DateTime Function() clock = DateTime.now,
  }) : _export = export,
       _enabled = enabled,
       _remove = remove ?? _nothingToRemove,
       _timer = timer,
       _debounceDelay = debounce,
       _startupDelay = startupDelay,
       _clock = clock,
       super(const VaultSyncState());

  static Future<VaultRemovalReport?> _nothingToRemove() async => null;

  final Future<VaultReport?> Function(VaultSyncJob job) _export;
  final Future<bool> Function() _enabled;
  final Future<VaultRemovalReport?> Function() _remove;
  final VaultTimerFactory _timer;
  final Duration _debounceDelay;
  final Duration _startupDelay;
  final DateTime Function() _clock;

  /// Runs asked for, waiting for their 5 s.
  VaultSyncJob? _pending;

  /// Exports due, waiting for the one running.
  VaultSyncJob? _due;

  /// «Togli le note dell'app», waiting for the export running.
  var _removalDue = false;

  Timer? _debounce;
  Timer? _startup;
  var _started = false;
  var _asks = 0;
  Future<void>? _draining;

  /// Arms the export ~20 s after the start, once, if the vault is on: with
  /// it off no timer waits (a test of the shell leaves none behind).
  void start() {
    if (_started || !mounted) return;
    _started = true;
    unawaited(
      _isEnabled().then((on) {
        if (!on || !mounted) return;
        _startup = _timer(_startupDelay, () {
          _startup = null;
          _enqueue(const VaultSyncJob.full());
        });
      }),
    );
  }

  /// A run in [project] was recorded (null: the sandbox's, or none): an
  /// export 5 s after the last one asked for. With the vault off, nothing
  /// waits.
  void schedule(String? project) {
    if (!mounted) return;
    final job = VaultSyncJob(scope: {?project});
    _pending = _pending?.merge(job) ?? job;
    final ask = ++_asks;
    unawaited(
      _isEnabled().then((on) {
        // A later ask arms the timer itself.
        if (!mounted || ask != _asks || _pending == null) return;
        if (!on) {
          _pending = null;
          return;
        }
        _debounce?.cancel();
        _debounce = _timer(_debounceDelay, _onDebounce);
      }),
    );
  }

  /// What is waiting, exported now; waits until the queue is idle and
  /// gives the last report. With nothing waiting nor running, one export
  /// that rescans no project («Apri in Obsidian» on a note not yet there).
  Future<VaultReport?> flush() {
    _debounce?.cancel();
    _debounce = null;
    final pending = _pending;
    _pending = null;
    if (pending != null) {
      _enqueue(pending);
    } else if (_draining == null && _due == null) {
      _enqueue(const VaultSyncJob(scope: {}));
    }
    return _idle();
  }

  /// «Rigenera»: a full export through the same queue, with what was
  /// waiting in it; gives its report.
  Future<VaultReport?> regenerate() => _fullNow(const VaultSyncJob.full());

  /// «Crea il vault», and «Ricrea la cartella»: a full export that checks
  /// the folder and creates it (§3.1); gives its report — `refused`, with
  /// the sentence, when the folder cannot be a vault.
  Future<VaultReport?> create() =>
      _fullNow(const VaultSyncJob.full(create: true));

  /// «Collega questo vault a questa memoria» (§8.6): the manifest names this
  /// instance's memory, then a full export; gives its report.
  Future<VaultReport?> relink() =>
      _fullNow(const VaultSyncJob.full(relink: true));

  /// «Rimetti le note tolte» ([putBack]), «Riprendi le note dell'app»,
  /// «Ripristina le viste» and a board's «Ripristina» ([takeBack]), by the
  /// paths the confirmation listed (§10): a full export through the same
  /// queue; gives its report.
  Future<VaultReport?> recover({
    Set<String> putBack = const {},
    Set<String> takeBack = const {},
  }) => _fullNow(VaultSyncJob.full(putBack: putBack, takeBack: takeBack));

  /// «Togli le note dell'app» (§16 commit 27): after the export that runs,
  /// if one does, the app's files nobody changed are removed
  /// ([removeVaultNotes]). What was waiting to be exported is dropped: the
  /// vault is going, and the card has turned it off already. Runs with the
  /// vault off; gives what it did.
  Future<VaultRemovalReport?> removeAppNotes() async {
    if (!mounted) return null;
    _debounce?.cancel();
    _debounce = null;
    _pending = null;
    _due = null;
    _removalDue = true;
    state = state._removingAsked();
    _kick();
    await _idle();
    return mounted ? state.removal : null;
  }

  /// [job] now, with what was waiting in it: a full export covers it.
  Future<VaultReport?> _fullNow(VaultSyncJob job) {
    _debounce?.cancel();
    _debounce = null;
    _pending = null;
    _enqueue(job);
    return _idle();
  }

  void _onDebounce() {
    _debounce = null;
    final pending = _pending;
    _pending = null;
    if (pending != null) _enqueue(pending);
  }

  void _enqueue(VaultSyncJob job) {
    if (!mounted) return;
    _due = _due?.merge(job) ?? job;
    _kick();
  }

  /// Starts the drain unless it runs; one that ends with a job due (it
  /// came after the drain looked) starts again.
  void _kick() {
    if (_draining != null) return;
    _draining = _drain().whenComplete(() {
      _draining = null;
      if (mounted && (_due != null || _removalDue)) _kick();
    });
  }

  Future<VaultReport?> _idle() async {
    for (var draining = _draining; draining != null; draining = _draining) {
      await draining;
    }
    return mounted ? state.report : null;
  }

  Future<void> _drain() async {
    // Off the caller's stack: a flush right after a schedule sees it.
    await Future<void>.value();
    while (mounted) {
      if (_removalDue) {
        _removalDue = false;
        await _runRemoval();
        continue;
      }
      final job = _due;
      if (job == null) return;
      _due = null;
      await _run(job);
    }
  }

  /// The removal, whether the vault is on or not; one that breaks is said
  /// as one that failed.
  Future<void> _runRemoval() async {
    state = state._running();
    VaultRemovalReport? removal;
    try {
      removal = await _remove();
    } catch (e, stack) {
      log('vault: removal failed: $e', stackTrace: stack);
      removal = VaultRemovalReport(
        status: VaultRemovalStatus.failed,
        errors: [VaultIssue('', '$e')],
      );
    }
    if (mounted) state = state._removed(removal);
  }

  Future<void> _run(VaultSyncJob job) async {
    if (!await _isEnabled() || !mounted) return;
    state = state._running();
    try {
      final report = await _export(job);
      if (!mounted) return;
      if (report == null) {
        state = state._idle(error: state.error);
        return;
      }
      state = VaultSyncState(
        report: report,
        at: _clock(),
        codeIssues: mergeVaultCodeIssues(state.codeIssues, report, job),
        removing: state.removing,
      );
    } catch (e, stack) {
      log('vault: export failed: $e', stackTrace: stack);
      if (mounted) state = state._idle(error: '$e');
    }
  }

  Future<bool> _isEnabled() async {
    try {
      return await _enabled();
    } catch (e) {
      log('vault: settings unreadable: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _startup?.cancel();
    _pending = null;
    _due = null;
    super.dispose();
  }
}

/// Where the export finds the user's folders.
class VaultPlaces {
  const VaultPlaces({
    required this.home,
    required this.documents,
    required this.support,
    this.environment = const {},
  });

  /// `$HOME`.
  final String home;

  /// The documents folder: the default vault lives there (§3.1).
  final String documents;

  /// The app's support folder: the usage ledger's.
  final String support;

  /// The environment [home] comes from: it says where the user's Flatpaks
  /// are ([isFlatpakObsidian]).
  final Map<String, String> environment;
}

/// The places of this machine.
Future<VaultPlaces> appVaultPlaces() async => VaultPlaces(
  home: userHomeDir() ?? Directory.current.path,
  documents: (await getApplicationDocumentsDirectory()).path,
  support: (await getApplicationSupportDirectory()).path,
  environment: Platform.environment,
);

final vaultPlacesProvider = Provider<Future<VaultPlaces> Function()>(
  (ref) => appVaultPlaces,
);

/// The places of this machine, read once: the documents folder is
/// `xdg-user-dir DOCUMENTS`, which path_provider runs with
/// `Process.runSync` on the isolate that asks — the UI's (§8.7). The
/// exports, the removal, the card and «Apri in Obsidian» share this one
/// reading, so they also agree on the folder.
final vaultPlacesFutureProvider = FutureProvider<VaultPlaces>(
  (ref) => ref.watch(vaultPlacesProvider)(),
);

/// [vaultPlacesFutureProvider] for one export, one removal, one switch or
/// one «Apri in Obsidian»: only a reading that worked is kept. The
/// provider keeps an error as it keeps a value — `xdg-user-dir` not forked
/// under memory pressure, a folder path_provider cannot make — so a
/// reading that failed is forgotten here, and the next one reads again
/// (the screens that watch it read again with it). Not in the provider
/// itself: the card watches it, and would ask `xdg-user-dir` forever.
final vaultPlacesNowProvider = Provider<Future<VaultPlaces> Function()>(
  (ref) => () async {
    try {
      return await ref.read(vaultPlacesFutureProvider.future);
    } catch (_) {
      ref.invalidate(vaultPlacesFutureProvider);
      rethrow;
    }
  },
);

/// The memory this instance records into: the file the vault projects.
final vaultMemoryPathProvider = Provider<String?>(
  (ref) => ref.read(knowledgeGraphProvider.notifier).persistPath,
);

/// What the folder checks know of the machine (§3.1): a seam, so the
/// tests can make a vault in a temporary folder.
final vaultRootRulesProvider = Provider<VaultRootRules>(
  (ref) => const VaultRootRules(),
);

/// «Togli le note dell'app» on the vault at a folder, for a memory, in its
/// isolate: a seam for the tests.
final vaultRemoverProvider =
    Provider<Future<VaultRemovalReport> Function(String root, String memory)>(
      (ref) =>
          (root, memory) =>
              Isolate.run(() => removeVaultNotes(root, memory: memory)),
    );

/// One export, in its isolate: a seam for the tests.
final vaultExporterProvider =
    Provider<Future<VaultReport> Function(VaultRequest request)>(
      (ref) => exportVault,
    );

final vaultSyncTimerProvider = Provider<VaultTimerFactory>((ref) => Timer.new);

/// The export of [job] as the app is now: the memory as it is when the
/// export starts, the dashboard's projects, the settings. Null — nothing
/// to export — when the memory has no file, or when the folder is there
/// without the app's records ([holdsVaultRecords]) and the job does not
/// create the vault: only «Crea il vault» makes one (§3.1), and a folder of
/// the user's is never written. A vault whose manifest was lost still has
/// its journal: it is exported, and the manifest rebuilt by adoption (§13).
/// A folder that is gone goes to the exporter, which says so and does not
/// recreate it unless the job does.
Future<VaultRequest?> vaultRequestOf(Ref ref, VaultSyncJob job) async {
  final places = await ref.read(vaultPlacesNowProvider)();
  final settings = ref.read(vaultSettingsProvider);
  final root = settings.rootIn(places.documents);
  if (!job.create && Directory(root).existsSync() && !holdsVaultRecords(root)) {
    return null;
  }
  final memory = ref.read(vaultMemoryPathProvider);
  if (memory == null) return null;
  final projects = await ref
      .read(workspaceProjectsProvider.future)
      .timeout(const Duration(seconds: 30));
  final extra = ref.read(extendedSettingsProvider).projectRoots;
  // Last: the memory as it is now, every run recorded until here.
  final graph = ref.read(knowledgeGraphProvider).toJson();
  return VaultRequest(
    root: root,
    input: VaultInput(
      graph: graph,
      memory: memory,
      home: places.home,
      projects: [
        for (final project in projects)
          VaultProject(
            project.path,
            description: project.description,
            kind: project.kind.displayName,
          ),
      ],
      agentWorkspace: resolveAgentWorkspace(null, home: places.home).root,
      options: settings.noteOptions,
      ledger: p.join(places.support, 'usage_ledger.jsonl'),
      grafanaDashboard: grafanaAgentsDashboard.toString(),
      now: DateTime.now(),
      codeProjects: settings.codeProjects.toSet(),
      codeScope: job.scope,
      knownSecrets: gatewayKnownSecrets(),
    ),
    create: job.create,
    relink: job.relink,
    recovery: VaultRecovery(putBack: job.putBack, takeBack: job.takeBack),
    flatpak: isFlatpakObsidian(
      home: places.home,
      environment: places.environment,
    ),
    rules: ref.read(vaultRootRulesProvider),
    projectRoots: effectiveProjectRoots(home: places.home, extra: extra),
  );
}

/// What of the settings every note of the vault depends on (§8.5): the
/// opt-ins and the projects of the code layer. A change is a full export.
(bool, bool, bool, bool, String) vaultExportChoices(VaultSettings s) => (
  s.requests,
  s.commands,
  s.errors,
  s.projectMemory,
  s.codeProjects.join('\n'),
);

/// The app's queue of exports. Built once: it reads the memory and the
/// settings when it exports, never watches them. It listens to the
/// settings for one thing: an opt-in or a project's code layer changed
/// ([vaultExportChoices]) is a full export — an opt-in turned off leaves
/// every intact note, the archive's too (§8.4), and a project out of the
/// layer loses its code notes only in a full one. The stored value coming
/// in at the start is not a change: the export ~20 s later covers it.
final vaultSyncProvider =
    StateNotifierProvider<VaultSyncController, VaultSyncState>((ref) {
      final controller = VaultSyncController(
        export: (job) async {
          final request = await vaultRequestOf(ref, job);
          if (request == null) return null;
          return ref.read(vaultExporterProvider)(request);
        },
        enabled: () async {
          if (!ref.read(vaultSupportedProvider)) return false;
          await ref.read(vaultSettingsProvider.notifier).loaded;
          return ref.read(vaultSettingsProvider).enabled;
        },
        remove: () async {
          final memory = ref.read(vaultMemoryPathProvider);
          if (memory == null) return null;
          final places = await ref.read(vaultPlacesNowProvider)();
          final root = ref.read(vaultSettingsProvider).rootIn(places.documents);
          return ref.read(vaultRemoverProvider)(root, memory);
        },
        timer: ref.watch(vaultSyncTimerProvider),
      );
      var loaded = false;
      unawaited(
        ref
            .read(vaultSettingsProvider.notifier)
            .loaded
            .then((_) => loaded = true),
      );
      ref.listen(vaultSettingsProvider.select(vaultExportChoices), (
        before,
        after,
      ) {
        if (loaded && before != after && controller.mounted) {
          unawaited(controller.regenerate());
        }
      });
      return controller;
    });

/// Held by the app's shell: arms the export ~20 s after the start.
final vaultSyncStartupProvider = Provider<void>((ref) {
  ref.read(vaultSyncProvider.notifier).start();
});

/// A recorded run asks for an export of its project, `meta.root ??
/// meta.project` (§8.5). Called by `observeRun`; never throws: the vault
/// never breaks the record that feeds it.
void scheduleVaultSync(Ref ref, RunMeta meta) {
  try {
    ref.read(vaultSyncProvider.notifier).schedule(meta.root ?? meta.project);
  } catch (e) {
    log('vault: cannot schedule an export: $e');
  }
}
