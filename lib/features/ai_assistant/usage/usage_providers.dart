import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/gpu_metrics_service.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../knowledge/graph_recorder.dart';
import '../models/answer_stats.dart';
import 'gpu_energy_meter.dart';
import 'usage_insights.dart';
import 'usage_ledger.dart';
import 'usage_pricing.dart';

/// Samples the discrete GPU's power from the moment something needs it.
/// Read by the chat controller provider at startup so the meter is already
/// running when the first answer arrives.
final gpuEnergyMeterProvider = Provider<GpuEnergyMeter>((ref) {
  final service = GpuMetricsService();
  final meter = GpuEnergyMeter(
    readWatts: () async => (await service.readPrimary())?.powerWatts,
  )..start();
  ref.onDispose(meter.stop);
  return meter;
});

final usageLedgerProvider = Provider<UsageLedger>(
  (ref) => JsonlUsageLedger(() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/usage_ledger.jsonl');
  }),
);

/// The whole ledger in memory: a few hundred bytes per answer, years of use
/// stay in the megabytes. New rows are appended to disk and to the state.
class UsageRecordsNotifier extends StateNotifier<List<UsageRecord>> {
  final UsageLedger _ledger;
  late final Future<void> _ready = _load();

  UsageRecordsNotifier(this._ledger) : super(const []) {
    _ready.ignore();
  }

  Future<void> _load() async {
    try {
      final all = await _ledger.readAll();
      if (mounted) state = all;
    } catch (_) {
      // Unreadable ledger: start empty, keep appending.
    }
  }

  Future<void> add(UsageRecord record) async {
    // After the load, or the history read from disk would overwrite it.
    await _ready;
    if (mounted) state = [...state, record];
    try {
      await _ledger.append(record);
    } catch (_) {
      // Telemetry never breaks a chat: the row is lost, the answer is not.
    }
  }
}

final usageRecordsProvider =
    StateNotifierProvider<UsageRecordsNotifier, List<UsageRecord>>(
      (ref) => UsageRecordsNotifier(ref.watch(usageLedgerProvider)),
    );

/// The rows the local engines wrote. The ledger takes every answer, also the
/// ones a project's cloud engine gave: those cost real money, and counting
/// them as money saved would be the opposite of the truth.
final localUsageRecordsProvider = Provider<List<UsageRecord>>(
  (ref) => withoutCloudAnswers(
    ref.watch(usageRecordsProvider),
    ref.watch(cloudSpendRecordsProvider),
  ),
);

double? _energyFor(Ref ref, DateTime end, int durationMs) {
  try {
    return ref
        .read(gpuEnergyMeterProvider)
        .energyWhBetween(end.subtract(Duration(milliseconds: durationMs)), end);
  } catch (_) {
    return null;
  }
}

/// Ledger row for a finished chat answer.
void recordAnswerUsage(Ref ref, AnswerStats stats, {String? project}) {
  try {
    final now = DateTime.now();
    final record = UsageRecord.fromAnswer(
      stats,
      at: now,
      project: project,
      energyWh: _energyFor(ref, now, stats.totalMs),
    );
    if (record != null) ref.read(usageRecordsProvider.notifier).add(record);
  } catch (_) {}
}

/// Which model served the last call. RunMeta doesn't carry it; the run that
/// just ended was the last thing on the (serial) GPU, so the client knows.
final usageModelNameProvider = Provider<String? Function()>(
  (ref) =>
      () => ref.read(llmClientProvider).lastModel,
);

/// The whole GPU's energy over [meta]'s window `[start, start + duration]`,
/// in Wh; null when no sample falls in it. Not the run's own energy: the
/// window counts other work on the GPU too (F4 spec, D9). Never for a
/// team's parent, whose window contains its subtasks'.
double? runEnergyWh(Ref ref, RunMeta meta) {
  if (meta.isContainer) return null;
  final end = meta.startedAt.add(Duration(milliseconds: meta.durationMs));
  return _energyFor(ref, end, meta.durationMs);
}

/// Ledger row for a finished agent run (inline, background, team), with
/// the energy the knowledge graph read when it recorded the run
/// ([RunMeta.energyWh]): one reading, so the row and the run's node agree.
///
/// None for a team's parent: it is a container, and its subtasks have
/// their own rows (spec F4, D15). Its row summed theirs, so the «Consumi»
/// page counted every team token twice.
void recordRunUsage(Ref ref, RunMeta meta) {
  if (meta.isContainer) return;
  try {
    final out = meta.completionTokens;
    if (out == null || out <= 0) return;
    // The model of the run's own client when the run says it; the app-wide
    // client's otherwise (older callers).
    String? model = meta.model;
    if (model == null) {
      try {
        model = ref.read(usageModelNameProvider)();
      } catch (_) {}
    }
    final record = UsageRecord.fromRun(
      meta,
      model: model,
      energyWh: meta.energyWh,
    );
    if (record != null) ref.read(usageRecordsProvider.notifier).add(record);
  } catch (_) {}
}

class UsageSettingsNotifier extends StateNotifier<UsageSettings> {
  static const _key = 'usage_settings_v1';

  /// The person changed something before the stored settings were read: what
  /// they chose wins.
  bool _changed = false;

  UsageSettingsNotifier() : super(UsageSettings.defaults) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null && mounted && !_changed) {
        state = UsageSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  Future<void> update(UsageSettings next) async {
    _changed = true;
    state = next;
    try {
      await (await SharedPreferences.getInstance()).setString(
        _key,
        jsonEncode(next.toJson()),
      );
    } catch (_) {}
  }
}

final usageSettingsProvider =
    StateNotifierProvider<UsageSettingsNotifier, UsageSettings>(
      (ref) => UsageSettingsNotifier(),
    );
