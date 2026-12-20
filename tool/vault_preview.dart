// Writes the F6 vault of a memory into a folder, the way the app will, and
// prints what each export did: one JSON line per export, counts, times and
// the §8.7 budgets that apply only (F6 spec §8.7, §16 commits 9 and 16):
// runs, files, projects, recaps, the Bases views, the boards, the index
// and, with `--code`, the code layer. Run it on a COPY of the memory: it
// reads the memory and the projects' folders, and writes only `--out`.
//
//   cp ~/.brainiac/knowledge_graph.json /tmp/claude-1000/f6/
//   dart run tool/vault_preview.dart \
//     --memory /tmp/claude-1000/f6/knowledge_graph.json \
//     --out /tmp/claude-1000/f6-preview --repeat 2 \
//     --code ~/sviluppo/verdeurbano
//
// The same --out without --code turns the code layer off: its intact notes
// are removed.
//
// Arguments:
//   --memory <file>     the memory (`KnowledgeGraph.toJson()`), required;
//   --out <folder>      the vault: a folder without the app's records —
//                       not there, or there and empty, as `mktemp -d`
//                       leaves it — is made one with the checks of «Crea
//                       il vault» (§3.1) but the temporary-folder one,
//                       since previews live in /tmp (one with files of
//                       yours is refused); a folder with them is exported
//                       into as the app exports into its vault;
//   --repeat <n>        exports n times in a row (default 1): the second
//                       of two writes nothing;
//   --ledger <file>     the usage ledger (a copy of `usage_ledger.jsonl`):
//                       the recaps' chat answers (default: none);
//   --grafana <url>     the agents' dashboard for the recaps' links
//                       (default: the workstation's,
//                       http://localhost:3001/d/brainiacplus-agents);
//   --projects <folder> a root whose subfolders are the dashboard's
//                       projects, as many times as needed (default:
//                       ~/BrainiacPlus/agent_workspace and ~/sviluppo);
//   --workspace <folder> the agents' sandbox (default
//                       ~/BrainiacPlus/agent_workspace);
//   --home <folder>     `$HOME` as the notes see it (default `$HOME`);
//   --code <project>    a project whose code layer is on: its folder, or
//                       the name of one of the dashboard's projects; as
//                       many times as needed (default: none).
//
// Pure Dart (D20): `dart run` compiles it without the Flutter engine, which
// is how this tool proves the export runs where the app runs it, in an
// isolate. Exits with 2 when the folder is refused, 1 on a usage error or
// a failed export.

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_recap.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:path/path.dart' as p;

const _usage =
    'uso: dart run tool/vault_preview.dart --memory <file> --out <cartella> '
    '[--repeat <n>] [--ledger <file>] [--grafana <url>] '
    '[--projects <cartella>]… [--workspace <cartella>] [--home <cartella>] '
    '[--code <progetto>]…';

Future<void> main(List<String> args) async {
  final Options options;
  final Set<String> code;
  try {
    options = Options.parse(args, environment: Platform.environment);
    code = resolveCode(
      options.code,
      projects: [
        for (final project in await WorkspaceScanner.roots(
          options.projectRoots,
        ).scan())
          project.path,
      ],
    );
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n$_usage');
    exit(1);
  }

  var status = 0;
  for (var i = 1; i <= options.repeat; i++) {
    final line = await previewOnce(options, export: i, code: code);
    stdout.writeln(jsonEncode(line));
    final s = line['status'];
    if (s == VaultExportStatus.refused.name ||
        s == VaultExportStatus.otherMemory.name) {
      status = 2;
      break;
    }
    if (s != VaultExportStatus.exported.name ||
        (line['errors'] as List).isNotEmpty) {
      status = 1;
    }
  }
  exit(status);
}

/// The command line, parsed.
class Options {
  Options({
    required this.memory,
    required this.out,
    required this.home,
    required this.projectRoots,
    required this.workspace,
    this.repeat = 1,
    this.ledger,
    this.grafana = defaultGrafanaAgentsDashboard,
    this.code = const [],
  });

  /// Reads [args]; `$HOME` comes from [environment].
  factory Options.parse(
    List<String> args, {
    required Map<String, String> environment,
  }) {
    String? memory;
    String? out;
    String? home;
    String? workspace;
    String? ledger;
    var grafana = defaultGrafanaAgentsDashboard;
    var repeat = 1;
    final roots = <String>[];
    final code = <String>[];
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String value() {
        if (i + 1 >= args.length) {
          throw FormatException('$arg: manca il valore');
        }
        return args[++i];
      }

      switch (arg) {
        case '--memory':
          memory = value();
        case '--out':
          out = value();
        case '--home':
          home = value();
        case '--workspace':
          workspace = value();
        case '--projects':
          roots.add(value());
        case '--ledger':
          ledger = value();
        case '--grafana':
          grafana = value();
        case '--code':
          code.add(value());
        case '--repeat':
          final raw = value();
          final n = int.tryParse(raw);
          if (n == null || n < 1) {
            throw FormatException('--repeat: $raw non è un numero da 1 in su');
          }
          repeat = n;
        default:
          throw FormatException('argomento sconosciuto: $arg');
      }
    }
    if (memory == null) throw const FormatException('serve --memory');
    if (out == null) throw const FormatException('serve --out');
    final h = home ?? environment['HOME'];
    if (h == null || h.isEmpty) {
      throw const FormatException('serve --home, o HOME');
    }
    String abs(String path) => p.normalize(p.absolute(path));
    final ws = workspace ?? p.join(h, 'BrainiacPlus', 'agent_workspace');
    return Options(
      memory: abs(memory),
      out: abs(out),
      home: abs(h),
      projectRoots: roots.isEmpty
          ? [
              abs(p.join(h, 'BrainiacPlus', 'agent_workspace')),
              abs(p.join(h, 'sviluppo')),
            ]
          : [for (final r in roots) abs(r)],
      workspace: abs(ws),
      repeat: repeat,
      ledger: ledger == null ? null : abs(ledger),
      grafana: grafana,
      code: code,
    );
  }

  final String memory;
  final String out;
  final String home;
  final List<String> projectRoots;
  final String workspace;
  final int repeat;
  final String? ledger;
  final String grafana;

  /// `--code`, as given: folders or project names.
  final List<String> code;
}

/// The folders of the code layer's projects: each of [code] is a folder,
/// or the name of one of the dashboard's [projects] (its folder's name).
/// Throws a [FormatException] for one that is neither, or a name two
/// projects have.
Set<String> resolveCode(List<String> code, {required List<String> projects}) {
  final out = <String>{};
  for (final value in code) {
    if (value.contains('/')) {
      final path = p.normalize(p.absolute(value));
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.directory) {
        throw FormatException('--code: $value non è una cartella');
      }
      out.add(path);
      continue;
    }
    final named = [
      for (final project in projects)
        if (p.basename(project) == value) project,
    ];
    if (named.length != 1) {
      throw FormatException(
        named.isEmpty
            ? '--code: $value non è un progetto della dashboard'
            : '--code: $value è il nome di ${named.length} progetti',
      );
    }
    out.add(p.normalize(named.single));
  }
  return out;
}

/// One budget of §8.7 an export is measured against.
Map<String, Object> _budget(String name, int limit, int value) => {
  'name': name,
  'limit': limit,
  'value': value,
  'ok': value <= limit,
};

/// The budgets of §8.7 that apply to one export: the snapshot's `toJson`
/// (≤ 2 ms); without the code layer the plan (≤ 30 ms) and the export — a
/// first one ≤ 300 ms, a later one, as at the app's start, ≤ 400 ms; with
/// it, a project new to the layer ≤ 1,500 ms, and once they are all in it
/// ≤ 400 ms and no write; always the plan's text ≤ 20 MB.
List<Map<String, Object>> budgetsOf({
  required int toJsonMs,
  required int planMs,
  required int exportMs,
  required int written,
  required int planBytes,
  required bool firstExport,
  required bool code,
  required bool codeFirst,
}) => [
  _budget('snapshotToJsonMs', 2, toJsonMs),
  if (!code) ...[
    _budget('planMs', 30, planMs),
    if (firstExport)
      _budget('firstExportMs', 300, exportMs)
    else
      _budget('startupExportMs', 400, exportMs),
  ] else if (codeFirst)
    _budget('codeFirstExportMs', 1500, exportMs)
  else ...[
    _budget('codeAgainExportMs', 400, exportMs),
    _budget('codeAgainWrites', 0, written),
  ],
  _budget('planKB', 20 * 1024, planBytes ~/ 1024),
];

/// One export of [options], as the JSON line the tool prints: the export's
/// number, its status, what the plan has by kind, what the export did, and
/// how long the snapshot, the reading of the projects, the plan and the
/// export took (ms).
Future<Map<String, Object?>> previewOnce(
  Options options, {
  int export = 1,
  Set<String> code = const {},
}) async {
  final total = Stopwatch()..start();

  final snapshot = Stopwatch()..start();
  final read =
      jsonDecode(File(options.memory).readAsStringSync())
          as Map<String, dynamic>;
  // What the UI thread does (§8.7): the memory's `toJson`, timed apart.
  final memory = KnowledgeGraph.fromJson(read);
  final toJsonWatch = Stopwatch()..start();
  final graph = memory.toJson();
  toJsonWatch.stop();
  final projects = await WorkspaceScanner.roots(options.projectRoots).scan();
  final input = VaultInput(
    graph: graph,
    memory: options.memory,
    home: options.home,
    projects: [
      for (final project in projects)
        VaultProject(
          project.path,
          description: project.description,
          kind: project.kind.displayName,
        ),
    ],
    agentWorkspace: options.workspace,
    ledger: options.ledger,
    grafanaDashboard: options.grafana,
    now: DateTime.now(),
    codeProjects: code,
  );
  snapshot.stop();

  // What the export reads of the projects (their folders, the scans of
  // those the runs wrote in), then the plan on its own, on the manifest as
  // it is now: each timed apart, as the export runs them.
  final diskWatch = Stopwatch()..start();
  final disk = readVaultDisk(input);
  diskWatch.stop();
  final planWatch = Stopwatch()..start();
  final found = readVaultManifest(options.out);
  final manifest = switch (found) {
    ManifestLoaded(:final manifest) => manifest,
    _ => VaultManifest(memory: options.memory, createdAt: DateTime.now()),
  };
  final plan = planVault(input, manifest, disk: disk);
  planWatch.stop();
  final planned = <String, int>{};
  var planBytes = 0;
  for (final f in plan.files) {
    planned[f.kind] = (planned[f.kind] ?? 0) + 1;
    planBytes += utf8.encode(f.text).length;
  }
  // A project of the layer the manifest has no scan of is new to it.
  final codeFirst = code.any((c) => !manifest.scans.containsKey(c));

  // Only «Crea il vault» makes a vault of a folder without the app's
  // records (§3.1): the export into one refuses it (notVault).
  final create = !holdsVaultRecords(options.out);
  final exportWatch = Stopwatch()..start();
  final report = await exportVault(
    VaultRequest(
      root: options.out,
      input: input,
      create: create,
      projectRoots: options.projectRoots,
      // Previews live in /tmp: the one check a preview skips.
      rules: const VaultRootRules(temporary: []),
    ),
  );
  exportWatch.stop();
  total.stop();

  return {
    'export': export,
    'status': report.status.name,
    if (report.refusal != null) 'refusal': report.refusal,
    if (report.otherMemory != null) 'otherMemory': report.otherMemory,
    'projects': projects.length,
    'planned': planned,
    'written': report.writes,
    'same': report.same.length,
    'changed': report.changed.length,
    'foreign': report.foreign.length,
    'gone': report.gone.length,
    'followed': report.followed.length,
    'adopted': report.adopted.length,
    'removedDirs': report.removedDirs.length,
    'removed': report.removed.length,
    'released': report.released.length,
    'codeIssues': [for (final i in report.codeIssues) i.toString()],
    'preseeded': report.preseeded.length,
    'errors': [for (final e in report.errors) e.toString()],
    'manifest': report.manifestState.name,
    // Compiled ahead of time, as the app ships, or `dart run`'s JIT: a
    // first plan in a fresh JIT also compiles the code it runs.
    'aot': const bool.fromEnvironment('dart.vm.product'),
    'planKB': planBytes ~/ 1024,
    'ms': {
      'snapshot': snapshot.elapsedMilliseconds,
      'toJson': toJsonWatch.elapsedMilliseconds,
      'disk': diskWatch.elapsedMilliseconds,
      'plan': planWatch.elapsedMilliseconds,
      'apply': report.ms,
      'export': exportWatch.elapsedMilliseconds,
      'total': total.elapsedMilliseconds,
    },
    'budgets': budgetsOf(
      toJsonMs: toJsonWatch.elapsedMilliseconds,
      planMs: planWatch.elapsedMilliseconds,
      exportMs: exportWatch.elapsedMilliseconds,
      written: report.writes,
      planBytes: planBytes,
      firstExport: found is! ManifestLoaded,
      code: code.isNotEmpty,
      codeFirst: codeFirst,
    ),
  };
}
