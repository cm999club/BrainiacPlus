import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/phone_home_dashboard.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/utils/relative_future.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../projects/phone_retry_state.dart';
import '../projects/phone_session_models.dart';
import '../widgets/phone_arc_gauge.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_machine_trend.dart';
import 'phone_sparkline.dart';
import '../projects/phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il carico della scheda grafica, per l'anello della scheda Macchina:
/// `status.get` non lo porta, e si chiede la lettura della parte. Solo con
/// la Macchina a schermo, al passo dello stato (ogni dieci secondi); un
/// computer senza scheda o più vecchio dà null, e l'anello dice «—».
final phoneGpuLevelProvider = FutureProvider.autoDispose<int?>((ref) async {
  if (ref.watch(phoneVisibleTabProvider) != 2) return null;
  // Rilegge insieme allo stato: un giro, una lettura.
  ref.watch(phoneStatusProvider);
  // Senza sessione la chiamata fallisce subito, e l'anello dice «—».
  try {
    final result = await ref.read(phoneSessionClientProvider).call(
      'machine.get',
      {'part': 'gpu'},
    );
    final gauges = PhoneMachineReading.fromJson(result)?.gauges;
    if (gauges == null || gauges.isEmpty) return null;
    return gauges.first.percent.round();
  } on Object {
    return null;
  }
});

/// Le quattro parti della macchina del PC, in sola lettura: il giudizio in
/// una riga, l'elenco, e una lettura per parte (carico, memoria, scheda
/// grafica, dischi).
class PhoneMachineTab extends ConsumerWidget {
  const PhoneMachineTab({super.key});

  static const parts = [
    ('cpu', 'Processore', AppIcons.cpu),
    ('memory', 'Memoria', AppIcons.memory),
    ('gpu', 'Scheda grafica', AppIcons.gpu),
    ('disk', 'Disco', AppIcons.disk),
  ];

  /// Il neon di ogni parte, come nelle lastre della Home.
  static const _colors = {
    'cpu': Neon.violet,
    'memory': Neon.magenta,
    'gpu': Neon.orange,
    'disk': Neon.blue,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Le percentuali vengono dalla Home (status.get); la scheda grafica dalla
    // sua lettura, solo con questa scheda a schermo.
    final statusAsync = ref.watch(phoneStatusProvider);
    final status = statusAsync.valueOrNull;
    final gpu = ref.watch(phoneGpuLevelProvider).valueOrNull;
    // L'andamento degli ultimi minuti, solo nella memoria del telefono.
    final trend = ref.watch(phoneMachineTrendProvider);
    final levels = {
      'cpu': status?.cpu,
      'memory': status?.memory,
      'gpu': gpu,
      'disk': status?.disk,
    };
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(phoneStatusProvider);
        try {
          await ref.read(phoneStatusProvider.future);
        } on Object {
          // Lo dice il giudizio: «non aggiornato».
        }
      },
      child: ListView(
        key: const ValueKey('phone.machine.list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _Verdict(
            levels: levels,
            known: status != null,
            stale: statusAsync.hasError,
            at: trend.at,
          ),
          // Due righe da due: ogni riquadro alto quanto il suo contenuto (con
          // il testo grande cresce, non trabocca), i due di una riga uguali.
          for (final row in [parts.sublist(0, 2), parts.sublist(2)])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, (part, _, icon)) in row.indexed) ...[
                      if (i > 0) const SizedBox(width: 12),
                      Expanded(
                        child: _RingTile(
                          key: ValueKey('phone.machine.$part'),
                          part: part,
                          title: context.l10n.pmtPart(part),
                          icon: icon,
                          color: _colors[part]!,
                          percent: levels[part],
                          trend: trend.of(part),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
            child: Text(
              context.l10n.pmtIntro,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: hudMuted(context, 0.6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Il giudizio in testa: il computer sta bene, o quale parte è sotto
/// sforzo. Una frase sola, che si legge prima degli anelli.
class _Verdict extends StatelessWidget {
  final Map<String, int?> levels;
  final bool known;
  final bool stale;

  /// L'ora dell'ultima lettura arrivata: dice quanto è fresco il giudizio.
  final DateTime? at;

  const _Verdict({
    required this.levels,
    required this.known,
    required this.stale,
    this.at,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final hot = [
      for (final MapEntry(:key, :value) in levels.entries)
        if (value != null && value >= 85) (key, value),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final (icon, color, title, line) = !known
        ? (AppIcons.hourglass, Neon.violet, t.pmtVerdictWaiting, null)
        : hot.isEmpty
        ? (
            AppIcons.checkCircle,
            HudTheme.ok,
            t.pmtVerdictFine,
            t.pmtVerdictFineLine,
          )
        : (
            AppIcons.triangleAlert,
            HudTheme.amber,
            t.pmtVerdictBusy,
            hot.map((h) => '${t.pmtPart(h.$1)} ${h.$2}%').join(' · '),
          );
    return Padding(
      key: const ValueKey('phone.machine.verdict'),
      padding: const EdgeInsets.only(bottom: 12),
      child: NeonGlass(
        radius: 20,
        fill: 0.08,
        glow: hot.isEmpty ? null : color,
        border: hot.isEmpty ? null : color.withValues(alpha: 0.55),
        child: Row(
          children: [
            NeonIconBadge(
              icon: icon,
              color: color == HudTheme.ok ? Neon.violet : color,
              size: 38,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (line != null || stale)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        [?line, if (stale) t.pmtVerdictStale].join(' · '),
                        style: TextStyle(
                          color: stale
                              ? HudTheme.amber
                              : hudMuted(context, 0.8),
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    ),
                  if (known && at != null && !stale)
                    Padding(
                      key: const ValueKey('phone.machine.verdict.at'),
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        children: [
                          const PhoneStatusDot(color: HudTheme.ok, size: 6),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              t.pmtUpdatedAt(formatClock(at!)),
                              style: TextStyle(
                                color: hudMuted(context, 0.6),
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Un riquadro con l'anello della percentuale: tocco e si apre la lettura
/// dettagliata della parte.
class _RingTile extends StatelessWidget {
  final String part;
  final String title;
  final IconData icon;
  final Color color;
  final int? percent;

  /// Le ultime letture della parte (vecchie → nuove), per la riga
  /// dell'andamento. Con meno di due punti la riga non c'è.
  final List<int> trend;

  const _RingTile({
    super.key,
    required this.part,
    required this.title,
    required this.icon,
    required this.color,
    required this.percent,
    this.trend = const [],
  });

  @override
  Widget build(BuildContext context) {
    final value = percent == null ? null : (percent! / 100).clamp(0.0, 1.0);
    final label = percent == null ? '—' : '$percent%';
    final ring = percent == null
        ? hudMuted(context, 0.5)
        : percent! >= 90
        ? HudTheme.amber
        : percent! >= 75
        ? Neon.orange
        : Color.lerp(color, Colors.white, 0.25)!;
    final t = context.l10n;
    final level = percent == null ? null : phoneLoadLevel(part, percent!);
    final levelColor = switch (level) {
      'high' || 'full' => HudTheme.amber,
      'busy' || 'filling' => Neon.peach,
      _ => HudTheme.ok,
    };
    final window = trend.length >= 2 ? phoneTrendWindow(trend) : null;
    return Semantics(
      button: true,
      label: percent == null
          ? title
          : '${t.pmtPercent(title, '$percent')}, ${t.pmtLevel(level!)}',
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    PhoneMachineReadingScreen(part: part, title: title),
              ),
            ),
            child: NeonGlass(
              radius: 20,
              fill: 0.08,
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 84,
                    height: 84,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // L'alone del neon dietro l'anello.
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: ring.withValues(alpha: 0.25),
                                blurRadius: 22,
                              ),
                            ],
                          ),
                        ),
                        SizedBox.expand(
                          child: CircularProgressIndicator(
                            value: value ?? 0,
                            strokeWidth: 7,
                            strokeCap: StrokeCap.round,
                            color: ring,
                            backgroundColor: Colors.white12,
                          ),
                        ),
                        FittedBox(
                          child: Text(
                            label,
                            style: TextStyle(
                              color: percent == null ? ring : Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: 16,
                        color: Color.lerp(color, Colors.white, 0.4),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (level != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      t.pmtLevel(level),
                      key: ValueKey('phone.machine.$part.level'),
                      style: TextStyle(
                        color: levelColor,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (window != null) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      key: ValueKey('phone.machine.$part.trend'),
                      height: 22,
                      child: PhoneSparkline(
                        values: window.$1,
                        color: Color.lerp(color, Colors.white, 0.25)!,
                        max: window.$2,
                        height: 22,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Quanto spesso si rilegge la parte mentre la schermata è aperta.
final phoneMachinePollProvider = Provider<Duration?>(
  (_) => const Duration(seconds: 5),
);

/// Una parte, letta dal PC: barre, dati e grafici nello stile del pannello,
/// il testo delle sezioni in fondo per chi legge con lo schermo.
class PhoneMachineReadingScreen extends ConsumerStatefulWidget {
  final String part;
  final String title;

  const PhoneMachineReadingScreen({
    super.key,
    required this.part,
    required this.title,
  });

  @override
  ConsumerState<PhoneMachineReadingScreen> createState() =>
      _PhoneMachineReadingScreenState();
}

class _PhoneMachineReadingScreenState
    extends ConsumerState<PhoneMachineReadingScreen>
    with WidgetsBindingObserver {
  PhoneMachineReading? _reading;
  String? _error;
  // L'ora dell'ultima lettura riuscita: dice quanto è fresco quello a schermo.
  DateTime? _readAt;
  Timer? _poll;
  Duration? _every;
  // Una lettura alla volta: il PC fa un'istantanea completa a ogni richiesta.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _every = ref.read(phoneMachinePollProvider);
    _load();
    _startPolling();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  // In secondo piano non si chiede niente al PC: si riprende al ritorno.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startPolling();
      _load();
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _startPolling() {
    _poll?.cancel();
    final every = _every;
    if (every != null) {
      _poll = Timer.periodic(every, (_) => _load());
    }
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      await _loadOnce();
    } finally {
      _busy = false;
    }
  }

  Future<void> _loadOnce() async {
    // La scheda può essere aperta prima della Progetti: senza sessione ogni
    // chiamata direbbe «non raggiungibile». Si apre la sessione prima.
    if (!ref.read(phoneLinkProvider).connected) {
      await ref.read(phoneLinkProvider.notifier).refresh();
    }
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'machine.get',
        {'part': widget.part},
      );
      final reading = PhoneMachineReading.fromJson(result);
      if (!mounted) return;
      setState(() {
        if (reading != null) {
          _reading = reading;
          _readAt = DateTime.now();
        }
        _error = reading == null ? context.l10n.pmtNoData : null;
      });
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      // Con una lettura già a schermo, un giro andato male non la cancella:
      // il riquadro dice che è vecchia.
      setState(() => _error = phoneFailureText(e, context.l10n));
    }
  }

  @override
  Widget build(BuildContext context) {
    final reading = _reading;
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(widget.title)),
      ),
      // Lo stesso spazio delle schede: la lettura è una lastra di vetro sopra.
      body: CosmicBackdrop(
        focus: const Alignment(0.4, -0.9),
        child: reading == null
            ? (_error != null
                  ? PhoneRetryState(message: _error!, onRetry: () => _load())
                  : const Center(child: CircularProgressIndicator()))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  key: const ValueKey('phone.machine.reading'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          context.l10n.patNoRefresh(_error!),
                          style: const TextStyle(
                            color: HudTheme.amber,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    if (_error == null && _readAt != null)
                      Padding(
                        key: const ValueKey('phone.machine.updated'),
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            const PhoneStatusDot(color: HudTheme.ok, size: 7),
                            const SizedBox(width: 8),
                            Text(
                              context.l10n.pmtUpdatedAt(formatClock(_readAt!)),
                              style: TextStyle(
                                color: hudMuted(context, 0.75),
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    // Un computer con una versione più vecchia non manda le figure:
                    // lo si dice, e il testo resta sotto.
                    if (reading.gauges.isEmpty &&
                        reading.facts.isEmpty &&
                        reading.series.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Text(
                          key: const ValueKey('phone.machine.oldComputer'),
                          context.l10n.pmtOld,
                          style: TextStyle(
                            color: hudMuted(context, 0.85),
                            fontSize: 13.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                    if (reading.gauges.isNotEmpty) ...[
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: PhoneArcGauge(
                            label: reading.gauges.first.label,
                            percent: reading.gauges.first.percent,
                            text: reading.gauges.first.text,
                          ),
                        ),
                      ),
                      for (final g in reading.gauges.skip(1))
                        _GaugeBar(gauge: g),
                    ],
                    if (reading.facts.isNotEmpty) ...[
                      _FactsGrid(facts: reading.facts),
                      const SizedBox(height: 10),
                    ],
                    for (final series in reading.series)
                      _SeriesCard(series: series),
                    if (reading.sections.isNotEmpty)
                      _DetailsCard(sections: reading.sections),
                  ],
                ),
              ),
      ),
    );
  }
}

class _GaugeBar extends StatelessWidget {
  final PhoneMachineGauge gauge;

  const _GaugeBar({required this.gauge});

  @override
  Widget build(BuildContext context) {
    final color = gaugeColor(gauge.percent);
    return Semantics(
      label: '${gauge.label}: ${gauge.text}',
      container: true,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: NeonGlass(
          radius: 18,
          fill: 0.08,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      gauge.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    gauge.text,
                    style: TextStyle(
                      color: color,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: gauge.percent / 100,
                  minHeight: 10,
                  color: color,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FactsGrid extends StatelessWidget {
  final List<PhoneMachineFact> facts;

  const _FactsGrid({required this.facts});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final f in facts)
          SizedBox(
            width: (MediaQuery.sizeOf(context).width - 42) / 2,
            child: NeonGlass(
              radius: 14,
              fill: 0.06,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f.label,
                    style: TextStyle(
                      color: hudMuted(context, 0.7),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    f.value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SeriesCard extends StatelessWidget {
  final PhoneMachineSeries series;

  const _SeriesCard({required this.series});

  @override
  Widget build(BuildContext context) {
    final last = series.values.isEmpty ? null : series.values.last;
    final isPercent = series.unit == '%';
    final color = isPercent && last != null
        ? gaugeColor(last)
        : HudTheme.violetSoft;
    return Padding(
      key: ValueKey('phone.machine.spark.${series.label}'),
      padding: const EdgeInsets.only(bottom: 10),
      child: NeonGlass(
        radius: 18,
        fill: 0.08,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    series.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (last != null)
                  Text(
                    // Le percentuali intere, come gli anelli e le barre.
                    isPercent
                        ? '${last.round()} %'
                        : '${last.toStringAsFixed(1)} ${series.unit}',
                    style: TextStyle(color: color, fontWeight: FontWeight.w700),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            PhoneSparkline(
              values: series.values,
              color: color,
              max: isPercent ? 100 : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailsCard extends StatelessWidget {
  final List<PhoneMachineSection> sections;

  const _DetailsCard({required this.sections});

  @override
  Widget build(BuildContext context) {
    return NeonGlass(
      radius: 18,
      fill: 0.06,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      // Il tocco della riga si disegna sul suo Material, sopra il vetro.
      child: Material(
        type: MaterialType.transparency,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: const ValueKey('phone.machine.details'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text(
              context.l10n.pmtDetails,
              style: TextStyle(color: Colors.white),
            ),
            iconColor: Colors.white70,
            collapsedIconColor: Colors.white54,
            children: [
              for (final section in sections) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    section.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (section.lines.isEmpty)
                  Text(
                    context.l10n.pmtNothing,
                    style: TextStyle(color: hudMuted(context, 0.7)),
                  ),
                for (final line in section.lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      line,
                      style: const TextStyle(color: Colors.white, height: 1.35),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
