import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryLedger implements UsageLedger {
  final rows = <UsageRecord>[];
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => List.of(rows);
}

final _refProvider = Provider<Ref>((ref) => ref);

void main() {
  late _MemoryLedger ledger;
  late ProviderContainer container;

  setUp(() {
    ledger = _MemoryLedger();
    container = ProviderContainer(
      overrides: [
        usageLedgerProvider.overrideWithValue(ledger),
        usageModelNameProvider.overrideWithValue(() => 'qwen3.8-27b'),
        // No timer in tests: samples are added by hand.
        gpuEnergyMeterProvider.overrideWithValue(
          GpuEnergyMeter(readWatts: () async => null),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  test('a run with tokens lands in the ledger, with its energy', () async {
    final start = DateTime.now().subtract(const Duration(minutes: 1));
    final meter = container.read(gpuEnergyMeterProvider)
      ..addSample(start, 300)
      ..addSample(start.add(const Duration(seconds: 60)), 300);

    final ref = container.read(_refProvider);
    final meta = RunMeta(
      outcome: 'completed',
      startedAt: start,
      durationMs: 60000,
      iterations: 3,
      source: 'background',
      planMode: false,
      promptTokens: 5000,
      completionTokens: 800,
    );
    // The knowledge graph reads the run's energy once and hands it on with
    // the meta; the ledger row takes that reading.
    recordRunUsage(ref, meta.withEnergy(runEnergyWh(ref, meta)));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(meter.sampleCount, 2);
    final rows = container.read(usageRecordsProvider);
    expect(rows, hasLength(1));
    expect(rows.single.completionTokens, 800);
    expect(rows.single.model, 'qwen3.8-27b');
    expect(rows.single.energyWh, closeTo(5, 1e-6)); // 300 W × 1 min
    expect(ledger.rows, hasLength(1));
  });

  test('a run records the model that worked, not the global one', () async {
    final ref = container.read(_refProvider);
    recordRunUsage(
      ref,
      RunMeta(
        outcome: 'completed',
        startedAt: DateTime.now(),
        durationMs: 1000,
        iterations: 1,
        source: 'background',
        planMode: false,
        completionTokens: 10,
        model: 'claude-opus-5-5',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(usageRecordsProvider).single.model,
      'claude-opus-5-5',
    );
  });

  test('a run without tokens leaves no trace', () async {
    recordRunUsage(
      container.read(_refProvider),
      RunMeta(
        outcome: 'failed',
        startedAt: DateTime.now(),
        durationMs: 10,
        iterations: 0,
        source: 'inline',
        planMode: false,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(container.read(usageRecordsProvider), isEmpty);
  });

  test('a chat answer lands in the ledger with its project', () async {
    recordAnswerUsage(
      container.read(_refProvider),
      const AnswerStats(
        totalMs: 4000,
        firstTokenMs: 500,
        estimatedTokens: 120,
        model: 'qwen3.8-27b',
      ),
      project: '/p/rete7',
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final row = container.read(usageRecordsProvider).single;
    expect(row.source, 'chat');
    expect(row.project, '/p/rete7');
    expect(row.estimated, isTrue);
    expect(row.energyWh, isNull); // no samples in the window
  });
}
