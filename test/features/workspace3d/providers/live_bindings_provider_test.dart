import 'dart:async';

import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/providers/live_bindings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../dashboard/dashboard_fakes.dart';
import '../fake_workspace_store.dart';

/// Le metriche di sistema senza polling, mosse dal test.
class TestMetrics extends SystemMetricsNotifier {
  TestMetrics(double cpu)
    : super.withoutPolling(
        SystemMetrics.initial().copyWith(totalMemoryMB: 32000, cpuUsage: cpu),
      );

  void cpu(double v) => state = state.copyWith(cpuUsage: v);
}

SceneEntity lamp(String id, BindingSource source, double x) => SceneEntity(
  id: id,
  components: [
    Placement(pos: Vec3(x, 0.25, 2.5)),
    const Shape(),
    DataBinding(
      source: source,
      target: BindingTarget.emissive,
      min: kBindingDefaults[source]!.min,
      max: kBindingDefaults[source]!.max,
    ),
  ],
);

WorkspaceState roomWith(List<SceneEntity> entities) {
  var s = WorkspaceState.empty;
  for (final e in entities) {
    s = s.withUserOp(AddEntity(e));
  }
  return s;
}

Future<void> turns() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late InferenceActivity meter;
  late TestMetrics metrics;
  var gpuReads = 0;
  var systemReads = 0;

  setUp(() {
    meter = InferenceActivity(frame: Duration.zero);
    metrics = TestMetrics(38);
    gpuReads = 0;
    systemReads = 0;
  });

  Future<ProviderContainer> room(
    List<SceneEntity> entities, {
    List<Override> extra = const [],
  }) async {
    final c = ProviderContainer(
      overrides: [
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(WorkspaceLoad(roomWith(entities))),
        ),
        boardTileTypeIdsProvider.overrideWithValue(const {}),
        inferenceActivityProvider.overrideWithValue(meter),
        systemMetricsProvider.overrideWith((ref) {
          systemReads++;
          return metrics;
        }),
        gpuMetricsProvider.overrideWith((ref) {
          gpuReads++;
          return GpuMetricsNotifier.withoutPolling(
            GpuMetricsService(drmRoot: '/nonexistent-drm'),
            initial: const GpuMetrics(cardId: 'card1', busyPercent: 14),
          );
        }),
        ...extra,
      ],
    );
    addTearDown(c.dispose);
    await c.read(workspaceSceneProvider.notifier).ready;
    return c;
  }

  test('senza collegamenti non si legge nessuna misura', () async {
    final c = await room(const []);
    c.listen(bindingLooksProvider, (_, _) {});
    expect(c.read(boundSourcesProvider), 0);
    expect(c.read(bindingLooksProvider).byEntity, isEmpty);
    expect(c.read(liveReadingsProvider), const LiveReadings());
    expect(gpuReads, 0);
    expect(systemReads, 0);
  });

  test('la gpu si legge solo quando un mobile la mostra', () async {
    final c = await room([lamp('lampada', BindingSource.cpu, 2.5)]);
    c.listen(bindingLooksProvider, (_, _) {});
    expect(c.read(bindingLooksProvider).byEntity['lampada']!.words, 'CPU 40 %');
    expect(gpuReads, 0);

    final g = await room([lamp('scheda', BindingSource.gpu, 2.5)]);
    g.listen(bindingLooksProvider, (_, _) {});
    final look = g.read(bindingLooksProvider).byEntity['scheda']!;
    expect(look.words, 'GPU 15 %');
    expect(look.level, 1);
    expect(gpuReads, 1);
  });

  test('la stanza sente solo il cambio di secchio', () async {
    final c = await room([lamp('lampada', BindingSource.cpu, 2.5)]);
    var calls = 0;
    c.listen(bindingLooksProvider, (_, _) => calls++);
    expect(c.read(bindingLooksProvider).byEntity['lampada']!.level, 4);

    // 38 → 42: livello 4 e «CPU 40 %» tutte e due le volte.
    metrics.cpu(42);
    await turns();
    expect(calls, 0);

    // 42 → 47: livello 5, «CPU 45 %».
    metrics.cpu(47);
    await turns();
    expect(calls, 1);
    final look = c.read(bindingLooksProvider).byEntity['lampada']!;
    expect(look.level, 5);
    expect(look.words, 'CPU 45 %');
  });

  test('il modello che genera cambia solo quando cambia «busy»', () async {
    final c = await room(const []);
    final seen = <bool>[];
    c.listen(liveGeneratingProvider, (_, next) => seen.add(next));
    expect(c.read(liveGeneratingProvider), isFalse);

    final call = meter.begin(url: 'http://127.0.0.1:8081', model: 'q');
    expect(seen, [true]);

    var frames = 0;
    void frame() => frames++;
    meter.addListener(frame);
    for (var i = 0; i < 10; i++) {
      call.onEvent({
        'choices': [
          {
            'delta': {'content': 'parola '},
          },
        ],
      });
    }
    meter.removeListener(frame);
    expect(frames, greaterThanOrEqualTo(10));
    expect(seen, [true]);

    call.end(CallEnd.ok);
    expect(seen, [true, false]);
  });

  test('agenti al lavoro e in coda dalla coda, se collegati', () async {
    final hold = Completer<AgentRunResult>();
    addTearDown(() {
      if (!hold.isCompleted) {
        hold.complete(
          const AgentRunResult(steps: [], completed: true, iterations: 0),
        );
      }
    });
    final queue = memAgentQueue(
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) => hold.future,
    );
    final c = await room(
      [
        lamp('lampada', BindingSource.agentsRunning, -2.5),
        lamp('coda', BindingSource.agentsQueued, 2.5),
      ],
      extra: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
    );
    c.read(backgroundAgentQueueProvider);
    await agentQueueRestored(queue);
    c.listen(bindingLooksProvider, (_, _) {});

    queue.enqueue('primo');
    queue.enqueue('secondo');
    queue.enqueue('terzo');
    await turns();
    final looks = c.read(bindingLooksProvider).byEntity;
    expect(looks['lampada']!.words, 'Agenti al lavoro: 1');
    expect(looks['lampada']!.level, 10);
    expect(looks['coda']!.words, 'In coda: 2');
    expect(looks['coda']!.level, 4);
    expect(systemReads, 0);
    expect(gpuReads, 0);
  });
}
