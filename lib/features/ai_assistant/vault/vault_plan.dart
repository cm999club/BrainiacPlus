import 'dart:convert';

import 'package:path/path.dart' as p;

import '../../../core/graph/source_graph.dart';
import '../knowledge/agent_run_info.dart';
import '../knowledge/knowledge_graph.dart';
import '../knowledge/run_touches.dart';
import '../models/run_tone.dart';
import 'vault_bases.dart';
import 'vault_canvas.dart';
import 'vault_code_notes.dart';
import 'vault_ledger.dart';
import 'vault_manifest.dart';
import 'vault_names.dart';
import 'vault_recap.dart';
import 'vault_run_note.dart';
import 'vault_text.dart';
import 'vault_writer.dart';

// The plan of an export (F6 spec §8.7): a pure function of a snapshot of
// the inputs, of what the export read of the projects' folders, and of the
// manifest as the export found it. Pure Dart (D20).
//
// Names come from the manifest first (D6): a note the app wrote once keeps
// its path — whatever the clock, the time zone or the rules say now — and
// one the user renamed or moved keeps the path the export followed it to.
// The plan links only to notes it plans, so no link of the vault points to
// a file that is not there.
//
// The plan has the runs, the files they wrote or proposed, the projects
// (the dashboard's, those of the runs, those of the code layer, the
// sandbox), a recap per local day, the three Bases views, a board per
// project, the index — and, project by project, the code layer (§12, D3):
// a note for every code and test file of the app's own scan. The code
// layer's notes are the only ones an export removes (D5, §8.4): when their
// project leaves the layer, or their file leaves a scan the plan believes —
// never after a scan that failed, stopped at its ceiling, or lost more than
// half the files of the last one it believed.

/// A project of the dashboard, as the plan needs it.
class VaultProject {
  const VaultProject(this.path, {this.description, this.kind});

  /// Its folder, absolute.
  final String path;

  /// What the dashboard shows under its name, when it has one.
  final String? description;

  /// What it is built with, as the app names it (`ProjectKind.displayName`).
  final String? kind;
}

/// The ceilings of the code layer (§12).
class VaultLimits {
  const VaultLimits({this.codeFilesPerProject = 2000, this.notes = 10000});

  /// The code and test files a project may bring into the vault.
  final int codeFilesPerProject;

  /// The notes of the vault past which no new project joins the code
  /// layer (Obsidian's load beyond is not measured).
  final int notes;
}

/// The snapshot an export plans from, taken on the UI thread (§8.7):
/// plain data, sendable to the export's isolate.
class VaultInput {
  const VaultInput({
    required this.graph,
    required this.memory,
    required this.home,
    this.projects = const [],
    this.agentWorkspace,
    this.options = const VaultNoteOptions(),
    this.wallClock = localWallClock,
    this.ledger,
    this.grafanaDashboard,
    this.now,
    this.codeProjects = const {},
    this.codeScope,
    this.limits = const VaultLimits(),
    this.knownSecrets = const [],
  });

  /// The gateway token values to hide in the notes, read once by the caller
  /// (the export's isolate gets the caller's app home too, but the excerpts
  /// never reread the token files). Empty: only the shapes and the projects'
  /// `.env` values are hidden.
  final List<String> knownSecrets;

  /// The memory, as `KnowledgeGraph.toJson()` gives it.
  final Map<String, dynamic> graph;

  /// The memory's file: the manifest names it (D11).
  final String memory;

  /// `$HOME`.
  final String home;

  /// The dashboard's projects.
  final List<VaultProject> projects;

  /// The agents' sandbox: a run there, or without a project, is the
  /// sandbox's, and its memory is the global one.
  final String? agentWorkspace;

  final VaultNoteOptions options;

  /// The local time names, days and hours are written in.
  final WallClock wallClock;

  /// The usage ledger's file (`usage_ledger.jsonl`): the recaps' chat
  /// answers. Read in the export's isolate.
  final String? ledger;

  /// The agents' dashboard on Grafana, for each recap's link (D20: the
  /// app's link lives in a module that is not pure).
  final String? grafanaDashboard;

  /// When the snapshot was taken: the index lists the recaps of the 7
  /// local days up to it; without it, the 7 most recent.
  final DateTime? now;

  /// The projects whose code layer is on (§12), by folder: each is
  /// scanned, and has a note for every code and test file. The sandbox is
  /// never one.
  final Set<String> codeProjects;

  /// The projects whose code layer this export rescans (§8.5): after a
  /// run, the run's project ([vaultCodeInScope]); null — at startup, on
  /// «Rigenera», when the settings change — every project of the layer. A
  /// project of the layer out of scope is not scanned for it, and its code
  /// notes are neither written nor removed: the plan links to the ones the
  /// manifest has, and its project's note keeps the manifest's count.
  final Set<String>? codeScope;

  final VaultLimits limits;
}

/// Whether an export whose scope is [scope] rescans the code layer of the
/// project at [root] (§8.5): every project when there is no scope;
/// otherwise a project of the scope, one inside it, or one holding it.
bool vaultCodeInScope(String root, Set<String>? scope) {
  if (scope == null) return true;
  final r = p.posix.normalize(root);
  for (final s in scope) {
    final n = p.posix.normalize(s);
    if (n == r || p.posix.isWithin(n, r) || p.posix.isWithin(r, n)) {
      return true;
    }
  }
  return false;
}

/// What the export read of the disk before it planned, in its isolate
/// ([vaultDiskNeeds] says what to read).
class VaultDisk {
  const VaultDisk({
    this.projects = const {},
    this.sandbox,
    this.ledger = const [],
  });

  /// Each project's folder, by its normalised path.
  final Map<String, VaultProjectDisk> projects;

  /// The sandbox's folder: its global memory.
  final VaultProjectDisk? sandbox;

  /// The usage ledger's rows ([VaultInput.ledger]).
  final List<LedgerRow> ledger;
}

/// What an export reads before it plans: the folder of every project with
/// a note, and which of them to scan — those holding a file the runs wrote
/// or proposed (§8.5: rete7 costs 1 ms), and those of the code layer.
class VaultDiskNeeds {
  const VaultDiskNeeds({
    required this.projects,
    required this.scan,
    this.sandbox,
  });

  /// Normalised, sorted.
  final List<String> projects;
  final Set<String> scan;

  /// The sandbox's folder, normalised.
  final String? sandbox;
}

/// What an export writes, and what it removes of the code layer ([code]).
class VaultPlan extends VaultWork {
  const VaultPlan({
    required super.files,
    super.code,
    super.withheld,
    required this.runNotes,
    required this.projectNames,
    this.fileNotes = const {},
    this.codeNotes = const {},
    this.projectNotes = const {},
    this.recapNotes = const {},
    this.bases = const {},
    this.boards = const {},
  });

  // [files]: every file, in the order it is written — the runs by start,
  // the files (code layer included) and the projects by path, the recaps
  // by day, the views, the boards by project, the index last.

  /// The note of every run in the memory, by id.
  final Map<String, String> runNotes;

  /// The note name of every project, by its folder.
  final Map<String, String> projectNames;

  /// The note of every file the runs wrote or proposed, by [fileSource].
  final Map<String, String> fileNotes;

  /// The note of every other file of the code layer this export writes,
  /// by its source (`file:<abs>`).
  final Map<String, String> codeNotes;

  /// The note of every project, by its manifest source ([projectSource],
  /// [sandboxSource]).
  final Map<String, String> projectNotes;

  /// The recap the plan writes for each day, by its source
  /// (`recap:<AAAA-MM-GG>`); a recap it keeps as it was is not here.
  final Map<String, String> recapNotes;

  /// Each Bases file, by its source (`base:<nome>`).
  final Map<String, String> bases;

  /// Each project's board, by its source ([canvasSource]).
  final Map<String, String> boards;
}

/// The index: the note the vault opens on (§4.5, §7).
const String homeNotePath = 'BrainiacPlus.md';

/// The manifest's source of the index.
const String homeSource = 'home';

/// The graph's colour groups (§7): one tag each, in the order Obsidian
/// tries them, with the app's colours as RGB — a run as `RunToneStyle`
/// draws it, a file in `HudTheme.indigo`, a project in
/// `HudTheme.accentGlow`, a recap in `HudTheme.violetSoft`. A Flutter test
/// keeps them equal.
final List<(String, int)> vaultGraphColourGroups = List.unmodifiable([
  for (final tone in RunTone.values)
    ('tag:#brainiac/tono/${runToneWords[tone]}', runToneRgb[tone]!),
  ('tag:#brainiac/file', 0x6366F1),
  ('tag:#brainiac/progetto', 0xFB923C),
  ('tag:#brainiac/riepilogo', 0xA78BFA),
]);

/// The widget of every property the notes write that is not text (§7):
/// dates and times, numbers, checkboxes.
const Map<String, String> vaultPropertyTypes = {
  'inizio': 'datetime',
  'fine': 'datetime',
  'ultima_scrittura': 'datetime',
  'giorno': 'date',
  'durata_s': 'number',
  'file_scritti': 'number',
  'token_in': 'number',
  'token_out': 'number',
  'energia_gpu_wh': 'number',
  'esecuzioni': 'number',
  'importato_da': 'number',
  'dipendenti': 'number',
  'file_toccati': 'number',
  'file_scansionati': 'number',
  'passate': 'number',
  'da_guardare': 'number',
  'fallite': 'number',
  'fermate_da_fuori': 'number',
  'prima_dei_verdetti': 'number',
  'risposte_chat': 'number',
  'esiste': 'checkbox',
  'codice_nel_vault': 'checkbox',
};

/// What a vault the app creates gets in `.obsidian/`, once (§7, D9), by
/// file name: it opens on the index, in reading mode (`app.json`); its
/// graph leaves the boards out — the files ending in `.canvas`, wherever
/// they are: Obsidian's `path:` takes a plain word anywhere in the path —
/// and colours notes as the app does (`graph.json`, completed by Obsidian
/// with its defaults); its dates,
/// numbers and checkboxes have their widgets (`types.json`). Nothing
/// about links: whether to update them after a rename stays the user's
/// choice. Written as Obsidian writes its configuration: two spaces, no
/// final line break.
Map<String, String> vaultPreseed() {
  String json(Object value) =>
      const JsonEncoder.withIndent('  ').convert(value);
  return {
    'app.json': json({
      'openBehavior': 'file:$homeNotePath',
      'defaultViewMode': 'preview',
    }),
    'graph.json': json({
      'search': r'-path:/\.canvas$/',
      'showArrow': true,
      'showOrphans': true,
      'colorGroups': [
        for (final (query, rgb) in vaultGraphColourGroups)
          {
            'query': query,
            'color': {'a': 1, 'rgb': rgb},
          },
      ],
    }),
    'types.json': json({'types': vaultPropertyTypes}),
  };
}

/// The manifest's source of the agents' sandbox note.
const String sandboxSource = 'sandbox';

/// The manifest's source of a project's note.
String projectSource(String projectPath) => 'project:$projectPath';

/// The manifest's source of a project's board.
String canvasSource(String projectPath) => 'canvas:$projectPath';

/// What the plan derives from the memory before it names anything.
class _Memory {
  _Memory(VaultInput input)
    : graph = KnowledgeGraph.fromJson(input.graph),
      sandbox = switch (input.agentWorkspace) {
        final String w when w.isNotEmpty => p.posix.normalize(w),
        _ => null,
      } {
    facts = runFactsOf(graph);
    touches = RunTouches.of(graph);
    codeProjects = {
      for (final project in input.codeProjects) p.posix.normalize(project),
    }..remove(sandbox);
    full = input.codeScope == null;
    scopedCode = {
      for (final root in codeProjects)
        if (vaultCodeInScope(root, input.codeScope)) root,
    };
    projectPaths = <String>{
      for (final project in input.projects) p.posix.normalize(project.path),
      for (final f in facts.values) ?projectOf(f.info),
      ...codeProjects,
    }..remove(sandbox);
    final roots = projectPaths.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final f in facts.values) {
      if (f.isContainer) continue;
      for (final t in [
        ...touches.ofRun(f.info.nodeId),
        ...touches.proposedOf(f.info.nodeId),
      ]) {
        touched.putIfAbsent(fileSource(t), () => t);
        final abs = t.absolutePath;
        if (abs == null) continue;
        final root = roots.where((r) => p.posix.isWithin(r, abs)).firstOrNull;
        if (root != null) rootOf[fileSource(t)] = root;
      }
    }
  }

  final KnowledgeGraph graph;
  final String? sandbox;
  late final Map<String, RunFacts> facts;
  late final RunTouches touches;

  /// Every project with a note, but the sandbox: normalised.
  late final Set<String> projectPaths;

  /// The projects whose code layer is on: normalised, never the sandbox.
  late final Set<String> codeProjects;

  /// Of [codeProjects], those this export rescans (§8.5).
  late final Set<String> scopedCode;

  /// The export has no scope: every project of the layer is rescanned.
  late final bool full;

  /// Every file the runs wrote or proposed, by its source: one touch of it.
  final Map<String, RunTouch> touched = {};

  /// The deepest project holding each file, by the file's source.
  final Map<String, String> rootOf = {};

  /// The project a run is the run of, or null for the sandbox's.
  String? projectOf(AgentRunInfo info) {
    final project = info.project;
    if (project == null || project.isEmpty) return null;
    final path = p.posix.normalize(project);
    return path == sandbox ? null : path;
  }
}

/// What [input]'s export must read of the disk before it plans.
VaultDiskNeeds vaultDiskNeeds(VaultInput input) {
  final memory = _Memory(input);
  return VaultDiskNeeds(
    projects: memory.projectPaths.toList()..sort(),
    scan: {...memory.rootOf.values, ...memory.scopedCode},
    sandbox: memory.sandbox,
  );
}

/// The plan of [input] on [manifest] (§8.7), with what the export read of
/// the projects' folders in [disk]. The same inputs give the same plan,
/// byte for byte.
VaultPlan planVault(
  VaultInput input,
  VaultManifest manifest, {
  VaultDisk disk = const VaultDisk(),
}) {
  final memory = _Memory(input);
  final facts = memory.facts;
  final touches = memory.touches;
  final frozen = frozenPathsOf(manifest);
  final wallClock = input.wallClock;
  final projectNames = _projectNames(memory.projectPaths, frozen);
  final described = {
    for (final project in input.projects)
      p.posix.normalize(project.path): project,
  };

  final ordered = facts.values.toList()
    ..sort(
      (a, b) => compareRunsForNaming(
        a.info.startedAt,
        a.info.nodeId,
        b.info.startedAt,
        b.info.nodeId,
      ),
    );
  final runNotes = runNotePaths(
    [
      for (final f in ordered)
        RunNaming(
          id: f.info.nodeId,
          startedAt: f.info.startedAt,
          project: switch (memory.projectOf(f.info)) {
            final path? => projectNames[path]!,
            null => sandboxRunProject,
          },
        ),
    ],
    frozen: frozen,
    wallClock: wallClock,
  );

  // The projects' notes: every project, and the sandbox when there is one.
  final projectPaths = memory.projectPaths.toList()..sort();
  final hasSandbox =
      memory.sandbox != null ||
      facts.values.any((f) => memory.projectOf(f.info) == null);
  final projectNotes = <String, String>{
    for (final path in projectPaths)
      projectSource(path):
          frozen[projectSource(path)] ?? projectNotePath(projectNames[path]!),
    if (hasSandbox)
      sandboxSource: frozen[sandboxSource] ?? projectNotePath(sandboxNoteName),
  };

  final fileNotes = _fileNotes(
    memory: memory,
    projectNames: projectNames,
    home: input.home,
    frozen: frozen,
  );

  // A recap per local day; one whose runs the memory no longer all has
  // stays as it was (D14): the plan leaves it out, the archive keeps it.
  final days = <VaultDay>[];
  final recapNotes = <String, String>{};
  for (final day in daysOf(
    facts.values,
    ledger: disk.ledger,
    wallClock: wallClock,
  )) {
    final path = frozen[day.source] ?? recapNotePath(day.day);
    final kept = manifest.entries[path]?.runs;
    final ids = day.runIds.toSet();
    if (kept != null && !kept.every(ids.contains)) continue;
    days.add(day);
    recapNotes[day.source] = path;
  }

  // The boards (§6): one per project — never the sandbox — with a run
  // that wrote or proposed a file it can draw (a legacy file without a
  // folder is never on a board). A team's container is not on it: its
  // parts are, with their files (F4 D15).
  final boardRuns = <String, List<(RunFacts, List<_BoardFile>)>>{};
  for (final f in ordered) {
    final project = memory.projectOf(f.info);
    if (project == null || f.isContainer) continue;
    final id = f.info.nodeId;
    final seen = <String>{};
    final files = <_BoardFile>[];
    for (final t in [...touches.ofRun(id), ...touches.proposedOf(id)]) {
      final source = fileSource(t);
      final note = fileNotes[source];
      if (t.absolutePath == null || note == null || !seen.add(source)) {
        continue;
      }
      files.add(_BoardFile(source, note));
    }
    boardRuns.putIfAbsent(project, () => []).add((f, files));
  }
  final boardProjects = [
    for (final path in projectPaths)
      if (boardRuns[path]?.any((r) => r.$2.isNotEmpty) ?? false) path,
  ];
  final boards = resolveCollisions([
    for (final path in boardProjects)
      MapEntry(canvasSource(path), canvasPath(projectNames[path]!)),
  ], frozen: frozen);

  // The views (§5): always in the plan; one the user customised stays
  // theirs (D4).
  final bases = {
    for (final base in vaultBases)
      base.source: frozen[base.source] ?? base.path,
  };

  // The code layer (§12): a note for the code and test files of each of
  // its projects in scope, named after every other note. A file a run
  // wrote is already a file note above. The projects out of scope keep
  // their notes as the manifest has them (§8.5).
  final kept = _keptCodeNotes(manifest, memory, fileNotes.keys.toSet());
  final layer = _planCodeLayer(
    memory: memory,
    disk: disk,
    manifest: manifest,
    limits: input.limits,
    noted: fileNotes.keys.toSet(),
    otherNotes:
        kept.length +
        runNotes.length +
        projectNotes.length +
        fileNotes.length +
        recapNotes.length +
        bases.length +
        boards.length +
        1,
  );
  final codeNotes = _codeNotes(layer.files, projectNames, {
    ...frozen,
    for (final MapEntry(key: source, value: note) in fileNotes.entries)
      source: note.path,
  });
  final allFileNotes = {...fileNotes, ...codeNotes};

  final home = frozen[homeSource] ?? homeNotePath;
  final planned = <String>{
    ...runNotes.values,
    ...projectNotes.values,
    for (final f in allFileNotes.values) f.path,
    for (final f in kept.values) f.path,
    ...recapNotes.values,
    ...bases.values,
    ...boards.values,
    home,
  };
  final code = VaultCodeChanges(
    remove: _codeRemovals(
      manifest,
      planned: planned,
      layer: memory.codeProjects,
      trusted: layer.trusted,
      full: memory.full,
    ),
    scans: layer.scans,
    verdicts: layer.verdicts,
    issues: List.unmodifiable(layer.issues),
  );

  VaultRef refTo(String path, String text) =>
      planned.contains(path) ? VaultRef(path, text) : VaultRef.unlinked(text);

  VaultRef projectRef(String? projectPath) {
    final path =
        projectNotes[projectPath == null
            ? sandboxSource
            : projectSource(projectPath)] ??
        projectNotePath(sandboxNoteName);
    return refTo(path, _noteName(path));
  }

  VaultRef runRef(String id) {
    final at = facts[id]?.info.startedAt;
    final text = at == null ? 'senza data' : itDayMonthTime(wallClock(at));
    final path = runNotes[id];
    return path == null ? VaultRef.unlinked(text) : refTo(path, text);
  }

  final fileRefs = {
    for (final MapEntry(key: source, value: note) in {
      ...kept,
      ...allFileNotes,
    }.entries)
      source: refTo(note.path, note.text),
  };

  final files = <PlannedFile>[
    for (final f in ordered)
      PlannedFile(
        path: runNotes[f.info.nodeId]!,
        kind: 'run',
        source: f.info.nodeId,
        text: renderRunNote(
          f,
          touches: touches,
          links: RunNoteLinks(
            project: projectRef(memory.projectOf(f.info)),
            files: fileRefs,
            runs: runNotes,
          ),
          options: input.options,
          wallClock: wallClock,
          known: input.knownSecrets,
        ),
      ),
  ];

  // The files, by their notes' paths.
  final writesOf = <String, List<RunTouch>>{};
  for (final t in touches.all) {
    writesOf.putIfAbsent(fileSource(t), () => []).add(t);
  }
  final proposalsOf = <String, List<RunTouch>>{};
  for (final f in ordered) {
    if (f.isContainer) continue;
    for (final t in touches.proposedOf(f.info.nodeId)) {
      proposalsOf.putIfAbsent(fileSource(t), () => []).add(t);
    }
  }
  final fileSources = allFileNotes.keys.toList()
    ..sort((a, b) => allFileNotes[a]!.path.compareTo(allFileNotes[b]!.path));
  for (final source in fileSources) {
    final note = allFileNotes[source]!;
    final root = note.root;
    final scan = root == null ? null : disk.projects[root]?.scan;
    final writes = writesOf[source] ?? const <RunTouch>[];
    // A note of the code layer is a `code` note — but for a file a run
    // once wrote and the memory forgot: it stays a file note (D5).
    final code =
        !fileNotes.containsKey(source) &&
        manifest.entries[note.path]?.touched != true;
    files.add(
      PlannedFile(
        path: note.path,
        kind: code ? 'code' : 'file',
        source: source,
        touched: writes.isNotEmpty,
        text: renderFileNote(
          VaultFileNote(
            shownPath: note.text,
            project: root == null ? null : projectRef(root),
            writes: writes,
            proposals: proposalsOf[source] ?? const [],
            scan: scan,
            relativePath: note.relative,
          ),
          run: runRef,
          sibling: (rel) {
            final sibling = fileRefs['file:${p.posix.join(root!, rel)}'];
            return sibling ?? VaultRef.unlinked(rel);
          },
          wallClock: wallClock,
        ),
      ),
    );
  }

  // The projects, and the sandbox.
  final runsOf = <String?, List<AgentRunInfo>>{};
  final filesOf = <String?, Set<String>>{};
  for (final f in ordered) {
    final project = memory.projectOf(f.info);
    runsOf.putIfAbsent(project, () => []).add(f.info);
    if (f.isContainer) continue;
    for (final t in touches.ofRun(f.info.nodeId)) {
      filesOf.putIfAbsent(project, () => {}).add(fileSource(t));
    }
  }
  List<VaultRef> touchedBy(String? project) {
    final sources = (filesOf[project] ?? const <String>{}).toList()
      ..sort((a, b) => fileNotes[a]!.path.compareTo(fileNotes[b]!.path));
    return [for (final s in sources) fileRefs[s]!];
  }

  final projectFiles = <PlannedFile>[
    for (final path in projectPaths)
      PlannedFile(
        path: projectNotes[projectSource(path)]!,
        kind: 'project',
        source: projectSource(path),
        text: renderProjectNote(
          VaultProjectNote(
            folder: path,
            kind: described[path]?.kind,
            description: described[path]?.description,
            disk: disk.projects[path],
            runs: runsOf[path] ?? const [],
            files: touchedBy(path),
            // Out of scope, what the last export that rescanned it said.
            codeInVault: memory.scopedCode.contains(path)
                ? layer.admitted.contains(path)
                : memory.codeProjects.contains(path) &&
                      _inVaultOutOfScope(manifest, path),
            scannedFiles:
                memory.codeProjects.contains(path) &&
                    !memory.scopedCode.contains(path)
                ? disk.projects[path]?.scan?.fileCount ??
                      switch (manifest.verdicts[path]) {
                        final verdict? => verdict.files,
                        null => manifest.scans[path],
                      }
                : null,
            board: switch (boards[canvasSource(path)]) {
              final board? => refTo(board, _noteName(board)),
              null => null,
            },
          ),
          run: runRef,
          options: input.options,
          wallClock: wallClock,
          known: input.knownSecrets,
        ),
      ),
    if (hasSandbox)
      PlannedFile(
        path: projectNotes[sandboxSource]!,
        kind: 'project',
        source: sandboxSource,
        text: renderProjectNote(
          VaultProjectNote(
            folder: memory.sandbox ?? '',
            sandbox: true,
            disk: disk.sandbox,
            runs: runsOf[null] ?? const [],
            files: touchedBy(null),
          ),
          run: runRef,
          options: input.options,
          wallClock: wallClock,
          known: input.knownSecrets,
        ),
      ),
  ]..sort((a, b) => a.path.compareTo(b.path));
  files.addAll(projectFiles);

  for (final day in days) {
    files.add(
      PlannedFile(
        path: recapNotes[day.source]!,
        kind: 'recap',
        source: day.source,
        runs: day.runIds,
        text: renderRecapNote(
          day,
          run: runRef,
          grafana: input.grafanaDashboard,
        ),
      ),
    );
  }

  for (final base in vaultBases) {
    files.add(
      PlannedFile(
        path: bases[base.source]!,
        kind: 'base',
        source: base.source,
        text: base.text,
      ),
    );
  }

  final runsView = refTo(
    bases['base:$runsBaseName']!,
    _noteName(bases['base:$runsBaseName']!),
  );
  for (final path in boardProjects) {
    files.add(
      PlannedFile(
        path: boards[canvasSource(path)]!,
        kind: 'canvas',
        source: canvasSource(path),
        text: renderProjectCanvas(
          VaultBoard(
            project: projectRef(path),
            runsView: runsView,
            runs: [
              for (final (f, files) in boardRuns[path]!)
                VaultBoardRun(
                  id: f.info.nodeId,
                  note: runRef(f.info.nodeId),
                  tone: runToneOfInfo(f.info),
                  startedAt: f.info.startedAt,
                  endedAt: f.info.endedAt,
                  proposed: f.planMode,
                  files: [
                    for (final file in files)
                      VaultBoardFile(
                        key: file.source,
                        folder: _boardFolder(file.note, path, projectNames),
                        note: refTo(
                          file.note.path,
                          p.posix.basename(file.note.text),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  // The recaps of the last 7 local days, the most recent first.
  final today = switch (input.now) {
    final now? => () {
      final w = wallClock(now);
      return DateTime.utc(w.year, w.month, w.day);
    }(),
    null => null,
  };
  final recent = [
    for (final day in days.reversed)
      if (today == null ||
          (!day.day.isAfter(today) && today.difference(day.day).inDays < 7))
        day,
  ].take(7);

  files.add(
    PlannedFile(
      path: home,
      kind: 'home',
      source: homeSource,
      text: renderHomeNote(
        HomeLinks(
          views: [
            for (final base in vaultBases)
              refTo(bases[base.source]!, _noteName(bases[base.source]!)),
          ],
          toLookAt: runsView,
          boards: [
            for (final path in boardProjects)
              refTo(
                boards[canvasSource(path)]!,
                _noteName(boards[canvasSource(path)]!),
              ),
          ],
          projects: [
            for (final f in projectFiles)
              if (f.source != sandboxSource) refTo(f.path, _noteName(f.path)),
            for (final f in projectFiles)
              if (f.source == sandboxSource) refTo(f.path, _noteName(f.path)),
          ],
          recaps: [
            for (final day in recent)
              refTo(
                recapNotes[day.source]!,
                _noteName(recapNotes[day.source]!),
              ),
          ],
        ),
      ),
    ),
  );
  return VaultPlan(
    files: List.unmodifiable(files),
    code: code,
    withheld: input.options.withheld,
    runNotes: Map.unmodifiable(runNotes),
    projectNames: Map.unmodifiable(projectNames),
    fileNotes: Map.unmodifiable({
      for (final MapEntry(key: s, value: note) in fileNotes.entries)
        s: note.path,
    }),
    codeNotes: Map.unmodifiable({
      for (final MapEntry(key: s, value: note) in codeNotes.entries)
        s: note.path,
    }),
    projectNotes: Map.unmodifiable(projectNotes),
    recapNotes: Map.unmodifiable(recapNotes),
    bases: Map.unmodifiable(bases),
    boards: Map.unmodifiable(boards),
  );
}

/// A file a run wrote or proposed, as a board draws it.
class _BoardFile {
  const _BoardFile(this.source, this.note);

  final String source;
  final _FileNote note;
}

/// The group of [note] on the board of [project]: its folder in the
/// project (`''` at the root); for a file of another project, that
/// project's name and the folder; for a file outside every project, its
/// folder as the note shows it (`~/…`).
String _boardFolder(
  _FileNote note,
  String project,
  Map<String, String> projectNames,
) {
  final root = note.root;
  final relative = note.relative;
  if (root == null || relative == null) return p.posix.dirname(note.text);
  final folder = p.posix.dirname(relative);
  if (root == project) return folder == '.' ? '' : folder;
  final name = projectNames[root] ?? p.posix.basename(root);
  return folder == '.' ? name : '$name/$folder';
}

String _noteName(String path) => p.posix.basenameWithoutExtension(path);

/// The note name of every project in [paths]: the name the manifest froze
/// when it has the project's note, the folder's name otherwise — never one
/// a frozen note, or the sandbox, already has.
Map<String, String> _projectNames(
  Set<String> paths,
  Map<String, String> frozen,
) {
  final out = <String, String>{};
  final fresh = <String>[];
  for (final path in paths) {
    final note = frozen[projectSource(path)];
    if (note == null) {
      fresh.add(path);
    } else {
      out[path] = _noteName(note);
    }
  }
  out.addAll(
    projectNoteNames(
      fresh,
      reserved: {
        ...reservedProjectNames,
        for (final MapEntry(key: source, value: path) in frozen.entries)
          if (source.startsWith('project:') || source == sandboxSource)
            _noteName(path),
      },
    ),
  );
  return out;
}

/// Where a file's note is and what a link to it shows.
class _FileNote {
  const _FileNote(this.path, this.text, {this.root, this.relative});

  final String path;

  /// The link's text: its path in its project, `~/…`, or as recorded.
  final String text;

  /// The project holding it, and its path there.
  final String? root;
  final String? relative;
}

/// The note of every file the runs wrote or proposed, by its source
/// ([fileSource]). A file of a project is under the deepest project that
/// holds it, by its path there; one outside every project under `_fuori`,
/// by its path from `$HOME`; a legacy one without a known folder under
/// `_senza-cartella`.
Map<String, _FileNote> _fileNotes({
  required _Memory memory,
  required Map<String, String> projectNames,
  required String home,
  required Map<String, String> frozen,
}) {
  final wanted = <String, _FileNote>{};
  for (final MapEntry(key: source, value: t) in memory.touched.entries) {
    final abs = t.absolutePath;
    if (abs == null) {
      wanted[source] = _FileNote(
        unrootedFileNotePath(t.recordedPath),
        t.recordedPath,
      );
      continue;
    }
    final root = memory.rootOf[source];
    if (root != null) {
      final rel = p.posix.relative(abs, from: root);
      wanted[source] = _FileNote(
        fileNotePath(projectNames[root]!, rel),
        rel,
        root: root,
        relative: rel,
      );
    } else {
      final h = p.posix.normalize(home);
      final text = p.posix.isWithin(h, abs)
          ? '~/${p.posix.relative(abs, from: h)}'
          : abs;
      wanted[source] = _FileNote(outsideFileNotePath(abs, home: h), text);
    }
  }
  final sources = wanted.keys.toList()..sort();
  final paths = resolveCollisions([
    for (final s in sources) MapEntry(s, wanted[s]!.path),
  ], frozen: frozen);
  return {
    for (final s in sources)
      // A note the user renamed keeps its project path as its text: the
      // file is still that file.
      s: _FileNote(
        paths[s]!,
        wanted[s]!.text,
        root: wanted[s]!.root,
        relative: wanted[s]!.relative,
      ),
  };
}

// ── The code layer ─────────────────────────────────────────────────────

/// A file of the code layer: its project and its path there.
class _CodeFile {
  const _CodeFile(this.root, this.relative);

  final String root;
  final String relative;
}

/// What the code layer plans in one export.
class _CodeLayer {
  /// The notes to write that are not file notes already, by source.
  final Map<String, _CodeFile> files = {};

  /// The projects whose code notes the plan writes.
  final Set<String> admitted = {};

  /// The projects whose scan the deletions believe.
  final Set<String> trusted = {};

  /// The manifest's `scans` from this export on.
  final Map<String, int> scans = {};

  /// The manifest's `verdicts` from this export on.
  final Map<String, VaultCodeVerdict> verdicts = {};

  final List<VaultCodeIssue> issues = [];
}

/// Whether the code notes of the project at [root], in the layer and out
/// of this export's scope, are in the vault: what the last export that
/// rescanned it said — a project it held back stays out, as in a full
/// export. A manifest of the F6 as shipped has no verdict yet: a project
/// with a scan the deletions believed was in.
bool _inVaultOutOfScope(VaultManifest manifest, String root) =>
    manifest.verdicts[root]?.inVault ?? manifest.scans.containsKey(root);

/// The code layer of [memory]'s projects in it, on [disk]'s scans (§8.4,
/// §12), project by project: a scan that failed or stopped at its ceiling
/// writes nothing; one with more than [VaultLimits.codeFilesPerProject]
/// code and test files is refused; a project new to the layer — none in
/// the manifest's `scans` — that would take the vault past
/// [VaultLimits.notes] (with [otherNotes], the notes but the layer's) is
/// refused; one with less than half the files of the last scan the plan
/// believed is written and not believed. Projects already in the layer
/// come first, then by path. A file belongs to the deepest project that
/// holds it: one under a project inside another is that project's. [noted]
/// are the sources that already have a file note.
_CodeLayer _planCodeLayer({
  required _Memory memory,
  required VaultDisk disk,
  required VaultManifest manifest,
  required VaultLimits limits,
  required Set<String> noted,
  required int otherNotes,
}) {
  final layer = _CodeLayer();
  final previous = manifest.scans;
  final order = memory.scopedCode.toList()
    ..sort((a, b) {
      final aIn = previous.containsKey(a);
      if (aIn != previous.containsKey(b)) return aIn ? -1 : 1;
      return a.compareTo(b);
    });
  var notes = otherNotes;
  for (final root in order) {
    final scan = disk.projects[root]?.scan;
    if (scan == null) {
      layer.issues.add(VaultCodeIssue(root, VaultCodeProblem.scanFailed));
      continue;
    }
    if (scan.truncated) {
      layer.issues.add(
        VaultCodeIssue(root, VaultCodeProblem.truncated, files: scan.fileCount),
      );
      continue;
    }
    final relatives = vaultCodeLayerFiles(scan, root, memory.projectPaths);
    if (relatives.length > limits.codeFilesPerProject) {
      layer.issues.add(
        VaultCodeIssue(
          root,
          VaultCodeProblem.tooManyFiles,
          files: relatives.length,
          limit: limits.codeFilesPerProject,
        ),
      );
      continue;
    }
    final fresh = <String, _CodeFile>{
      for (final rel in relatives)
        if ('file:${p.posix.join(root, rel)}' case final source
            when !noted.contains(source))
          source: _CodeFile(root, rel),
    };
    final before = previous[root];
    if (before == null && notes + fresh.length > limits.notes) {
      layer.issues.add(
        VaultCodeIssue(
          root,
          VaultCodeProblem.tooManyNotes,
          files: relatives.length,
          limit: limits.notes,
        ),
      );
      continue;
    }
    notes += fresh.length;
    layer.admitted.add(root);
    layer.files.addAll(fresh);
    if (before != null && scan.fileCount * 2 < before) {
      layer.issues.add(
        VaultCodeIssue(
          root,
          VaultCodeProblem.shrunk,
          files: scan.fileCount,
          previous: before,
        ),
      );
    } else {
      layer.trusted.add(root);
      layer.scans[root] = scan.fileCount;
    }
  }
  // A project held back keeps the scan it had; one out of the layer loses
  // it.
  for (final MapEntry(key: root, value: files) in previous.entries) {
    if (memory.codeProjects.contains(root)) {
      layer.scans.putIfAbsent(root, () => files);
    }
  }
  // What this export says of each project it rescanned, for the exports
  // that leave it out of scope; the others keep what they had.
  for (final root in memory.scopedCode) {
    layer.verdicts[root] = VaultCodeVerdict(
      inVault: layer.admitted.contains(root),
      files: disk.projects[root]?.scan?.fileCount,
    );
  }
  for (final MapEntry(key: root, value: verdict) in manifest.verdicts.entries) {
    if (memory.codeProjects.contains(root)) {
      layer.verdicts.putIfAbsent(root, () => verdict);
    }
  }
  return layer;
}

/// The files the code layer brings of the project at [root], from [scan],
/// its scan (§12): its code and test files, by their paths there — but the
/// files of a project inside it, one of [projects], which are that
/// project's. The card counts a project's files the same way before its
/// layer is on.
List<String> vaultCodeLayerFiles(
  SourceGraph scan,
  String root,
  Iterable<String> projects,
) {
  final inner = [
    for (final other in projects)
      if (other != root && p.posix.isWithin(root, other)) other,
  ];
  return [
    for (var i = 0; i < scan.fileCount; i++)
      if (scan.kindOf(i) case SourceKind.code || SourceKind.test)
        if (inner.isEmpty ||
            !inner.any(
              (other) =>
                  p.posix.isWithin(other, p.posix.join(root, scan.files[i])),
            ))
          scan.files[i],
  ];
}

/// The notes of the code layer's projects an export leaves out of scope
/// (§8.5), as [manifest] has them, by source: neither written nor removed,
/// but linked as before — but those of a project whose notes are not in
/// the vault ([_inVaultOutOfScope]: the layer held it back), which no
/// export links. A file belongs to the deepest project holding it, as in
/// the layer; [noted] are the sources with a file note, which the plan
/// writes anyway.
Map<String, _FileNote> _keptCodeNotes(
  VaultManifest manifest,
  _Memory memory,
  Set<String> noted,
) {
  final out = {
    for (final root in memory.codeProjects.difference(memory.scopedCode))
      if (_inVaultOutOfScope(manifest, root)) root,
  };
  if (out.isEmpty) return const {};
  final roots = memory.projectPaths.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  const prefix = 'file:';
  final kept = <String, _FileNote>{};
  for (final MapEntry(key: path, value: entry) in manifest.entries.entries) {
    if ((entry.kind != 'code' && entry.kind != 'file') ||
        !entry.source.startsWith(prefix) ||
        noted.contains(entry.source)) {
      continue;
    }
    final abs = entry.source.substring(prefix.length);
    final owner = roots.where((r) => p.posix.isWithin(r, abs)).firstOrNull;
    if (owner == null || !out.contains(owner)) continue;
    final rel = p.posix.relative(abs, from: owner);
    kept[entry.source] = _FileNote(path, rel, root: owner, relative: rel);
  }
  return kept;
}

/// The notes of [files], under their projects' names, never at a path
/// [taken] holds (by source: the frozen names and the file notes).
Map<String, _FileNote> _codeNotes(
  Map<String, _CodeFile> files,
  Map<String, String> projectNames,
  Map<String, String> taken,
) {
  final sources = files.keys.toList()..sort();
  final paths = resolveCollisions([
    for (final s in sources)
      MapEntry(
        s,
        fileNotePath(projectNames[files[s]!.root]!, files[s]!.relative),
      ),
  ], frozen: taken);
  return {
    for (final s in sources)
      s: _FileNote(
        paths[s]!,
        files[s]!.relative,
        root: files[s]!.root,
        relative: files[s]!.relative,
      ),
  };
}

/// The code notes of [manifest] the export removes when intact (§8.4):
/// the untouched ones [planned] no longer has whose project — the deepest
/// of [layer] holding the file — is in it with a scan the plan believes
/// ([trusted]), or, in an export without a scope ([full]), is out of the
/// layer.
Set<String> _codeRemovals(
  VaultManifest manifest, {
  required Set<String> planned,
  required Set<String> layer,
  required Set<String> trusted,
  required bool full,
}) {
  final roots = layer.toList()..sort((a, b) => b.length.compareTo(a.length));
  const prefix = 'file:';
  return {
    for (final MapEntry(key: path, value: entry) in manifest.entries.entries)
      if (entry.kind == 'code' &&
          entry.touched != true &&
          !planned.contains(path) &&
          entry.source.startsWith(prefix))
        if (roots
                .where(
                  (r) => p.posix.isWithin(
                    r,
                    entry.source.substring(prefix.length),
                  ),
                )
                .firstOrNull
            case final owner
            when owner == null ? full : trusted.contains(owner))
          path,
  };
}

/// The card's words for [issue], about the project called [name] (§10).
String vaultCodeIssueSentence(VaultCodeIssue issue, {required String name}) =>
    switch (issue.problem) {
      VaultCodeProblem.scanFailed ||
      VaultCodeProblem.truncated ||
      VaultCodeProblem.shrunk =>
        'Scansione di $name incompleta: non tolgo note',
      VaultCodeProblem.tooManyFiles =>
        '$name · troppi file: ${itNumber(issue.files ?? 0)} '
            '(al più ${itNumber(issue.limit ?? 0)})',
      VaultCodeProblem.tooManyNotes =>
        '$name · il vault ha già troppe note '
            '(al più ${itNumber(issue.limit ?? 0)})',
    };

/// The index's links, to the notes the plan writes.
class HomeLinks {
  const HomeLinks({
    this.views = const [],
    this.boards = const [],
    this.projects = const [],
    this.recaps = const [],
    this.toLookAt,
  });

  final List<VaultRef> views;
  final List<VaultRef> boards;
  final List<VaultRef> projects;

  /// The recaps of the last 7 days.
  final List<VaultRef> recaps;

  /// `Esecuzioni.base`, to embed its view «Da guardare»
  /// ([toLookAtViewName]).
  final VaultRef? toLookAt;
}

/// The index (§4.5): what the vault is, how to read it, where to go.
String renderHomeNote(HomeLinks links) {
  String list(List<VaultRef> refs) =>
      [for (final r in refs) '- ${r.link}'].join('\n');

  final blocks = <String>[
    'Le note di queste cartelle le scrive BrainiacPlus e si aprono in '
        'lettura.\n'
        'Se ne cambi una diventa tua e l\'app smette di aggiornarla; se la '
        'rinomini o la sposti, l\'app la segue.\n'
        'Per appunti tuoi usa altre cartelle.',
    if (links.views.isNotEmpty) '## Viste\n${list(links.views)}',
    if (links.boards.isNotEmpty) '## Board\n${list(links.boards)}',
    if (links.projects.isNotEmpty) '## Progetti\n${list(links.projects)}',
    if (links.recaps.isNotEmpty) '## Ultimi 7 giorni\n${list(links.recaps)}',
    if (links.toLookAt?.path case final base?)
      '## $toLookAtViewName\n![[$base#$toLookAtViewName]]',
    '## Legenda del grafo\n'
        'verde passata ✓ · ambra da guardare ! · rosso fallita ✕ · lavanda '
        'fermata da fuori ⏻ o prima dei verdetti ◯ · indaco i file · arancio '
        'i progetti · viola i riepiloghi. Ogni nota dice anche la parola.',
    'Per le date in italiano nelle proprietà: Settings → General → '
        'Language → Italiano.',
  ];
  final head = frontmatter({
    'tipo': 'indice',
    'tags': ['brainiac/indice'],
  });
  return '$head\n${blocks.join('\n\n')}\n';
}
