import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_pricing.dart';
import 'package:flutter_test/flutter_test.dart';

UsageRecord _rec({
  required DateTime at,
  int prompt = 1000000,
  int completion = 1000000,
  double? energyWh = 100,
  String model = 'qwen3.8-27b',
  bool estimated = false,
}) => UsageRecord(
  at: at,
  source: 'chat',
  model: model,
  promptTokens: prompt,
  completionTokens: completion,
  estimated: estimated,
  durationMs: 60000,
  energyWh: energyWh,
);

void main() {
  group('UsageRecord', () {
    test('from a chat answer: tokens, time, energy', () {
      final r = UsageRecord.fromAnswer(
        const AnswerStats(
          totalMs: 20000,
          firstTokenMs: 2000,
          estimatedTokens: 300,
          promptTokens: 120,
          completionTokens: 310,
          model: 'qwen3.8-27b',
        ),
        at: DateTime(2026, 10, 9, 12),
        project: '/p/rete7',
        energyWh: 1.5,
      )!;
      expect(r.source, 'chat');
      expect(r.promptTokens, 120);
      expect(r.completionTokens, 310);
      expect(r.estimated, isFalse);
      expect(r.durationMs, 20000);
      expect(r.energyWh, 1.5);
      expect(r.project, '/p/rete7');
    });

    test('an answer with no tokens at all is not recorded', () {
      expect(
        UsageRecord.fromAnswer(
          const AnswerStats(totalMs: 100),
          at: DateTime(2026, 10, 9),
        ),
        isNull,
      );
    });

    test('from a run: summed tokens; no tokens means no record', () {
      final meta = RunMeta(
        outcome: 'completed',
        startedAt: DateTime(2026, 10, 9, 12),
        durationMs: 90000,
        iterations: 4,
        planMode: false,
        source: 'background',
        promptTokens: 9000,
        completionTokens: 1200,
      );
      final r = UsageRecord.fromRun(meta, model: 'qwen3.8-27b')!;
      expect(r.source, 'background');
      expect(r.at, DateTime(2026, 10, 9, 12, 1, 30));
      expect(r.completionTokens, 1200);

      final silent = RunMeta(
        outcome: 'failed',
        startedAt: DateTime(2026, 10, 9),
        durationMs: 10,
        iterations: 0,
        planMode: false,
        source: 'inline',
      );
      expect(UsageRecord.fromRun(silent), isNull);
    });
  });

  group('JsonlUsageLedger', () {
    test('appends and reads back, skipping a corrupt line', () async {
      final dir = await Directory.systemTemp.createTemp('ledger');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/usage_ledger.jsonl');
      final ledger = JsonlUsageLedger(() async => file);

      await ledger.append(_rec(at: DateTime(2026, 10, 8)));
      await file.writeAsString('{not json\n', mode: FileMode.append);
      await ledger.append(_rec(at: DateTime(2026, 10, 9)));

      final all = await ledger.readAll();
      expect(all.map((r) => r.at), [
        DateTime(2026, 10, 8),
        DateTime(2026, 10, 9),
      ]);
    });

    test('a missing file is an empty ledger', () async {
      final ledger = JsonlUsageLedger(
        () async => File('/nonexistent/dir/usage.jsonl'),
      );
      expect(await ledger.readAll(), isEmpty);
    });
  });

  group('pricing', () {
    const settings = UsageSettings(
      inPerMillionUsd: 2,
      outPerMillionUsd: 10,
      eurPerKwh: 0.30,
      usdToEur: 0.9,
    );

    test('cloud cost, electricity and savings', () {
      final t = UsageTotals.of([_rec(at: DateTime(2026, 10, 9))]);
      // 1M in × $2 + 1M out × $10 = $12 → €10,80
      expect(t.cloudEur(settings), closeTo(10.8, 1e-9));
      // 100 Wh = 0,1 kWh × 0,30 €
      expect(t.energyEur(settings), closeTo(0.03, 1e-9));
      expect(t.savingsEur(settings), closeTo(10.77, 1e-9));
    });

    test('changing the reference recomputes the same history', () {
      final t = UsageTotals.of([_rec(at: DateTime(2026, 10, 9))]);
      final opus = settings.withPreset(PricePreset.byId('opus-5-5')!);
      expect(t.cloudEur(opus), closeTo(21.6, 1e-9));
    });

    test('unmeasured energy is reported, not counted as zero silently', () {
      final t = UsageTotals.of([
        _rec(at: DateTime(2026, 10, 9), energyWh: null),
        _rec(at: DateTime(2026, 10, 9)),
      ]);
      expect(t.energyWh, 100);
      expect(t.unmeasuredEnergy, 1);
    });

    test('estimates are flagged', () {
      final t = UsageTotals.of([
        _rec(at: DateTime(2026, 10, 9), estimated: true),
      ]);
      expect(t.anyEstimate, isTrue);
    });

    test('groups by day and by model', () {
      final records = [
        _rec(at: DateTime(2026, 10, 8, 23, 50)),
        _rec(at: DateTime(2026, 10, 9, 0, 10)),
        _rec(at: DateTime(2026, 10, 9, 9), model: 'deepseek-v4-flash'),
      ];
      final days = UsageTotals.byDay(records);
      expect(days.keys, [DateTime(2026, 10, 8), DateTime(2026, 10, 9)]);
      expect(days[DateTime(2026, 10, 9)]!.answers, 2);

      final models = UsageTotals.byModel(records);
      expect(models['qwen3.8-27b']!.answers, 2);
      expect(models['deepseek-v4-flash']!.answers, 1);
    });

    test('settings survive a JSON round trip; defaults are Sonnet 5.5', () {
      expect(UsageSettings.defaults.presetId, 'sonnet-5-5');
      expect(UsageSettings.defaults.inPerMillionUsd, 2);
      expect(UsageSettings.defaults.outPerMillionUsd, 10);
      final back = UsageSettings.fromJson(settings.toJson());
      expect(back.toJson(), settings.toJson());
    });
  });

  group('GpuEnergyMeter', () {
    test('integrates watts over a window (trapezoids)', () {
      final t0 = DateTime(2026, 10, 9, 12);
      final meter = GpuEnergyMeter(readWatts: () async => null);
      // 300 W flat for one hour, sampled every 30 min.
      meter.addSample(t0, 300);
      meter.addSample(t0.add(const Duration(minutes: 30)), 300);
      meter.addSample(t0.add(const Duration(hours: 1)), 300);
      expect(
        meter.energyWhBetween(t0, t0.add(const Duration(hours: 1))),
        closeTo(300, 1e-6),
      );
      // Half the window, edges interpolated.
      expect(
        meter.energyWhBetween(
          t0.add(const Duration(minutes: 15)),
          t0.add(const Duration(minutes: 45)),
        ),
        closeTo(150, 1e-6),
      );
    });

    test('no samples in the window means unknown, not zero', () {
      final meter = GpuEnergyMeter(readWatts: () async => null);
      final t0 = DateTime(2026, 10, 9, 12);
      expect(
        meter.energyWhBetween(t0, t0.add(const Duration(minutes: 1))),
        isNull,
      );
    });

    test('old samples are dropped after the retention window', () {
      final t0 = DateTime(2026, 10, 9, 12);
      final meter = GpuEnergyMeter(
        readWatts: () async => null,
        keep: const Duration(hours: 1),
      );
      meter.addSample(t0, 100);
      meter.addSample(t0.add(const Duration(hours: 2)), 100);
      expect(meter.sampleCount, 1);
    });
  });
}
