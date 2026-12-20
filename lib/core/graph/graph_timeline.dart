/// A view's births in time, for the time-lapse (F4 spec §6.1): when each
/// node of a view appears, ordered into at most 200 steps (D10). Pure
/// Dart: no Flutter, so `tool/` can time it as the app runs it.
///
/// I passi sono i momenti distinti degli eventi; oltre [GraphTimeline]'s
/// `maxSteps`, i quantili per numero di eventi: ogni passo porta la stessa
/// quantità di eventi, così un'ora con cento esecuzioni non dura quanto un
/// mese con una. Un nodo senza un evento datato c'è dall'inizio.
library;

import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../features/ai_assistant/knowledge/agent_run_info.dart';
import '../../features/ai_assistant/knowledge/knowledge_graph.dart';
import '../../features/ai_assistant/knowledge/run_touches.dart';
import '../../features/dashboard/services/file_births.dart';
import 'code_graph_view.dart';
import 'source_graph.dart';

/// What happens to a node at an event's moment.
enum TimelineEventKind {
  /// The node appears (a run starts, a file is first written or committed).
  born,

  /// A run wrote it: its mark lights up, it does not appear.
  touched,
}

/// One moment of one node of a view.
class TimelineEvent {
  /// [at] is kept in UTC, so old local times and new UTC ones order
  /// together as the instants they are.
  TimelineEvent({required DateTime at, required this.key, required this.kind})
    : at = at.toUtc();

  /// When, in UTC.
  final DateTime at;

  /// The key of the node in the view (`task:…`, `file:…`).
  final String key;

  final TimelineEventKind kind;

  @override
  String toString() => 'TimelineEvent(${kind.name} $key at $at)';
}

/// The steps of a time-lapse and when each node is born in them.
class GraphTimeline {
  GraphTimeline._({
    required this.stepTimes,
    required this.datedNodes,
    required this.moments,
    required this.bornMoments,
    required this.touchMoments,
    required Map<String, DateTime> bornAt,
    required Map<String, int> bornStep,
  }) : _bornAt = bornAt,
       _bornStep = bornStep;

  /// The [events] in at most [maxSteps] steps: their distinct moments, or,
  /// when there are more, the moments that split the events into
  /// [maxSteps] parts of the same number of events (a moment shared by
  /// more events than a part is one step). The last step is always the
  /// last moment: everything is born by then.
  factory GraphTimeline(List<TimelineEvent> events, {int maxSteps = 200}) {
    if (maxSteps < 1) {
      throw ArgumentError.value(maxSteps, 'maxSteps', 'at least 1');
    }
    final bornAt = <String, DateTime>{};
    final dated = <String>{};
    final bornMoments = <int>{};
    final touchMoments = <int>{};
    final times = Int64List(events.length);
    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      final micros = e.at.microsecondsSinceEpoch;
      times[i] = micros;
      dated.add(e.key);
      switch (e.kind) {
        case TimelineEventKind.born:
          bornMoments.add(micros);
          final seen = bornAt[e.key];
          if (seen == null || e.at.isBefore(seen)) bornAt[e.key] = e.at;
        case TimelineEventKind.touched:
          touchMoments.add(micros);
      }
    }
    times.sort();
    var moments = 0;
    for (var i = 0; i < times.length; i++) {
      if (i == 0 || times[i] != times[i - 1]) moments++;
    }
    final steps = <int>[];
    if (moments <= maxSteps) {
      for (var i = 0; i < times.length; i++) {
        if (i == 0 || times[i] != times[i - 1]) steps.add(times[i]);
      }
    } else {
      // I quantili per numero di eventi (D10): il k-esimo passo finisce
      // all'evento ⌈k·n/maxSteps⌉.
      final n = times.length;
      for (var k = 1; k <= maxSteps; k++) {
        final at = times[(k * n + maxSteps - 1) ~/ maxSteps - 1];
        if (steps.isEmpty || steps.last != at) steps.add(at);
      }
    }
    // Il passo in cui ogni nodo nasce: il primo che arriva alla sua nascita.
    final bornStep = <String, int>{
      for (final MapEntry(:key, :value) in bornAt.entries)
        key: _firstAtOrAfter(steps, value.microsecondsSinceEpoch),
    };
    return GraphTimeline._(
      stepTimes: List.unmodifiable([
        for (final s in steps)
          DateTime.fromMicrosecondsSinceEpoch(s, isUtc: true),
      ]),
      datedNodes: dated.length,
      moments: moments,
      bornMoments: bornMoments.length,
      touchMoments: touchMoments.length,
      bornAt: bornAt,
      bornStep: bornStep,
    );
  }

  /// The moment each step shows, in UTC, oldest first.
  final List<DateTime> stepTimes;

  int get stepCount => stepTimes.length;

  /// Keys with at least one dated event.
  final int datedNodes;

  /// Distinct moments among all the events.
  final int moments;

  /// Distinct moments of births.
  final int bornMoments;

  /// Distinct moments of runs' writes.
  final int touchMoments;

  final Map<String, DateTime> _bornAt;
  final Map<String, int> _bornStep;

  /// When [key] is born, in UTC; null when it has no birth (it is there
  /// from the start).
  DateTime? bornAt(String key) => _bornAt[key];

  /// Per key of [keys], 1 when it is not born yet at [step] (an index of
  /// [stepTimes]), 0 when it is or has no birth. Always a new list, never
  /// written again (D11): a frame's mask is its own. Without steps nothing
  /// is unborn.
  Uint8List unbornMask(List<String> keys, int step) {
    final mask = Uint8List(keys.length);
    if (stepTimes.isEmpty) return mask;
    RangeError.checkValueInInterval(step, 0, stepTimes.length - 1, 'step');
    for (var i = 0; i < keys.length; i++) {
      final born = _bornStep[keys[i]];
      if (born != null && born > step) mask[i] = 1;
    }
    return mask;
  }

  /// The index of the first of [steps] (sorted) at or after [micros]; the
  /// last when none is (never, since the last step is the last moment).
  static int _firstAtOrAfter(List<int> steps, int micros) {
    var lo = 0;
    var hi = steps.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (steps[mid] < micros) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

/// The memory's time-lapse plays from this many dated nodes (D10).
const memoryMinDatedNodes = 10;

/// … and this many moments.
const memoryMinMoments = 3;

/// Whether the memory's time-lapse has something to show (D10): at least
/// [memoryMinDatedNodes] dated nodes in at least [memoryMinMoments]
/// moments. The installed app's memory on 2026-10-12: 18 in 7.
bool memoryPlayable(GraphTimeline t) =>
    t.datedNodes >= memoryMinDatedNodes && t.moments >= memoryMinMoments;

/// The births of the memory's nodes (F4 spec §6.1): a run is born when it
/// started; a file, a command or any other node a run links to with the
/// first dated run that touched it; a run without a start and what only
/// such runs touched are there from the start. Old local start times and
/// new UTC ones order together.
GraphTimeline memoryTimeline(KnowledgeGraph graph, {int maxSteps = 200}) {
  final started = <String, DateTime>{
    for (final node in graph.nodesOfType(NodeType.task))
      node.id: ?AgentRunInfo.fromNode(node).startedAt,
  };
  final events = <TimelineEvent>[
    for (final MapEntry(:key, :value) in started.entries)
      TimelineEvent(at: value, key: key, kind: TimelineEventKind.born),
  ];
  // Un file, un comando: con la prima esecuzione datata che li tocca.
  final first = <String, DateTime>{};
  for (final e in graph.edges) {
    final String run;
    final String other;
    if (started.containsKey(e.from)) {
      run = e.from;
      other = e.to;
    } else if (started.containsKey(e.to)) {
      run = e.to;
      other = e.from;
    } else {
      continue;
    }
    final node = graph.nodeById(other);
    if (node == null || node.type == NodeType.task) continue;
    final at = started[run]!;
    final seen = first[other];
    if (seen == null || at.isBefore(seen)) first[other] = at;
  }
  for (final MapEntry(:key, :value) in first.entries) {
    events.add(
      TimelineEvent(at: value, key: key, kind: TimelineEventKind.born),
    );
  }
  return GraphTimeline(events, maxSteps: maxSteps);
}

/// The code's time-lapse plays from this many moments of runs' writes…
const codeMinTouchMoments = 3;

/// … or this many moments of git (D10).
const codeMinBornMoments = 10;

/// Whether the code's time-lapse has something to show (D10): at least
/// [codeMinTouchMoments] moments in which runs wrote, or
/// [codeMinBornMoments] moments of git. On 2026-10-12: rete7 has 3 of the
/// first and none of git, lumenbistro 854 births and no runs.
bool codePlayable(GraphTimeline t) =>
    t.touchMoments >= codeMinTouchMoments ||
    t.bornMoments >= codeMinBornMoments;

/// The births and the writes of [source]'s files (F4 spec §6.1), keyed
/// `file:<relative path>` as the code graph's views key them.
///
/// A file is born when git added it ([births]) or when a dated run first
/// wrote it, whichever came first: a run that created a file before it was
/// committed had it on disk already. With a history, a file neither git
/// nor a run dates is born at the last step; without one (null, or empty
/// for a folder its repository ignores) every file is there from the start.
/// Each dated write in [touches] lights its file up when its run ended
/// ([TimelineEventKind.touched]).
///
/// The files [excludedFiles] marks (by file index: what the view does not
/// show) have no moment, so every step changes something on the map. A
/// write without a date, or to a file the sources do not hold, makes none.
GraphTimeline codeTimeline(
  SourceGraph source,
  FileBirths? births,
  Iterable<RunTouch> touches, {
  Uint8List? excludedFiles,
  int maxSteps = 200,
}) {
  bool shown(int f) =>
      excludedFiles == null ||
      f >= excludedFiles.length ||
      excludedFiles[f] == 0;
  final root = p.posix.normalize(source.root);
  final prefix = root == '/' ? '/' : '$root/';
  final events = <TimelineEvent>[];
  final firstWrite = <int, DateTime>{};
  for (final t in touches) {
    final end = t.endedAt;
    final path = t.absolutePath;
    if (end == null || path == null || !path.startsWith(prefix)) continue;
    final f = source.indexOf(path.substring(prefix.length));
    if (f == null || !shown(f)) continue;
    events.add(
      TimelineEvent(
        at: end,
        key: 'file:${source.files[f]}',
        kind: TimelineEventKind.touched,
      ),
    );
    final seen = firstWrite[f];
    if (seen == null || end.isBefore(seen)) firstWrite[f] = end;
  }
  final added = births?.bornAt;
  if (added != null && added.isNotEmpty) {
    // Con una storia: git, o la prima scrittura se è venuta prima.
    final undated = <int>[];
    for (var f = 0; f < source.fileCount; f++) {
      if (!shown(f)) continue;
      final git = added[source.files[f]];
      final write = firstWrite[f];
      final at = git == null || (write != null && write.isBefore(git))
          ? write
          : git;
      if (at == null) {
        undated.add(f);
        continue;
      }
      events.add(
        TimelineEvent(
          at: at,
          key: 'file:${source.files[f]}',
          kind: TimelineEventKind.born,
        ),
      );
    }
    // Né git né un'esecuzione lo datano: arriva all'ultimo passo.
    if (undated.isNotEmpty && events.isNotEmpty) {
      var last = events.first.at;
      for (final e in events) {
        if (e.at.isAfter(last)) last = e.at;
      }
      for (final f in undated) {
        events.add(
          TimelineEvent(
            at: last,
            key: 'file:${source.files[f]}',
            kind: TimelineEventKind.born,
          ),
        );
      }
    }
  }
  return GraphTimeline(events, maxSteps: maxSteps);
}

/// Per unit of [view], 1 when it is not born yet: [unbornFiles] says it per
/// file of the view's sources (`GraphTimeline.unbornMask` over their
/// `file:` keys). A file or a folder is born with the first of its files,
/// a library with the first file that imports it, a symbol with its file
/// (F4 spec §6.1). A new list on every call.
Uint8List unbornUnitsOf(CodeGraphView view, Uint8List unbornFiles) {
  final source = view.source;
  final units = view.unitCount;
  final out = Uint8List(units);
  bool unborn(int f) => f < unbornFiles.length && unbornFiles[f] != 0;
  Map<String, int>? libraries;
  for (var u = 0; u < units; u++) {
    switch (view.kindOf(u)) {
      case CodeUnitKind.file:
      case CodeUnitKind.folder:
        final files = view.filesOf(u);
        var all = files.isNotEmpty;
        for (final f in files) {
          if (!unborn(f)) {
            all = false;
            break;
          }
        }
        if (all) out[u] = 1;
      case CodeUnitKind.symbol:
        if (unborn(view.symbolFileOf(u))) out[u] = 1;
      case CodeUnitKind.library:
        // Da accendere col primo importatore nato, qui sotto.
        out[u] = 1;
        (libraries ??= {})[view.pathOf(u)] = u;
    }
  }
  if (libraries != null) {
    for (var f = 0; f < source.fileCount; f++) {
      if (view.unitOfFile(f) < 0 || unborn(f)) continue;
      for (final l in source.librariesOf(f)) {
        final u = libraries[source.libraries[l]];
        if (u != null) out[u] = 0;
      }
    }
  }
  return out;
}
