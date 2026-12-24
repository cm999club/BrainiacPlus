import 'usage_ledger.dart';

/// A cloud model to compare the local work against, priced per million
/// tokens in US dollars (Anthropic list prices, verified 2026-10-09).
class PricePreset {
  final String id;
  final String label;
  final double inPerMillionUsd;
  final double outPerMillionUsd;

  const PricePreset(
    this.id,
    this.label,
    this.inPerMillionUsd,
    this.outPerMillionUsd,
  );

  static const all = [
    PricePreset('sonnet-5-5', 'Claude Sonnet 5.5', 2, 10),
    PricePreset('opus-5-5', 'Claude Opus 5.5', 4, 20),
    PricePreset('haiku-5-5', 'Claude Haiku 5.5', 0.10, 0.50),
  ];

  static PricePreset? byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// How the ledger is turned into money. Everything here is the user's to
/// change; the defaults are a starting point, said as such in the UI.
class UsageSettings {
  /// A [PricePreset] id, or `custom` when the prices were typed by hand.
  final String presetId;
  final double inPerMillionUsd;
  final double outPerMillionUsd;
  final double eurPerKwh;
  final double usdToEur;

  /// Whether [eurPerKwh] is the person's own: until then the page says it
  /// is only a starting point.
  final bool tariffSet;

  /// Watts charged to a generation whose power could not be read (a Mac, a
  /// GPU without the sensor). 0: that power is not counted, and the page
  /// says so.
  final double fallbackWatts;

  const UsageSettings({
    this.presetId = 'custom',
    required this.inPerMillionUsd,
    required this.outPerMillionUsd,
    required this.eurPerKwh,
    required this.usdToEur,
    this.tariffSet = false,
    this.fallbackWatts = 0,
  });

  static const defaults = UsageSettings(
    presetId: 'sonnet-5-5',
    inPerMillionUsd: 2,
    outPerMillionUsd: 10,
    eurPerKwh: 0.30,
    usdToEur: 0.92,
  );

  String get referenceLabel =>
      PricePreset.byId(presetId)?.label ?? 'Prezzi personalizzati';

  UsageSettings withPreset(PricePreset p) => UsageSettings(
    presetId: p.id,
    inPerMillionUsd: p.inPerMillionUsd,
    outPerMillionUsd: p.outPerMillionUsd,
    eurPerKwh: eurPerKwh,
    usdToEur: usdToEur,
    tariffSet: tariffSet,
    fallbackWatts: fallbackWatts,
  );

  UsageSettings copyWith({
    double? inPerMillionUsd,
    double? outPerMillionUsd,
    double? eurPerKwh,
    double? usdToEur,
    double? fallbackWatts,
  }) {
    final pricesChanged = inPerMillionUsd != null || outPerMillionUsd != null;
    return UsageSettings(
      presetId: pricesChanged ? 'custom' : presetId,
      inPerMillionUsd: inPerMillionUsd ?? this.inPerMillionUsd,
      outPerMillionUsd: outPerMillionUsd ?? this.outPerMillionUsd,
      eurPerKwh: eurPerKwh ?? this.eurPerKwh,
      usdToEur: usdToEur ?? this.usdToEur,
      tariffSet: tariffSet || eurPerKwh != null,
      fallbackWatts: fallbackWatts ?? this.fallbackWatts,
    );
  }

  Map<String, dynamic> toJson() => {
    'presetId': presetId,
    'inPerMillionUsd': inPerMillionUsd,
    'outPerMillionUsd': outPerMillionUsd,
    'eurPerKwh': eurPerKwh,
    'usdToEur': usdToEur,
    if (tariffSet) 'tariffSet': true,
    if (fallbackWatts > 0) 'fallbackWatts': fallbackWatts,
  };

  factory UsageSettings.fromJson(Map<String, dynamic> json) {
    double num_(String k, double fallback) =>
        (json[k] as num?)?.toDouble() ?? fallback;
    final eurPerKwh = num_('eurPerKwh', defaults.eurPerKwh);
    return UsageSettings(
      presetId: json['presetId'] as String? ?? defaults.presetId,
      inPerMillionUsd: num_('inPerMillionUsd', defaults.inPerMillionUsd),
      outPerMillionUsd: num_('outPerMillionUsd', defaults.outPerMillionUsd),
      eurPerKwh: eurPerKwh,
      usdToEur: num_('usdToEur', defaults.usdToEur),
      // Settings saved before the flag: a tariff that is not the default
      // was typed by the person.
      tariffSet: json['tariffSet'] as bool? ?? eurPerKwh != defaults.eurPerKwh,
      fallbackWatts: num_('fallbackWatts', 0),
    );
  }
}

/// Sums of a slice of the ledger. Money is derived on demand from a
/// [UsageSettings], never stored.
class UsageTotals {
  final int answers;
  final int promptTokens;
  final int completionTokens;
  final int durationMs;
  final double energyWh;

  /// Records whose energy could not be measured: shown, not hidden in a 0.
  final int unmeasuredEnergy;

  /// How long those records generated: what [UsageSettings.fallbackWatts]
  /// is multiplied by.
  final int unmeasuredMs;
  final bool anyEstimate;

  const UsageTotals({
    this.answers = 0,
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.durationMs = 0,
    this.energyWh = 0,
    this.unmeasuredEnergy = 0,
    this.unmeasuredMs = 0,
    this.anyEstimate = false,
  });

  factory UsageTotals.of(Iterable<UsageRecord> records) {
    var t = const UsageTotals();
    for (final r in records) {
      t = UsageTotals(
        answers: t.answers + 1,
        promptTokens: t.promptTokens + (r.promptTokens ?? 0),
        completionTokens: t.completionTokens + r.completionTokens,
        durationMs: t.durationMs + r.durationMs,
        energyWh: t.energyWh + (r.energyWh ?? 0),
        unmeasuredEnergy: t.unmeasuredEnergy + (r.energyWh == null ? 1 : 0),
        unmeasuredMs: t.unmeasuredMs + (r.energyWh == null ? r.durationMs : 0),
        anyEstimate: t.anyEstimate || r.estimated,
      );
    }
    return t;
  }

  double cloudUsd(UsageSettings s) =>
      promptTokens / 1e6 * s.inPerMillionUsd +
      completionTokens / 1e6 * s.outPerMillionUsd;

  double cloudEur(UsageSettings s) => cloudUsd(s) * s.usdToEur;

  /// Measured energy, plus the person's estimate for what no sensor read.
  double energyWhWith(UsageSettings s) =>
      energyWh + unmeasuredMs / 3600000 * s.fallbackWatts;

  /// No energy known at all: neither read nor estimated by the person.
  bool energyUnknown(UsageSettings s) =>
      answers > 0 && answers == unmeasuredEnergy && s.fallbackWatts <= 0;

  /// Part of the energy is the person's estimate.
  bool energyEstimated(UsageSettings s) =>
      unmeasuredEnergy > 0 && s.fallbackWatts > 0;

  double energyEur(UsageSettings s) => energyWhWith(s) / 1000 * s.eurPerKwh;

  double savingsEur(UsageSettings s) => cloudEur(s) - energyEur(s);

  /// Local calendar day → totals, oldest first.
  static Map<DateTime, UsageTotals> byDay(Iterable<UsageRecord> records) {
    final groups = <DateTime, List<UsageRecord>>{};
    for (final r in records) {
      final day = DateTime(r.at.year, r.at.month, r.at.day);
      groups.putIfAbsent(day, () => []).add(r);
    }
    final keys = groups.keys.toList()..sort();
    return {for (final k in keys) k: UsageTotals.of(groups[k]!)};
  }

  /// Model → totals, busiest first. Unknown model grouped as «sconosciuto».
  static Map<String, UsageTotals> byModel(Iterable<UsageRecord> records) => {
    for (final e in groupedBy(records, (r) => r.model).entries)
      e.key ?? 'sconosciuto': e.value,
  };

  /// [key] → totals, busiest first; records without a key stay under null.
  static Map<String?, UsageTotals> groupedBy(
    Iterable<UsageRecord> records,
    String? Function(UsageRecord r) key,
  ) {
    final groups = <String?, List<UsageRecord>>{};
    for (final r in records) {
      groups.putIfAbsent(key(r), () => []).add(r);
    }
    final entries = [
      for (final e in groups.entries) (e.key, UsageTotals.of(e.value)),
    ]..sort((a, b) => b.$2.completionTokens - a.$2.completionTokens);
    return {for (final (k, t) in entries) k: t};
  }
}
