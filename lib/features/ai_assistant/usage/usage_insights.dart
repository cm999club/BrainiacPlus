/// What the ledgers say beyond their sums: which answers really were local,
/// where a project's cloud spend is heading, and what the person could do
/// about it. Pure Dart; the words are the page's.
library;

import '../../../core/services/cloud/cloud_engine_store.dart';
import '../../../core/services/cloud/cloud_spend_ledger.dart';
import 'usage_ledger.dart';
import 'usage_pricing.dart';

/// Slack around an answer's window when it is matched with the cloud calls
/// it made: the two ledgers read the clock at slightly different moments.
const _matchSlack = Duration(seconds: 5);

final _dateSuffix = RegExp(r'-(\d{8}|\d{4}-\d{2}-\d{2})$');

String _modelId(String model) => model.trim().replaceFirst(_dateSuffix, '');

/// [usage] without the answers a project's cloud engine gave: those with a
/// call in [spend] of the same project and model, ended inside the answer's
/// own window. An answer that fell back to the local engine has the local
/// model's name, and stays.
List<UsageRecord> withoutCloudAnswers(
  List<UsageRecord> usage,
  List<CloudSpendRecord> spend,
) {
  if (spend.isEmpty) return usage;
  final calls = <(String, String), List<DateTime>>{};
  for (final s in spend) {
    calls
        .putIfAbsent((
          CloudEngineStore.keyFor(s.project),
          _modelId(s.model),
        ), () => [])
        .add(s.at);
  }
  for (final l in calls.values) {
    l.sort();
  }
  final keys = <String, String>{};
  bool cloud(UsageRecord r) {
    final project = r.project;
    final model = r.model;
    if (project == null || model == null) return false;
    final key = keys[project] ??= CloudEngineStore.keyFor(project);
    final at = calls[(key, _modelId(model))];
    if (at == null) return false;
    final from = r.at
        .subtract(Duration(milliseconds: r.durationMs))
        .subtract(_matchSlack);
    // The first call that ended after the answer began.
    var lo = 0;
    var hi = at.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (at[mid].isBefore(from)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < at.length && !at[lo].isAfter(r.at.add(_matchSlack));
  }

  return [
    for (final r in usage)
      if (!cloud(r)) r,
  ];
}

/// One project's cloud, this month: what it spent, against which cap, and
/// where it is heading.
class CloudBudget {
  const CloudBudget({
    required this.project,
    required this.engine,
    required this.last,
    required this.monthUsd,
    required this.everUsd,
    required this.estimated,
    required this.forecastUsd,
  });

  /// The project's key.
  final String project;

  /// Null when the project no longer uses the cloud.
  final ProjectCloudEngine? engine;

  /// The last call paid; null when it never made one.
  final CloudSpendRecord? last;
  final double monthUsd;
  final double everUsd;
  final bool estimated;

  /// The month's spend at the pace held so far; null when the month is too
  /// young to say, or nothing was spent.
  final double? forecastUsd;

  BudgetState get state => engine == null
      ? BudgetState.ok
      : budgetState(spentUsd: monthUsd, capUsd: engine!.capUsd);

  /// Still under the cap, but not at this pace.
  bool get headingOver =>
      engine != null &&
      state != BudgetState.capReached &&
      (forecastUsd ?? 0) > engine!.capUsd;
}

/// Days of the month before a forecast is worth reading.
const kForecastFromDay = 5;

/// [monthUsd] stretched to the whole month of [now].
double? monthForecastUsd(double monthUsd, DateTime now) {
  if (monthUsd <= 0 || now.day < kForecastFromDay) return null;
  final start = DateTime(now.year, now.month);
  final end = startOfNextMonth(now);
  final gone = now.difference(start).inMinutes;
  return monthUsd * end.difference(start).inMinutes / gone;
}

/// Every project with a cloud engine or a past spend, the dearest this month
/// first.
List<CloudBudget> cloudBudgets(
  List<CloudSpendRecord> spend,
  Map<String, ProjectCloudEngine> engines,
  DateTime now,
) {
  final byProject = <String, List<CloudSpendRecord>>{
    for (final key in engines.keys) key: [],
  };
  for (final r in spend) {
    byProject.putIfAbsent(CloudEngineStore.keyFor(r.project), () => []).add(r);
  }
  return [
    for (final e in byProject.entries)
      () {
        final month = monthToDateUsd(e.value, e.key, now);
        return CloudBudget(
          project: e.key,
          engine: engines[e.key],
          last: e.value.lastOrNull,
          monthUsd: month,
          everUsd: e.value.fold(0, (sum, r) => sum + r.usd),
          estimated: e.value.any((r) => r.estimated),
          forecastUsd: monthForecastUsd(month, now),
        );
      }(),
  ]..sort((a, b) {
    final m = b.monthUsd.compareTo(a.monthUsd);
    return m != 0 ? m : a.project.compareTo(b.project);
  });
}

/// One thing worth doing, most urgent first in [usageAdvice].
sealed class UsageAdvice {
  const UsageAdvice();
}

/// A project met its cap, passed the warning share, or is heading over.
class BudgetAdvice extends UsageAdvice {
  const BudgetAdvice(this.budget);
  final CloudBudget budget;
}

/// Most of the recent work has no power reading and no estimate: the
/// savings shown are higher than the truth.
class UnmeasuredAdvice extends UsageAdvice {
  const UnmeasuredAdvice();
}

/// The electricity price is still the app's guess.
class TariffAdvice extends UsageAdvice {
  const TariffAdvice();
}

/// [thirsty] used [ratio] times the energy of [lean] per token generated.
class ThirstyModelAdvice extends UsageAdvice {
  const ThirstyModelAdvice(this.thirsty, this.lean, this.ratio);
  final String thirsty;
  final String lean;
  final double ratio;
}

/// A model enters the comparison with this much measured work behind it.
const kAdviceMinAnswers = 10;
const kAdviceMinRatio = 1.5;

List<UsageAdvice> usageAdvice({
  required List<UsageRecord> records,
  required UsageSettings settings,
  required List<CloudBudget> budgets,
  required DateTime now,
}) {
  final from = DateTime(now.year, now.month, now.day - 29);
  final recent = [
    for (final r in records)
      if (!r.at.isBefore(from)) r,
  ];
  final all = UsageTotals.of(recent);
  final unmeasured =
      settings.fallbackWatts <= 0 && all.unmeasuredEnergy * 2 > all.answers;

  ThirstyModelAdvice? thirsty;
  final perToken = <(String, double)>[
    for (final e in UsageTotals.groupedBy(
      recent.where((r) => r.energyWh != null),
      (r) => r.model,
    ).entries)
      if (e.key != null &&
          e.value.answers >= kAdviceMinAnswers &&
          e.value.energyWh > 0)
        (e.key!, e.value.energyWh / e.value.completionTokens),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  if (perToken.length > 1) {
    final ratio = perToken.last.$2 / perToken.first.$2;
    if (ratio >= kAdviceMinRatio) {
      thirsty = ThirstyModelAdvice(perToken.last.$1, perToken.first.$1, ratio);
    }
  }

  final hot = [
    for (final b in budgets)
      if (b.engine != null &&
          !b.engine!.localNow(now) &&
          (b.state != BudgetState.ok || b.headingOver))
        b,
  ]..sort((a, b) => b.state.index.compareTo(a.state.index));
  return [
    for (final b in hot) BudgetAdvice(b),
    if (unmeasured) const UnmeasuredAdvice(),
    ?thirsty,
    if (!settings.tariffSet && recent.isNotEmpty && !unmeasured)
      const TariffAdvice(),
  ];
}
