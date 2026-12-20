// Reads projects' sources as the app does (SourceGraph, spec F3 §4.1) and
// prints what it found and how long it took, one JSON line per project.
//
//   dart run tool/graph_lod_stats.dart                     # this repo
//   dart run tool/graph_lod_stats.dart ~/sviluppo/bp ~/sviluppo/lumenbistro
//   dart run tool/graph_lod_stats.dart --dump=out.json .   # the graph, as JSON
//   … --dump=out.json --dump-root=/proj .                    # a fixture
//   dart run tool/graph_lod_stats.dart --blast ~/sviluppo/bp  # who depends
//   dart run tool/graph_lod_stats.dart --code-map --tokenize=http://127.0.0.1:8081 \
//     --memory=$HOME/.brainiac/knowledge_graph.json ~/sviluppo/bp  # F7 map
//
// Per project: files (code · test · doc), folders (all · code only), import
// arcs, internal imports without their file, libraries, and the scan time:
// once on this isolate, then [--runs] times in an isolate as the app runs
// it (spawn included), with their median. The budget is 250 ms per 1,000
// files in the isolate (at least 250 ms).
//
// Then the levels of detail (CodeGraphView, spec F3 §4.2), with the panel's
// defaults (no tests, documents or libraries): the level a project opens
// at, units and edges of the Folders and Files levels, the folder depth,
// the build time (median of 9, budget 5 ms per 1,000 files), the names
// (longest, cut in the middle, over 28 characters; test and document units
// at 0) and the displacement: the Folders level laid out to rest, then its
// 6 largest folders opened one at a time with codeCarry, each resettled
// warm; the median move of the units that did not open, in link distances,
// as the canvas restarts (`held`: the carried units held where they were
// for the first warmHoldTicks, §4.4; gate: ≤ 1 after each opening) and,
// for comparison, without the hold (`unheld`, the canvas before it). The
// layouts use the screen's forces: at the Folders level, the units outside
// the main cluster pull foldersDetachedGravity times harder (§4.4).
// `far_ring` is that pull at rest: the units outside the main cluster and
// the side of the box around every unit over the main cluster's, pulled
// and as d3 lays them out (gate: pulled ≤ 1.5).
//
// Then the colour groups (spec F3 §6.2, §6.4): the code as the query
// language sees it (CodeGraphQuery), built once, and the 12 groups of the
// computed presets «Per area» and «Per linguaggio» on it (median of 9,
// budget 30 ms), with the files an area paints outside its folder (0:
// `path:/x/` is anchored at the project's folder).
//
// With --blast, only the blast radius (F4 spec §1.4, §3.6), on the files of
// code in Dart: how many are there, the largest import cycle, the importers
// that are not tests (transitive and within two imports: p50 · p90 · max),
// how many files have < 5, 5–29 and ≥ 30 dependents within two, and the
// times against §9: the index (median of 9, budget 5 ms per 1,000 files),
// every file's radius on a fresh index («BFS su tutti i file», median of 3)
// and the slowest single radius (in µs; budget 500, the best of 3 rounds).
//
// With --code-map, only the F7 code map (F7 spec §1.2, §3.7): the map in
// the agent's context (complete or by areas; with and without the rule of
// the tool), what `code_map` without a path adds, the view of the largest
// area and of the most used file, each with its characters and its cap.
// The root's names come from a listing of the project's root and the lines
// from the files (up to 512 KB), as the app reads them. With
// --tokenize=<url> (a llama.cpp on loopback: /tokenize runs on the CPU, no
// inference) their tokens too; with --memory=<knowledge_graph.json> the
// files agent runs wrote; with --show the texts after each line.
//
// Any median over its budget, a gate missed or a text over its cap exits
// with 1. Paste the lines in the spec's «Esito» (§1.3 has the first
// numbers).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/code_areas.dart';
import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_text.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  String? dump;
  String? dumpRoot;
  var runs = 3;
  var blast = false;
  var codeMap = false;
  var show = false;
  Uri? tokenize;
  String? memory;
  final roots = <String>[];
  for (final arg in args) {
    if (arg == '--blast') {
      blast = true;
    } else if (arg == '--code-map') {
      codeMap = true;
    } else if (arg == '--show') {
      show = true;
    } else if (arg.startsWith('--tokenize=')) {
      tokenize = Uri.tryParse(arg.substring('--tokenize='.length));
      if (tokenize == null || !_loopback(tokenize)) {
        stderr.writeln('--tokenize vuole un server in loopback: $arg');
        exit(2);
      }
    } else if (arg.startsWith('--memory=')) {
      memory = arg.substring('--memory='.length);
    } else if (arg.startsWith('--dump=')) {
      dump = arg.substring('--dump='.length);
    } else if (arg.startsWith('--dump-root=')) {
      dumpRoot = arg.substring('--dump-root='.length);
    } else if (arg.startsWith('--runs=')) {
      runs = int.tryParse(arg.substring('--runs='.length)) ?? runs;
    } else if (arg.startsWith('--')) {
      stderr.writeln('Opzione sconosciuta: $arg');
      exit(2);
    } else {
      roots.add(arg);
    }
  }
  if (roots.isEmpty) roots.add('.');
  if (dump != null && roots.length != 1) {
    stderr.writeln('--dump vuole un progetto solo.');
    exit(2);
  }
  if (runs < 1) runs = 1;

  var allWithinBudget = true;
  for (final root in roots) {
    final path = p.normalize(p.absolute(root));
    if (!Directory(path).existsSync()) {
      stderr.writeln('Non esiste: $path');
      exit(2);
    }

    final sync = Stopwatch()..start();
    final graph = scanSourceGraphSync(path);
    sync.stop();

    if (codeMap) {
      final map = await _codeMap(
        graph,
        tokenize: tokenize,
        memory: memory,
        show: show,
      );
      allWithinBudget &= map['ok'] == true;
      final texts = map.remove('texts');
      stdout.writeln(
        jsonEncode({
          'project': p.basename(path),
          'files': graph.fileCount,
          'scan_ms': sync.elapsedMilliseconds,
          'code_map': map,
        }),
      );
      if (texts != null) stdout.writeln(texts);
      continue;
    }

    if (blast) {
      final radius = _blast(graph);
      allWithinBudget &= radius['ok'] == true;
      stdout.writeln(
        jsonEncode({
          'project': p.basename(path),
          'files': graph.fileCount,
          'scan_ms': sync.elapsedMilliseconds,
          'blast': radius,
        }),
      );
      continue;
    }

    final times = <int>[];
    for (var i = 0; i < runs; i++) {
      final sw = Stopwatch()..start();
      final again = await const SourceGraphScanner().scan(path);
      sw.stop();
      times.add(sw.elapsedMilliseconds);
      if (again.fingerprint != graph.fingerprint) {
        stderr.writeln('$path è cambiato durante la misura: rilancia.');
      }
    }
    final sorted = [...times]..sort();
    final median = sorted[sorted.length ~/ 2];
    final budget = 250 * (graph.fileCount / 1000).ceil().clamp(1, 1 << 20);
    final ok = median <= budget;
    allWithinBudget &= ok;

    int count(SourceKind kind) => [
      for (var i = 0; i < graph.fileCount; i++) graph.kindOf(i),
    ].where((k) => k == kind).length;
    final codeFolders = {
      for (var i = 0; i < graph.fileCount; i++)
        if (graph.kindOf(i) == SourceKind.code) graph.folderOf(i),
    };
    final lod = _levelsOfDetail(graph);
    allWithinBudget &= lod['ok'] == true;
    final groups = _groups(graph);
    allWithinBudget &= groups['ok'] == true;

    stdout.writeln(
      jsonEncode({
        'project': p.basename(path),
        'files': graph.fileCount,
        'code': count(SourceKind.code),
        'test': count(SourceKind.test),
        'doc': count(SourceKind.doc),
        'platform': count(SourceKind.platform),
        'folders': graph.folders.length,
        'code_folders': codeFolders.length,
        'arcs': graph.arcCount,
        'unresolved': graph.unresolvedImports,
        'libraries': graph.libraries.length,
        'truncated': graph.truncated,
        'scan_ms': {
          'sync': sync.elapsedMilliseconds,
          'isolate': times,
          'median': median,
          'budget': budget,
        },
        'fingerprint': graph.fingerprint,
        'ok': ok,
        'lod': lod,
        'groups': groups,
      }),
    );

    if (dump != null) {
      // Una fixture non porta il path assoluto di chi l'ha estratta, né
      // l'ora della lettura: i test la danno quando serve.
      final json = graph.toJson()..remove('scannedAt');
      if (dumpRoot != null) json['root'] = dumpRoot;
      File(
        dump,
      ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(json));
      stderr.writeln('Scritto $dump');
    }
  }
  if (!allWithinBudget) exit(1);
}

/// The levels of detail of [graph] with the panel's defaults: see the
/// header.
Map<String, Object?> _levelsOfDetail(SourceGraph graph) {
  const folders = CodeViewState();
  const files = CodeViewState(level: CodeLevel.files);
  final budget = 5.0 * (graph.fileCount / 1000).ceil().clamp(1, 1 << 20);

  /// The view of [state] and the median time of 9 builds, in ms.
  (CodeGraphView, double) timed(CodeViewState state) {
    late CodeGraphView view;
    final times = <int>[];
    for (var k = 0; k < 9; k++) {
      final sw = Stopwatch()..start();
      view = CodeGraphView.build(graph, state);
      sw.stop();
      times.add(sw.elapsedMicroseconds);
    }
    times.sort();
    return (view, times[times.length ~/ 2] / 1000);
  }

  final (byFolder, folderMs) = timed(folders);
  final (byFile, fileMs) = timed(files);

  // I nomi, livello per livello: un file il cui nome da solo passa i 28
  // caratteri resta intero (lo taglia la scena, in fondo).
  Map<String, int> names(CodeGraphView v) {
    var longest = 0;
    var cut = 0;
    var over = 0;
    var testsOrDocs = 0;
    for (var u = 0; u < v.unitCount; u++) {
      final label = v.labelOf(u);
      longest = math.max(longest, label.length);
      if (label.contains('…')) cut++;
      if (label.length > CodeGraphView.maxLabelChars) over++;
      if (v.kindOf(u) == CodeUnitKind.file &&
          graph.kindOf(v.filesOf(u).first) != SourceKind.code) {
        testsOrDocs++;
      }
    }
    return {
      'longest': longest,
      'cut': cut,
      'over_28': over,
      'tests_or_docs': testsOrDocs,
    };
  }

  final folderNames = names(byFolder);
  final fileNames = names(byFile);
  final move = _displacement(byFolder);
  final ring = _farRing(byFolder);
  final buildOk = folderMs <= budget && fileMs <= budget;
  // Il gate di §4.4, sul riavvio che il canvas fa davvero.
  final moveOk = move == null || ((move['held']! as Map)['max'] as num) <= 1;
  final ringOk = ring == null || (ring['side_ratio'] as num) <= 1.5;
  return {
    'initial': CodeGraphView.initialLevel(graph).name,
    'folder_depth': byFolder.folderDepth,
    'folders': {'units': byFolder.unitCount, 'edges': byFolder.edgeCount},
    'files': {'units': byFile.unitCount, 'edges': byFile.edgeCount},
    'build_ms': {
      'folders': _round(folderMs),
      'files': _round(fileMs),
      'budget': budget,
    },
    'names': {'folders': folderNames, 'files': fileNames},
    'displacement': move,
    'far_ring': ring,
    'ok':
        buildOk &&
        moveOk &&
        ringOk &&
        folderNames['over_28'] == 0 &&
        folderNames['tests_or_docs'] == 0 &&
        fileNames['tests_or_docs'] == 0,
  };
}

/// The colour groups on [graph]: see the header.
Map<String, Object?> _groups(SourceGraph graph) {
  final build = Stopwatch()..start();
  final g = CodeGraphQuery(graph);
  build.stop();
  final masks = codeFilterMasks(g, const GraphFilters());
  final area = areaPreset(graph, excludedFiles: masks.files);
  final presets = [
    ...area,
    ...languagePreset(graph, excludedFiles: masks.files),
  ];
  final groups = [
    for (final p in presets) GraphGroup(query: p.query, argb: 0xFF000000),
  ];
  final times = <int>[];
  late Int32List? winners;
  for (var k = 0; k < 9; k++) {
    final sw = Stopwatch()..start();
    winners = groupWinners(groups, g);
    sw.stop();
    times.add(sw.elapsedMicroseconds);
  }
  times.sort();
  final ms = times[times.length ~/ 2] / 1000;
  // Un file che un'area colora ma che sta fuori dalla sua cartella.
  final areaOnly = groupWinners([
    for (final a in area) GraphGroup(query: a.query, argb: 0xFF000000),
  ], g);
  var outside = 0;
  for (var i = 0; i < graph.fileCount && areaOnly != null; i++) {
    final w = areaOnly[i];
    if (masks.files[i] == 0 && w >= 0) {
      if (!graph.files[i].startsWith('${area[w].name}/')) outside++;
    }
  }
  const budget = 30.0;
  return {
    'query_build_ms': _round(build.elapsedMicroseconds / 1000),
    'count': groups.length,
    'areas': [for (final a in area) a.name],
    'winners_ms': _round(ms),
    'budget': budget,
    'painted_nodes': winners == null
        ? 0
        : [for (final w in winners) w].where((w) => w >= 0).length,
    'area_outside_folder': outside,
    'ok': ms <= budget && outside == 0,
  };
}

/// Lays out [base] to rest, then opens its 6 largest folders one at a time
/// (as the bench's `expand` phase does), each resettled warm from
/// codeCarry: the median move of the units that did not open, in link
/// distances, after each opening and over all six. Twice: as the canvas
/// restarts (`held`: the carried units held for [warmHoldTicks] ticks,
/// as KeyedGraphCanvas holds the keys that start where they were), and
/// without the hold (`unheld`). Null with fewer than 2 folders.
Map<String, Object?>? _displacement(CodeGraphView base) {
  final folders = [
    for (var u = 0; u < base.unitCount; u++)
      if (base.kindOf(u) == CodeUnitKind.folder) u,
  ];
  if (folders.length < 2) return null;
  final link = const ForceLayoutParams().linkDistance;
  final settle = Stopwatch()..start();
  final rest = _rest(base, null, 1);
  settle.stop();
  folders.sort((a, b) {
    final d = base.cardinalityOf(b) - base.cardinalityOf(a);
    return d != 0 ? d : a - b;
  });
  final open = [for (final u in folders.take(6)) base.pathOf(u)];
  var carryMs = 0.0;

  Map<String, Object?> run(int hold) {
    var from = base;
    var positions = rest;
    final steps = <double>[];
    for (var k = 1; k <= open.length; k++) {
      final to = CodeGraphView.build(
        base.source,
        base.state.copyWith(openFolders: open.sublist(0, k)),
      );
      final watch = Stopwatch()..start();
      final start = codeCarry(from, to)(from.keys, positions, to.keys);
      watch.stop();
      carryMs = math.max(carryMs, watch.elapsedMicroseconds / 1000);
      final carried = <int>[
        for (var u = 0; u < to.unitCount; u++)
          if (from.indexOf(to.keys[u]) != null) u,
      ];
      final after = _rest(
        to,
        start,
        warmStartAlpha(start),
        held: carried,
        holdTicks: hold,
      );
      steps.add(_medianMove(from, positions, to, after) / link);
      from = to;
      positions = after;
    }
    return {
      'per_opening': [for (final m in steps) _round(m)],
      'max': _round(steps.reduce(math.max)),
      'all_six': _round(_medianMove(base, rest, from, positions) / link),
    };
  }

  final held = run(warmHoldTicks);
  final unheld = run(0);
  return {
    'opened_files': [
      for (final f in open) base.cardinalityOf(base.indexOf('dir:$f')!),
    ],
    'settle_ms': settle.elapsedMicroseconds / 1000,
    'carry_ms_max': _round(carryMs),
    'hold_ticks': warmHoldTicks,
    'held': held,
    'unheld': unheld,
  };
}

/// The median distance the units of [from] that [to] still has moved,
/// from [before] to [after]; 0 when [to] has none of them left (every
/// folder opened: rete7, with its platform folders off, has two).
double _medianMove(
  CodeGraphView from,
  Float32List before,
  CodeGraphView to,
  Float32List after,
) {
  final moves = <double>[];
  for (var u = 0; u < from.unitCount; u++) {
    final v = to.indexOf(from.keys[u]);
    if (v == null) continue;
    final dx = after[2 * v] - before[2 * u];
    final dy = after[2 * v + 1] - before[2 * u + 1];
    moves.add(math.sqrt(dx * dx + dy * dy));
  }
  if (moves.isEmpty) return 0;
  moves.sort();
  return moves[moves.length ~/ 2];
}

/// The units of [view] outside its largest connected component, and the
/// side of the box around every unit over the main component's, at rest
/// from cold: with the screen's forces (`side_ratio`) and with d3's
/// (`side_ratio_d3`). Null when every unit is in the main component.
Map<String, Object?>? _farRing(CodeGraphView view) {
  final n = view.unitCount;
  final parent = List<int>.generate(n, (i) => i);
  int root(int x) {
    while (parent[x] != x) {
      parent[x] = parent[parent[x]];
      x = parent[x];
    }
    return x;
  }

  for (var e = 0; e < view.edgeCount; e++) {
    final a = root(view.edgeSources[e]), b = root(view.edgeTargets[e]);
    if (a != b) parent[a] = b;
  }
  final size = <int, int>{};
  for (var u = 0; u < n; u++) {
    size.update(root(u), (c) => c + 1, ifAbsent: () => 1);
  }
  final main = size.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  final inMain = [
    for (var u = 0; u < n; u++)
      if (root(u) == main) u,
  ];
  if (inMain.length == n) return null;

  double ratio(Float32List p) {
    double side(Iterable<int> units) {
      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      for (final u in units) {
        minX = math.min(minX, p[2 * u]);
        maxX = math.max(maxX, p[2 * u]);
        minY = math.min(minY, p[2 * u + 1]);
        maxY = math.max(maxY, p[2 * u + 1]);
      }
      return math.max(maxX - minX, maxY - minY);
    }

    return side([for (var u = 0; u < n; u++) u]) / side(inMain);
  }

  return {
    'detached': n - inMain.length,
    'gravity': view.detachedGravity,
    'side_ratio': _round(ratio(_rest(view, null, 1))),
    'side_ratio_d3': _round(ratio(_rest(view, null, 1, d3: true))),
  };
}

/// [view] laid out from [start] at [alpha] until it settles, as the
/// layout runner does it, with the screen's forces ([d3]: d3's, without
/// the pull on the units outside the main cluster); [held] units stay
/// where [start] puts them for the first [holdTicks] ticks
/// (ForceLayout.hold, as the runner holds them).
Float32List _rest(
  CodeGraphView view,
  Float32List? start,
  double alpha, {
  List<int> held = const [],
  int holdTicks = 0,
  bool d3 = false,
}) {
  final layout = ForceLayout(
    view.unitCount,
    view.edgeSources,
    view.edgeTargets,
    params: d3
        ? const ForceLayoutParams()
        : const ForceLayoutParams().withDetachedGravity(view.detachedGravity),
    initialPositions: start,
  )..alpha = alpha;
  final mask = Uint8List(view.unitCount);
  for (final u in held) {
    mask[u] = 1;
  }
  layout
    ..hold(mask, ticks: holdTicks)
    ..tickFor(maxTicks: 3000);
  return Float32List.fromList(layout.positions);
}

/// The blast radius of [graph]'s files of code in Dart: see the header.
Map<String, Object?> _blast(SourceGraph graph) {
  final code = [
    for (var f = 0; f < graph.fileCount; f++)
      if (graph.kindOf(f) == SourceKind.code &&
          graph.files[f].endsWith('.dart'))
        f,
  ];
  // Il codice si scalda una volta; poi ogni misura su un indice nuovo,
  // senza la memoria di BlastIndex.of.
  BlastIndex(graph).radiusOf(code.isEmpty ? 0 : code.first);
  final buildTimes = <int>[];
  for (var k = 0; k < 9; k++) {
    final sw = Stopwatch()..start();
    BlastIndex(graph);
    sw.stop();
    buildTimes.add(sw.elapsedMicroseconds);
  }
  buildTimes.sort();
  final buildMs = buildTimes[buildTimes.length ~/ 2] / 1000;

  final allTimes = <int>[];
  var slowest = double.infinity;
  late BlastIndex index;
  for (var k = 0; k < 3; k++) {
    index = BlastIndex(graph);
    final all = Stopwatch()..start();
    for (final f in code) {
      index.radiusOf(f);
    }
    all.stop();
    allTimes.add(all.elapsedMicroseconds);
    // Il raggio più lento, file per file, su un altro indice nuovo.
    final fresh = BlastIndex(graph);
    var roundMax = 0;
    for (final f in code) {
      final one = Stopwatch()..start();
      fresh.radiusOf(f);
      one.stop();
      roundMax = math.max(roundMax, one.elapsedMicroseconds);
    }
    slowest = math.min(slowest, roundMax.toDouble());
  }
  allTimes.sort();
  final allMs = allTimes[allTimes.length ~/ 2] / 1000;

  final within = [for (final f in code) index.radiusOf(f).withinTwo];
  final transitive = [for (final f in code) index.radiusOf(f).transitive];
  final tests = [for (final f in code) index.radiusOf(f).testsWithinTwo];

  /// The [x] quantile of [values], as §1.4 measured it.
  int q(List<int> values, double x) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[((sorted.length - 1) * x).round()];
  }

  final buildBudget = 5.0 * (graph.fileCount / 1000).ceil().clamp(1, 1 << 20);
  const fileBudgetUs = 500;
  return {
    'available': index.available,
    'code_dart': code.length,
    'largest_cycle': index.largestCycle,
    'transitive': {'p50': q(transitive, .5), 'p90': q(transitive, .9)},
    'within_two': {
      'p50': q(within, .5),
      'p90': q(within, .9),
      'max': q(within, 1),
    },
    'tests_within_two': {'p50': q(tests, .5), 'p90': q(tests, .9)},
    'levels': {
      'lt5': within.where((w) => w < 5).length,
      '5_29': within.where((w) => w >= 5 && w < BlastIndex.highFrom).length,
      'ge30': within.where((w) => w >= BlastIndex.highFrom).length,
    },
    'index_ms': {'median': _round(buildMs), 'budget': buildBudget},
    'all_radii_ms': _round(allMs),
    'slowest_radius_us': {'max': slowest.round(), 'budget': fileBudgetUs},
    'ok': buildMs <= buildBudget && slowest <= fileBudgetUs,
  };
}

num _round(num v) => (v * 100).round() / 100;

bool _loopback(Uri uri) =>
    (uri.scheme == 'http' || uri.scheme == 'https') &&
    const {'127.0.0.1', 'localhost', '::1', '[::1]'}.contains(uri.host);

/// The tokens of [text] for the model behind [server] (llama.cpp's
/// `/tokenize`, on the CPU); null when it does not answer.
Future<int?> _tokens(Uri server, String text) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.postUrl(server.resolve('/tokenize'));
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'content': text}));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    final tokens = (jsonDecode(body) as Map<String, Object?>)['tokens'];
    return tokens is List ? tokens.length : null;
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// The lines of the file at [path] as the views count them, or null.
int? _lines(String path) {
  final file = File(path);
  try {
    if (file.lengthSync() > maxCountedBytes) return tooLargeToCount;
    return lineCountOf(file.readAsBytesSync());
  } on FileSystemException {
    return null;
  }
}

/// The F7 code map's texts on [graph]: see the header.
Future<Map<String, Object?>> _codeMap(
  SourceGraph graph, {
  Uri? tokenize,
  String? memory,
  bool show = false,
}) async {
  final root = graph.root;
  final rootFiles = [
    for (final e in Directory(root).listSync(followLinks: false))
      if (e is File) p.basename(e.path),
  ];
  ProjectRunOverlay? runs;
  if (memory != null) {
    final json = jsonDecode(File(memory).readAsStringSync());
    final touches = RunTouches.of(
      KnowledgeGraph.fromJson(json as Map<String, dynamic>),
    ).within(root);
    runs = ProjectRunOverlay.build(graph, touches);
  }
  final now = DateTime.now().toUtc();
  final sw = Stopwatch()..start();
  final blast = BlastIndex(graph);
  final brief = codeMapBrief(graph, blast, rootFiles: rootFiles);
  final briefMs = sw.elapsedMicroseconds / 1000;
  final briefTool = codeMapBrief(
    graph,
    blast,
    rootFiles: rootFiles,
    tool: true,
  );
  final beyond = codeMapBeyond(
    graph,
    blast,
    rootFiles: rootFiles,
    runs: runs,
    now: now,
  );

  final areas = codeAreas(graph);
  final folder = areas.isEmpty ? null : areas.first.folder;
  String? folderText;
  if (folder != null) {
    final rows = codeMapFolderRows(graph, blast, folder);
    folderText = codeMapFolder(
      graph,
      blast,
      folder,
      lines: {for (final f in rows) f: ?_lines(p.join(root, graph.files[f]))},
      runs: runs,
      now: now,
    );
  }
  final mostUsed =
      [
        for (var f = 0; f < graph.fileCount; f++)
          if (graph.kindOf(f) == SourceKind.code) f,
      ]..sort((a, b) {
        final c = blast
            .radiusOf(b)
            .withinTwo
            .compareTo(blast.radiusOf(a).withinTwo);
        return c != 0 ? c : a.compareTo(b);
      });
  final file = mostUsed.isEmpty ? null : mostUsed.first;
  final fileText = file == null
      ? null
      : codeMapFile(
          graph,
          blast,
          file,
          lines: _lines(p.join(root, graph.files[file])),
          runs: runs,
          now: now,
        );
  sw.stop();

  Future<Map<String, Object?>> measure(String? text, int cap) async => {
    'chars': text?.length,
    if (tokenize != null && text != null)
      'tokens': await _tokens(tokenize, text),
    'cap': cap,
  };

  final texts = {
    'brief': brief,
    'brief_tool': briefTool,
    'beyond': beyond,
    'folder': ?folderText,
    'file': ?fileText,
  };
  final within =
      brief.length <= CodeMapLimits.brief &&
      briefTool.length <= CodeMapLimits.brief &&
      beyond.length <= CodeMapLimits.beyond &&
      (folderText?.length ?? 0) <= CodeMapLimits.folder &&
      (fileText?.length ?? 0) <= CodeMapLimits.file;
  return {
    'code': areas.fold<int>(0, (n, a) => n + a.files.length),
    'areas': areas.length,
    'form': brief.startsWith('CODE MAP (') ? 'complete' : 'areas',
    'brief': await measure(brief, CodeMapLimits.brief),
    'brief_tool': await measure(briefTool, CodeMapLimits.brief),
    'beyond': await measure(beyond, CodeMapLimits.beyond),
    'folder': {
      'path': folder,
      ...await measure(folderText, CodeMapLimits.folder),
    },
    'file': {
      'path': file == null ? null : graph.files[file],
      ...await measure(fileText, CodeMapLimits.file),
    },
    'brief_ms': _round(briefMs),
    'all_ms': _round(sw.elapsedMicroseconds / 1000),
    'runs': runs?.touchedFiles,
    'ok': within,
    if (show)
      'texts': [
        for (final MapEntry(:key, :value) in texts.entries)
          '--- $key (${value.length})\n$value',
      ].join('\n'),
  };
}
