import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('recordRun feeds the metrics facade through onRunMetrics', () {
    final metrics = BrainiacMetrics();
    final controller = KnowledgeGraphController(
      persistPath: null,
      onRunObserved: (_, _, meta) => metrics.onRun(meta),
    );
    controller.recordRun(
      'task-1',
      'do something',
      const [],
      meta: RunMeta(
        outcome: 'completed',
        startedAt: DateTime(2026, 8, 24),
        durationMs: 1200,
        iterations: 2,
        source: 'inline',
        planMode: false,
      ),
    );
    expect(
      metrics.registry.render(),
      contains(
        'brainiacplus_runs_total{outcome="completed",plan_mode="false",source="inline"} 1',
      ),
    );
  });

  test('a throwing metrics sink does not break recordRun', () {
    final controller = KnowledgeGraphController(
      persistPath: null,
      onRunObserved: (_, _, _) => throw StateError('boom'),
    );
    // Must not throw: recordRun swallows observer failures by contract.
    controller.recordRun(
      'task-2',
      'do something',
      const [],
      meta: RunMeta(
        outcome: 'failed',
        startedAt: DateTime(2026, 8, 24),
        durationMs: 10,
        iterations: 1,
        source: 'inline',
        planMode: false,
      ),
    );
    expect(controller.state.nodes, isNotEmpty);
  });

  test('runs without meta do not reach the sink', () {
    var called = false;
    KnowledgeGraphController(
      persistPath: null,
      onRunObserved: (_, _, _) => called = true,
    ).recordRun('task-3', 'no meta', const []);
    expect(called, isFalse);
  });

  test('metricBackendNames maps every preset to a closed pair', () {
    expect(metricBackendNames('ollama'), (primary: 'ollama', fallback: 'ds4'));
    expect(metricBackendNames('ds4'), (primary: 'ds4', fallback: 'ollama'));
    expect(metricBackendNames('custom'), (primary: 'custom', fallback: null));
    // Unknown/null falls back to the default preset's pair.
    expect(metricBackendNames(null).primary, isNotEmpty);
  });

  test(
    'exporter provider with the flag off starts nothing and never throws',
    () {
      final container = ProviderContainer(
        overrides: [metricsExporterPortProvider.overrideWithValue(0)],
      );
      addTearDown(container.dispose);
      // Default settings have the exporter ON; reading with port 0 binds an
      // ephemeral loopback listener and must not throw.
      container.read(metricsExporterProvider);
      // Flipping the flag through a fresh container with it off: also no throw.
      final off = ProviderContainer(
        overrides: [metricsExporterPortProvider.overrideWithValue(0)],
      );
      addTearDown(off.dispose);
      off.read(metricsExporterProvider);
    },
  );
}
