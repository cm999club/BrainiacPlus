import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/utils/relative_future.dart';
import '../../../core/utils/relative_time.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../automation/services/cron_schedule.dart';
import '../widgets/phone_glass_section.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../projects/phone_retry_state.dart';
import 'phone_automation_form.dart';
import '../projects/phone_session_models.dart';
import '../projects/phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Sale a ogni ritorno sulla scheda Attività: la scheda rilegge l'elenco, così
/// «Nuova attività» si accende da sola se sul PC è stato acceso il permesso.
final phoneAutomationsReopenedProvider = StateProvider<int>((ref) => 0);

/// Le attività pianificate del PC: stato, prossima e ultima esecuzione, esiti.
/// Sola lettura per ora: creare o cambiare un'attività dal telefono è una
/// scelta a parte (vedi il piano).
class PhoneAutomationsTab extends ConsumerStatefulWidget {
  const PhoneAutomationsTab({super.key});

  @override
  ConsumerState<PhoneAutomationsTab> createState() =>
      _PhoneAutomationsTabState();
}

class _PhoneAutomationsTabState extends ConsumerState<PhoneAutomationsTab> {
  List<PhoneAutomation>? _items;
  String? _error;
  // Il computer dice se questo telefono può crearne: senza, «Nuova attività»
  // resta spenta e dice perché, invece di mandare una richiesta che rifiuta.
  bool _canCreate = true;
  // Il computer dice se da qui si può mettere in pausa: un computer di prima
  // non lo dice, e il pulsante non c'è.
  bool _canPause = false;
  // L'attività che si sta fermando adesso: il suo pulsante aspetta.
  String? _pausing;
  // Il computer dice se da qui un'attività accesa parte subito («Esegui
  // ora»): serve il permesso di far lavorare l'agente.
  bool _canRun = false;
  // L'attività che si sta facendo partire adesso.
  String? _starting;
  AppLifecycleListener? _lifecycle;

  /// Il filtro sopra l'elenco: tutte, le attive o quelle in pausa.
  var _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    _load();
    // Tornata in primo piano l'app, il permesso può essere cambiato sul PC.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_load()));
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // La scheda può essere aperta prima della Progetti: senza sessione ogni
    // chiamata direbbe «non raggiungibile». Si apre la sessione prima.
    if (!ref.read(phoneLinkProvider).connected) {
      await ref.read(phoneLinkProvider.notifier).refresh();
    }
    try {
      final result = await ref
          .read(phoneSessionClientProvider)
          .call('automations.list');
      final list = result['automations'];
      if (!mounted) return;
      setState(() {
        _error = null;
        _canCreate = result['canCreate'] != false;
        _canPause = result['canPause'] == true;
        _canRun = result['canRun'] == true;
        _items = [
          if (list is List)
            for (final a in list) ?PhoneAutomation.fromJson(a),
        ];
      });
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      // Con un elenco già a schermo, un giro andato male non lo cancella.
      setState(() => _error = phoneFailureText(e, context.l10n));
    }
  }

  /// Ferma [a] sul computer. Riaccenderla si fa lì: lo dice il messaggio.
  Future<void> _pause(PhoneAutomation a) async {
    if (_pausing != null) return;
    setState(() => _pausing = a.id);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.l10n;
    String text;
    try {
      await ref.read(phoneSessionClientProvider).call('automations.pause', {
        'id': a.id,
      });
      text = t.patPausedDone(a.name);
    } on PhoneApiException catch (e) {
      text = phoneFailureText(e, t);
    }
    if (!mounted) return;
    setState(() => _pausing = null);
    messenger?.showSnackBar(SnackBar(content: Text(text)));
    await _load();
  }

  /// Fa partire [a] adesso sul computer: anticipa il suo orario.
  Future<void> _run(PhoneAutomation a) async {
    if (_starting != null) return;
    setState(() => _starting = a.id);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.l10n;
    String text;
    try {
      await ref.read(phoneSessionClientProvider).call('automations.run', {
        'id': a.id,
      });
      text = t.patRunStarted(a.name);
    } on PhoneApiException catch (e) {
      text = phoneFailureText(e, t);
    }
    if (!mounted) return;
    setState(() => _starting = null);
    messenger?.showSnackBar(SnackBar(content: Text(text)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    // Quando il collegamento torna, l'elenco si rilegge da solo.
    // Solo se la scheda era ferma su un errore: l'apertura normale non ricarica
    // due volte.
    ref.listen(phoneLinkProvider.select((l) => l.connected), (was, up) {
      if (up && was != true && _error != null) unawaited(_load());
    });
    ref.listen(phoneAutomationsReopenedProvider, (_, _) => unawaited(_load()));
    final items = _items;
    if (items == null) {
      return _error != null
          ? PhoneRetryState(message: _error!, onRetry: () => _load())
          : const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('phone.automations.list'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FilledButton.icon(
              key: const ValueKey('phone.automations.new'),
              onPressed: !_canCreate
                  ? null
                  : () async {
                      final created = await Navigator.of(context).push<bool>(
                        MaterialPageRoute<bool>(
                          builder: (_) => const PhoneAutomationForm(),
                        ),
                      );
                      if (created == true) unawaited(_load());
                    },
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: Neon.violet.withValues(alpha: 0.32),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
                // Spenta resta leggibile anche col tema chiaro del sistema.
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
              ),
              icon: const Icon(AppIcons.add, size: 20),
              label: Text(context.l10n.patNew),
            ),
          ),
          if (!_canCreate)
            Padding(
              key: const ValueKey('phone.automations.cannot'),
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                context.l10n.patCannotCreate,
                style: const TextStyle(color: HudTheme.amber, fontSize: 13),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                context.l10n.patNoRefresh(_error!),
                style: const TextStyle(color: HudTheme.amber, fontSize: 13),
              ),
            ),
          if (items.isNotEmpty) _Summary(items: items),
          // Il filtro serve solo quando ci sono le due specie.
          if (items.any((a) => a.paused) && items.any((a) => !a.paused))
            _FilterBar(
              value: _filter,
              onChanged: (f) => setState(() => _filter = f),
            ),
          if (items.isEmpty) _Empty(canCreate: _canCreate),
          // Prima le accese, poi quelle che aspettano la conferma del computer,
          // poi quelle in pausa, con meno peso.
          for (final a in [
            ..._bySoonest(items.where((a) => a.scheduled)),
            ...items.where((a) => !a.scheduled && a.awaitsConfirmation),
            ...items.where((a) => !a.scheduled && !a.awaitsConfirmation),
          ])
            if (_filter.keeps(a))
              _AutomationCard(
                automation: a,
                pausing: _pausing == a.id,
                onPause: _canPause && !a.paused ? () => _pause(a) : null,
                starting: _starting == a.id,
                onRun: _canRun && a.scheduled && a.status != 'running'
                    ? () => _run(a)
                    : null,
              ),
        ],
      ),
    );
  }
}

/// Le accese dalla più vicina: prima quella che parte prima, in fondo
/// quelle senza un orario.
List<PhoneAutomation> _bySoonest(Iterable<PhoneAutomation> items) =>
    items.toList()..sort((a, b) {
      final x = a.nextRun, y = b.nextRun;
      if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
      return x.compareTo(y);
    });

/// Il riepilogo in testa: quante attive, quante in pausa, la prossima.
class _Summary extends StatelessWidget {
  final List<PhoneAutomation> items;

  const _Summary({required this.items});

  @override
  Widget build(BuildContext context) {
    // Come il PC: «Attive» sono le accese, «In pausa» le spente.
    final active = items.where((a) => a.scheduled).length;
    final paused = items.where((a) => a.paused).length;
    final waiting = items.where((a) => a.awaitsConfirmation).length;
    final soonest = _bySoonest(
      items.where((a) => a.scheduled && a.nextRun != null),
    ).firstOrNull;
    final nextText = soonest == null
        ? '—'
        : formatWhen(soonest.nextRun!, l10n: context.l10n);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NeonGlass(
        radius: 13,
        fill: 0.08,
        child: Column(
          key: const ValueKey('phone.automations.summary'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    value: '$active',
                    label: context.l10n.patActive,
                    color: HudTheme.ok,
                  ),
                ),
                Expanded(
                  child: _Stat(
                    value: '$paused',
                    label: context.l10n.patPaused,
                    color: HudTheme.amber,
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: _Stat(
                    value: nextText,
                    // Quale parte, oltre a quando.
                    label: soonest == null
                        ? context.l10n.schedNextOne
                        : '${context.l10n.schedNextOne} · ${soonest.name}',
                    color: HudTheme.violetSoft,
                  ),
                ),
              ],
            ),
            if (waiting > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10, left: 4),
                child: Text(
                  context.l10n.patWaiting(waiting),
                  style: const TextStyle(color: HudTheme.amber, fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _Stat({required this.value, required this.label, required this.color});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $value',
    container: true,
    // Un nodo solo: le due Text dentro non si dicono di nuovo.
    excludeSemantics: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: value.length > 6 ? 15 : 20,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: hudMuted(context, 0.7), fontSize: 12),
          ),
        ],
      ),
    ),
  );
}

class _AutomationCard extends StatelessWidget {
  final PhoneAutomation automation;

  /// Ferma l'attività sul computer. Null: niente pulsante (già in pausa, o
  /// un computer che non lo permette).
  final VoidCallback? onPause;

  /// La pausa è partita e aspetta la risposta del computer.
  final bool pausing;

  /// Fa partire adesso l'attività. Null: niente pulsante (in pausa, da
  /// confermare, già al lavoro, o senza il permesso del computer).
  final VoidCallback? onRun;

  /// «Esegui ora» è partito e aspetta la risposta del computer.
  final bool starting;

  const _AutomationCard({
    required this.automation,
    this.onPause,
    this.pausing = false,
    this.onRun,
    this.starting = false,
  });

  @override
  Widget build(BuildContext context) {
    final a = automation;
    // La parola è quella del PC, dal suo motivo di blocco (vedi stateWord).
    final t = context.l10n;
    final state = t.patState(a.stateId);
    final stateColor = switch (a.stateId) {
      'active' => HudTheme.ok,
      'paused' => Neon.lilac,
      _ => HudTheme.amber,
    };
    // La pianificazione in parole: «ogni giorno alle 08:00».
    final words = a.cron.isEmpty ? t.patNotSet : describeCron(a.cron, t);
    final schedule = _capital(words);
    // Com'è andata l'ultima, e se sta girando adesso: solo per le accese.
    final lastFailed = !a.paused && a.status == 'failed';
    final running = !a.paused && a.status == 'running';
    final soon = a.nextRun == null || a.paused
        ? null
        : a.nextRun!.difference(DateTime.now()).inMinutes;
    final next = a.paused
        ? t.patNextPaused
        : a.nextRun == null
        ? '—'
        : [
            formatWhen(a.nextRun!, l10n: t),
            // Entro un'ora si conta: «tra 25 min».
            if (soon != null && soon >= 0 && soon < 60)
              t.patInMinutes(soon < 1 ? 1 : soon),
          ].join(' · ');
    final last = a.lastRun == null
        ? t.obNever
        : formatRelativeTime(a.lastRun!, words: relativeWordsOf(t));
    // Un nodo con tutto ciò che c'è scritto, detto una volta.
    final spoken = [
      '${a.name}, $state',
      // La riga ambra, che dice perché non parte: TalkBack la legge come la vede.
      if (a.awaitsConfirmation) context.l10n.patAwaits,
      if (running) t.patRunningNow,
      if (lastFailed) t.patLastFailed,
      if (a.description.isNotEmpty) a.description,
      t.patScheduleSpoken(words),
      t.patNextSpoken(a.nextRun == null && !a.paused ? t.patNoneWord : next),
      t.patLastSpoken(last),
      t.patOutcomes(a.successCount, a.failureCount),
    ].join('. ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Opacity(
        // Le spente pesano meno: si vedono, ma non chiamano.
        opacity: a.paused ? 0.78 : 1,
        child: NeonGlass(
          radius: 13,
          fill: 0.08,
          border: a.awaitsConfirmation
              ? HudTheme.amber.withValues(alpha: 0.5)
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Il testo della card, detto una volta; il pulsante sotto resta
              // un pulsante anche per TalkBack.
              Semantics(
                key: ValueKey('phone.automation.${a.id}'),
                label: spoken,
                container: true,
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        NeonIconBadge(
                          icon: a.paused
                              ? AppIcons.pause
                              : lastFailed
                              ? AppIcons.triangleAlert
                              : running
                              ? AppIcons.play
                              : AppIcons.activity,
                          color: a.paused
                              ? Neon.blue
                              : lastFailed
                              ? HudTheme.danger
                              : running
                              ? Neon.violet
                              : Neon.magenta,
                          size: 30,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            a.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: stateColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: stateColor.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PhoneStatusDot(color: stateColor, size: 7),
                              const SizedBox(width: 6),
                              Text(
                                state,
                                style: TextStyle(
                                  color: stateColor,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (a.description.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        a.description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: hudMuted(context, 0.75),
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ],
                    if (a.awaitsConfirmation) ...[
                      const SizedBox(height: 6),
                      Text(
                        context.l10n.patAwaitsDot,
                        style: const TextStyle(
                          color: HudTheme.amber,
                          fontSize: 13,
                        ),
                      ),
                    ],
                    if (running || lastFailed) ...[
                      const SizedBox(height: 6),
                      Row(
                        key: ValueKey(
                          'phone.automation.${a.id}.${running ? 'running' : 'failed'}',
                        ),
                        children: [
                          PhoneStatusDot(
                            color: running ? Neon.violet : HudTheme.danger,
                            size: 7,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              running ? t.patRunningNow : t.patLastFailed,
                              style: TextStyle(
                                color: running ? Neon.lilac : HudTheme.danger,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    _Line(
                      icon: AppIcons.calendarDays,
                      label: context.l10n.patSchedule,
                      value: schedule,
                    ),
                    _Line(
                      icon: AppIcons.clock,
                      label: context.l10n.schedNextOne,
                      value: next,
                    ),
                    _Line(
                      icon: AppIcons.history,
                      label: context.l10n.patLast,
                      value: last,
                    ),
                    _Line(
                      icon: AppIcons.listChecks,
                      label: context.l10n.patOutcomesLabel,
                      value: a.successCount + a.failureCount == 0
                          ? t.patNoRunsYet
                          : t.patOutcomes(a.successCount, a.failureCount),
                      // Il rosso è per l'ultima andata male; il conto
                      // intero lo dice la barra sotto, verde e rossa.
                      color: lastFailed ? HudTheme.danger : null,
                    ),
                    if (a.successCount + a.failureCount > 0) ...[
                      const SizedBox(height: 8),
                      _OutcomeBar(
                        key: ValueKey('phone.automation.${a.id}.outcomes'),
                        success: a.successCount,
                        failure: a.failureCount,
                      ),
                    ],
                  ],
                ),
              ),
              if (onPause != null || pausing || onRun != null || starting)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 4,
                    children: [
                      if (onRun != null || starting)
                        TextButton.icon(
                          key: ValueKey('phone.automation.${a.id}.run'),
                          onPressed: starting ? null : onRun,
                          style: TextButton.styleFrom(
                            foregroundColor: Neon.peach,
                            minimumSize: const Size(48, 44),
                          ),
                          icon: starting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(AppIcons.play, size: 18),
                          label: Text(context.l10n.patRunNow),
                        ),
                      if (onPause != null || pausing)
                        TextButton.icon(
                          key: ValueKey('phone.automation.${a.id}.pause'),
                          onPressed: pausing ? null : onPause,
                          style: TextButton.styleFrom(
                            foregroundColor: Neon.lilac,
                            minimumSize: const Size(48, 44),
                          ),
                          icon: pausing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(AppIcons.pause, size: 18),
                          label: Text(context.l10n.patPause),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _capital(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Quali attività mostra l'elenco.
enum _Filter {
  all,
  active,
  paused;

  bool keeps(PhoneAutomation a) => switch (this) {
    all => true,
    active => !a.paused,
    paused => a.paused,
  };
}

/// Tutte · Attive · In pausa, sopra l'elenco.
class _FilterBar extends StatelessWidget {
  final _Filter value;
  final ValueChanged<_Filter> onChanged;

  const _FilterBar({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final labels = {
      _Filter.all: t.patFilterAll,
      _Filter.active: t.patActive,
      _Filter.paused: t.patPaused,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 8,
        children: [
          for (final f in _Filter.values)
            ChoiceChip(
              key: ValueKey('phone.automations.filter.${f.name}'),
              label: Text(labels[f]!),
              selected: value == f,
              onSelected: (_) => onChanged(f),
              showCheckmark: false,
              labelStyle: TextStyle(
                color: value == f ? Colors.white : Colors.white70,
                fontWeight: value == f ? FontWeight.w700 : FontWeight.w500,
              ),
              backgroundColor: Colors.white.withValues(alpha: 0.06),
              selectedColor: Neon.violet.withValues(alpha: 0.45),
              side: BorderSide(
                color: value == f
                    ? Neon.violet
                    : Colors.white.withValues(alpha: 0.18),
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(8)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Nessuna attività: che cosa sono, e da dove si crea la prima.
class _Empty extends StatelessWidget {
  final bool canCreate;

  const _Empty({required this.canCreate});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Padding(
      key: const ValueKey('phone.automations.empty'),
      padding: const EdgeInsets.only(top: 4),
      child: NeonGlass(
        radius: 15,
        fill: 0.08,
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
        child: Column(
          children: [
            const NeonIconBadge(
              icon: AppIcons.calendarDays,
              color: Neon.magenta,
              size: 48,
            ),
            const SizedBox(height: 12),
            Text(
              t.patNone,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              canCreate ? t.patEmptyHint : t.patEmptyHintPc,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: hudMuted(context, 0.75),
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Le esecuzioni come una barra: verde per le riuscite, rossa per le fallite.
class _OutcomeBar extends StatelessWidget {
  final int success;
  final int failure;

  const _OutcomeBar({super.key, required this.success, required this.failure});

  @override
  Widget build(BuildContext context) {
    // Un ColoredBox senza figlio è alto zero dentro una Row: la barra non si
    // vedeva. La Row stira i pezzi a tutta l'altezza.
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 6,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (success > 0)
              Expanded(
                flex: success,
                child: const ColoredBox(color: HudTheme.ok),
              ),
            if (failure > 0)
              Expanded(
                flex: failure,
                child: const ColoredBox(color: HudTheme.danger),
              ),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? color;

  const _Line({
    required this.icon,
    required this.label,
    required this.value,
    this.color,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1, right: 6),
          child: Icon(icon, size: 14, color: Neon.lilac),
        ),
        SizedBox(
          width: 78,
          child: Text(
            label,
            style: TextStyle(color: hudMuted(context, 0.7), fontSize: 13),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(color: color ?? Colors.white, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}
