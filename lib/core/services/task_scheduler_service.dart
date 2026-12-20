import 'dart:async';

import 'package:cron/cron.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/automation/models/automation.dart';
import '../../features/automation/models/automation_enums.dart';

/// The clock the scheduler runs on. Abstracted so tests fire a schedule on
/// demand instead of waiting for a real minute to tick over.
abstract class SchedulerBackend {
  /// Registers [task] on [cronExpression]. Returns a handle for [cancel].
  /// Throws when the expression is not valid cron.
  Object schedule(String cronExpression, Future<void> Function() task);

  void cancel(Object handle);

  void close();
}

/// The real backend: package:cron.
class CronSchedulerBackend implements SchedulerBackend {
  final Cron _cron = Cron();

  @override
  Object schedule(String cronExpression, Future<void> Function() task) =>
      _cron.schedule(Schedule.parse(cronExpression), task);

  @override
  void cancel(Object handle) => (handle as ScheduledTask).cancel();

  @override
  void close() => _cron.close();
}

/// An automation is due to be scheduled when the user actually asked for it
/// to run on its own: a real cron expression, active, not a template, and
/// not paused. Pure — the reconciliation logic is tested without a clock.
List<Automation> schedulableAutomations(List<Automation> all) => [
  for (final a in all)
    if (!a.isTemplate &&
        a.isActive &&
        a.status != AutomationStatus.paused &&
        (a.cronSchedule?.trim().isNotEmpty ?? false))
      a,
];

/// One cron job of a group: an id the owner knows it by, and when it runs.
typedef ScheduledJob = ({String id, String cron});

/// The group the user's automations live in. [TaskSchedulerService.sync] is
/// [TaskSchedulerService.syncGroup] on this group.
const String kAutomationsJobGroup = 'automations';

/// A job as the scheduler holds it: ids are only unique inside their group.
typedef _JobKey = ({String group, String id});

/// Runs cron jobs, in named groups.
///
/// Historically this class parsed the cron correctly and then did nothing:
/// the scheduled callback only printed. The Automation UI offered schedules,
/// the engine could execute them, and the two were never connected — so a
/// "scheduled" automation never ran. [sync] is that connection.
///
/// Jobs belong to a group and a sync reconciles its own group only. At
/// «Solo su richiesta» the automations sync an empty list, which is how they
/// switch off; with one flat set of jobs that would also have cancelled any
/// job another owner (the news refresh) had scheduled.
class TaskSchedulerService {
  final SchedulerBackend _backend;

  TaskSchedulerService({SchedulerBackend? backend})
    : _backend = backend ?? CronSchedulerBackend();

  /// Handle + the cron it was created from, so a changed expression is
  /// rescheduled instead of silently keeping the old cadence.
  final Map<_JobKey, ({Object handle, String cron})> _scheduled = {};

  /// Jobs currently executing — a slow job must not be started again by the
  /// next tick while it is still running.
  final Set<_JobKey> _running = {};

  /// Expressions the backend refused, with the reason. Surfaced so a typo in
  /// a cron field is visible instead of being a silent no-op.
  final Map<_JobKey, String> _invalid = {};

  /// Every scheduled job, whatever its group.
  int get activeTaskCount => _scheduled.length;

  /// Ids scheduled in [group].
  Iterable<String> scheduledIdsIn(String group) => [
    for (final key in _scheduled.keys)
      if (key.group == group) key.id,
  ];

  /// Expressions [group] asked for that the backend refused, by job id.
  Map<String, String> invalidIn(String group) => {
    for (final entry in _invalid.entries)
      if (entry.key.group == group) entry.key.id: entry.value,
  };

  // The automations group, under the names it always had.
  Iterable<String> get scheduledIds => scheduledIdsIn(kAutomationsJobGroup);
  Map<String, String> get invalid => invalidIn(kAutomationsJobGroup);
  bool isScheduled(String id) =>
      _scheduled.containsKey((group: kAutomationsJobGroup, id: id));
  bool isRunning(String id) =>
      _running.contains((group: kAutomationsJobGroup, id: id));

  /// Brings the live schedules of [group] in line with [jobs]: adds what is
  /// new, drops what disappeared, and reschedules what changed its
  /// expression. Other groups are never touched. Safe to call on every change.
  ///
  /// [onFire] is bound when a job is added or re-timed: a job kept as it is
  /// keeps the callback it was scheduled with.
  void syncGroup(
    String group,
    List<ScheduledJob> jobs, {
    required Future<void> Function(String id) onFire,
  }) {
    final wanted = {for (final job in jobs) job.id: job.cron.trim()};

    // Gone, or re-timed → cancel first.
    for (final key in _scheduled.keys.toList()) {
      if (key.group != group) continue;
      if (wanted[key.id] != _scheduled[key]!.cron) _cancel(key);
    }
    // A refusal is only worth showing while its job is still asked for.
    _invalid.removeWhere(
      (key, _) => key.group == group && !wanted.containsKey(key.id),
    );

    for (final entry in wanted.entries) {
      final key = (group: group, id: entry.key);
      if (_scheduled.containsKey(key)) continue;
      _schedule(key, entry.value, onFire);
    }
  }

  /// Brings the live schedules of the automations in line with [automations]
  /// (see [syncGroup]): what is paused or gone is dropped, and a changed
  /// expression is rescheduled.
  void sync(
    List<Automation> automations, {
    required Future<void> Function(String automationId) onFire,
  }) => syncGroup(kAutomationsJobGroup, [
    for (final a in schedulableAutomations(automations))
      (id: a.id, cron: a.cronSchedule!),
  ], onFire: onFire);

  void _schedule(
    _JobKey key,
    String cron,
    Future<void> Function(String id) onFire,
  ) {
    try {
      final handle = _backend.schedule(cron, () async {
        // Overlap guard: a run still in flight owns this job.
        if (!_running.add(key)) return;
        try {
          await onFire(key.id);
        } catch (_) {
          // A failing job must not kill its own schedule; what it has to say
          // about the failure, onFire says.
        } finally {
          _running.remove(key);
        }
      });
      _scheduled[key] = (handle: handle, cron: cron);
      _invalid.remove(key);
    } catch (e) {
      _invalid[key] = '$e';
    }
  }

  void cancelAutomation(String automationId) =>
      _cancel((group: kAutomationsJobGroup, id: automationId));

  void _cancel(_JobKey key) {
    final entry = _scheduled.remove(key);
    if (entry != null) _backend.cancel(entry.handle);
  }

  void dispose() {
    for (final entry in _scheduled.values) {
      _backend.cancel(entry.handle);
    }
    _scheduled.clear();
    _running.clear();
    _invalid.clear();
    _backend.close();
  }
}

/// The app's single scheduler.
final taskSchedulerProvider = Provider<TaskSchedulerService>((ref) {
  final service = TaskSchedulerService();
  ref.onDispose(service.dispose);
  return service;
});
