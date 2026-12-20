import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/run_verdict.dart';
import 'agent_runs_provider.dart';

/// What the assistant did while you were not watching.
///
/// The most important question about something that listens all day and runs
/// work on a schedule is "what happened". JarvisAI answers it with a 24-hour
/// recap; ours can go one better, because every run now carries a verdict and
/// a stop code — so the answer is not "three failures" but "three failures,
/// all because the model was off".
class DayRecap {
  final int total;
  final int passed;
  final int withConditions;
  final int blocked;
  final int failed;

  /// The reason that came up most among the runs that did not simply pass,
  /// and how many times. Null when everything went well.
  final ({StopCode code, int count})? dominantReason;

  /// Runs whose verdict predates the ledger: counted, never guessed at.
  final int unclassified;

  const DayRecap({
    required this.total,
    required this.passed,
    required this.withConditions,
    required this.blocked,
    required this.failed,
    required this.unclassified,
    this.dominantReason,
  });

  bool get isEmpty => total == 0;

  /// True when nothing needs looking at.
  bool get allClear => failed == 0 && withConditions == 0;

  /// One sentence, in the terms you would ask the question.
  String get headline {
    if (isEmpty) return 'Niente da riferire nelle ultime 24 ore.';
    final runs = total == 1 ? 'una run' : '$total run';
    if (allClear) return 'In 24 ore: $runs, tutte a posto.';

    final parts = <String>[
      if (failed > 0) '$failed fallit${failed == 1 ? 'a' : 'e'}',
      if (withConditions > 0) '$withConditions con riserva',
      if (blocked > 0) '$blocked bloccat${blocked == 1 ? 'a' : 'e'}',
    ];
    return 'In 24 ore: $runs — ${parts.join(', ')}.';
  }

  /// The reason, when one dominates. Empty when there is nothing to name.
  String get reasonLine {
    final reason = dominantReason;
    if (reason == null) return '';
    final times = reason.count == 1 ? 'una volta' : '${reason.count} volte';
    return 'Motivo più frequente: ${reason.code.label} ($times).';
  }
}

/// Summarises [runs] over the window ending at [now].
///
/// Pure, so the arithmetic that decides whether your day looks fine is
/// testable without a graph, a clock or a screen.
DayRecap summariseDay(
  List<AgentRunInfo> runs, {
  required DateTime now,
  Duration window = const Duration(hours: 24),
}) {
  final since = now.subtract(window);
  final recent = runs.where((r) {
    final at = r.startedAt;
    // No timestamp means it cannot be placed in the window. Counting it
    // anyway would inflate today with runs from any day at all.
    return at != null && at.isAfter(since) && !at.isAfter(now);
  }).toList();

  var passed = 0;
  var withConditions = 0;
  var blocked = 0;
  var failed = 0;
  var unclassified = 0;
  final reasons = <StopCode, int>{};

  for (final run in recent) {
    switch (run.verdict) {
      case RunVerdict.passed:
        passed++;
      case RunVerdict.passedWithConditions:
        withConditions++;
      case RunVerdict.blocked:
        blocked++;
      case RunVerdict.failed:
        failed++;
      case null:
        unclassified++;
    }
    final code = run.stopCode;
    if (code != null && code != StopCode.done) {
      reasons[code] = (reasons[code] ?? 0) + 1;
    }
  }

  ({StopCode code, int count})? dominant;
  for (final entry in reasons.entries) {
    if (dominant == null || entry.value > dominant.count) {
      dominant = (code: entry.key, count: entry.value);
    }
  }

  return DayRecap(
    total: recent.length,
    passed: passed,
    withConditions: withConditions,
    blocked: blocked,
    failed: failed,
    unclassified: unclassified,
    dominantReason: dominant,
  );
}

/// The clock the recap reads. Injected so a test is not at the mercy of
/// whatever time it happens to run at.
final recapClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final dayRecapProvider = Provider<DayRecap>((ref) {
  final runs = ref.watch(agentRunsProvider);
  return summariseDay(runs, now: ref.watch(recapClockProvider)());
});
