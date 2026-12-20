import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/utils/relative_time.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../knowledge/knowledge_graph.dart';
import '../knowledge/knowledge_graph_controller.dart';
import 'metrics_label_settings.dart';
import 'metrics_labels.dart';
import 'prometheus_client.dart';

// Lo storico oltre le 200 esecuzioni della memoria (F4 spec §7): quanto
// Prometheus ha contato negli ultimi 15 giorni. Solo minimi («almeno»):
// Prometheus non ha le esecuzioni di un'istanza senza la porta :9464, né
// quelle finite fra l'ultimo scrape e la chiusura. Sta in piedi solo con
// le serie a 0 dall'avvio (commit 2): altrimenti `increase()` perde il
// primo evento di ogni serie.

/// How many days the history covers: Prometheus' retention.
const promHistoryDays = 15;

/// The runs of the last [promHistoryDays] days, by outcome.
const promRunsByOutcome =
    'sum by (outcome) (increase(brainiacplus_runs_total[${promHistoryDays}d]))';

/// The runs of the last [promHistoryDays] days, by verdict.
const promRunsByVerdict =
    'sum by (verdict) (increase(brainiacplus_run_stop_total[${promHistoryDays}d]))';

/// [label] as a PromQL string, between its double quotes: backslash,
/// quote and newline escaped. The label rules already keep a project label
/// to `[a-z0-9_-]`; the query does not rely on it.
String promLabelValue(String label) => label
    .replaceAll(r'\', r'\\')
    .replaceAll('"', r'\"')
    .replaceAll('\n', r'\n');

/// The runs of the last [promHistoryDays] days on the project labelled
/// [label] (the opt-in series, F4 spec §4.6), by outcome. Only runs: the
/// project series carry no verdict, so a project's history says no
/// «fallite» or «bloccate».
String promProjectRunsByOutcome(String label) =>
    'sum by (outcome) (increase(brainiacplus_project_runs_total'
    '{project="${promLabelValue(label)}"}[${promHistoryDays}d]))';

/// What Prometheus counted: at least [runs] runs, of which [failed] failed
/// and [blocked] blocked (their verdicts), answered [at]. A project's
/// history has runs only ([promProjectRunsByOutcome]): there [failed] and
/// [blocked] are 0 and never said.
class RunHistory {
  const RunHistory({
    required this.runs,
    required this.failed,
    required this.blocked,
    required this.at,
  });

  final int runs;
  final int failed;
  final int blocked;
  final DateTime at;
}

/// The history in the answers to [promRunsByOutcome] and
/// [promRunsByVerdict]: every number a whole one (`increase()`
/// extrapolates: 3.0036 is 3 runs).
RunHistory runHistoryFrom(
  List<PromSample> byOutcome,
  List<PromSample> byVerdict, {
  required DateTime at,
}) {
  double sum(Iterable<PromSample> samples) =>
      samples.fold(0, (total, s) => total + s.value);
  double verdict(String name) =>
      sum(byVerdict.where((s) => s.labels['verdict'] == name));
  return RunHistory(
    runs: sum(byOutcome).round(),
    failed: verdict('failed').round(),
    blocked: verdict('blocked').round(),
    at: at,
  );
}

/// Where the history stands.
enum PromHistoryPhase { loading, live, down }

/// The history as the line shows it: [phase], the last answer ([history],
/// kept while Prometheus does not answer), and why it does not.
class PromHistoryState {
  const PromHistoryState.loading()
    : phase = PromHistoryPhase.loading,
      history = null,
      failure = null;

  const PromHistoryState.live(RunHistory this.history)
    : phase = PromHistoryPhase.live,
      failure = null;

  const PromHistoryState.down(PromFailure this.failure, {this.history})
    : phase = PromHistoryPhase.down;

  final PromHistoryPhase phase;
  final RunHistory? history;
  final PromFailure? failure;
}

/// The line of [state] (F4 spec §7.4), with [memoryRuns] the runs the
/// memory holds and [now] what «5 min fa» is said against.
String promHistoryText(
  PromHistoryState state, {
  required int memoryRuns,
  DateTime? now,
}) {
  String counts(RunHistory h) => [
    'almeno ${h.runs} ${h.runs == 1 ? 'esecuzione' : 'esecuzioni'}',
    if (h.failed > 0) '${h.failed} ${h.failed == 1 ? 'fallita' : 'fallite'}',
    if (h.blocked > 0)
      '${h.blocked} ${h.blocked == 1 ? 'bloccata' : 'bloccate'}',
  ].join(' · ');
  final history = state.history;
  switch (state.phase) {
    case PromHistoryPhase.loading:
      return 'Storico (Prometheus…)';
    case PromHistoryPhase.live:
      return 'Storico (Prometheus ●, $promHistoryDays giorni): '
          '${counts(history!)}';
    case PromHistoryPhase.down:
      if (history == null) {
        return 'Storico (Prometheus ○ non risponde): mostro le ultime '
            '$memoryRuns esecuzioni della memoria';
      }
      final ago = formatRelativeTime(history.at.toLocal(), now: now);
      return 'Storico di ${ago == 'ora' ? 'meno di un minuto fa' : ago} '
          '(Prometheus ○): ${counts(history)}';
  }
}

/// The line of one project's history in the code graph header's tooltip
/// (F4 spec §7.4): the memory's line with the dot said as a word (a
/// tooltip is plain text), and the runs on [project] only.
String promProjectHistoryText(
  PromHistoryState state, {
  required String project,
  DateTime? now,
}) {
  String runs(RunHistory h) => h.runs == 0
      ? 'nessuna esecuzione contata su $project'
      : 'almeno ${h.runs} ${h.runs == 1 ? 'esecuzione' : 'esecuzioni'} '
            'su $project';
  final history = state.history;
  switch (state.phase) {
    case PromHistoryPhase.loading:
      return 'Storico (Prometheus…)';
    case PromHistoryPhase.live:
      return 'Storico (Prometheus risponde, $promHistoryDays giorni): '
          '${runs(history!)}';
    case PromHistoryPhase.down:
      if (history == null) {
        return 'Storico (Prometheus non risponde): solo le esecuzioni della '
            'memoria';
      }
      final ago = formatRelativeTime(history.at.toLocal(), now: now);
      return 'Storico di ${ago == 'ora' ? 'meno di un minuto fa' : ago} '
          '(Prometheus non risponde): ${runs(history)}';
  }
}

/// The label Prometheus knows the project at [path] by, when it is worth
/// asking (F4 spec §7.1, commit 34); null when nothing is asked:
/// - the memory is below its cap: it still holds every run;
/// - the project labels are off: no series carries a project;
/// - the dashboard has not listed its projects (it is never scanned for
///   this), or [path] is not among them;
/// - the project's label is [otherLabel]: that series counts other
///   projects too.
final projectHistoryLabelProvider = Provider.autoDispose
    .family<String?, String>((ref, path) {
      final cap = ref.read(knowledgeGraphProvider.notifier).maxTaskNodes;
      final full = ref.watch(
        knowledgeGraphProvider.select(
          (g) => g.nodesOfType(NodeType.task).length >= cap,
        ),
      );
      if (!full) return null;
      if (!ref.watch(metricsProjectLabelsProvider)) return null;
      if (!ref.exists(workspaceProjectsProvider)) return null;
      final projects = ref.watch(workspaceProjectsProvider).valueOrNull;
      if (projects == null) return null;
      final label = projectLabels([
        for (final project in projects) project.path,
      ])[p.normalize(path)];
      return label == null || label == otherLabel ? null : label;
    });

/// Answers an instant query: [PrometheusClient.instant] on the
/// workstation's Prometheus. Overridden in tests.
typedef PromQuery =
    Future<PromResult<List<PromSample>>> Function(String promql);

final promQueryProvider = Provider<PromQuery>(
  (ref) => PrometheusClient().instant,
);

/// The history while someone looks at it (F4 spec §7.3): a read when it is
/// first watched, then every [PromHistoryController.every], every
/// [PromHistoryController.afterErrors] once [PromHistoryController.maxErrors]
/// reads in a row failed; «↻» reads now. Never two requests at once, none
/// while the app is in the background (one as it comes back), and nothing
/// once nobody watches: the timer goes and an answer in flight is dropped.
/// The argument is a project's label ([projectHistoryLabelProvider]), or
/// null for every run ([promHistoryProvider]).
final promHistoryFamily = NotifierProvider.autoDispose
    .family<PromHistoryController, PromHistoryState, String?>(
      PromHistoryController.new,
    );

/// The history of every run, under Agent Runs' header.
final promHistoryProvider = promHistoryFamily(null);

class PromHistoryController
    extends AutoDisposeFamilyNotifier<PromHistoryState, String?> {
  /// How often it reads while Prometheus answers.
  static const every = Duration(seconds: 60);

  /// How often it reads after [maxErrors] failures in a row.
  static const afterErrors = Duration(minutes: 5);
  static const maxErrors = 3;

  late PromQuery _query;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _inFlight = false;
  bool _gone = false;
  bool _away = false;
  int _errors = 0;

  /// The project's label, or null for every run.
  String? _project;

  @override
  PromHistoryState build(String? project) {
    _project = project;
    _query = ref.watch(promQueryProvider);
    _gone = false;
    _errors = 0;
    _away = _isAway(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    ref.onDispose(() {
      _gone = true;
      _timer?.cancel();
      _timer = null;
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    // La prima lettura appena lo stato c'è.
    scheduleMicrotask(_read);
    return const PromHistoryState.loading();
  }

  /// «↻» and «Riprova»: reads now, unless a read is in flight.
  void refresh() => unawaited(_read());

  /// Hidden, paused or gone: in the background. An app that only lost the
  /// focus is still on screen.
  static bool _isAway(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden ||
      state == AppLifecycleState.paused ||
      state == AppLifecycleState.detached;

  void _onLifecycle(AppLifecycleState state) {
    final away = _isAway(state);
    if (away == _away) return;
    _away = away;
    if (away) {
      _timer?.cancel();
      _timer = null;
    } else {
      // Al ritorno, una lettura subito: lo storico può essere vecchio.
      unawaited(_read());
    }
  }

  Future<void> _read() async {
    if (_gone || _inFlight || _away) return;
    _timer?.cancel();
    _timer = null;
    _inFlight = true;
    PromHistoryState? next;
    try {
      next = await _fetch();
    } catch (_) {
      // Il client non lancia mai; una query iniettata potrebbe.
      next = _down(PromFailure.unreachable);
    } finally {
      _inFlight = false;
    }
    if (_gone || next == null) return;
    _errors = next.phase == PromHistoryPhase.live ? 0 : _errors + 1;
    state = next;
    if (!_away) {
      _timer = Timer(_errors >= maxErrors ? afterErrors : every, _tick);
    }
  }

  /// One read; null once nobody watches (the answer is dropped).
  Future<PromHistoryState?> _fetch() async {
    if (_project case final project?) {
      // Un progetto: le sue esecuzioni, senza verdetto (la serie non lo ha).
      final runs = await _query(promProjectRunsByOutcome(project));
      if (_gone) return null;
      return switch (runs) {
        PromOk(:final value, :final at) => PromHistoryState.live(
          runHistoryFrom(value, const [], at: at),
        ),
        PromDown(:final failure) => _down(failure),
      };
    }
    // Una domanda alla volta: la seconda solo se la prima ha risposto.
    final byOutcome = await _query(promRunsByOutcome);
    // Nessuno guarda più: la risposta si lascia cadere, niente seconda.
    if (_gone) return null;
    if (byOutcome case PromOk(:final value, :final at)) {
      final byVerdict = await _query(promRunsByVerdict);
      if (_gone) return null;
      return switch (byVerdict) {
        PromOk(value: final verdicts) => PromHistoryState.live(
          runHistoryFrom(value, verdicts, at: at),
        ),
        PromDown(:final failure) => _down(failure),
      };
    }
    return _down((byOutcome as PromDown).failure);
  }

  void _tick() => unawaited(_read());

  PromHistoryState _down(PromFailure failure) =>
      PromHistoryState.down(failure, history: state.history);
}
