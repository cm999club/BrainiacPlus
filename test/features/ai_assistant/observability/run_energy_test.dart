import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Spec F4 commit 6 (D9): one reading of the GPU's energy over a run's
// window, taken once when the run is recorded and kept the same in the
// graph, the ledger and Prometheus. It is the whole GPU's energy in the
// window, not what the run caused; windows overlap, so sums are a maximum.

/// Counts every integration over the meter: one per run is the contract.
class _CountingMeter extends GpuEnergyMeter {
  _CountingMeter() : super(readWatts: () async => null);
  int readings = 0;

  @override
  double? energyWhBetween(DateTime from, DateTime to) {
    readings++;
    return super.energyWhBetween(from, to);
  }
}

class _MemoryLedger implements UsageLedger {
  final rows = <UsageRecord>[];
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => List.of(rows);
}

/// No span leaves the test; the ones that would are kept.
class _KeptOtlp extends OtlpRunExporter {
  _KeptOtlp();
  final metas = <RunMeta>[];
  @override
  Future<void> export(
    String taskId,
    String request,
    RunMeta meta, {
    String? projectLabel,
  }) async => metas.add(meta);
}

RunMeta _meta({
  DateTime? startedAt,
  int durationMs = 60000,
  int subtasks = 0,
  String source = 'background',
  int? completionTokens = 800,
}) => RunMeta(
  outcome: 'completed',
  startedAt: startedAt ?? DateTime.utc(2026, 10, 12, 9),
  durationMs: durationMs,
  iterations: 3,
  source: source,
  planMode: false,
  promptTokens: completionTokens == null ? null : 5000,
  completionTokens: completionTokens,
  subtasks: subtasks,
);

double _sample(String render, String series) {
  final line = render
      .split('\n')
      .firstWhere((l) => l.startsWith('$series '), orElse: () => '');
  expect(line, isNotEmpty, reason: 'no sample for $series');
  return double.parse(line.split(' ').last);
}

const _joules = 'brainiacplus_run_energy_joules_total';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the controller reads the energy once, before the record', () {
    test('one run, one reading; the prop and the observers get the same '
        'value, two decimals', () {
      final asked = <RunMeta>[];
      final observed = <RunMeta>[];
      final c = KnowledgeGraphController(
        energyOf: (meta) {
          asked.add(meta);
          return 1.23456;
        },
        onRunObserved: (_, _, meta) => observed.add(meta),
      );
      c.recordRun('task-1', 'fai', const [], meta: _meta());

      expect(asked, hasLength(1));
      expect(observed.single.energyWh, 1.23);
      final node = c.state.nodeById('task-1')!;
      expect(node.props['energyWh'], '1.23');
      expect(AgentRunInfo.fromNode(node).energyWh, 1.23);
    });

    test('no energy: no prop, and the observers see none', () {
      final observed = <RunMeta>[];
      final c = KnowledgeGraphController(
        energyOf: (_) => null,
        onRunObserved: (_, _, meta) => observed.add(meta),
      );
      c.recordRun('task-2', 'fai', const [], meta: _meta());
      expect(
        c.state.nodeById('task-2')!.props.containsKey('energyWh'),
        isFalse,
      );
      expect(
        AgentRunInfo.fromNode(c.state.nodeById('task-2')!).energyWh,
        isNull,
      );
      expect(observed.single.energyWh, isNull);
    });

    test('a reading that is not a number of watt-hours is no reading', () {
      for (final bad in [double.nan, double.infinity, -1.0]) {
        final c = KnowledgeGraphController(energyOf: (_) => bad);
        c.recordRun('task-x', 'fai', const [], meta: _meta());
        expect(
          c.state.nodeById('task-x')!.props.containsKey('energyWh'),
          isFalse,
          reason: '$bad',
        );
      }
    });

    test('an energyOf that throws still records the run, without '
        'energy', () {
      final observed = <RunMeta>[];
      final c = KnowledgeGraphController(
        energyOf: (_) => throw StateError('no sensor'),
        onRunObserved: (_, _, meta) => observed.add(meta),
      );
      c.recordRun('task-3', 'fai', const [], meta: _meta());
      final node = c.state.nodeById('task-3');
      expect(node, isNotNull);
      expect(node!.props['outcome'], 'completed');
      expect(node.props.containsKey('energyWh'), isFalse);
      expect(observed.single.energyWh, isNull);
    });

    test('a team\'s parent is never read: its window contains its '
        'subtasks\'', () {
      var asked = 0;
      final observed = <RunMeta>[];
      final c = KnowledgeGraphController(
        energyOf: (_) {
          asked++;
          return 9.0;
        },
        onRunObserved: (_, _, meta) => observed.add(meta),
      );
      c.recordRun('team-1', 'fai', const [], meta: _meta(subtasks: 2));
      expect(asked, 0);
      expect(
        c.state.nodeById('team-1')!.props.containsKey('energyWh'),
        isFalse,
      );
      expect(observed.single.energyWh, isNull);
    });

    test('a run without meta is not read', () {
      var asked = 0;
      KnowledgeGraphController(
        energyOf: (_) {
          asked++;
          return 1.0;
        },
      ).recordRun('task-4', 'senza meta', const []);
      expect(asked, 0);
    });
  });

  group('the metric', () {
    test('one series per source, at zero; the help says windows overlap', () {
      final out = BrainiacMetrics().registry.render();
      for (final s in ['inline', 'background', 'team']) {
        expect(out, contains('$_joules{source="$s"} 0'));
      }
      final help = out
          .split('\n')
          .firstWhere((l) => l.startsWith('# HELP $_joules '));
      expect(help, contains('overlap'));
      expect(help, contains('whole GPU'));
    });

    test('a leaf with energy adds Wh × 3600; without, nothing; a '
        'container never', () {
      final m = BrainiacMetrics()
        ..onRun(_meta(source: 'team').withEnergy(2.5))
        ..onRun(_meta(source: 'team'))
        ..onRun(_meta(source: 'background', subtasks: 2).withEnergy(7.0));
      final out = m.registry.render();
      expect(_sample(out, '$_joules{source="team"}'), closeTo(9000, 1e-6));
      expect(_sample(out, '$_joules{source="background"}'), 0);
    });

    test('withEnergy keeps every other field', () {
      final a = RunMeta(
        outcome: 'stopped',
        startedAt: DateTime.utc(2026, 10, 12, 9),
        durationMs: 5,
        iterations: 2,
        source: 'team',
        planMode: true,
        project: '/p/rete7',
        promptTokens: 1,
        completionTokens: 2,
        summary: 's',
        parentTaskId: 'bg:1',
        agent: 'test',
      );
      final b = a.withEnergy(3.0);
      expect(b.energyWh, 3.0);
      expect(
        [
          b.outcome,
          b.startedAt,
          b.durationMs,
          b.iterations,
          b.source,
          b.planMode,
          b.project,
          b.promptTokens,
          b.completionTokens,
          b.summary,
          b.parentTaskId,
          b.agent,
          b.subtasks,
        ],
        [
          'stopped',
          DateTime.utc(2026, 10, 12, 9),
          5,
          2,
          'team',
          true,
          '/p/rete7',
          1,
          2,
          's',
          'bg:1',
          'test',
          0,
        ],
      );
      expect(b.withEnergy(null).energyWh, isNull);
    });

    test('the OTLP span carries it as a double, only when there is one', () {
      const exporter = OtlpRunExporter();
      Map<String, dynamic> attrs(RunMeta meta) {
        final span =
            ((exporter.buildPayload('t', 'x', meta)['resourceSpans'] as List)
                        .first['scopeSpans']
                    as List)
                .first['spans']
                .first;
        return {
          for (final a in span['attributes'] as List) a['key'] as String: a,
        };
      }

      expect(
        attrs(_meta().withEnergy(88.94))['brainiac.gpu_window_energy_wh'],
        {
          'key': 'brainiac.gpu_window_energy_wh',
          'value': {'doubleValue': 88.94},
        },
      );
      expect(
        attrs(_meta()).containsKey('brainiac.gpu_window_energy_wh'),
        isFalse,
      );
    });
  });

  group('through the app\'s wiring', () {
    late _MemoryLedger ledger;
    late _CountingMeter meter;
    late _KeptOtlp otlp;
    late ProviderContainer container;

    setUp(() {
      ledger = _MemoryLedger();
      meter = _CountingMeter();
      otlp = _KeptOtlp();
      container = ProviderContainer(
        overrides: [
          // The production controller, minus the file on disk.
          knowledgeGraphProvider.overrideWith(
            (ref) => appKnowledgeGraphController(ref),
          ),
          usageLedgerProvider.overrideWithValue(ledger),
          usageModelNameProvider.overrideWithValue(() => 'qwen3.8-27b'),
          gpuEnergyMeterProvider.overrideWithValue(meter),
          otlpExporterProvider.overrideWithValue(otlp),
        ],
      );
      addTearDown(container.dispose);
    });

    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('one reading per run: the node, the ledger row and the joules '
        'agree', () async {
      final start = DateTime.now().subtract(const Duration(minutes: 2));
      meter
        ..addSample(start, 300)
        ..addSample(start.add(const Duration(seconds: 60)), 300);
      container
          .read(knowledgeGraphProvider.notifier)
          .recordRun(
            'task-9',
            'fai',
            const [],
            meta: _meta(startedAt: start, durationMs: 60000),
          );
      await settle();

      expect(meter.readings, 1, reason: 'graph, ledger and metrics share it');
      final prop = double.parse(
        container
            .read(knowledgeGraphProvider)
            .nodeById('task-9')!
            .props['energyWh']!,
      );
      expect(prop, 5.0); // 300 W for one minute
      final row = container.read(usageRecordsProvider).single;
      expect(row.energyWh, prop);
      expect(ledger.rows.single.energyWh, prop);
      final out = container.read(metricsProvider).registry.render();
      expect(_sample(out, '$_joules{source="background"}') / 3600, prop);
      // OTLP export is on by default: the span carries the same reading.
      expect(otlp.metas.single.energyWh, prop);
    });

    test('no sample in the window: no prop, no increment, a ledger row '
        'without energy', () async {
      container
          .read(knowledgeGraphProvider.notifier)
          .recordRun('task-10', 'fai', const [], meta: _meta());
      await settle();

      expect(meter.readings, 1);
      expect(
        container
            .read(knowledgeGraphProvider)
            .nodeById('task-10')!
            .props
            .containsKey('energyWh'),
        isFalse,
      );
      expect(container.read(usageRecordsProvider).single.energyWh, isNull);
      final out = container.read(metricsProvider).registry.render();
      expect(_sample(out, '$_joules{source="background"}'), 0);
    });

    test('a team\'s parent: no reading, no row, no joules', () async {
      container
          .read(knowledgeGraphProvider.notifier)
          .recordRun('team-2', 'fai', const [], meta: _meta(subtasks: 2));
      await settle();
      expect(meter.readings, 0);
      expect(container.read(usageRecordsProvider), isEmpty);
    });
  });
}
