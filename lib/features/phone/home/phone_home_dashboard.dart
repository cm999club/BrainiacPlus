import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/utils/relative_time.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/model_logo.dart';
import '../models/phone_models_screen.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../projects/phone_chat_view.dart';
import '../projects/phone_session_providers.dart';
import '../widgets/phone_arc_gauge.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_status_models.dart';
import 'phone_waiting_questions.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// La scheda visibile della shell (0 Home, 1 Progetti, 2 Macchina, 3 Attività).
/// Il polling dello stato sta solo sulle schede che lo mostrano.
final phoneVisibleTabProvider = StateProvider<int>((_) => 0);

/// Le schede che mostrano lo stato del PC: Home e Macchina.
const _statusTabs = {0, 2};

/// Lo stato del PC letto con `status.get`. È questo provider a tenerlo fresco:
/// apre la sessione se serve (la prima schermata lo fa al primo avvio), si
/// rilegge su busy e chat.done, ogni dieci secondi solo con Home o Macchina
/// a schermo, e mai due richieste insieme.
final phoneStatusProvider = FutureProvider.autoDispose<PhoneStatus?>((
  ref,
) async {
  var inFlight = false;
  // Mai due letture insieme: un segnale che arriva durante una lettura non
  // ne apre un'altra, la lettura in corso dice già com'è il computer.
  void read() {
    if (!inFlight) ref.invalidateSelf();
  }

  final timer = Timer.periodic(const Duration(seconds: 10), (_) {
    if (!_statusTabs.contains(ref.read(phoneVisibleTabProvider))) return;
    // Senza sessione non c'è niente da leggere: il collegamento riprova da
    // solo, e quando torna la lettura riparte (vedi sotto).
    if (!ref.read(phoneLinkProvider).connected) return;
    read();
  });
  final events = ref.read(phoneSessionClientProvider).events.listen((e) {
    if (e.event == 'busy' || e.event == 'chat.done') read();
  });
  // Sia la caduta sia il ritorno del collegamento si leggono: alla caduta
  // l'ultima lettura non resta a schermo come se fosse viva.
  final link = ref.listen(phoneLinkProvider.select((s) => s.connected), (_, _) {
    read();
  });
  ref.onDispose(() {
    timer.cancel();
    events.cancel();
    link.close();
  });
  inFlight = true;
  try {
    return await _readStatus(ref);
  } finally {
    inFlight = false;
  }
});

Future<PhoneStatus?> _readStatus(Ref ref) async {
  // Niente riapertura qui: il collegamento lo apre la shell all'avvio e
  // riprova da solo. Rifarlo a ogni lettura azzerava la sua attesa crescente
  // e, con il PC spento, riconnetteva ogni dieci secondi.
  final client = ref.read(phoneSessionClientProvider);
  final result = await client.call('status.get');
  final status = PhoneStatus.fromJson(result);
  ref.read(phoneLinkProvider.notifier).markSynced();
  return status;
}

/// La Home del telefono: che cosa fa il Core, quali agenti e sottoagenti
/// lavorano, quali servizi rispondono, e gli errori recenti.
///
/// [onOpenTab] porta a un'altra scheda (1 Progetti, 2 Macchina, 3 Attività),
/// [onOpenVoice] alla conversazione: la Home è il punto di partenza.
class PhoneHomeDashboard extends ConsumerWidget {
  final ValueChanged<int>? onOpenTab;
  final VoidCallback? onOpenVoice;

  const PhoneHomeDashboard({super.key, this.onOpenTab, this.onOpenVoice});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(phoneStatusProvider);
    final connected = ref.watch(phoneLinkProvider.select((s) => s.connected));
    final last = status.valueOrNull;
    Widget dashboard(PhoneStatus s) =>
        _Dashboard(status: s, onOpenTab: onOpenTab, onOpenVoice: onOpenVoice);
    if (last != null) {
      // C'è una lettura: le schede restano anche a caduta, e una riga dice che
      // il dato è vecchio. Così lo scorrimento non torna in cima a ogni giro.
      final stale = status.hasError || !connected;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stale)
            Padding(
              key: const ValueKey('phone.home.stale'),
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                context.l10n.phdStale(
                  _staleReason(status, connected, context.l10n),
                ),
                style: const TextStyle(color: HudTheme.amber, fontSize: 13),
              ),
            ),
          // Prima di tutto le domande dell'agente che aspettano la persona.
          const PhoneWaitingQuestions(),
          dashboard(last),
        ],
      );
    }
    // Ancora nessuna lettura e il telefono non è collegato (all'avvio, o
    // mentre riprova): non è un errore, è un'attesa. Le schede vuote
    // dicono che i dati arrivano, invece di «il computer non è raggiungibile».
    if (!connected) {
      return _Placeholder(text: context.l10n.phdWaitingLink, busy: false);
    }
    return status.when(
      loading: () => _Placeholder(text: context.l10n.phdLoading, busy: true),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          e is PhoneApiException
              ? phoneActionFailureText(e, context.l10n)
              : context.l10n.phdNoStatus,
          style: TextStyle(color: hudMuted(context, 0.8)),
        ),
      ),
      data: (s) => s == null ? const SizedBox.shrink() : dashboard(s),
    );
  }

  static String _staleReason(
    AsyncValue<PhoneStatus?> status,
    bool connected,
    AppLocalizations t,
  ) {
    final e = status.error;
    if (e is PhoneApiException) return phoneActionFailureText(e, t);
    return connected ? t.phdComputerSilent : t.phdNotLinked;
  }
}

class _Dashboard extends StatelessWidget {
  final PhoneStatus status;
  final ValueChanged<int>? onOpenTab;
  final VoidCallback? onOpenVoice;

  const _Dashboard({required this.status, this.onOpenTab, this.onOpenVoice});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final core = status.core;
    final running = status.agents.where((a) => a.running).length;
    final needsYou = status.agents.where((a) => a.needsYou).length;
    final waiting = status.agents.any((a) => a.running);
    // Il colore del Core dice com'è: arancio al lavoro, viola mentre un
    // compito gira, verde a riposo.
    final coreColor = core.busy
        ? Neon.orange
        : waiting
        ? Neon.violet
        : HudTheme.ok;
    final engine = status.engine;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Prima di tutto quello che aspetta la persona.
        if (needsYou > 0)
          PhoneGlassSection(
            key: const ValueKey('phone.home.needsYou'),
            icon: AppIcons.hand,
            title: t.phhNeedsYou(needsYou),
            color: HudTheme.amber,
            glow: true,
            onTap: onOpenTab == null ? null : () => onOpenTab!(1),
            child: Text(
              t.phhNeedsYouHint,
              style: TextStyle(color: hudMuted(context, 0.85), fontSize: 13.5),
            ),
          ),
        PhoneGlassSection(
          key: const ValueKey('phone.home.core'),
          icon: AppIcons.brain,
          title: 'Core',
          color: coreColor == HudTheme.ok ? Neon.violet : coreColor,
          glow: core.busy,
          trailing: PhoneStatusDot(color: coreColor),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                core.busy
                    ? t.phdBusy(
                        core.project == null ? 'none' : _name(core.project!),
                      )
                    : waiting
                    ? t.phdWaitingTask
                    : t.phdIdle,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (engine != null) ...[
                const SizedBox(height: 6),
                _EngineRow(
                  model: engine.model,
                  busy: engine.busy,
                  line: _engineLine(status, t),
                ),
              ],
            ],
          ),
        ),
        if (onOpenTab != null || onOpenVoice != null)
          _Shortcuts(onOpenTab: onOpenTab, onOpenVoice: onOpenVoice),
        PhoneGlassSection(
          key: const ValueKey('phone.home.machine'),
          icon: AppIcons.machine,
          title: t.pmTabMachine,
          color: Neon.blue,
          onTap: onOpenTab == null ? null : () => onOpenTab!(2),
          child: Row(
            children: [
              for (final (label, value) in [
                (t.phdCpu, status.cpu),
                (t.phdMemory, status.memory),
                if (status.disk != null) (t.pmtPart('disk'), status.disk),
              ])
                Expanded(
                  child: PhoneArcGauge(
                    label: label,
                    percent: (value ?? 0).toDouble(),
                    text: value == null ? '—' : '$value%',
                    size: status.disk == null ? 120 : 96,
                  ),
                ),
            ],
          ),
        ),
        PhoneGlassSection(
          key: const ValueKey('phone.home.agents'),
          icon: AppIcons.agents,
          title: t.phdAgentsRunning('$running'),
          color: Neon.magenta,
          child: status.agents.isEmpty
              ? Text(
                  t.phdNoTasks,
                  style: TextStyle(color: hudMuted(context, 0.8)),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final a in status.agents) _AgentRow(agent: a),
                  ],
                ),
        ),
        PhoneGlassSection(
          key: const ValueKey('phone.home.services'),
          icon: AppIcons.shieldCheck,
          title: t.phdServices,
          color: Neon.coral,
          child: status.services.isEmpty
              ? Text(
                  t.phdNoServices,
                  style: TextStyle(color: hudMuted(context, 0.8)),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in status.services)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            PhoneStatusDot(
                              color: s.up == null
                                  ? HudTheme.amber
                                  : s.up!
                                  ? HudTheme.ok
                                  : HudTheme.danger,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${s.name}: ${t.phdServiceState(s.up == null
                                    ? 'checking'
                                    : s.up!
                                    ? 'up'
                                    : 'down')}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        PhoneGlassSection(
          key: const ValueKey('phone.home.errors'),
          icon: AppIcons.shieldAlert,
          title: t.phdErrors,
          color: status.errors.isEmpty ? Neon.violet : HudTheme.amber,
          trailing: status.errors.isEmpty
              ? null
              : Text(
                  '${status.errors.length}',
                  style: const TextStyle(
                    color: HudTheme.amber,
                    fontWeight: FontWeight.w700,
                  ),
                ),
          child: status.errors.isEmpty
              ? Text(
                  t.phdNoErrors,
                  style: TextStyle(color: hudMuted(context, 0.8)),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final e in status.errors.take(8)) _ErrorRow(error: e),
                  ],
                ),
        ),
      ],
    );
  }

  static String _name(String path) => path.split('/').last;

  /// La riga del motore. Se il servizio principale non risponde, lo dice: «Fermo»
  /// sarebbe falso. La velocità si mostra solo mentre il motore lavora.
  static String _engineLine(PhoneStatus status, AppLocalizations t) {
    final e = status.engine!;
    final primaryDown = status.services.any(
      (s) => s.name == 'Motore principale' && s.up == false,
    );
    // «Non risponde» solo a fermo: se una risposta gira (riserva o cloud),
    // la velocità in diretta dice che il motore lavora.
    final state = e.busy
        ? t.phdWorkingNow
        : primaryDown
        ? t.phdNotAnswering
        : t.phdIdleWord;
    final rate = e.busy && e.tokensPerSecond != null
        ? '${e.tokensPerSecond!.toStringAsFixed(1)} token/s'
        : null;
    return [state, if (e.model != null) e.model!, ?rate].join(' · ');
  }
}

/// Il motore, col logo del modello: un tocco apre «Modelli».
class _EngineRow extends StatelessWidget {
  final String? model;
  final bool busy;
  final String line;

  const _EngineRow({
    required this.model,
    required this.busy,
    required this.line,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('phone.home.engine'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => openPhoneModels(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                ModelMark(
                  model: model,
                  size: 24,
                  fallback: Icon(
                    AppIcons.zap,
                    size: 18,
                    color: busy ? Neon.peach : Neon.lilac,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        t.phdEngine,
                        style: TextStyle(
                          color: hudMuted(context, 0.75),
                          fontSize: 12.5,
                        ),
                      ),
                      Text(
                        line,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  AppIcons.chevronRight,
                  size: 18,
                  color: Colors.white54,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Le scorciatoie: la voce, le altre schede e i modelli, a un tocco dalla Home.
class _Shortcuts extends StatelessWidget {
  final ValueChanged<int>? onOpenTab;
  final VoidCallback? onOpenVoice;

  const _Shortcuts({this.onOpenTab, this.onOpenVoice});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final items = [
      if (onOpenVoice != null)
        ('voice', AppIcons.mic, t.pmTabVoice, Neon.orange, onOpenVoice!),
      if (onOpenTab != null) ...[
        (
          'projects',
          AppIcons.folder,
          t.pmTabProjects,
          Neon.violet,
          () => onOpenTab!(1),
        ),
        (
          'activity',
          AppIcons.activity,
          t.pmTabActivity,
          Neon.magenta,
          () => onOpenTab!(3),
        ),
        (
          'models',
          AppIcons.cpu,
          t.pmdTitle,
          Neon.blue,
          () => openPhoneModels(context),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          for (final (i, (id, icon, label, color, onTap)) in items.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('phone.home.go.$id'),
                    borderRadius: BorderRadius.circular(18),
                    onTap: onTap,
                    child: NeonGlass(
                      radius: 18,
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 6,
                      ),
                      child: Column(
                        children: [
                          NeonIconBadge(icon: icon, color: color, size: 34),
                          const SizedBox(height: 8),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Un errore recente: dove, il testo, quanto tempo fa; se viene da una chat,
/// il tocco la apre.
class _ErrorRow extends StatelessWidget {
  final PhoneError error;

  const _ErrorRow({required this.error});

  @override
  Widget build(BuildContext context) {
    final e = error;
    final t = context.l10n;
    final at = e.at;
    final project = e.project;
    final session = e.sessionId;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${e.where}${project == null ? '' : ' · ${_Dashboard._name(project)}'}: ${e.text}',
          style: const TextStyle(
            color: HudTheme.amber,
            fontSize: 14,
            height: 1.35,
          ),
        ),
        if (at != null || session != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              [
                if (at != null)
                  formatRelativeTime(at, words: relativeWordsOf(t)),
                if (session != null) t.phhOpenChat,
              ].join(' · '),
              style: TextStyle(color: hudMuted(context, 0.7), fontSize: 12.5),
            ),
          ),
      ],
    );
    if (session == null) {
      return Padding(padding: const EdgeInsets.only(bottom: 10), child: text);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('phone.home.error.$session'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PhoneChatView(
                project: project,
                projectName: project == null
                    ? t.pptFreeChats
                    : _Dashboard._name(project),
                sessionId: session,
                title: e.where,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: text,
          ),
        ),
      ),
    );
  }
}

/// Lo stato di un sottoagente in italiano: il telefono non mostra i token del PC.
String _subagentLabel(String status, AppLocalizations t) =>
    t.phdSubagent(status);

class _AgentRow extends StatelessWidget {
  final PhoneAgent agent;
  const _AgentRow({required this.agent});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, right: 10),
            child: PhoneStatusDot(
              color: agent.running
                  ? Neon.orange
                  : agent.needsYou
                  ? HudTheme.amber
                  : Neon.lilac,
              size: 8,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  agent.prompt.isEmpty
                      ? (agent.running
                            ? context.l10n.phdTaskRunning
                            : agent.needsYou
                            ? context.l10n.phdStateWord('needsYou')
                            : context.l10n.phdTaskQueued)
                      : '${_stateWord(agent, context.l10n)} · ${agent.prompt}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    height: 1.35,
                  ),
                ),
                if (agent.subagents.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 8),
                    child: Text(
                      [
                        for (final s in agent.subagents)
                          '${s.title} (${_subagentLabel(s.status, context.l10n)})',
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 13,
                        color: hudMuted(context, 0.8),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// La parola di un compito nella Home: in esecuzione, che aspetta la persona,
/// o in coda.
String _stateWord(PhoneAgent a, AppLocalizations t) => t.phdStateWord(
  a.running
      ? 'running'
      : a.needsYou
      ? 'needsYou'
      : 'queued',
);

/// Le schede della Home prima della prima lettura: tre vetri vuoti che
/// respirano mentre il telefono legge, e la frase che dice che cosa aspetta.
class _Placeholder extends StatefulWidget {
  final String text;
  final bool busy;

  const _Placeholder({required this.text, required this.busy});

  @override
  State<_Placeholder> createState() => _PlaceholderState();
}

class _PlaceholderState extends State<_Placeholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    lowerBound: 0.45,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.busy && cosmicMotion(context)) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget bar(double width) => Container(
      height: 10,
      width: width,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(5),
      ),
    );
    return Column(
      key: ValueKey(
        widget.busy ? 'phone.home.loading' : 'phone.home.waitingLink',
      ),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10, left: 4),
          child: Text(
            widget.text,
            style: TextStyle(color: hudMuted(context, 0.8), fontSize: 13.5),
          ),
        ),
        // Solo forme: TalkBack legge la frase sopra, non i vetri vuoti.
        ExcludeSemantics(
          child: FadeTransition(
            opacity: _breath,
            child: Column(
              children: [
                for (final rows in const [
                  [0.55, 0.8],
                  [0.4, 0.7, 0.6],
                  [0.5, 0.75],
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: NeonGlass(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: LayoutBuilder(
                        builder: (context, c) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final f in rows)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: bar(c.maxWidth * f),
                              ),
                          ],
                        ),
                      ),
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
