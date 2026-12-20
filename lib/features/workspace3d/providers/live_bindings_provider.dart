import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/inference_activity_provider.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../dashboard/controllers/gpu_metrics_provider.dart';
import '../../dashboard/controllers/system_metrics_provider.dart';
import '../live/live_readings.dart';
import '../scene/components.dart';
import 'workspace_scene_provider.dart';

/// The sources some drawn object of the room shows, one bit per
/// [BindingSource] (`1 << index`). An int, so it notifies only when the set
/// of sources changes, not at every edit of the room.
final boundSourcesProvider = Provider<int>(
  (ref) => boundSourcesMask(
    ref.watch(workspaceSceneProvider.select((v) => v.drawable)),
  ),
);

/// Whether the model has a call open (anyone's, the chat's included).
///
/// It listens to the meter and changes only when `busy` does: a model
/// writing at any speed publishes a frame every 250 ms, and none of those
/// frames reaches the room unless a call opens or the last one ends (the
/// same filter as `officePhaseProvider`).
final liveGeneratingProvider = Provider<bool>((ref) {
  final meter = ref.watch(inferenceActivityProvider);
  void changed() {
    final next = meter.value.busy;
    if (next != ref.state) ref.state = next;
  }

  meter.addListener(changed);
  ref.onDispose(() => meter.removeListener(changed));
  return meter.value.busy;
});

/// What the app measures now, for the bound sources only: a source no
/// object shows is never watched (the GPU is not even read without a GPU
/// binding), and each one is watched through `.select`, so an unrelated
/// field of the same reading does not wake the room.
final liveReadingsProvider = Provider<LiveReadings>((ref) {
  final mask = ref.watch(boundSourcesProvider);
  if (mask == 0) return const LiveReadings();
  bool bound(BindingSource s) => mask & (1 << s.index) != 0;

  double? system(double Function(SystemMetrics m) pick) => ref.watch(
    systemMetricsProvider.select((m) => m.hasReading ? pick(m) : null),
  );

  final running = bound(BindingSource.agentsRunning);
  return LiveReadings(
    cpu: bound(BindingSource.cpu) ? system((m) => m.cpuUsage) : null,
    memory: bound(BindingSource.memory) ? system((m) => m.memoryUsage) : null,
    disk: bound(BindingSource.disk) ? system((m) => m.diskUsage) : null,
    gpu: bound(BindingSource.gpu)
        ? ref.watch(
            gpuMetricsProvider.select((g) => g?.busyPercent?.toDouble()),
          )
        : null,
    agentsRunning: running
        ? ref.watch(
            backgroundAgentQueueProvider.select(
              (s) =>
                  s.tasks.where((t) => t.status == TaskStatus.running).length,
            ),
          )
        : 0,
    waitingForChat: running
        ? ref.watch(
            backgroundAgentQueueProvider.select((s) => s.waitingForChat),
          )
        : false,
    agentsQueued: bound(BindingSource.agentsQueued)
        ? ref.watch(
            backgroundAgentQueueProvider.select(
              (s) => s.tasks.where((t) => t.status == TaskStatus.queued).length,
            ),
          )
        : 0,
    generating: bound(BindingSource.generating)
        ? ref.watch(liveGeneratingProvider)
        : false,
  );
});

/// How each bound object of the room looks now. Equal looks do not notify
/// (`Provider` compares with `==`): two readings in the same bucket leave
/// the room alone, a new bucket repaints it once.
final bindingLooksProvider = Provider<BindingLooks>(
  (ref) => bindingLooks(
    ref.watch(workspaceSceneProvider.select((v) => v.drawable)),
    ref.watch(liveReadingsProvider),
  ),
);
