import 'dart:async';
import 'dart:isolate';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_params/model_profile.dart' show ModelUse;
import '../../../core/platform/shell_service.dart';
import '../../../core/services/engine_live.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/services/inference_gate.dart';
import '../../settings/providers/engines_live_provider.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../../settings/providers/model_params_provider.dart';
import '../../../core/services/gpu_metrics_service.dart';
import '../machine/disk_io_probe.dart';
import '../machine/disk_security.dart';
import '../machine/gpu_process_probe.dart';
import '../machine/kernel_probe.dart';
import '../machine/machine_expert.dart';
import '../machine/machine_part.dart';
import '../machine/machine_snapshot.dart';
import '../machine/machine_snapshot_builders.dart';
import '../machine/process_risk.dart';
import '../machine/swap_probe.dart';
import 'gpu_metrics_provider.dart';
import 'machine_history_provider.dart';
import 'machine_probes_provider.dart';
import 'process_controller.dart';
import 'storage_controller.dart';
import 'system_metrics_provider.dart';

/// The top processes for a snapshot, read fresh: the expert can be asked
/// from a page whose list is paused, or from nowhere near a list.
final snapshotProcessesProvider =
    Provider<Future<List<ProcessInfo>> Function(ProcessSort)>((ref) {
      return (sort) async {
        final shell = ShellService();
        try {
          return ProcessController.parsePsOutput(
            await shell.readOutput(sort.command),
          );
        } finally {
          shell.dispose();
        }
      };
    });

/// Reads everything one part's snapshot needs, then hands it to the pure
/// builders. Each probe that fails leaves its section empty instead of
/// failing the whole snapshot: half a picture is still worth reading.
class MachineSnapshotCollector {
  final Ref ref;
  final DateTime Function() now;

  MachineSnapshotCollector(this.ref, {DateTime Function()? now})
    : now = now ?? DateTime.now;

  Future<T> _or<T>(Future<T> Function() read, T fallback) async {
    try {
      return await read();
    } catch (_) {
      return fallback;
    }
  }

  Future<MachineSnapshot> collect(MachinePart part) async {
    final m = ref.read(systemMetricsProvider);
    final history = ref.read(machineHistoryProvider);
    final processes = ref.read(snapshotProcessesProvider);
    switch (part) {
      case MachinePart.cpu:
        final probe = ref.read(processRiskProbeProvider);
        final top = await _or(
          () => processes(ProcessSort.cpu),
          <ProcessInfo>[],
        );
        final risks = await _or(
          () => Isolate.run(probe.scan),
          const <ProcessRisk>[],
        );
        final kernel = await _or<KernelFacts?>(
          () => ref.read(kernelProbeProvider).read(),
          null,
        );
        return cpuSnapshot(
          m: m,
          history: history,
          top: top,
          risks: risks,
          at: now(),
          kernel: kernel,
        );
      case MachinePart.memory:
        final top = await _or(
          () => processes(ProcessSort.memory),
          <ProcessInfo>[],
        );
        final swap = await _or(
          () => ref.read(swapProbeProvider).read(),
          const <SwapUsage>[],
        );
        return memorySnapshot(
          m: m,
          history: history,
          top: top,
          swap: swap,
          at: now(),
        );
      case MachinePart.gpu:
        final cards = await _or(
          () => ref.read(gpuMetricsServiceProvider).readAll(),
          const <GpuMetrics>[],
        );
        final users = await _or(
          () => ref.read(gpuProcessProbeProvider).read(),
          const <GpuProcessUsage>[],
        );
        final engines = await _or<EngineLive?>(
          () => ref.read(engineProbeProvider).read(),
          null,
        );
        return gpuSnapshot(
          cards: cards,
          gpuName: m.gpuName,
          history: history,
          processes: users,
          engines: engines,
          at: now(),
        );
      case MachinePart.disk:
        final storage = ref.read(storageControllerProvider.notifier);
        if (!ref.read(storageControllerProvider).hasValue) {
          await _or(storage.loadAllMountPoints, null);
        }
        final mounts = ref.read(storageControllerProvider).valueOrNull ?? [];
        final security = await _or(
          () => ref.read(diskSecurityProbeProvider).read(),
          const <MountSecurity>[],
        );
        // One second of traffic of its own: the page's live series may not
        // be running (the expert can be asked from the top bar).
        final io = ref.read(diskIoProbeProvider);
        final before = io.read();
        await Future<void>.delayed(const Duration(seconds: 1));
        final rates = diskRates(before, io.read(), const Duration(seconds: 1));
        final dirs = ref.read(directorySizesControllerProvider).valueOrNull;
        return diskSnapshot(
          mounts: mounts,
          security: security,
          rates: rates,
          directories: dirs ?? const [],
          at: now(),
        );
    }
  }
}

final machineSnapshotCollectorProvider = Provider<MachineSnapshotCollector>(
  (ref) => MachineSnapshotCollector(ref),
);

final machineExpertServiceProvider = Provider<MachineExpert>((ref) {
  // The parameters are read at each call, never watched: a slider in
  // Impostazioni → Motore → Parametri del modello must not rebuild the
  // service.
  final source = ref.read(modelParamsSourceProvider);
  return MachineExpert(
    llm: ref.watch(llmClientProvider),
    params: () => source(ModelUse.machineExpert),
    gate: ref.read(inferenceGateProvider),
  );
});

enum ExpertStatus { idle, collecting, thinking, done, stopped, failed }

class MachineExpertState {
  final ExpertStatus status;
  final String report;
  final MachineSnapshot? snapshot;
  final String? error;

  const MachineExpertState({
    this.status = ExpertStatus.idle,
    this.report = '',
    this.snapshot,
    this.error,
  });

  bool get busy =>
      status == ExpertStatus.collecting || status == ExpertStatus.thinking;

  ExpertVerdict get verdict => parseVerdict(report);

  MachineExpertState copyWith({
    ExpertStatus? status,
    String? report,
    MachineSnapshot? snapshot,
    String? error,
  }) => MachineExpertState(
    status: status ?? this.status,
    report: report ?? this.report,
    snapshot: snapshot ?? this.snapshot,
    error: error,
  );
}

/// One expert per part, kept for the session: a report you asked for is
/// still there when you come back to the page.
class MachineExpertNotifier extends StateNotifier<MachineExpertState> {
  final MachinePart part;
  final MachineSnapshotCollector collector;
  final MachineExpert expert;

  StreamSubscription<String>? _subscription;
  CancelToken? _cancel;

  MachineExpertNotifier({
    required this.part,
    required this.collector,
    required this.expert,
  }) : super(const MachineExpertState());

  Future<void> analyze() async {
    if (state.busy) return;
    state = const MachineExpertState(status: ExpertStatus.collecting);
    final MachineSnapshot snapshot;
    try {
      snapshot = await collector.collect(part);
    } catch (e) {
      if (mounted) {
        state = MachineExpertState(
          status: ExpertStatus.failed,
          error: 'Non sono riuscito a leggere ${part.phrase}: $e',
        );
      }
      return;
    }
    if (!mounted || state.status != ExpertStatus.collecting) return;
    state = MachineExpertState(
      status: ExpertStatus.thinking,
      snapshot: snapshot,
    );
    final cancel = CancelToken();
    _cancel = cancel;
    _subscription = expert
        .analyze(snapshot, cancelToken: cancel)
        .listen(
          (chunk) {
            if (mounted) state = state.copyWith(report: state.report + chunk);
          },
          onError: (Object e) {
            if (!mounted) return;
            state = state.copyWith(
              status: ExpertStatus.failed,
              error: 'Il modello non ha risposto: $e',
            );
          },
          onDone: () {
            if (!mounted || state.status != ExpertStatus.thinking) return;
            state = state.copyWith(status: ExpertStatus.done);
          },
          cancelOnError: true,
        );
  }

  /// «Ferma»: what arrived stays, marked as interrupted.
  Future<void> stop() async {
    if (!state.busy) return;
    _cancel?.cancel();
    final sub = _subscription;
    _subscription = null;
    state = state.copyWith(status: ExpertStatus.stopped);
    await sub?.cancel();
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _subscription?.cancel();
    super.dispose();
  }
}

final machineExpertProvider =
    StateNotifierProvider.family<
      MachineExpertNotifier,
      MachineExpertState,
      MachinePart
    >(
      (ref, part) => MachineExpertNotifier(
        part: part,
        collector: ref.read(machineSnapshotCollectorProvider),
        expert: ref.read(machineExpertServiceProvider),
      ),
    );

/// «Fai indagare un agente»: the snapshot to the background queue in plan
/// mode — it investigates and proposes, it does not act. Returns the task
/// id.
Future<String> enqueueMachineInvestigation(Ref ref, MachinePart part) async {
  final snapshot = await ref
      .read(machineSnapshotCollectorProvider)
      .collect(part);
  return ref
      .read(backgroundAgentQueueProvider.notifier)
      .enqueue(agentInvestigationPrompt(snapshot), planMode: true);
}

/// The same, from a widget.
final machineInvestigationProvider =
    Provider<Future<String> Function(MachinePart)>(
      (ref) =>
          (part) => enqueueMachineInvestigation(ref, part),
    );
