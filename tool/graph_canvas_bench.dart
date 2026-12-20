// Profile bench of GraphCanvas on the real code graph: frame timings while
// the layout settles, then during scripted zooms and pans.
//
//   flutter run --profile -d linux -t tool/graph_canvas_bench.dart
//   flutter run --profile -d linux -t tool/graph_canvas_bench.dart \
//       --dart-define=GRAPH=/percorso/assoluto/graph.json
//
// The app opens full window on graphify-out/graph.json (relative to the
// directory flutter run is started from), lays the whole graph out with the
// isolate runner and records SchedulerBinding.addTimingsCallback during
// (a) the layout until settled, then [RUNS] times (b) `fade`, 5 s zooming
// on a fixed point between 0.53 and 1.06 × the scale from which labels
// are full (GraphCanvasController.labelFadeEnd: relative to the fit since
// F3 commit 14; 0.45–0.9 at the old absolute threshold), across every
// label fade step, and
// (c) `sweep`, 10 s zooming from fit-to-view to 10× and back twice while
// panning across the graph. It prints ONE JSON line and exits. A ticker
// keeps a frame on every vsync in every phase, so fps measures what the UI
// can sustain, not how often the layout posts. Each run's fade looks at
// another point, so its labels start cold. `fade` and `sweep` report the
// median of the runs (`over_16ms_runs` lists them all) and
// `label_layouts_per_frame`, the text layouts a frame spent on labels
// (GraphScene.labelLayoutBudget caps them). `label_layout_us` is one label
// layout, timed before the app starts; `label_budget_suggested` is
// floor(2 ms / it) within [8, 48]. `fit_us` is the cost of the fit per
// paint while the layout settles (`computed` paints refit, the others take
// the remembered fit), and `fit_small_us` the fit of 14-node maps with
// 20–32-character labels in the 460×342 floating panel, where every
// label has to find a place.
//
// Defines (all optional):
//   LABEL_BUDGET=N       GraphScene.labelLayoutBudget (0 = no cap)
//   LABEL_FADE_STEPS=N   GraphScene.labelFadeSteps (2..5)
//   RUNS=N               fade + sweep repetitions (default 3)
//   MIN_WIDTH=W          wait for a window at least W px wide before the
//                        graph is mounted (time to resize it, e.g. with
//                        `xdotool search --onlyvisible --pid <pid>` and
//                        `windowsize`)
//   HOVER=true           the sweep zooms on the biggest hub, a synthetic
//                        mouse resting on it: its neighbourhood lit after
//                        the dwell (F3 commit 15), the rest dimmed, up to 30
//                        neighbour labels. `hover_lit_frames` says on how
//                        many sweep frames it was lit.
//
// MODE=lod (spec F3 §4.4) benches the code graph instead: the SourceGraph
// of SOURCE (default: the directory flutter run starts from) as the app
// reads it, through CodeGraphView and CodeGraphModel into the
// KeyedGraphCanvas of the code graph screen. Phases: `folders`, the
// Folders level laid out from cold (gate: settled within 300 ms), then
// swept as above; `files`, the Files level laid out and swept (gate: ≥ 55
// fps); `expand`, the Folders level settled, then its 6 largest folders
// opened one a second with codeCarry, as a tap on «Apri la cartella» does
// (gate: no frame over 33 ms), and swept with them open (≥ 55 fps). One
// JSON line, `bench: code_graph_lod`.
//
//   flutter run --profile -d linux -t tool/graph_canvas_bench.dart \
//       --dart-define=MODE=lod [--dart-define=SOURCE=/progetto] \
//       [--dart-define=RINGS=all]
//
// RINGS=all (F4 spec §9, commit 23) marks every unit as written by an
// agent's run, the five tones in turn: every unit has its presence ring,
// and every one that shows its glyph a badge (four tones in five). The
// JSON says `rings: all`.
//
// Then `timelapse` (F4 spec §6.2, §9, commit 31): the Files level played
// as the code graph's 🌱 plays it, from SOURCE's git births (the same `git
// log` as the app, under its timeout) and the runs of MEMORY (default
// SOURCE/.brainiac/knowledge_graph.json, read only; none when missing), a
// step every GraphTimelinePlayback.tickFor: first `growth` (each step's
// view with only the files born by then, cut as the final one, on a
// KeyedGraphCanvas with forceWarm), then a forced `reveal` (the whole view,
// the unborn hidden). Each reports its frames (gate: none over 33 ms) and
// the cost of a step: `step_build_us` (view and model) while it grows,
// `mask_us` in the reveal: the hidden units and, when runs wrote in the
// project, the model the app paints again at each step (without runs the
// app keeps the final model, and so does the bench; F4-PERF-1).
//
// It shares the application id of BrainiacPlus: with the app open, a second
// instance only activates the first. Close BrainiacPlus before running it,
// or start the bench without a session bus
// (DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent GDK_BACKEND=x11).
//
// Every phase splits a frame's total (vsync tick → end of raster) into
// `vsync_ms` (tick → build start), `build_ms`, `queue_ms` (build end →
// raster start) and `raster_ms`, and `late` gives those four for the
// frames over 16 ms: a late frame with a small build and raster lost its
// time before the build started, while the UI thread was elsewhere.
// `refresh_hz` is the monitor the window counts as on: on a workstation
// with a 60 Hz and a 50 Hz screen, move the window onto the 60 one before
// resizing it (`xdotool windowmove <id> 0 0`), or the runs do not compare.
//
// F2 gate (spec 2026-10-10-graph-observability-design.md): layout < 3 s
// with UI > 55 fps meanwhile, pan/zoom ≥ 55 fps on the full graph.
// F3 gate (spec 2026-10-11-graph-f3-obsidian-design.md §8.1):
// label_layouts_per_frame.max ≤ the budget, sweep.over_16ms ≤ 3 (median).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show FramePhase;

import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graph_timeline.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_timeline_strip.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/dashboard/services/code_graph_model.dart';
import 'package:brainiac_plus/features/dashboard/services/file_births.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _graphPath = String.fromEnvironment(
  'GRAPH',
  defaultValue: 'graphify-out/graph.json',
);
const _labelBudget = int.fromEnvironment('LABEL_BUDGET', defaultValue: -1);
const _fadeSteps = int.fromEnvironment('LABEL_FADE_STEPS');
const _runs = int.fromEnvironment('RUNS', defaultValue: 3);
const _minWidth = int.fromEnvironment('MIN_WIDTH');
const _hover = bool.fromEnvironment('HOVER');
const _mode = String.fromEnvironment('MODE');
const _sourcePath = String.fromEnvironment('SOURCE', defaultValue: '.');
const _rings = String.fromEnvironment('RINGS');
const _memoryPath = String.fromEnvironment('MEMORY');

/// [model] with every unit marked, the tones in turn, under RINGS=all;
/// as it is otherwise.
GraphViewModel _withRings(GraphViewModel model) {
  if (_rings != 'all') return model;
  final tones = RunTone.values.length;
  return model.withMarks(
    Uint8List.fromList([
      for (var u = 0; u < model.nodeCount; u++) 1 + u % tones,
    ]),
  );
}

/// The synthetic mouse of HOVER.
const _mouseDevice = 77;

/// Length of the zoom across the fade steps.
const _fade = Duration(seconds: 5);

/// Length of the pan + zoom sweep.
const _sweep = Duration(seconds: 10);

/// Idle pause after each phase, with no frames: the engine reports timings
/// in batches (about once a second in profile), and this lets the last
/// batch of a phase arrive before the next phase starts.
const _flush = Duration(milliseconds: 1500);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_labelBudget >= 0) GraphScene.labelLayoutBudget = _labelBudget;
  if (_fadeSteps > 0) GraphScene.labelFadeSteps = _fadeSteps;
  if (_mode == 'lod') return _lodMain();
  final file = File(_graphPath);
  if (!file.existsSync()) {
    stderr.writeln(
      'graph_canvas_bench: nessun grafo in ${file.absolute.path} '
      '(graphify . lo crea, o --dart-define=GRAPH=/percorso/graph.json)',
    );
    exit(2);
  }
  final watch = Stopwatch()..start();
  final graph = GraphifyGraph.parse(await file.readAsString());
  final parseMs = watch.elapsedMilliseconds;
  watch
    ..reset()
    ..start();
  final data = canvasDataOf(graph);
  final dataMs = watch.elapsedMilliseconds;
  final layoutUs = _timeLabelLayout(data);
  final fitSmall = _timeSmallFit();
  runApp(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: _Bench(
          data: data,
          path: file.absolute.path,
          parseMs: parseMs,
          dataMs: dataMs,
          labelLayoutUs: layoutUs,
          fitSmallUs: fitSmall,
        ),
      ),
    ),
  );
}

/// The fit of 20 small maps (14 nodes, labels of 20–32 characters, laid
/// out by the real force layout) in the 460×342 floating panel, each
/// computed 10 times: avg and max µs.
Map<String, num> _timeSmallFit() {
  final micros = <int>[];
  for (var seed = 0; seed < 20; seed++) {
    final rnd = math.Random(seed);
    final labels = [
      for (var i = 0; i < 14; i++)
        '${'graph_canvas_scene_layout_runner_'.substring(0, 15 + rnd.nextInt(13))}.dart',
    ];
    final s = <int>[for (var i = 1; i < 14; i++) rnd.nextInt(i)];
    final t = <int>[for (var i = 1; i < 14; i++) i];
    final data = GraphCanvasData(
      labels: labels,
      styles: Uint8List(14),
      palette: GraphNodeStyle.palette,
      edgeSources: Int32List.fromList(s),
      edgeTargets: Int32List.fromList(t),
    );
    final layout = ForceLayout(14, data.edgeSources, data.edgeTargets)
      ..tickFor(maxTicks: 1000);
    final scene = GraphScene(
      data: data,
      positions: Float32List.fromList(layout.positions),
    );
    for (var k = 0; k < 11; k++) {
      scene
        ..markPositionsMoved()
        ..fitTo(const Size(460, 342));
      // Il primo impagina le etichette: non conta.
      if (k > 0) micros.add(scene.lastFitMicros);
    }
    scene.dispose();
  }
  micros.sort();
  return {
    'avg': _round(micros.reduce((a, b) => a + b) / micros.length),
    'max': micros.last,
  };
}

num _round(num v) => (v * 100).round() / 100;

/// One label text layout, in µs: the hub labels the canvas draws first,
/// laid out as GraphScene lays them out, after a warm-up.
double _timeLabelLayout(GraphCanvasData data) {
  final order = data.byRank;
  final count = math.min(order.length, 2000);
  final texts = [for (var k = 0; k < count; k++) data.labels[order[k]]];
  void layout(int from, int to) {
    for (var k = from; k < to; k++) {
      GraphScene.labelPainter(texts[k], alpha: 0.88).dispose();
    }
  }

  final warm = math.min(200, count);
  layout(0, warm);
  final watch = Stopwatch()..start();
  layout(warm, count);
  final timed = count - warm;
  return timed > 0 ? watch.elapsedMicroseconds / timed : 0;
}

/// The graphify graph as canvas data, nodes in sorted-id order (the
/// order a view uses, so the seed is the same picture every run).
GraphCanvasData canvasDataOf(GraphifyGraph g) {
  final n = g.nodeCount;
  final order = List<int>.generate(n, (i) => i)
    ..sort((a, b) => g.idOf(a).compareTo(g.idOf(b)));
  final rank = Int32List(n);
  for (var k = 0; k < n; k++) {
    rank[order[k]] = k;
  }
  final labels = List<String>.filled(n, '');
  final styles = Uint8List(n);
  for (var k = 0; k < n; k++) {
    final i = order[k];
    labels[k] = g.labelOf(i);
    styles[k] = switch (g.fileTypeOf(i)) {
      'code' => NodeType.file.index,
      'document' => NodeType.note.index,
      _ => NodeType.config.index,
    };
  }
  final m = g.edgeCount;
  final sources = Int32List(m);
  final targets = Int32List(m);
  for (var e = 0; e < m; e++) {
    sources[e] = rank[g.edgeSource(e)];
    targets[e] = rank[g.edgeTarget(e)];
  }
  return GraphCanvasData(
    labels: labels,
    styles: styles,
    palette: GraphNodeStyle.palette,
    edgeSources: sources,
    edgeTargets: targets,
  );
}

class _Bench extends StatefulWidget {
  const _Bench({
    required this.data,
    required this.path,
    required this.parseMs,
    required this.dataMs,
    required this.labelLayoutUs,
    required this.fitSmallUs,
  });

  final GraphCanvasData data;
  final String path;
  final int parseMs;
  final int dataMs;
  final double labelLayoutUs;
  final Map<String, num> fitSmallUs;

  @override
  State<_Bench> createState() => _BenchState();
}

enum _Phase { waiting, layout, fade, sweep, done }

/// What one timed phase recorded.
class _Run {
  _Run(this.phase, this.seconds);
  final _Phase phase;
  final double seconds;
  List<FrameTiming> timings = const [];

  /// Per frame, from the frame before: label text layouts, labels drawn.
  final layouts = <int>[];
  final labels = <int>[];
}

class _BenchState extends State<_Bench> with SingleTickerProviderStateMixin {
  final _controller = GraphCanvasController();
  late final Ticker _ticker = createTicker(_onTick);
  final _status = ValueNotifier<String>('layout…');
  final _timings = <FrameTiming>[];
  final _layoutWatch = Stopwatch();
  final _runsDone = <_Run>[];
  _Phase _phase = _Phase.waiting;
  _Run? _current;
  int _run = 0;
  int _layoutMs = -1;
  int _layoutFrames = 0;
  List<FrameTiming> _layoutTimings = const [];
  double _fitScale = 1;
  double _fadeEnd = GraphScene.labelFadeEnd;
  Offset _fitOffset = Offset.zero;
  Size _view = Size.zero;
  int _lastStatus = 0;

  /// HOVER: sweep frames with the hub's neighbourhood lit, all of them.
  int _hoverLit = 0;
  int _hoverFrames = 0;
  bool _mouseAdded = false;

  /// While the layout settles: µs of each fit computed, and paints seen.
  final _fitMicros = <int>[];
  int _layoutTicks = 0;
  int _fitsSeen = 0;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _controller.settled.addListener(_onSettled);
  }

  void _onTimings(List<FrameTiming> timings) => _timings.addAll(timings);

  /// The canvas is on screen: the layout starts now.
  void _startLayout() {
    _phase = _Phase.layout;
    _timings.clear();
    _layoutWatch.start();
    _ticker.start();
  }

  void _onSettled() {
    if (!_controller.settled.value || _layoutMs >= 0) return;
    _layoutMs = _layoutWatch.elapsedMilliseconds;
    _ticker.stop();
    _status.value = 'layout $_layoutMs ms · pausa';
    Future<void>.delayed(_flush, () {
      if (!mounted) return;
      _layoutTimings = List.of(_timings);
      _fitScale = _controller.scale;
      _fadeEnd = _controller.labelFadeEnd;
      _fitOffset = _controller.offset;
      _view = MediaQuery.sizeOf(context);
      _next(_Phase.fade);
    });
  }

  /// Files the timings of the phase that just ended and starts [phase].
  void _next(_Phase phase) {
    final ended = _current;
    if (ended != null) {
      ended.timings = List.of(_timings);
      _runsDone.add(ended);
    }
    _timings.clear();
    if (phase == _Phase.done) {
      _finish();
      return;
    }
    _phase = phase;
    _current = _Run(
      phase,
      (phase == _Phase.fade ? _fade : _sweep).inMicroseconds / 1e6,
    );
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final ms = elapsed.inMilliseconds;
    if (ms - _lastStatus >= 250 || ms < _lastStatus) {
      _lastStatus = ms;
      _status.value = switch (_phase) {
        _Phase.fade || _Phase.sweep =>
          '${_phase.name} ${_run + 1}/$_runs '
              '${(ms / 1000).toStringAsFixed(1)} s',
        _ => 'layout ${_layoutWatch.elapsedMilliseconds} ms',
      };
    }
    if (_phase == _Phase.layout) {
      // Il fit del frame precedente: ricalcolato o preso dalla memoria.
      _layoutTicks++;
      final fits = _controller.fitComputations;
      if (fits != _fitsSeen) {
        _fitsSeen = fits;
        _fitMicros.add(_controller.lastFitMicros);
      }
    }
    final run = _current;
    if (run == null || (_phase != _Phase.fade && _phase != _Phase.sweep)) {
      return;
    }
    final length = _phase == _Phase.fade ? _fade : _sweep;
    if (elapsed >= length) {
      _ticker.stop();
      final after = _phase == _Phase.fade
          ? _Phase.sweep
          : (++_run < _runs ? _Phase.fade : _Phase.done);
      _status.value = '${_phase.name} fatto · pausa';
      Future<void>.delayed(_flush, () => _next(after));
      return;
    }
    // Ciò che ha fatto il frame precedente.
    run.layouts.add(_controller.lastLabelLayouts);
    run.labels.add(_controller.lastLabelCount);
    final u = elapsed.inMicroseconds / length.inMicroseconds;
    final w = _view.width;
    final h = _view.height;
    final centre = Offset(
      (w / 2 - _fitOffset.dx) / _fitScale,
      (h / 2 - _fitOffset.dy) / _fitScale,
    );
    final double scale;
    final Offset focus;
    if (_phase == _Phase.fade) {
      // Attraverso la dissolvenza e ritorno, due volte, su un punto fermo:
      // ogni giro guarda un punto diverso, così le sue etichette partono
      // fredde. Con la soglia di prima, da 0.45 a 0.9.
      final k = _fadeEnd / GraphScene.labelFadeEnd;
      scale = k * (0.45 + 0.45 * (0.5 - 0.5 * math.cos(2 * math.pi * 2 * u)));
      focus = centre + Offset((_run - 1) * 0.25 * w / _fitScale, 0);
    } else if (_hover) {
      // Da tutta vista a 10× e ritorno, due volte, sull'hub più grande: il
      // mouse resta su di lui, il suo vicinato acceso.
      scale = _fitScale * (1 + 9 * (0.5 - 0.5 * math.cos(2 * math.pi * 2 * u)));
      focus = _hubWorld();
    } else {
      // Da tutta vista a 10× e ritorno, due volte; intanto il punto
      // inquadrato percorre una Lissajous sull'80% del grafo.
      scale = _fitScale * (1 + 9 * (0.5 - 0.5 * math.cos(2 * math.pi * 2 * u)));
      focus =
          centre +
          Offset(
            0.4 * w / _fitScale * math.sin(2 * math.pi * 1.5 * u),
            0.4 * h / _fitScale * math.sin(2 * math.pi * u + math.pi / 3),
          );
    }
    _controller.jumpTo(
      scale: scale,
      offset: Offset(w / 2 - focus.dx * scale, h / 2 - focus.dy * scale),
    );
    if (_hover && _phase == _Phase.sweep) {
      _hoverFrames++;
      if (_controller.hoverFocus >= 0) _hoverLit++;
      _restMouse(Offset(w / 2, h / 2));
    }
  }

  /// Where the biggest hub is in the world.
  Offset _hubWorld() {
    final hub = widget.data.byRank.first;
    final at = _controller.screenOf(hub)!;
    return Offset(
      (at.dx - _controller.offset.dx) / _controller.scale,
      (at.dy - _controller.offset.dy) / _controller.scale,
    );
  }

  /// A mouse resting at [at] (the canvas fills the window): the canvas
  /// sees a hover there, as from a real pointer.
  void _restMouse(Offset at) {
    final binding = GestureBinding.instance;
    if (!_mouseAdded) {
      _mouseAdded = true;
      binding.handlePointerEvent(
        PointerAddedEvent(
          kind: PointerDeviceKind.mouse,
          device: _mouseDevice,
          position: at,
        ),
      );
    }
    binding.handlePointerEvent(
      PointerHoverEvent(
        kind: PointerDeviceKind.mouse,
        device: _mouseDevice,
        position: at,
      ),
    );
  }

  void _finish() {
    _phase = _Phase.done;
    final view = View.of(context);
    final fades = [
      for (final r in _runsDone)
        if (r.phase == _Phase.fade) r,
    ];
    final sweeps = [
      for (final r in _runsDone)
        if (r.phase == _Phase.sweep) r,
    ];
    final result = <String, Object?>{
      'bench': 'graph_canvas',
      'graph': widget.path,
      'nodes': widget.data.nodeCount,
      'edges': widget.data.edgeCount,
      'parse_ms': widget.parseMs,
      'data_ms': widget.dataMs,
      'viewport': {
        'w': _view.width.round(),
        'h': _view.height.round(),
        'dpr': view.devicePixelRatio,
      },
      'refresh_hz': view.display.refreshRate,
      'label_budget': GraphScene.labelLayoutBudget,
      'label_fade_steps': GraphScene.labelFadeSteps,
      'fit_scale': _round(_fitScale),
      'label_fade_end': _round(_fadeEnd),
      'label_layout_us': _round(widget.labelLayoutUs),
      'label_budget_suggested': widget.labelLayoutUs > 0
          ? (2000 / widget.labelLayoutUs).floor().clamp(8, 48)
          : null,
      'fit_us': {
        'computed': _fitMicros.length,
        'paints': _layoutTicks,
        ..._counts(_fitMicros),
      },
      'fit_small_us': widget.fitSmallUs,
      'runs': _runs,
      'hover': _hover,
      if (_hover) 'hover_lit_frames': '$_hoverLit/$_hoverFrames',
      if (_hover) 'hover_masks': _controller.hoverMasks,
      'layout_ms': _layoutMs,
      'layout_frames_received': _layoutFrames,
      'layout': _timed(_layoutTimings, _layoutMs / 1000),
      'fade': _summary(fades),
      'sweep': _summary(sweeps),
      'label_layouts_per_frame': _counts([
        for (final r in _runsDone) ...r.layouts,
      ]),
      'labels_per_frame': _counts([for (final r in sweeps) ...r.labels]),
    };
    stdout.writeln(jsonEncode(result));
    exit(0);
  }

  /// The runs of one phase: medians of the frame figures, every run's
  /// over_16ms, and the label layouts of all their frames.
  static Map<String, Object?> _summary(List<_Run> runs) {
    final phases = [for (final r in runs) _timed(r.timings, r.seconds)];
    num median(num Function(Map<String, Object> p) f) {
      final v = [for (final p in phases) f(p)]..sort();
      if (v.isEmpty) return 0;
      final m = v.length ~/ 2;
      return v.length.isOdd ? v[m] : _round((v[m - 1] + v[m]) / 2);
    }

    num stat(Map<String, Object> p, String key, String which) =>
        (p[key]! as Map<String, num>)[which]!;
    return {
      'frames': median((p) => p['frames']! as num),
      'fps': median((p) => p['fps']! as num),
      'over_16ms': median((p) => p['over_16ms']! as num),
      'over_16ms_runs': [for (final p in phases) p['over_16ms']],
      'build_ms_p99': median((p) => stat(p, 'build_ms', 'p99')),
      'raster_ms_p99': median((p) => stat(p, 'raster_ms', 'p99')),
      'vsync_ms_p99': median((p) => stat(p, 'vsync_ms', 'p99')),
      'vsync_ms_max': median((p) => stat(p, 'vsync_ms', 'max')),
      'total_ms_p99': median((p) => stat(p, 'total_ms', 'p99')),
      'total_ms_max': median((p) => stat(p, 'total_ms', 'max')),
      'label_layouts_per_frame': _counts([for (final r in runs) ...r.layouts]),
    };
  }

  static Map<String, num> _counts(List<int> values) {
    final sorted = [...values]..sort();
    return {
      'avg': _round(
        sorted.isEmpty ? 0 : sorted.reduce((a, b) => a + b) / sorted.length,
      ),
      'p99': _pct(sorted, 0.99),
      'max': sorted.isEmpty ? 0 : sorted.last,
    };
  }

  /// Frame figures of a phase. A frame's total runs from its vsync tick to
  /// the end of its raster: `vsync_ms` (tick → build start, the UI thread
  /// busy or asleep elsewhere), `build_ms`, `queue_ms` (build end → raster
  /// start) and `raster_ms`. `late` splits the first [_lateKept] frames
  /// over 16 ms into those four, in that order.
  static Map<String, Object> _timed(List<FrameTiming> t, double seconds) {
    double ms(Duration d) => d.inMicroseconds / 1000;
    double queued(FrameTiming f) =>
        (f.timestampInMicroseconds(FramePhase.rasterStart) -
            f.timestampInMicroseconds(FramePhase.buildFinish)) /
        1000;
    bool isLate(FrameTiming f) => ms(f.totalSpan) > 1000 / 60;
    final build = [for (final f in t) ms(f.buildDuration)]..sort();
    final raster = [for (final f in t) ms(f.rasterDuration)]..sort();
    final total = [for (final f in t) ms(f.totalSpan)]..sort();
    final vsync = [for (final f in t) ms(f.vsyncOverhead)]..sort();
    final queue = [for (final f in t) queued(f)]..sort();
    return {
      'frames': t.length,
      'fps': _round(seconds > 0 ? t.length / seconds : 0),
      'build_ms': _stats(build),
      'raster_ms': _stats(raster),
      'total_ms': _stats(total),
      'vsync_ms': _stats(vsync),
      'queue_ms': _stats(queue),
      'over_16ms': t.where(isLate).length,
      'late': [
        for (final f in t.where(isLate).take(_lateKept))
          [
            _round(ms(f.vsyncOverhead)),
            _round(ms(f.buildDuration)),
            _round(queued(f)),
            _round(ms(f.rasterDuration)),
          ],
      ],
    };
  }

  /// Late frames [_timed] splits, at most.
  static const _lateKept = 40;

  static Map<String, num> _stats(List<double> sorted) => {
    'avg': _round(
      sorted.isEmpty ? 0 : sorted.reduce((a, b) => a + b) / sorted.length,
    ),
    'p90': _pct(sorted, 0.9),
    'p99': _pct(sorted, 0.99),
    'max': _round(sorted.isEmpty ? 0 : sorted.last),
  };

  static num _pct(List<num> sorted, double q) =>
      sorted.isEmpty ? 0 : _round(sorted[((sorted.length - 1) * q).round()]);

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _ticker.dispose();
    _controller.dispose();
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final ready = width >= _minWidth;
    if (ready && _phase == _Phase.waiting) {
      _phase = _Phase.layout;
      WidgetsBinding.instance.addPostFrameCallback((_) => _startLayout());
    }
    if (!ready && _phase == _Phase.waiting) {
      _status.value =
          'attendo una finestra larga $_minWidth px '
          '(ora ${width.round()})';
    }
    return Scaffold(
      backgroundColor: HudTheme.background,
      body: Stack(
        children: [
          if (_phase != _Phase.waiting)
            Positioned.fill(
              child: GraphCanvas(
                data: widget.data,
                controller: _controller,
                onPositions: (_) => _layoutFrames++,
              ),
            ),
          Positioned(
            left: 12,
            top: 12,
            child: ValueListenableBuilder<String>(
              valueListenable: _status,
              builder: (context, status, _) => Text(
                'graph_canvas_bench · ${widget.data.nodeCount} nodi · $status',
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------- MODE=lod

/// Reads [_sourcePath] as the app does and benches its code graph.
Future<void> _lodMain() async {
  final root = Directory(_sourcePath).absolute.path;
  final watch = Stopwatch()..start();
  final source = scanSourceGraphSync(root);
  final scanMs = watch.elapsedMilliseconds;
  const folders = CodeViewState();
  final base = CodeGraphView.build(source, folders);
  final largest =
      [
        for (var u = 0; u < base.unitCount; u++)
          if (base.kindOf(u) == CodeUnitKind.folder) u,
      ]..sort((a, b) {
        final d = base.cardinalityOf(b) - base.cardinalityOf(a);
        return d != 0 ? d : a - b;
      });
  final open = [for (final u in largest.take(6)) base.pathOf(u)];
  final openings = [
    for (var k = 1; k <= open.length; k++)
      CodeGraphView.build(
        source,
        folders.copyWith(openFolders: open.sublist(0, k)),
      ),
  ];
  final files = CodeGraphView.build(
    source,
    const CodeViewState(level: CodeLevel.files),
  );
  runApp(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: _LodBench(
          root: root,
          scanMs: scanMs,
          folders: base,
          files: files,
          openings: openings,
          opened: open,
          timelapse: _timelapseOf(root, source, files),
        ),
      ),
    ),
  );
}

/// What the `timelapse` phase plays: the Files level's timeline from git
/// and the memory's runs.
class _Timelapse {
  _Timelapse({
    required this.source,
    required this.files,
    required this.timeline,
    required this.touches,
    required this.births,
    required this.gitMs,
  }) : fileKeys = [for (final f in source.files) 'file:$f'];

  final SourceGraph source;
  final CodeGraphView files;
  final GraphTimeline timeline;
  final List<RunTouch> touches;
  final int births;
  final int gitMs;
  final List<String> fileKeys;

  /// The runs on the files, as they had ended by [step].
  ProjectRunOverlay? runsAt(int step) => touches.isEmpty
      ? null
      : ProjectRunOverlay.build(
          source,
          touches,
          until: timeline.stepTimes[step],
        );
}

/// The births of [root]'s files from git, as the app reads them, and the
/// runs of the memory on them; the timeline of the [files] view.
_Timelapse _timelapseOf(String root, SourceGraph source, CodeGraphView files) {
  final watch = Stopwatch()..start();
  final head = Process.runSync('git', ['-C', root, 'rev-parse', 'HEAD']);
  final log = head.exitCode != 0
      ? null
      : Process.runSync('git', fileBirthsArgs(root));
  final births = log == null
      ? null
      : parseFileBirths(
          fileBirthsOutput(log.stdout as String, log.exitCode),
          headSha: (head.stdout as String).trim(),
        );
  final gitMs = watch.elapsedMilliseconds;
  final memory = File(
    _memoryPath.isEmpty ? '$root/.brainiac/knowledge_graph.json' : _memoryPath,
  );
  var touches = const <RunTouch>[];
  if (memory.existsSync()) {
    final graph = KnowledgeGraph.fromJson(
      jsonDecode(memory.readAsStringSync()) as Map<String, dynamic>,
    );
    touches = RunTouches.of(graph).within(root);
  }
  final hidden = Uint8List(source.fileCount);
  for (var f = 0; f < source.fileCount; f++) {
    if (files.unitOfFile(f) < 0) hidden[f] = 1;
  }
  return _Timelapse(
    source: source,
    files: files,
    timeline: codeTimeline(source, births, touches, excludedFiles: hidden),
    touches: touches,
    births: births?.bornAt.length ?? 0,
    gitMs: gitMs,
  );
}

class _LodBench extends StatefulWidget {
  const _LodBench({
    required this.root,
    required this.scanMs,
    required this.folders,
    required this.files,
    required this.openings,
    required this.opened,
    required this.timelapse,
  });

  final String root;
  final int scanMs;
  final CodeGraphView folders;
  final CodeGraphView files;
  final _Timelapse timelapse;

  /// The Folders level with the first 1, 2, … 6 of [opened] open.
  final List<CodeGraphView> openings;
  final List<String> opened;

  @override
  State<_LodBench> createState() => _LodBenchState();
}

/// A step of the LOD bench: what the canvas shows and what is measured.
enum _LodStep {
  waiting,
  foldersSettle,
  foldersSweep,
  filesSettle,
  filesSweep,
  expandReady,
  expand,
  expandedSweep,
  timelapseReady,
  growth,
  reveal,
  done,
}

class _LodBenchState extends State<_LodBench>
    with SingleTickerProviderStateMixin {
  final _controller = KeyedGraphController();
  late final Ticker _ticker = createTicker(_onTick);
  final _timings = <FrameTiming>[];
  final _status = ValueNotifier<String>('…');
  final _settleWatch = Stopwatch();
  final _results = <String, Object?>{};
  _LodStep _step = _LodStep.waiting;

  /// What the canvas shows, and its key: a new key lays out from cold.
  late CodeGraphView _view = widget.folders;
  GraphCarry? _carry;
  String _canvasKey = 'folders';
  late GraphViewModel _model = _withRings(CodeGraphModel.of(_view).model);

  /// The time-lapse: the canvas restarts warm while it grows, and hides
  /// the unborn in the reveal.
  bool _forceWarm = false;
  Uint8List? _hidden;
  int _timelapseStep = -1;
  final _stepMicros = <int>[];

  /// The first tick of the timed phase (the ticker restarts at zero).
  Duration? _phaseStart;
  Duration _lastTick = Duration.zero;
  int _opened = 0;
  double _fitScale = 1;
  Offset _fitOffset = Offset.zero;
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_timings.addAll);
    _controller.settled.addListener(_onSettled);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _controller.dispose();
    _status.dispose();
    super.dispose();
  }

  void _show(CodeGraphView view, {required String key, GraphCarry? carry}) {
    // Un canvas nuovo non dice «non assestato» da sé: il controller lo
    // direbbe ancora del canvas di prima.
    if (key != _canvasKey) _controller.settled.value = false;
    setState(() {
      _view = view;
      _model = _withRings(CodeGraphModel.of(view).model);
      _canvasKey = key;
      _carry = carry;
    });
  }

  /// Starts timing a layout from cold on [view].
  void _settle(_LodStep step, CodeGraphView view, String key) {
    _step = step;
    _timings.clear();
    _settleWatch
      ..reset()
      ..start();
    _show(view, key: key);
    if (!_ticker.isActive) _ticker.start();
  }

  void _onSettled() {
    if (!_controller.settled.value) return;
    switch (_step) {
      case _LodStep.foldersSettle:
      case _LodStep.filesSettle:
        final ms = _settleWatch.elapsedMilliseconds;
        final name = _step == _LodStep.foldersSettle ? 'folders' : 'files';
        _pause(() {
          _results[name] = {
            'units': _view.unitCount,
            'edges': _view.edgeCount,
            'settle_ms': ms,
            'settle': _BenchState._timed(List.of(_timings), ms / 1000),
          };
          _sweepNext(
            _step == _LodStep.foldersSettle
                ? _LodStep.foldersSweep
                : _LodStep.filesSweep,
          );
        });
      case _LodStep.expandReady:
        _pause(() {
          _step = _LodStep.expand;
          _timings.clear();
          _opened = 0;
          _phaseStart = null;
          _ticker.start();
          _openNext();
        });
      case _LodStep.timelapseReady:
        _pause(() => _play(_LodStep.growth));
      case _LodStep.expand:
        if (_opened < widget.openings.length) return;
        final seconds =
            (_lastTick - (_phaseStart ?? Duration.zero)).inMicroseconds / 1e6;
        final timed = _BenchState._timed(List.of(_timings), seconds);
        final over33 = [
          for (final t in _timings)
            if (t.totalSpan.inMicroseconds > 33000) t,
        ].length;
        _pause(() {
          _results['expand'] = {
            'opened': widget.opened,
            'units': _view.unitCount,
            'over_33ms': over33,
            ...timed,
          };
          _sweepNext(_LodStep.expandedSweep);
        });
      default:
        break;
    }
  }

  /// Stops the ticker and runs [then] after [_flush], so the last timings
  /// of a phase arrive before the next one starts.
  void _pause(VoidCallback then) {
    _ticker.stop();
    _status.value = '${_step.name} fatto · pausa';
    Future<void>.delayed(_flush, () {
      if (mounted) then();
    });
  }

  void _sweepNext(_LodStep step) {
    _step = step;
    _fitScale = _controller.scale;
    _fitOffset = _controller.offset;
    _size = MediaQuery.sizeOf(context);
    _timings.clear();
    _phaseStart = null;
    _ticker.start();
  }

  /// Opens the next of the six folders, carrying the layout as the screen
  /// does; the next one a second later.
  void _openNext() {
    final from = _view;
    final to = widget.openings[_opened++];
    _show(to, key: _canvasKey, carry: codeCarry(from, to));
    _status.value = 'expand $_opened/${widget.openings.length}';
  }

  /// Writes the status line at most every 250 ms, as the F2 bench does: a
  /// text that changes every frame is a semantics update every frame too.
  void _say(Duration elapsed, String Function() status) {
    final ms = elapsed.inMilliseconds;
    if (ms - _lastStatus < 250 && ms >= _lastStatus) return;
    _lastStatus = ms;
    _status.value = status();
  }

  int _lastStatus = 0;

  void _onTick(Duration elapsed) {
    _lastTick = elapsed;
    switch (_step) {
      case _LodStep.foldersSweep:
      case _LodStep.filesSweep:
      case _LodStep.expandedSweep:
        _sweepTick(elapsed);
      case _LodStep.expand:
        final since = elapsed - (_phaseStart ??= elapsed);
        if (_opened < widget.openings.length &&
            since >= Duration(seconds: _opened)) {
          _openNext();
        }
      case _LodStep.growth:
      case _LodStep.reveal:
        _timelapseTick(elapsed);
      default:
        _say(
          elapsed,
          () => '${_step.name} ${_settleWatch.elapsedMilliseconds} ms',
        );
    }
  }

  void _sweepTick(Duration elapsed) {
    final t = elapsed - (_phaseStart ??= elapsed);
    if (t >= _sweep) {
      final timed = _BenchState._timed(
        List.of(_timings),
        t.inMicroseconds / 1e6,
      );
      final step = _step;
      _pause(() {
        final name = switch (step) {
          _LodStep.foldersSweep => 'folders',
          _LodStep.filesSweep => 'files',
          _ => 'expand',
        };
        (_results[name]! as Map<String, Object?>)['sweep'] = timed;
        switch (step) {
          case _LodStep.foldersSweep:
            _settle(_LodStep.filesSettle, widget.files, 'files');
          case _LodStep.filesSweep:
            _step = _LodStep.expandReady;
            _show(widget.folders, key: 'expand');
            _ticker.start();
          default:
            if (widget.timelapse.timeline.stepCount == 0) {
              _finish();
            } else {
              _step = _LodStep.timelapseReady;
              _show(widget.files, key: 'timelapse');
              _ticker.start();
            }
        }
      });
      return;
    }
    _say(
      elapsed,
      () => '${_step.name} ${(t.inMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    // Da tutta vista a 10× e ritorno, due volte, su una Lissajous sull'80%
    // della mappa: lo sweep della F2.
    final u = t.inMicroseconds / _sweep.inMicroseconds;
    final w = _size.width;
    final h = _size.height;
    final centre = Offset(
      (w / 2 - _fitOffset.dx) / _fitScale,
      (h / 2 - _fitOffset.dy) / _fitScale,
    );
    final scale =
        _fitScale * (1 + 9 * (0.5 - 0.5 * math.cos(2 * math.pi * 2 * u)));
    final focus =
        centre +
        Offset(
          0.4 * w / _fitScale * math.sin(2 * math.pi * 1.5 * u),
          0.4 * h / _fitScale * math.sin(2 * math.pi * u + math.pi / 3),
        );
    _controller.jumpTo(
      scale: scale,
      offset: Offset(w / 2 - focus.dx * scale, h / 2 - focus.dy * scale),
    );
  }

  /// Starts timing the time-lapse's [phase] from its first step.
  void _play(_LodStep phase) {
    _step = phase;
    _timings.clear();
    _stepMicros.clear();
    _timelapseStep = -1;
    _phaseStart = null;
    _forceWarm = phase == _LodStep.growth;
    _ticker.start();
  }

  /// Shows the step the clock is at, as the code graph's playback would:
  /// one every GraphTimelinePlayback.tickFor, the last for one tick.
  void _timelapseTick(Duration elapsed) {
    final t = widget.timelapse;
    final steps = t.timeline.stepCount;
    final since = elapsed - (_phaseStart ??= elapsed);
    final tick = GraphTimelinePlayback.tickFor(steps);
    final step = since.inMicroseconds ~/ tick.inMicroseconds;
    if (step >= steps + 1) {
      final phase = _step;
      final over33 = [
        for (final f in _timings)
          if (f.totalSpan.inMicroseconds > 33000) f,
      ].length;
      final micros = [..._stepMicros]..sort();
      final timed = _BenchState._timed(
        List.of(_timings),
        since.inMicroseconds / 1e6,
      );
      _pause(() {
        final name = phase == _LodStep.growth ? 'growth' : 'reveal';
        final timelapse =
            (_results['timelapse'] ??= <String, Object?>{
                  'units': t.files.unitCount,
                  'births': t.births,
                  'git_ms': t.gitMs,
                  'touches': t.touches.length,
                  'steps': steps,
                  'born_moments': t.timeline.bornMoments,
                  'touch_moments': t.timeline.touchMoments,
                  'tick_ms': tick.inMilliseconds,
                })
                as Map<String, Object?>;
        timelapse[name] = {
          'over_33ms': over33,
          name == 'growth' ? 'step_build_us' : 'mask_us': {
            'p50': micros.isEmpty ? 0 : micros[micros.length ~/ 2],
            'p90': micros.isEmpty ? 0 : micros[(micros.length * 9) ~/ 10],
            'max': micros.isEmpty ? 0 : micros.last,
          },
          ...timed,
        };
        if (phase == _LodStep.growth) {
          // La rivelazione forzata, sulla stessa vista intera, ferma.
          _forceWarm = false;
          setState(() {
            _model = CodeGraphModel.of(t.files).model;
            _view = t.files;
          });
          _play(_LodStep.reveal);
        } else {
          setState(() => _hidden = null);
          _finish();
        }
      });
      return;
    }
    final at = math.min(step, steps - 1);
    if (at == _timelapseStep) return;
    _timelapseStep = at;
    _say(elapsed, () => '${_step.name} ${at + 1}/$steps');
    final watch = Stopwatch()..start();
    final unborn = t.timeline.unbornMask(t.fileKeys, at);
    if (_step == _LodStep.growth) {
      var hides = false;
      for (var f = 0; f < unborn.length && !hides; f++) {
        hides = unborn[f] != 0 && t.files.unitOfFile(f) >= 0;
      }
      final view = hides
          ? CodeGraphView.build(
              t.source,
              const CodeViewState(level: CodeLevel.files),
              excludedFiles: unborn,
              countsExcludedFiles: Uint8List(t.source.fileCount),
              folderDepth: t.files.folderDepth,
            )
          : t.files;
      final model = CodeGraphModel.of(
        view,
        runs: t.runsAt(at),
        marks: true,
      ).model;
      _stepMicros.add(watch.elapsedMicroseconds);
      setState(() {
        _view = view;
        _model = model;
      });
    } else {
      final hidden = unbornUnitsOf(t.files, unborn);
      // Come l'app (F4-PERF-1): senza esecuzioni sui file il passo è la
      // sola maschera e il modello resta il finale; con esecuzioni il
      // modello si rifà, e il suo costo sta nel passo misurato.
      final model = t.touches.isEmpty
          ? _model
          : CodeGraphModel.of(t.files, runs: t.runsAt(at), marks: true).model;
      _stepMicros.add(watch.elapsedMicroseconds);
      setState(() {
        _hidden = hidden;
        _model = model;
      });
    }
  }

  void _finish() {
    _step = _LodStep.done;
    final view = View.of(context);
    num at(String phase, String a, String b) =>
        ((_results[phase]! as Map)[a] as Map)[b] as num;
    final folders = _results['folders']! as Map;
    final expand = _results['expand']! as Map;
    final timelapse = _results['timelapse'] as Map?;
    final gates = {
      'folders_settle_ms_le_300': (folders['settle_ms'] as num) <= 300,
      'files_sweep_fps_ge_55': at('files', 'sweep', 'fps') >= 55,
      'expand_no_frame_over_33ms': expand['over_33ms'] == 0,
      'expanded_sweep_fps_ge_55': at('expand', 'sweep', 'fps') >= 55,
      if (timelapse != null) ...{
        'timelapse_growth_no_frame_over_33ms':
            (timelapse['growth'] as Map)['over_33ms'] == 0,
        'timelapse_reveal_no_frame_over_33ms':
            (timelapse['reveal'] as Map)['over_33ms'] == 0,
      },
    };
    stdout.writeln(
      jsonEncode({
        'bench': 'code_graph_lod',
        'source': widget.root,
        'rings': _rings.isEmpty ? 'none' : _rings,
        'scan_ms': widget.scanMs,
        'viewport': {
          'w': _size.width.round(),
          'h': _size.height.round(),
          'dpr': view.devicePixelRatio,
        },
        'refresh_hz': view.display.refreshRate,
        ..._results,
        'gates': gates,
        'ok': gates.values.every((g) => g),
      }),
    );
    exit(0);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (_step == _LodStep.waiting && width >= _minWidth) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _settle(_LodStep.foldersSettle, widget.folders, 'folders'),
      );
      _step = _LodStep.foldersSettle;
    }
    return Scaffold(
      backgroundColor: HudTheme.background,
      body: Stack(
        children: [
          if (_step != _LodStep.waiting)
            Positioned.fill(
              child: KeyedGraphCanvas(
                key: ValueKey(_canvasKey),
                model: _model,
                carry: _carry,
                controller: _controller,
                forceWarm: _forceWarm,
                hidden: _hidden,
                // Come la schermata: il richiamo delle unità staccate al
                // livello Cartelle.
                layoutParams: const ForceLayoutParams().withDetachedGravity(
                  _view.detachedGravity,
                ),
              ),
            ),
          Positioned(
            left: 12,
            top: 12,
            child: ValueListenableBuilder<String>(
              valueListenable: _status,
              builder: (context, status, _) => Text(
                'code_graph_lod · ${_view.unitCount} unità · $status',
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
