import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_insights.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_period.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_pricing.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 12, 16, 12);

UsageRecord _answer({
  DateTime? at,
  String model = 'qwen3.8-27b',
  String? project = '/p/alfa',
  double? wh = 1,
  int ms = 60000,
}) => UsageRecord(
  at: at ?? _now,
  source: 'chat',
  project: project,
  model: model,
  promptTokens: 1000,
  completionTokens: 1000,
  durationMs: ms,
  energyWh: wh,
);

CloudSpendRecord _call(
  DateTime at, {
  double usd = 1,
  String model = 'claude-opus-5-5',
  String project = '/p/alfa',
}) => CloudSpendRecord(
  at: at,
  project: project,
  provider: CloudProviderId.anthropic,
  model: model,
  usage: const CloudUsage(inputTokens: 1, outputTokens: 1),
  usd: usd,
);

ProjectCloudEngine _engine({double cap = 20, DateTime? localUntil}) =>
    ProjectCloudEngine(
      provider: CloudProviderId.anthropic,
      model: 'claude-opus-5-5',
      capUsd: cap,
      localUntil: localUntil,
      acceptedAt: DateTime(2026, 11),
    );

void main() {
  group('periods', () {
    test('days are calendar days, also across the change of clocks', () {
      for (final now in [
        DateTime(2026, 10, 27, 1),
        DateTime(2026, 3, 31, 23, 30),
      ]) {
        final days = UsagePeriod.month.buckets(now);
        expect(days, hasLength(30));
        expect(days.last.holds(now), isTrue);
        for (final (i, d) in days.indexed) {
          expect((d.from.hour, d.to.hour), (0, 0));
          if (i > 0) expect(d.from, days[i - 1].to);
        }
        expect(days.first.from, UsagePeriod.month.start(now));
      }
    });

    test('the one before stops as far in as this one has come', () {
      expect(
        UsagePeriod.today.before(_now),
        UsageSpan(DateTime(2026, 12, 15), DateTime(2026, 12, 15, 12)),
      );
      expect(
        UsagePeriod.year.before(_now),
        UsageSpan(DateTime(2025), DateTime(2025, 12, 16, 12)),
      );
      expect(UsagePeriod.ever.before(_now), isNull);
    });

    test('«ever» starts at the first record, at least six months', () {
      expect(UsagePeriod.ever.buckets(_now), hasLength(6));
      final long = UsagePeriod.ever.buckets(_now, first: DateTime(2025, 2, 9));
      expect(long.first.from, DateTime(2025, 2));
      expect(long.last.holds(_now), isTrue);
    });
  });

  group('answers given by the cloud', () {
    test('are left out; local ones, other projects and other times stay', () {
      final cloud = _answer(model: 'claude-opus-5-5');
      final fellBack = _answer();
      final other = _answer(model: 'claude-opus-5-5', project: '/p/beta');
      final later = _answer(
        model: 'claude-opus-5-5',
        at: _now.add(const Duration(hours: 1)),
      );
      expect(
        withoutCloudAnswers(
          [cloud, fellBack, other, later],
          [_call(_now.subtract(const Duration(seconds: 30)))],
        ),
        [fellBack, other, later],
      );
    });

    test('a dated model id is the same model', () {
      expect(
        withoutCloudAnswers(
          [_answer(model: 'claude-opus-5-5')],
          [_call(_now, model: 'claude-opus-5-5-20261001')],
        ),
        isEmpty,
      );
    });
  });

  group('budgets', () {
    test('the forecast stretches the pace, not before the fifth', () {
      // Fifteen days and a half out of thirty-one: half the month.
      expect(monthForecastUsd(8, _now), closeTo(16, 1e-9));
      expect(monthForecastUsd(8, DateTime(2026, 12, 4)), isNull);
      expect(monthForecastUsd(0, _now), isNull);
    });

    test('dearest first; a project off the cloud keeps its history', () {
      final all = cloudBudgets(
        [
          _call(DateTime(2026, 12, 2), usd: 3),
          _call(DateTime(2026, 11, 2), usd: 9, project: '/p/beta'),
        ],
        {'/p/alfa': _engine(cap: 5)},
        _now,
      );
      expect(all.map((b) => b.project), ['/p/alfa', '/p/beta']);
      expect(all.first.headingOver, isTrue);
      expect(all.last.engine, isNull);
      expect((all.last.monthUsd, all.last.everUsd), (0, 9));
    });
  });

  group('advice', () {
    List<UsageAdvice> of(
      List<UsageRecord> records, {
      UsageSettings settings = UsageSettings.defaults,
      List<CloudBudget> budgets = const [],
    }) => usageAdvice(
      records: records,
      settings: settings,
      budgets: budgets,
      now: _now,
    );

    test('nothing recorded, nothing to say', () => expect(of([]), isEmpty));

    test('unread watts come before the tariff, and go once written', () {
      final rows = [_answer(wh: null)];
      expect(of(rows).single, isA<UnmeasuredAdvice>());
      expect(
        of(
          rows,
          settings: UsageSettings.defaults.copyWith(fallbackWatts: 150),
        ).single,
        isA<TariffAdvice>(),
      );
    });

    test('a tariff written, even the same number, is not asked again', () {
      expect(
        of([
          _answer(),
        ], settings: UsageSettings.defaults.copyWith(eurPerKwh: 0.3)),
        isEmpty,
      );
    });

    test('two models are compared only with enough work behind both', () {
      List<UsageRecord> rows(int n) => [
        for (var i = 0; i < n; i++) ...[
          _answer(),
          _answer(model: 'deepseek-v4-flash', wh: 3),
        ],
      ];
      expect(of(rows(9)).whereType<ThirstyModelAdvice>(), isEmpty);
      final a = of(rows(10)).whereType<ThirstyModelAdvice>().single;
      expect((a.thirsty, a.lean), ('deepseek-v4-flash', 'qwen3.8-27b'));
      expect(a.ratio, closeTo(3, 1e-9));
    });

    test('a budget near its cap leads; one already on local is quiet', () {
      List<UsageAdvice> withEngine(ProjectCloudEngine e) => of(
        [_answer()],
        budgets: cloudBudgets(
          [_call(DateTime(2026, 12, 2), usd: 17)],
          {'/p/alfa': e},
          _now,
        ),
      );
      expect(withEngine(_engine()).first, isA<BudgetAdvice>());
      expect(
        withEngine(
          _engine(localUntil: DateTime(2027)),
        ).whereType<BudgetAdvice>(),
        isEmpty,
      );
    });
  });
}
