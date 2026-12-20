/// The state of the per-project cloud engines (spec
/// 2026-11-20-cloud-engine-keys): which projects use one, what they spent
/// this month, and the injection points the tests replace.
library;

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show HttpClientAdapter;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/cloud/cloud_engine_store.dart';
import '../../../core/services/cloud/cloud_errors.dart';
import '../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../core/services/notification_service.dart';
import 'extended_settings_provider.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// `~/.brainiac/cloud_engines.json`.
final cloudEngineStoreProvider = Provider<CloudEngineStore>(
  (ref) => const CloudEngineStore(),
);

/// Every project's cloud engine, by its key ([CloudEngineStore.keyFor]).
/// Only the app writes it, through [CloudEnginesNotifier.set].
class CloudEnginesNotifier
    extends StateNotifier<Map<String, ProjectCloudEngine>> {
  CloudEnginesNotifier(this._store) : super(_store.readAll());

  final CloudEngineStore _store;

  /// [engine] for [projectPath]; null turns the cloud off. False when the
  /// file could not be written, and then nothing changes.
  bool set(String projectPath, ProjectCloudEngine? engine) {
    if (!_store.write(projectPath, engine)) return false;
    final key = CloudEngineStore.keyFor(projectPath);
    final next = {...state}..remove(key);
    if (engine != null) next[key] = engine;
    state = next;
    return true;
  }
}

final cloudEnginesProvider =
    StateNotifierProvider<
      CloudEnginesNotifier,
      Map<String, ProjectCloudEngine>
    >((ref) => CloudEnginesNotifier(ref.watch(cloudEngineStoreProvider)));

/// The clock of the cap and of «continua in locale questo mese».
final cloudClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The cloud engine [projectPath] uses now: null without a project, without
/// a choice, or while the project is exempted to the local engine.
final projectCloudEngineProvider =
    Provider.family<ProjectCloudEngine?, String?>((ref, projectPath) {
      if (projectPath == null || projectPath.trim().isEmpty) return null;
      final engine = ref.watch(
        cloudEnginesProvider.select(
          (all) => all[CloudEngineStore.keyFor(projectPath)],
        ),
      );
      if (engine == null) return null;
      final now = ref.watch(cloudClockProvider)();
      if (engine.localNow(now)) {
        // The exemption ends on its own, also with the app left open.
        final ends = Timer(
          engine.localUntil!.difference(now),
          ref.invalidateSelf,
        );
        ref.onDispose(ends.cancel);
        return null;
      }
      return engine;
    });

/// `~/.brainiac/cloud_spend.jsonl`.
final cloudSpendLedgerProvider = Provider<CloudSpendLedger>(
  (ref) => JsonlCloudSpendLedger(
    () async => File('${userHomeDir() ?? ''}/.brainiac/cloud_spend.jsonl'),
  ),
);

/// The spend history: read once, then grown by every call the bridges
/// record (they write the ledger themselves).
class CloudSpendNotifier extends StateNotifier<List<CloudSpendRecord>> {
  CloudSpendNotifier(this._ledger, {this.onAdded}) : super(const []) {
    _load();
  }

  final CloudSpendLedger _ledger;

  /// After each [add], with the whole history: the 80 % warning.
  final void Function(List<CloudSpendRecord> all, CloudSpendRecord added)?
  onAdded;
  final List<CloudSpendRecord> _early = [];
  bool _loaded = false;
  late Future<bool> _reading;

  /// Whether the history was read: true once it was, false when the file
  /// could not be read (the next ask tries again). The cap gate waits for
  /// it: until then the month's spend is not known.
  Future<bool> ensureLoaded() async {
    if (await _reading) return true;
    if (!mounted) return false;
    _reading = _read();
    return _reading;
  }

  void _load() => _reading = _read();

  Future<bool> _read() async {
    List<CloudSpendRecord> stored;
    try {
      stored = await _ledger.readAll();
    } catch (_) {
      return false;
    }
    if (!mounted) return false;
    // A record added while the file was read is in the file too: once.
    final seen = {for (final r in stored) _id(r)};
    state = [
      ...stored,
      for (final r in _early)
        if (!seen.contains(_id(r))) r,
    ];
    _loaded = true;
    return true;
  }

  static String _id(CloudSpendRecord r) =>
      '${r.at.toIso8601String()}|${r.project}|${r.model}|${r.usd}';

  /// One call the bridge just recorded.
  void add(CloudSpendRecord record) {
    if (!_loaded) _early.add(record);
    state = [...state, record];
    try {
      onAdded?.call(state, record);
    } catch (_) {
      // A warning that fails must not lose the record.
    }
  }
}

final cloudSpendRecordsProvider =
    StateNotifierProvider<CloudSpendNotifier, List<CloudSpendRecord>>((ref) {
      // The container, not `ref`: the callback runs long after this build.
      final container = ref.container;
      return CloudSpendNotifier(
        ref.watch(cloudSpendLedgerProvider),
        onAdded: (all, added) => _warnOncePerMonth(container, all, added),
      );
    });

/// Where the 80 % warning goes: a snackbar on any screen and, with
/// «Notifiche di sistema» on, the desktop's notification. Tests put a list
/// here.
final cloudWarningSinkProvider = Provider<void Function(String message)>((ref) {
  final container = ref.container;
  return (message) {
    showGlobalSnack(message);
    unawaited(_notifyDesktop(container, message));
  };
});

Future<void> _notifyDesktop(ProviderContainer container, String message) async {
  try {
    // Read at the moment of the warning, like the health guard does.
    if (!container.read(extendedSettingsProvider).notificationsEnabled) {
      return;
    }
    await container
        .read(systemNotifierProvider)
        .show(title: 'BrainiacPlus — Spesa cloud', body: message);
  } catch (_) {
    // Best-effort: a notification never touches the spend.
  }
}

/// The warning at [kCloudWarnShare] of the cap, once per calendar month and
/// project: the month is saved in the project's choice (`warnedMonth`), so
/// it holds across restarts. A single call that jumps past the cap says the
/// cap instead.
void _warnOncePerMonth(
  ProviderContainer container,
  List<CloudSpendRecord> all,
  CloudSpendRecord added,
) {
  final key = CloudEngineStore.keyFor(added.project);
  final engine = container.read(cloudEnginesProvider)[key];
  if (engine == null) return;
  final now = container.read(cloudClockProvider)();
  final month = monthKey(now);
  if (engine.warnedMonth == month) return;
  final spent = monthToDateUsd(all, key, now);
  final state = budgetState(spentUsd: spent, capUsd: engine.capUsd);
  if (state == BudgetState.ok) return;
  container
      .read(cloudEnginesProvider.notifier)
      .set(key, engine.copyWith(warnedMonth: month));
  container.read(cloudWarningSinkProvider)(
    state == BudgetState.capReached
        ? CloudCapReached(capUsd: engine.capUsd, spentUsd: spent).message
        : cloudWarningMessage(spentUsd: spent, capUsd: engine.capUsd),
  );
}

/// A call of a project met its monthly cap: the project's chat shows the
/// card that asks what to do. [projectPath] is the project's key
/// ([CloudEngineStore.keyFor]).
class CloudCapNotice {
  const CloudCapNotice({
    required this.projectPath,
    required this.capUsd,
    required this.spentUsd,
  });

  final String projectPath;
  final double capUsd;
  final double spentUsd;
}

/// The projects whose last call met the cap, by key: raised by the cloud
/// client's gate (chat, agent, background or research alike), cleared by
/// the card's actions. One per project: two projects at their cap keep
/// their own card.
class CloudCapNotices extends StateNotifier<Map<String, CloudCapNotice>> {
  CloudCapNotices() : super(const {});

  void raise(CloudCapNotice notice) =>
      state = {...state, notice.projectPath: notice};

  void clear(String projectPath) {
    final key = CloudEngineStore.keyFor(projectPath);
    if (!state.containsKey(key)) return;
    state = {...state}..remove(key);
  }
}

final cloudCapNoticesProvider =
    StateNotifierProvider<CloudCapNotices, Map<String, CloudCapNotice>>(
      (ref) => CloudCapNotices(),
    );

/// What [projectPath] spent this calendar month, in dollars.
final projectMonthSpendProvider = Provider.family<double, String>(
  (ref, projectPath) => monthToDateUsd(
    ref.watch(cloudSpendRecordsProvider),
    projectPath,
    ref.watch(cloudClockProvider)(),
  ),
);

/// The network under the cloud bridges: null is the real one. Tests put a
/// fake wire here.
final cloudInnerAdapterProvider = Provider<HttpClientAdapter?>((ref) => null);
