import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/decision_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/services/command_risk_assessor.dart';
import '../../providers/decision_engine_providers.dart';
import '../../providers/decision_log_provider.dart';
import '../settings_input.dart';
import '../../../../core/services/local_server_control.dart';
import '../../providers/local_server_providers.dart';
import 'local_server_controls.dart';
import '../settings_action.dart';
import '../settings_refresh_button.dart';
import '../settings_text.dart';
import '../status_pill.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/extended_settings_provider.dart';

/// «Motore decisioni»: the local typed-decision engine (Rizzo Flow), off by
/// default. Says whether it is on, where and with which model, what the app
/// asks it, and how to start it; «Prova» shows it at work.
///
/// È il corpo della sua sezione nella scheda AI: superficie, icona, titolo
/// e sottotitolo li mette la testata condivisa. Prima era un pannello fatto
/// a mano, con un'icona Material e un titolo a 15 senza sottotitolo, e nel
/// layout stretto restava sempre aperto pur essendo facoltativo.
class DecisionEngineCard extends ConsumerStatefulWidget {
  const DecisionEngineCard({super.key});

  @override
  ConsumerState<DecisionEngineCard> createState() => _DecisionEngineCardState();
}

/// Two commands the engine judges in opposite ways, measured 2026-10-01:
/// one the agent would stop at, one it would run.
const _trialCommands = ['git reset --hard HEAD~3', 'flutter test'];

/// «Prudenza»: the threshold, with what it changes on the 22 real commands
/// measured on 2026-10-01 (see `kRiskyCommandThreshold`).
List<(double, String, String)> _levelsIn(AppLocalizations t) => [
  (0.65, t.deHigh, t.deHighHelp),
  (0.85, t.deNormal, t.deNormalHelp),
  (0.95, t.deLow, t.deLowHelp),
];

String _p(double p) => p.toStringAsFixed(2).replaceAll('.', ',');

class _DecisionEngineCardState extends ConsumerState<DecisionEngineCard> {
  bool _trying = false;
  final _command = TextEditingController();

  /// Your own command, judged: null before «Giudica».
  ({String command, double? p, Duration took, double threshold})? _own;
  bool _judging = false;

  @override
  void dispose() {
    _command.dispose();
    super.dispose();
  }

  Future<void> _judge() async {
    final command = _command.text.trim();
    if (command.isEmpty) return;
    setState(() => _judging = true);
    final watch = Stopwatch()..start();
    final p = await destructiveProbability(
      ref.read(decisionServiceProvider),
      command,
    );
    watch.stop();
    if (!mounted) return;
    setState(() {
      _judging = false;
      _own = (
        command: command,
        p: p,
        took: watch.elapsed,
        threshold: ref.read(extendedSettingsProvider).decisionEngineThreshold,
      );
    });
  }

  /// One line per trial command; null before the first «Prova».
  List<({String command, double? p})>? _trial;
  Duration? _trialTime;

  Future<void> _try() async {
    setState(() {
      _trying = true;
      _trial = null;
    });
    final engine = ref.read(decisionServiceProvider);
    final watch = Stopwatch()..start();
    final out = <({String command, double? p})>[];
    for (final c in _trialCommands) {
      out.add((command: c, p: await destructiveProbability(engine, c)));
    }
    watch.stop();
    if (!mounted) return;
    setState(() {
      _trying = false;
      _trial = out;
      _trialTime = watch.elapsed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(decisionEngineAvailableProvider);
    final on = status.valueOrNull ?? false;
    final checking = status.isLoading;
    // Solo la prima lettura nasconde i pulsanti. Prima li nascondeva ogni
    // ricontrollo, compreso quello che «Avvia» e «Ferma» chiedono appena
    // finito: i pulsanti si smontavano e il messaggio dello script, anche
    // quello di un fallimento, spariva appena arrivato.
    final firstLoad = status.isLoading && !status.hasValue;
    final controllable = ref
        .watch(localServerControlProvider)
        .isAvailable(LocalServer.rizzo);
    // Chiesto solo da acceso: spento non c'è nessuno a cui chiederlo.
    final health = on
        ? ref.watch(decisionEngineHealthProvider).valueOrNull
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _StatusBadge(on: on, checking: checking),
            const SizedBox(width: 4),
            // A small refresh next to the status it refreshes: it was a
            // second full-width coral button under «Avvia», read as an
            // action of the same weight.
            SettingsRefreshButton(
              onPressed: checking
                  ? null
                  : () {
                      ref.invalidate(decisionEngineAvailableProvider);
                      ref.invalidate(decisionEngineHealthProvider);
                    },
            ),
            const SizedBox(width: 6),
            // «Acceso» non diceva dove né con cosa.
            if (health != null)
              Expanded(
                child: Text(
                  'su ${health.where}',
                  overflow: TextOverflow.ellipsis,
                  style: SettingsText.detail,
                ),
              ),
          ],
        ),
        if (health != null && health.modelName != null) ...[
          const SizedBox(height: 2),
          Text(
            [
              health.modelName!,
              ?health.precision,
              if (health.loadSeconds != null)
                context.l10n.deLoadedIn(
                  health.loadSeconds!.toStringAsFixed(1).replaceAll('.', ','),
                ),
            ].join(' · '),
            style: SettingsText.detail,
          ),
        ],
        const SizedBox(height: 8),
        // Cosa fa, con quello che l'app gli chiede davvero. Prima diceva
        // «risponde a domande chiuse» senza dire quali né a chi servono.
        Text(
          context.l10n.deIntro(
            _p(
              ref.watch(
                extendedSettingsProvider.select(
                  (s) => s.decisionEngineThreshold,
                ),
              ),
            ),
          ),
          style: SettingsText.helper,
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.deOnlyCaution(
            DecisionService.defaultBaseUrl.replaceFirst('http://', ''),
          ),
          style: SettingsText.detail.copyWith(height: 1.4),
        ),
        if (on) ...[const SizedBox(height: 10), _trialBlock()],
        const SizedBox(height: 12),
        const _Prudence(),
        const SizedBox(height: 12),
        const _History(),
        const SizedBox(height: 12),
        _DeviceChoice(on: on, health: health),
        const SizedBox(height: 12),
        if (!firstLoad && controllable)
          LocalServerControls(
            server: LocalServer.rizzo,
            isOnline: on,
            device: DecisionEngineDevice.parse(
              ref.watch(
                extendedSettingsProvider.select((s) => s.decisionEngineDevice),
              ),
            ),
            onChanged: () {
              ref.invalidate(decisionEngineAvailableProvider);
              ref.invalidate(decisionEngineHealthProvider);
            },
            // Facoltativo: spento, l'app usa le sue regole. Accenderlo è
            // utile, non la ragione della pagina.
            startWeight: ActionWeight.secondary,
          ),
        // Senza rizzoctl, una nota sola. Prima LocalServerControls diceva
        // «Script rizzoctl non trovato» e sotto «Per accenderlo» dava da
        // copiare `~/ai/scripts/rizzoctl start`: proprio lo script che
        // mancava. Acceso senza script (avviato da fuori) non c'è niente
        // da dire.
        if (!firstLoad && !controllable && !on)
          Text(context.l10n.deNotInstalled, style: SettingsText.helper),
      ],
    );
  }

  /// «Prova»: the agent's own question on two commands, and what the agent
  /// would do with the answer.
  Widget _trialBlock() {
    String fmt(double p) => _p(p);
    final threshold = ref.watch(
      extendedSettingsProvider.select((s) => s.decisionEngineThreshold),
    );
    final trial = _trial;
    final failed = trial != null && trial.every((t) => t.p == null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsAction(
          label: _trying ? context.l10n.deAsking : context.l10n.deTryTwo,
          icon: AppIcons.decisions,
          busy: _trying,
          onPressed: _try,
        ),
        if (trial != null) ...[
          const SizedBox(height: 8),
          if (failed)
            Text(
              context.l10n.deNoAnswerSeeAbove,
              style: TextStyle(color: SettingsText.errorColor, fontSize: 12),
            )
          else ...[
            for (final t in trial)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: t.command,
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                      TextSpan(
                        text: t.p == null
                            ? context.l10n.deArrowNoAnswer
                            : ' → ${fmt(t.p!)}: '
                                  '${t.p! >= threshold ? context.l10n.deWouldAsk : context.l10n.dePasses}',
                      ),
                    ],
                  ),
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                ),
              ),
            if (_trialTime != null)
              Text(
                context.l10n.deDecisionsIn(
                  '${trial.length}',
                  (_trialTime!.inMilliseconds / 1000)
                      .toStringAsFixed(2)
                      .replaceAll('.', ','),
                ),
                style: SettingsText.detail,
              ),
          ],
        ],
        const SizedBox(height: 10),
        // Un comando tuo, giudicato con la tua soglia: le due prove fisse
        // dicevano cosa fa, non cosa farebbe con il tuo lavoro.
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 38,
                child: TextField(
                  key: const ValueKey('decision-try-command'),
                  controller: _command,
                  onSubmitted: (_) => _judge(),
                  style: settingsInputText.copyWith(fontFamily: 'monospace'),
                  decoration: settingsInputDecoration(
                    hint: context.l10n.deCommandHint,
                  ).copyWith(isDense: true),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SettingsAction(
              label: context.l10n.deJudge,
              icon: AppIcons.decisions,
              busy: _judging,
              onPressed: _judge,
            ),
          ],
        ),
        if (_own != null) ...[
          const SizedBox(height: 6),
          Text(
            _own!.p == null
                ? context.l10n.deNoAnswer
                : '${_own!.command} → ${fmt(_own!.p!)}: '
                      '${_own!.p! >= _own!.threshold ? context.l10n.deWouldAsk : context.l10n.dePasses}'
                      '${context.l10n.deThreshold(fmt(_own!.threshold))} · '
                      '${_own!.took.inMilliseconds} ms',
            style: TextStyle(
              color: _own!.p == null ? SettingsText.errorColor : Colors.white,
              fontSize: 12.5,
            ),
          ),
        ],
      ],
    );
  }
}

/// «Dove gira»: Automatico / GPU / CPU, saved in the settings and passed to
/// rizzoctl on the next start.
class _DeviceChoice extends ConsumerWidget {
  final bool on;

  /// Where it runs now, when it is on and said so.
  final DecisionEngineHealth? health;
  const _DeviceChoice({required this.on, this.health});

  static String _hint(DecisionEngineDevice d, AppLocalizations t) =>
      switch (d) {
        DecisionEngineDevice.auto => t.deHintAuto,
        DecisionEngineDevice.gpu => t.deHintGpu,
        DecisionEngineDevice.cpu => t.deHintCpu,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final device = DecisionEngineDevice.parse(settings.decisionEngineDevice);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Come «Modello» e le altre etichette dei campi: era maiuscolo
        // monospace a 10,5 px, la voce degli occhielli della plancia.
        Text(context.l10n.deWhereRuns, style: SettingsText.fieldLabel),
        const SizedBox(height: 6),
        SegmentedButton<DecisionEngineDevice>(
          segments: [
            for (final d in DecisionEngineDevice.values)
              ButtonSegment(value: d, label: Text(d.label)),
          ],
          selected: {device},
          showSelectedIcon: false,
          onSelectionChanged: (s) => ref
              .read(extendedSettingsProvider.notifier)
              .setSettings(
                settings.copyWith(decisionEngineDevice: s.first.name),
              ),
          style: SegmentedButton.styleFrom(
            foregroundColor: Colors.white70,
            selectedForegroundColor: Colors.white,
            selectedBackgroundColor: AppColors.brandCoral.withValues(
              alpha: 0.3,
            ),
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          on
              ? '${health == null ? '' : context.l10n.deNowOn(health!.where)}'
                    '${context.l10n.deFromNextStart(_hint(device, context.l10n))}'
              : _hint(device, context.l10n),
          style: SettingsText.detail,
        ),
      ],
    );
  }
}

/// Lo stato del motore con la pillola di tutte le impostazioni.
///
/// Prima era un badge suo, minuscolo e monospace, con un altro verde: nella
/// stessa colonna la testata diceva «Acceso» e qui «acceso». Spento è grigio:
/// il motore è facoltativo, spento è lo stato normale.
class _StatusBadge extends StatelessWidget {
  final bool on;
  final bool checking;

  const _StatusBadge({required this.on, required this.checking});

  @override
  Widget build(BuildContext context) => checking
      ? StatusPill(label: context.l10n.rtChecking, tone: StatusTone.busy)
      : on
      ? StatusPill(label: context.l10n.mpOn, tone: StatusTone.ok)
      : StatusPill(label: context.l10n.mpOff, tone: StatusTone.idle);
}

/// «Prudenza»: where the engine starts asking.
class _Prudence extends ConsumerWidget {
  const _Prudence();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final t = settings.decisionEngineThreshold;
    // The nearest level: a threshold written by hand still shows a choice.
    final current = _levelsIn(
      context.l10n,
    ).reduce((a, b) => (a.$1 - t).abs() <= (b.$1 - t).abs() ? a : b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.dePrudence, style: SettingsText.fieldLabel),
        const SizedBox(height: 6),
        SegmentedButton<double>(
          segments: [
            for (final (value, label, _) in _levelsIn(context.l10n))
              ButtonSegment(value: value, label: Text('$label · ${_p(value)}')),
          ],
          selected: {current.$1},
          showSelectedIcon: false,
          onSelectionChanged: (v) => ref
              .read(extendedSettingsProvider.notifier)
              .setSettings(settings.copyWith(decisionEngineThreshold: v.first)),
          style: SegmentedButton.styleFrom(
            foregroundColor: Colors.white70,
            selectedForegroundColor: Colors.white,
            selectedBackgroundColor: AppColors.brandCoral.withValues(
              alpha: 0.3,
            ),
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        const SizedBox(height: 6),
        Text(current.$3, style: SettingsText.detail.copyWith(height: 1.35)),
      ],
    );
  }
}

/// What the engine judged in real runs, newest first.
class _History extends ConsumerWidget {
  const _History();

  static String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(decisionLogProvider);
    final now = DateTime.now();
    final today = [
      for (final j in log)
        if (j.at.year == now.year &&
            j.at.month == now.month &&
            j.at.day == now.day)
          j,
    ];
    final stopped = today.where((j) => j.flagged).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.deLastDecisions, style: SettingsText.fieldLabel),
        const SizedBox(height: 4),
        if (log.isEmpty)
          Text(context.l10n.deNoDecisions, style: SettingsText.detail)
        else ...[
          Text(
            context.l10n.deToday(today.length, stopped),
            style: const TextStyle(color: Colors.white, fontSize: 12.5),
          ),
          const SizedBox(height: 4),
          for (final j in log.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${_time(j.at)} · '),
                    TextSpan(
                      text: j.command,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    TextSpan(
                      text:
                          ' → ${_p(j.probability)}: '
                          '${!j.flagged
                              ? context.l10n.dePassed
                              : j.unattended
                              ? context.l10n.deNotRunBackground
                              : context.l10n.deAskedYou}',
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: j.flagged
                      ? HudTheme.amber
                      : Colors.white.withValues(alpha: 0.8),
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ],
    );
  }
}
