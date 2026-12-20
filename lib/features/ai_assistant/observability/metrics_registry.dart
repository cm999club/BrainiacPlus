import '../../../core/config/app_version.dart';
import '../knowledge/graph_recorder.dart';
import '../knowledge/knowledge_graph.dart';
import '../models/agent_tool_call.dart';
import 'metrics_labels.dart';

/// Minimal Prometheus exposition-format registry, hand-rolled on purpose:
/// pubspec.yaml is locked, and the format is plain text. Only what the
/// exporter needs — counters, gauges, histograms with labels.
///
/// **The closed-set rule** (spec F4 §4.1). A metric declares the values of
/// each label — `labels: {name: values}` (every combination) or
/// `series: [{…}, …]` (only those tuples) — and every declared series
/// starts at 0, so the scrape after startup already has it and the first
/// event is an increase `increase()` can see. Before, a series was born at
/// its first `inc()` already at 1, and Prometheus never counted that event.
/// A value outside its set is recorded as [otherLabel], then a debug
/// `assert` fires; label keys other than the declared ones fire it too
/// (extra keys dropped, missing ones [otherLabel]). A metric declared with
/// bare `labelNames` keeps open values and creates series on first use:
/// only for gauges whose zero would be a lie (a backend «down»).
///
/// Not thread-safe by design: everything runs on the UI isolate.
class MetricsRegistry {
  final List<_Metric> _metrics = [];

  Counter counter(
    String name,
    String help, {
    List<String> labelNames = const [],
    Map<String, List<String>>? labels,
    List<Map<String, String>>? series,
  }) {
    final d = _Declaration.of(labelNames, labels, series);
    final m = Counter._(name, help, d);
    _metrics.add(m);
    return m;
  }

  /// A counter that exists only while an opt-in is on: no series, nothing
  /// rendered (not even its HELP), every `inc` ignored, until
  /// [Counter.declare] gives each of its [labelNames] its values;
  /// [Counter.withdraw] takes it back out.
  Counter optInCounter(
    String name,
    String help, {
    required List<String> labelNames,
  }) {
    final d = _Declaration(List.unmodifiable(labelNames), {
      for (final k in labelNames) k: const <String>{},
    }, const []);
    final m = Counter._(name, help, d, withdrawn: true);
    _metrics.add(m);
    return m;
  }

  Gauge gauge(
    String name,
    String help, {
    List<String> labelNames = const [],
    Map<String, List<String>>? labels,
    List<Map<String, String>>? series,
  }) {
    final d = _Declaration.of(labelNames, labels, series);
    final m = Gauge._(name, help, d);
    _metrics.add(m);
    return m;
  }

  Histogram histogram(
    String name,
    String help, {
    required List<double> buckets,
    List<String> labelNames = const [],
    Map<String, List<String>>? labels,
    List<Map<String, String>>? series,
  }) {
    final d = _Declaration.of(labelNames, labels, series);
    final m = Histogram._(name, help, d, buckets);
    _metrics.add(m);
    return m;
  }

  /// Prometheus text exposition format, version 0.0.4. Metrics in declaration
  /// order, series sorted, so scrapes (and tests) are deterministic.
  String render() {
    final buf = StringBuffer();
    for (final m in _metrics) {
      if (!m.rendered) continue;
      buf.write('# HELP ${m.name} ${m.help}\n');
      buf.write('# TYPE ${m.name} ${m.type}\n');
      m.renderSeries(buf);
    }
    return buf.toString();
  }
}

/// What a metric declared about its labels: their names, the values each
/// may take (null = open), and the series that start at zero.
class _Declaration {
  final List<String> labelNames;
  final Map<String, Set<String>>? allowed;
  final List<Map<String, String>> initial;

  const _Declaration(this.labelNames, this.allowed, this.initial);

  factory _Declaration.of(
    List<String> labelNames,
    Map<String, List<String>>? labels,
    List<Map<String, String>>? series,
  ) {
    if (labels == null && series == null) {
      return _Declaration(List.unmodifiable(labelNames), null, const []);
    }
    final names = labels != null
        ? labels.keys.toList()
        : (series!.isEmpty ? <String>[] : series.first.keys.toList());
    assert(
      labelNames.isEmpty || _sameKeys(labelNames, names),
      'labelNames $labelNames disagree with the declared labels $names',
    );
    final allowed = <String, Set<String>>{
      for (final k in names)
        k: labels != null
            ? labels[k]!.toSet()
            : {
                for (final s in series!)
                  if (s[k] != null) s[k]!,
              },
    };
    final initial = series ?? _product(names, labels!);
    for (final s in initial) {
      assert(
        _sameKeys(names, s.keys) &&
            s.entries.every((e) => allowed[e.key]!.contains(e.value)),
        'declared series $s is outside the declared labels $allowed',
      );
    }
    return _Declaration(
      List.unmodifiable(names),
      Map.unmodifiable(allowed),
      List.unmodifiable(initial),
    );
  }

  static bool _sameKeys(Iterable<String> a, Iterable<String> b) {
    final sa = a.toSet();
    final sb = b.toSet();
    return sa.length == a.length &&
        sa.length == sb.length &&
        sa.containsAll(sb);
  }

  /// Every combination of [labels]' values, in [names] order.
  static List<Map<String, String>> _product(
    List<String> names,
    Map<String, List<String>> labels,
  ) {
    var out = <Map<String, String>>[{}];
    for (final k in names) {
      out = [
        for (final partial in out)
          for (final v in labels[k]!) {...partial, k: v},
      ];
    }
    // No labels: the empty product is the one series without labels.
    return out;
  }

  /// [labels] made to fit the declaration: exactly the declared keys, each
  /// value in its set or [otherLabel]. Also returns what did not fit, for
  /// the debug assert the caller raises *after* recording.
  (Map<String, String>, String?) check(Map<String, String> labels) {
    String? problem;
    if (!_sameKeys(labelNames, labels.keys)) {
      problem = 'label keys ${labels.keys.toList()} are not $labelNames';
    }
    final allowed = this.allowed;
    final fitted = <String, String>{};
    for (final k in labelNames) {
      var v = labels[k] ?? otherLabel;
      if (allowed != null && !allowed[k]!.contains(v)) {
        problem ??= 'label $k is outside its declared set';
        v = otherLabel;
      }
      fitted[k] = v;
    }
    return (fitted, problem);
  }
}

/// `1` not `1.0`: integers render without a decimal point.
String _fmt(double v) =>
    v == v.roundToDouble() && v.isFinite ? v.toInt().toString() : v.toString();

String _escape(String v) =>
    v.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n');

/// `{a="x",b="y"}` with keys sorted, or the empty string for no labels.
String _labelKey(Map<String, String> labels) {
  if (labels.isEmpty) return '';
  final keys = labels.keys.toList()..sort();
  final parts = keys.map((k) => '$k="${_escape(labels[k]!)}"');
  return '{${parts.join(',')}}';
}

abstract class _Metric {
  final String name;
  final String help;
  _Declaration _declared;
  _Metric(this.name, this.help, this._declared);

  String get type;

  /// False for an opt-in metric that is switched off: not in the scrape.
  bool get rendered => true;
  void renderSeries(StringBuffer buf);

  /// Never the offending value in the message: it may be a prompt or a path.
  void _complain(String? problem) {
    assert(problem == null, '$name: $problem');
  }
}

class Counter extends _Metric {
  Counter._(super.name, super.help, super._declared, {bool withdrawn = false})
    : _withdrawn = withdrawn {
    for (final s in _declared.initial) {
      _series[_labelKey(s)] = 0;
    }
  }
  final Map<String, double> _series = {};

  /// An opt-in counter while its opt-in is off.
  bool _withdrawn;

  @override
  String get type => 'counter';

  @override
  bool get rendered => !_withdrawn;

  /// Gives this counter's labels their values now, for an opt-in whose set
  /// changes at runtime (the dashboard's projects): every combination
  /// starts at 0 if it is new, keeps its count if it was there, and the
  /// series of values no longer declared go. The label names stay.
  void declare(Map<String, List<String>> labels) {
    final d = _Declaration.of(_declared.labelNames, labels, null);
    final keep = {for (final s in d.initial) _labelKey(s)};
    _series.removeWhere((key, _) => !keep.contains(key));
    for (final key in keep) {
      _series.putIfAbsent(key, () => 0);
    }
    _declared = d;
    _withdrawn = false;
  }

  /// Takes an opt-in counter out of the scrape: its series go, and every
  /// `inc` is ignored until the next [declare].
  void withdraw() {
    _series.clear();
    _withdrawn = true;
  }

  void inc({Map<String, String> labels = const {}, double by = 1}) {
    if (_withdrawn) return;
    final (fitted, problem) = _declared.check(labels);
    final key = _labelKey(fitted);
    _series[key] = (_series[key] ?? 0) + by;
    _complain(problem);
  }

  @override
  void renderSeries(StringBuffer buf) {
    for (final key in _series.keys.toList()..sort()) {
      buf.write('$name$key ${_fmt(_series[key]!)}\n');
    }
  }
}

class Gauge extends _Metric {
  Gauge._(super.name, super.help, super._declared) {
    for (final s in _declared.initial) {
      _series[_labelKey(s)] = 0;
    }
  }
  final Map<String, double> _series = {};

  @override
  String get type => 'gauge';

  void set(double v, {Map<String, String> labels = const {}}) {
    final (fitted, problem) = _declared.check(labels);
    _series[_labelKey(fitted)] = v;
    _complain(problem);
  }

  @override
  void renderSeries(StringBuffer buf) {
    for (final key in _series.keys.toList()..sort()) {
      buf.write('$name$key ${_fmt(_series[key]!)}\n');
    }
  }
}

class Histogram extends _Metric {
  Histogram._(super.name, super.help, super._declared, this.buckets) {
    for (final s in _declared.initial) {
      _series[_labelKey(s)] = _HistogramSeries(s, buckets.length + 1);
    }
  }

  /// Upper bounds, ascending. `+Inf` is implicit as one extra slot.
  final List<double> buckets;
  final Map<String, _HistogramSeries> _series = {};

  @override
  String get type => 'histogram';

  void observe(double v, {Map<String, String> labels = const {}}) {
    final (fitted, problem) = _declared.check(labels);
    final s = _series.putIfAbsent(
      _labelKey(fitted),
      () => _HistogramSeries(fitted, buckets.length + 1),
    );
    for (var i = 0; i < buckets.length; i++) {
      if (v <= buckets[i]) s.bucketCounts[i]++;
    }
    s.bucketCounts[buckets.length]++; // +Inf
    s.sum += v;
    s.count++;
    _complain(problem);
  }

  @override
  void renderSeries(StringBuffer buf) {
    for (final key in _series.keys.toList()..sort()) {
      final s = _series[key]!;
      for (var i = 0; i < buckets.length; i++) {
        final le = {...s.labels, 'le': _fmt(buckets[i])};
        buf.write('${name}_bucket${_labelKey(le)} ${s.bucketCounts[i]}\n');
      }
      final inf = {...s.labels, 'le': '+Inf'};
      buf.write('${name}_bucket${_labelKey(inf)} ${s.bucketCounts.last}\n');
      buf.write('${name}_sum$key ${_fmt(s.sum)}\n');
      buf.write('${name}_count$key ${s.count}\n');
    }
  }
}

class _HistogramSeries {
  final Map<String, String> labels;
  final List<int> bucketCounts;
  double sum = 0;
  int count = 0;
  _HistogramSeries(this.labels, int slots)
    : bucketCounts = List.filled(slots, 0, growable: false);
}

/// The metrics BrainiacPlus actually exposes — the spec's closed set. Only
/// numbers and closed-cardinality labels ever leave the app: no prompts,
/// summaries, project paths or free-form model names. Every series with a
/// declared label set exists, at 0, from construction.
class BrainiacMetrics {
  final MetricsRegistry registry;

  final Counter _runsTotal;
  final Histogram _duration;
  final Histogram _iterations;
  final Counter _tokens;
  final Counter _energy;
  final Counter _runStop;
  final Counter _agentRuns;
  final Counter _toolExecutions;
  final Histogram _toolDuration;
  final Counter _knowledgeEdges;
  final Gauge _knowledgeNodes;
  final Counter _runsPruned;
  final Counter _projectRuns;
  final Counter _projectTokens;
  final Counter _projectEnergy;
  final Gauge _queueDepth;
  final Gauge _backendUp;
  final Gauge _failover;

  BrainiacMetrics() : this._(MetricsRegistry());

  // Eager, in declaration order: these used to be `late` fields, declared
  // at their first use, so a scrape before the first run had no
  // runs_total at all.
  BrainiacMetrics._(this.registry)
    : _runsTotal = registry.counter(
        'brainiacplus_runs_total',
        'Agent runs recorded, by outcome/source/plan_mode.',
        labels: {
          'outcome': outcomeLabels,
          'source': sourceLabels,
          'plan_mode': planModeLabels,
        },
      ),
      _duration = registry.histogram(
        'brainiacplus_run_duration_seconds',
        'Agent run duration in seconds; a team parent is not observed.',
        buckets: [1, 5, 15, 60, 300, 900, 1800],
        labels: {'source': sourceLabels},
      ),
      _iterations = registry.histogram(
        'brainiacplus_run_iterations',
        'Think-act-observe iterations per run; a team parent is not '
            'observed.',
        buckets: [1, 2, 4, 8, 12],
        labels: {'source': sourceLabels},
      ),
      _tokens = registry.counter(
        'brainiacplus_run_tokens_total',
        'LLM tokens consumed by agent runs, when the backend reports usage.',
        labels: {'direction': tokenDirectionLabels},
      ),
      _energy = registry.counter(
        'brainiacplus_run_energy_joules_total',
        'Energy the whole GPU drew in each run window, in joules (one '
            'reading per run, team subtasks and single runs only). Not the '
            'energy a run caused: concurrent windows overlap, so the sum is '
            'an upper bound.',
        labels: {'source': sourceLabels},
      ),
      _runStop = registry.counter(
        'brainiacplus_run_stop_total',
        'Agent runs by why they ended (stop code) and whether the result '
            'can be trusted (verdict); none for runs recorded without one.',
        labels: {'stop_code': stopCodeLabels, 'verdict': verdictLabels},
      ),
      // An unknown persona is an anomaly (the planner maps unknown ids to
      // the generalist): counted as other, never started at zero.
      _agentRuns = registry.counter(
        'brainiacplus_agent_runs_total',
        'Agent runs by registry persona (none for a run that is not a team '
            'subtask) and outcome.',
        labels: {'agent': agentLabels, 'outcome': outcomeLabels},
      ),
      _toolExecutions = registry.counter(
        'brainiacplus_tool_executions_total',
        'Tool calls that reached the executor, by tool type and result. '
            'The QA gate refusals and the runner\'s "Not run again" never '
            'reach it; a command CommandGuard refuses inside run counts as '
            'error, a call the run perimeter refuses as refused.',
        labels: {'tool': toolLabels, 'result': toolResultLabels},
      ),
      _toolDuration = registry.histogram(
        'brainiacplus_tool_duration_seconds',
        'Seconds per tool call at the executor (perimeter check plus the '
            'tool), by tool type.',
        buckets: [0.05, 0.25, 1, 5, 30, 120, 300],
        labels: {'tool': toolLabels},
      ),
      // Only the tuples the recorder makes start at zero; any other pair
      // of types is still a closed value, created when it first happens.
      _knowledgeEdges = registry.counter(
        'brainiacplus_knowledge_edges_total',
        'Edges the agent-run memory gained, by source and target node type '
            'and relation. An edge the memory already had (a file one run '
            'wrote twice) is not counted again.',
        labels: {
          'source_type': nodeTypeLabels,
          'target_type': nodeTypeLabels,
          'relation': edgeRelationLabels,
        },
        series: const [
          {'source_type': 'task', 'target_type': 'file', 'relation': 'wrote'},
          {'source_type': 'task', 'target_type': 'command', 'relation': 'ran'},
          {'source_type': 'task', 'target_type': 'task', 'relation': 'partOf'},
          // A Plan run's simulated writes (F4 spec, commit 13).
          {
            'source_type': 'task',
            'target_type': 'file',
            'relation': 'proposed',
          },
        ],
      ),
      // Set from the loaded graph as soon as the wiring starts: 0 here is
      // the truth until then (nothing loaded yet).
      _knowledgeNodes = registry.gauge(
        'brainiacplus_knowledge_nodes',
        'Nodes in the agent-run memory (the knowledge graph), by type.',
        labels: {'type': nodeTypeLabels},
      ),
      _runsPruned = registry.counter(
        'brainiacplus_knowledge_runs_pruned_total',
        'Runs the memory dropped to stay within its cap (the newest are '
            'kept), with their edges.',
        labels: const {},
      ),
      // Opt-in (Impostazioni → Sistema → Osservabilità), off by default: out
      // of the scrape until syncProjectSeries declares the dashboard's
      // projects.
      _projectRuns = registry.optInCounter(
        'brainiacplus_project_runs_total',
        'Agent runs by dashboard project folder name (at most $maxProjectLabels; '
            'other past them, none without a project) and outcome. Opt-in. '
            'A team counts as its subtasks, never its parent.',
        labelNames: ['project', 'outcome'],
      ),
      _projectTokens = registry.optInCounter(
        'brainiacplus_project_tokens_total',
        'LLM tokens by dashboard project and direction, when the backend '
            'reports usage. Opt-in.',
        labelNames: ['project', 'direction'],
      ),
      _projectEnergy = registry.optInCounter(
        'brainiacplus_project_energy_joules_total',
        'Energy the whole GPU drew in each run window, by dashboard project, '
            'in joules. Opt-in. Windows overlap: the sum is an upper bound.',
        labelNames: ['project'],
      ),
      // Gauges stay undeclared: a backend at 0 would read «down» before
      // anyone probed it. The wiring sets them as soon as it starts.
      _queueDepth = registry.gauge(
        'brainiacplus_queue_depth',
        'Background agent queue depth.',
        labelNames: ['state'],
      ),
      _backendUp = registry.gauge(
        'brainiacplus_backend_up',
        'Local AI backend reachability (1 up, 0 down).',
        labelNames: ['backend'],
      ),
      _failover = registry.gauge(
        'brainiacplus_failover_active',
        'Whether generations are currently served by the fallback backend.',
      ) {
    registry
        .gauge(
          'brainiacplus_build_info',
          'Constant 1, labeled with the app version.',
          labelNames: ['version'],
        )
        .set(1, labels: {'version': kAppVersion});
  }

  /// The dashboard's projects, path → label, while the opt-in is on; null
  /// while it is off.
  Map<String, String>? _projectLabels;

  /// The label of the project at [path] for the opt-in series: null while
  /// the opt-in is off, [noneLabel] for a run without a project,
  /// [otherLabel] for a path that is not a dashboard project (or past the
  /// first [maxProjectLabels]).
  String? projectLabelFor(String? path) {
    final labels = _projectLabels;
    return labels == null ? null : projectLabelOf(path, labels);
  }

  /// Switches the project series on, or follows a change in the
  /// dashboard's projects: [labels] is [projectLabels] of their paths.
  /// Every series starts at 0 now, so the first run of a project is an
  /// increase Prometheus can see; a project that left the dashboard takes
  /// its series with it, so the label set stays within
  /// [maxProjectLabels] + `other` + `none`.
  void syncProjectSeries(Map<String, String> labels) {
    _projectLabels = Map.unmodifiable(labels);
    final values = {...labels.values, otherLabel, noneLabel}.toList()..sort();
    _projectRuns.declare({'project': values, 'outcome': outcomeLabels});
    _projectTokens.declare({
      'project': values,
      'direction': tokenDirectionLabels,
    });
    _projectEnergy.declare({'project': values});
  }

  /// Switches the project series off: they leave the scrape at once.
  /// Prometheus keeps what it already read until its retention ends.
  void clearProjectSeries() {
    _projectLabels = null;
    _projectRuns.withdraw();
    _projectTokens.withdraw();
    _projectEnergy.withdraw();
  }

  /// One finished run. [projectLabel] is [projectLabelFor] of its project,
  /// computed once by the caller so the OTLP span carries the same value;
  /// null (the opt-in off) leaves the project series alone.
  void onRun(RunMeta meta, {String? projectLabel}) {
    final source = sourceLabel(meta.source);
    _runsTotal.inc(
      labels: {
        'outcome': outcomeLabel(meta.outcome),
        'source': source,
        'plan_mode': planModeLabel(meta.planMode),
      },
    );
    // A team's parent is a container (spec F4, D15): its iterations are
    // the sum of its subtasks', and its window holds theirs, each observed
    // when that subtask was recorded. Observed here too, a team counted
    // twice in both histograms and the parent always sat in their top
    // buckets («Iterazioni p95»). It still counts as a run.
    if (!meta.isContainer) {
      _duration.observe(meta.durationMs / 1000.0, labels: {'source': source});
      _iterations.observe(
        meta.iterations.toDouble(),
        labels: {'source': source},
      );
    }
    final stop = stopLabels(meta.verdict);
    _runStop.inc(labels: {'stop_code': stop.stopCode, 'verdict': stop.verdict});
    _agentRuns.inc(
      labels: {
        'agent': agentLabel(meta.agent),
        'outcome': outcomeLabel(meta.outcome),
      },
    );
    // A team's parent is a container: its tokens are its subtasks', each
    // counted when that subtask was recorded (spec F4, D15).
    if (meta.isContainer) return;
    final p = meta.promptTokens;
    if (p != null) {
      _tokens.inc(labels: {'direction': 'prompt'}, by: p.toDouble());
    }
    final c = meta.completionTokens;
    if (c != null) {
      _tokens.inc(labels: {'direction': 'completion'}, by: c.toDouble());
    }
    // Prometheus counts in base units: joules (a Wh panel divides by 3600).
    final wh = meta.energyWh;
    if (wh != null) _energy.inc(labels: {'source': source}, by: wh * 3600);
    if (projectLabel == null) return;
    _projectRuns.inc(
      labels: {'project': projectLabel, 'outcome': outcomeLabel(meta.outcome)},
    );
    if (p != null) {
      _projectTokens.inc(
        labels: {'project': projectLabel, 'direction': 'prompt'},
        by: p.toDouble(),
      );
    }
    if (c != null) {
      _projectTokens.inc(
        labels: {'project': projectLabel, 'direction': 'completion'},
        by: c.toDouble(),
      );
    }
    if (wh != null) {
      _projectEnergy.inc(labels: {'project': projectLabel}, by: wh * 3600);
    }
  }

  /// One call that reached the executor. Plan mode counts: a simulated
  /// write is still a call the model made. The tool's type is the only
  /// thing about the call recorded — an MCP call is `mcp`, never its server.
  void onTool(
    ToolType tool, {
    required bool ok,
    required bool refused,
    required Duration elapsed,
  }) {
    final t = toolLabel(tool);
    _toolExecutions.inc(
      labels: {
        'tool': t,
        'result': toolResultLabel(ok: ok, refused: refused),
      },
    );
    _toolDuration.observe(
      elapsed.inMicroseconds / Duration.microsecondsPerSecond,
      labels: {'tool': t},
    );
  }

  /// One change to the agent-run memory: the edges [recorded] added, the
  /// runs the cap dropped, and the node counts of the [graph] now held.
  /// Only node types and relations: never an id, a path or a command.
  void onGraphChanged(
    RecordedRun recorded,
    int prunedRuns,
    KnowledgeGraph graph,
  ) {
    for (final (source, target, relation) in recorded.newEdges) {
      _knowledgeEdges.inc(
        labels: {
          'source_type': source.name,
          'target_type': target.name,
          'relation': relation.name,
        },
      );
    }
    if (prunedRuns > 0) _runsPruned.inc(by: prunedRuns.toDouble());
    setKnowledgeNodes(graph);
  }

  /// [graph]'s nodes by type, every type set (0 for none).
  void setKnowledgeNodes(KnowledgeGraph graph) {
    final counts = {for (final t in NodeType.values) t: 0};
    for (final n in graph.nodes) {
      counts[n.type] = counts[n.type]! + 1;
    }
    for (final e in counts.entries) {
      _knowledgeNodes.set(e.value.toDouble(), labels: {'type': e.key.name});
    }
  }

  void setQueueDepth({required int queued, required int running}) {
    _queueDepth.set(queued.toDouble(), labels: {'state': 'queued'});
    _queueDepth.set(running.toDouble(), labels: {'state': 'running'});
  }

  void setBackendUp(String backend, bool up) {
    _backendUp.set(up ? 1 : 0, labels: {'backend': backend});
  }

  void setFailover(bool active) {
    _failover.set(active ? 1 : 0);
  }
}
