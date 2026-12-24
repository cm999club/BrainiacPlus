import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/activity/recent_activity_screen.dart';
import '../../features/ai_assistant/widgets/chat/sidebar_destinations.dart';
import '../../features/automation/controllers/automation_view_providers.dart';
import '../../features/automation/services/automation_run_state.dart';
import '../../features/dashboard/board/board_controller.dart';
import '../../features/dashboard/controllers/gpu_metrics_provider.dart';
import '../../features/dashboard/controllers/machine_history_provider.dart';
import '../../features/dashboard/controllers/system_metrics_provider.dart';
import '../../features/dashboard/widgets/hud/dashboard_shortcuts.dart'
    show showShortcutsHelp;
import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../features/dashboard/widgets/hud/project_roots_sheet.dart';
import '../../features/dashboard/widgets/machine/live_trace.dart';
import '../../routes/app_routes.dart';
import '../config/feature_flags.dart';
import '../navigation/navigation_service.dart';
import '../theme/app_icons.dart';
import '../utils/relative_future.dart';
import '../window/window_chrome.dart';

/// Il menu dell'app, raggiungibile da ogni pagina con l'hamburger.
///
/// Era la sidebar della chat: conosceva le conversazioni e, in fondo,
/// quattro destinazioni — e viveva su una sola superficie, dentro
/// `ChatWorkspace`, nascosta sotto i 900px. Tutto il resto stava sparso
/// nelle intestazioni: il grafo e il registro solo nella riga alta della
/// plancia, i quattro dettagli di sistema solo nei numeri dei vitali (che
/// sotto 760px non c'erano), i pacchetti **da nessuna parte**.
///
/// Qui la navigazione vive in un posto solo. Le conversazioni restano
/// accanto alla chat, dove servono mentre si conversa.
///
/// Si apre come **rotta spinta**, non come `Drawer`: ogni pagina spinta
/// costruisce il proprio `Scaffold`, quindi `openDrawer()` su quello del
/// guscio sarebbe un no-op silenzioso. E un overlay sopra `MaterialApp`
/// non ha un `Navigator`: `showDialog` da lì lancia, e questa sidebar deve
/// aprire dialog.
Future<void> showAppSidebar(BuildContext context) {
  final instant = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: context.l10n.sbCloseMenu,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: instant
        ? Duration.zero
        : const Duration(milliseconds: 220),
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: 300,
        height: double.infinity,
        // La barriera ferma il puntatore, non un requestFocus() fatto da
        // sotto: il fuoco va racchiuso a mano, o la tastiera continua a
        // guidare la pagina coperta.
        child: FocusScope(
          autofocus: true,
          child: const Material(
            color: HudTheme.panel,
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.horizontal(right: Radius.circular(18)),
            child: SafeArea(
              child: Column(
                children: [
                  _NativeControlsGap(),
                  Expanded(child: AppSidebar()),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(-1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

/// The room for the traffic lights of a Mac, which sit over the menu's top
/// left corner: without it they covered the first heading. Nothing where
/// the app draws its own buttons, at the right.
class _NativeControlsGap extends StatelessWidget {
  const _NativeControlsGap();

  @override
  Widget build(BuildContext context) {
    final chrome = WindowChrome.instance;
    return ValueListenableBuilder<WindowChromeState>(
      valueListenable: chrome.state,
      builder: (context, state, _) =>
          SizedBox(height: state.custom && chrome.nativeControls ? 24 : 0),
    );
  }
}

/// Il contenuto del menu. Pubblico perché i test lo montino da solo.
class AppSidebar extends ConsumerWidget {
  /// Quali schede della shell sono accese: [isTabEnabled]. I test passano
  /// le due strade, qualunque cosa dicano i flag.
  final bool Function(int tab) tabEnabled;

  const AppSidebar({super.key, this.tabEnabled = isTabEnabled});

  /// Chiude **questo** foglio e restituisce il navigatore su cui agire.
  ///
  /// Per riferimento, non con un `pop()` cieco: sopra può essersi aperta
  /// una conferma di un agente in background, e scartarla vale «no» —
  /// un comando rifiutato in silenzio. Stessa disciplina di
  /// `project_detail_screen.dart`.
  NavigatorState _close(BuildContext context) {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) navigator.removeRoute(route);
    return navigator;
  }

  void _push(BuildContext context, String routeName) =>
      _close(context).pushNamed(routeName);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Colonna, non una sola lista: il piede porta il pallino di salute del
    // backend, e in fondo a un ListView abbastanza lungo non veniva
    // nemmeno costruito — lo stato che vuoi sempre sotto gli occhi
    // scompariva appena la sidebar cresceva.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            children: [
              // Niente riga «Plancia»: il marchio porta a casa da OGNI
              // intestazione (riga alta, PageNavCluster, impostazioni) a
              // un tocco, e Esc fa lo stesso. Due tocchi per arrivare
              // dove uno già basta non è una destinazione, è peso.
              _GroupLabel(context.l10n.sbDestinations),
              // Prima non c'era: l'unica porta era un'azione rapida da
              // aggiungere a mano alla plancia. Con l'area spenta la riga
              // non si costruisce, e niente delle automazioni si legge.
              if (tabEnabled(NavigationService.tabAutomation))
                _AutomationsRow(
                  onTap: () => NavigationService().navigateToTab(
                    context,
                    NavigationService.tabAutomation,
                  ),
                ),
              // La plancia alternativa: accanto alla plancia, non al suo
              // posto. Spenta in feature_flags.dart, la riga non c'è.
              if (kWorkspace3dEnabled)
                _Row(
                  key: const ValueKey('workspace3d.sidebar.row'),
                  icon: AppIcons.workspace3d,
                  label: context.l10n.sbWorkspace3d,
                  // Il nome non dice cosa c'è dentro: lo dice il
                  // suggerimento, senza alzare la riga.
                  tooltip: context.l10n.sbWorkspace3dTip,
                  onTap: () => _push(context, AppRoutes.workspace3d),
                ),
              _Row(
                icon: Icons.hub_outlined,
                label: context.l10n.sbKnowledgeGraph,
                onTap: () => _push(context, AppRoutes.knowledgeGraph),
              ),
              _Row(
                icon: Icons.workspaces_outline,
                label: context.l10n.sbRunHistory,
                onTap: () => _push(context, AppRoutes.agentRuns),
              ),
              _Row(
                icon: Icons.history,
                label: context.l10n.sbActivityLog,
                // Non ha una rotta nominata, e da quando la riga alta si
                // è svuotata questa è l'UNICA porta in tutta l'app:
                // RecentActivityScreen non è costruita da nessun'altra
                // parte in lib/.
                onTap: () => _close(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => const RecentActivityScreen(),
                  ),
                ),
              ),
              _Row(
                icon: Icons.inventory_2_outlined,
                label: context.l10n.sbPackages,
                onTap: () => _push(context, AppRoutes.packages),
              ),
              // Stava in una sezione delle impostazioni, fra i preset dei
              // modelli e i log del server: una pagina di configurazione,
              // non un posto dove si va a cercare «come lo collego a
              // Claude».
              _Row(
                icon: Icons.cable_outlined,
                label: context.l10n.sbConnections,
                onTap: () => _push(context, AppRoutes.connections),
              ),
              const _Separator(),
              _GroupLabel(context.l10n.sbMachine),
              // Ogni riga dice già com'è messa la macchina: il numero e
              // l'ultimo minuto. Si apre il dettaglio per sapere perché,
              // non per sapere se.
              _Row(
                icon: Icons.memory,
                label: context.l10n.sbCpu,
                trailing: const _CpuReadout(),
                onTap: () => _push(context, AppRoutes.cpuDetail),
              ),
              _Row(
                icon: Icons.sd_card_outlined,
                label: context.l10n.sbMemory,
                trailing: const _RamReadout(),
                onTap: () => _push(context, AppRoutes.ramDetail),
              ),
              _Row(
                icon: Icons.videogame_asset_outlined,
                label: context.l10n.sbGpu,
                trailing: const _GpuReadout(),
                onTap: () => _push(context, AppRoutes.gpuDetail),
              ),
              _Row(
                icon: Icons.storage_outlined,
                label: context.l10n.sbDisk,
                trailing: const _DiskReadout(),
                onTap: () => _push(context, AppRoutes.diskDetail),
              ),
              const _Separator(),
              _GroupLabel(context.l10n.sbFunctions),
              // Queste non cambiano pagina: aprono un foglio sopra dove sei. Il
              // menu si chiude prima, altrimenti resterebbe sotto a coprire
              // quello che hai aperto.
              //
              // Niente «Agenti in background»: il chip nella riga alta è a
              // un tocco, non ha soglie di larghezza, e per giunta MOSTRA
              // quanti ne stanno girando — cosa che una riga di testo non
              // sa fare.
              //
              // La modifica si fa sulla plancia: prima ci si torna, poi si
              // accende. Accesa sotto una pagina spinta (il dettaglio della
              // CPU, un progetto) non si vedeva niente. Tornare chiude
              // questo menu e le pagine sopra la shell, chiedendo prima a
              // quelle che hanno qualcosa da perdere (`LeaveGuards`): se
              // una vuole restare, resta tutto com'era e la modifica resta
              // spenta. Il notifier si prende prima, finché questo menu è
              // ancora montato.
              _Row(
                icon: Icons.dashboard_customize_outlined,
                label: context.l10n.sbCustomizeBoard,
                onTap: () async {
                  final edit = ref.read(boardEditModeProvider.notifier);
                  if (await NavigationService().goHome(context)) {
                    edit.state = true;
                  }
                },
              ),
              // Resta benché il pannello Progetti abbia lo stesso bottone
              // (projects_panel.dart): quello vive dentro
              // `if (widget.detachable)` e sparisce se il pannello è
              // chiuso, nascosto dalla personalizzazione o staccato.
              // Questa è l'unica porta che c'è sempre.
              _Row(
                icon: Icons.folder_open_outlined,
                label: context.l10n.sbProjectFolders,
                onTap: () => ProjectRootsSheet.show(_close(context).context),
              ),
              // Entra qui solo adesso: finché le associazioni vivevano dentro la
              // plancia, questo elenco prometteva tasti che sulle altre schede
              // erano morti.
              _Row(
                icon: Icons.keyboard_outlined,
                label: context.l10n.sbShortcuts,
                onTap: () => showShortcutsHelp(_close(context).context),
              ),
            ],
          ),
        ),
        // Il piede era in fondo alla sidebar della chat: backend che
        // risponde davvero col suo pallino, MCP, Voce, Impostazioni.
        const SidebarDestinations(),
      ],
    );
  }
}

class _GroupLabel extends StatelessWidget {
  final String text;

  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          letterSpacing: 2.4,
          fontWeight: FontWeight.w700,
          color: Colors.white.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

class _Separator extends StatelessWidget {
  const _Separator();

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    color: Colors.white.withValues(alpha: 0.07),
    indent: 12,
    endIndent: 12,
  );
}

/// Il respiro di una riga. 6, non 8 (prima 9, e prima ancora 11): l'altezza
/// della riga è 2*vertical + 19 (icona 18, riga di testo 19), quindi ogni
/// punto qui vale 2 px per riga e 28 px sull'elenco. Il carattere invece non
/// cambia niente — misurato, 13.5 e 13 danno la stessa riga di testo. Con la
/// riga «Automazioni» a 9 la lista debordava di 22 px a caratteri 1.15 in
/// una finestra vera; con «Workspace V.3D» a 8 debordava di 34 px, e
/// l'utente ha scelto righe più fitte invece di togliere una voce
/// (2026-11-11). Le righe del piede restano a 8: non stanno nell'elenco.
const _kRowPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);

/// Etichetta scritta, non un glifo che spera nell'hover: la sidebar è il
/// posto dove si legge cosa fa l'app, non dove si indovina.
class _Row extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// A live reading at the end of the row; no taller than the label.
  final Widget? trailing;

  /// La lettura prende lo spazio che resta (e si accorcia per starci), il
  /// nome resta intero: la riga «Automazioni», che dice più cose dei
  /// numeri della macchina. Altrimenti cede il nome, con l'ellissi.
  final bool trailingFills;

  /// Cosa c'è dietro la riga, al passaggio del mouse (e per Orca).
  final String? tooltip;

  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.trailingFills = false,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final name = Text(
      label,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.85),
        fontSize: 13.5,
      ),
    );
    final row = InkWell(
      onTap: onTap,
      child: Padding(
        padding: _kRowPadding,
        child: Row(
          children: [
            Icon(icon, size: 18, color: Colors.white.withValues(alpha: 0.55)),
            const SizedBox(width: 12),
            if (trailingFills) ...[
              name,
              const SizedBox(width: 12),
              Expanded(child: trailing ?? const SizedBox.shrink()),
            ] else ...[
              Expanded(child: name),
              ?trailing,
            ],
          ],
        ),
      ),
    );
    final hint = tooltip;
    return hint == null ? row : Tooltip(message: hint, child: row);
  }
}

/// Come sta la riga «Automazioni» detta in poco spazio: [variants] dalla più
/// lunga alla più corta (la riga sceglie la prima che ci sta), [spoken] per
/// chi la ascolta, [tone] il colore del pallino se ce n'è uno.
@visibleForTesting
typedef SidebarAutomationsReadout = ({
  List<String> variants,
  String spoken,
  Color? tone,
});

/// Cosa dice la riga «Automazioni» della barra laterale; null = niente.
///
/// Prima la cosa più urgente, col suo pallino: quelle da sistemare (rosso),
/// o le attive ferme da un blocco globale (ambra: «2 ferme»). Poi il resto,
/// finché ci sta: quante sono attive e quando parte la prossima («2 attive
/// · prossima 08:00»). Il colore non è mai da solo: accanto c'è sempre la
/// parola. A voce la storia è sempre intera.
///
/// Prima «da sistemare» prendeva tutta la riga: bastava un'ultima
/// esecuzione fallita perché sparissero le attive e la prossima, che la
/// pagina invece diceva.
@visibleForTesting
SidebarAutomationsReadout? sidebarAutomationsReadout(
  AutomationsSummary summary,
  DateTime now, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final next = summary.nextRun;
  final active = t.sbActive(summary.active);
  // Attive ma nessuna ha una prossima: le ferma l'autonomia o
  // l'interruttore generale, e la pagina dice quale.
  final stopped = summary.active > 0 && next == null
      ? t.sbStopped(summary.active)
      : null;

  if (summary.needsFix > 0) {
    final fix = t.sbNeedsFix(summary.needsFix);
    if (stopped != null) {
      return (
        variants: ['$fix · $stopped', fix],
        spoken: '$fix; ${t.sbBlocked(stopped)}',
        tone: HudTheme.danger,
      );
    }
    if (next == null) {
      return (variants: [fix], spoken: fix, tone: HudTheme.danger);
    }
    final when = _compactWhen(next, now, t);
    final spokenWhen = t.sbNext(formatWhen(next, now: now, l10n: t));
    return (
      variants: [
        if (summary.active > 0) '$fix · $active · $when',
        '$fix · $when',
        fix,
      ],
      spoken: summary.active > 0
          ? '$fix; $active, $spokenWhen'
          : '$fix; $spokenWhen',
      tone: HudTheme.danger,
    );
  }
  if (summary.active == 0) return null;
  if (stopped != null) {
    return (
      variants: [stopped],
      spoken: t.sbBlocked(stopped),
      tone: HudTheme.amber,
    );
  }
  final when = _compactWhen(next!, now, t);
  return (
    variants: ['$active · ${t.sbNext(when)}', '$active · $when', when],
    spoken: '$active, ${t.sbNext(formatWhen(next, now: now, l10n: t))}',
    tone: null,
  );
}

/// «08:00» oggi, «domani 08:00», «lun 09:00» entro la settimana, «12/11»
/// più in là; «tra 5 min» e «adesso» come li dice [formatWhen].
String _compactWhen(DateTime next, DateTime now, AppLocalizations t) {
  final full = formatWhen(next, now: now);
  if (full == 'adesso' || full.startsWith('tra ')) {
    return formatWhen(next, now: now, l10n: t);
  }
  final at = next.toLocal();
  final today = now.toLocal();
  final days = DateTime.utc(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final clock = formatClock(at);
  return switch (days) {
    <= 0 => clock,
    1 => t.sbTomorrow(clock),
    <= 6 => '${t.sbWeekdayShort('${at.weekday}')} $clock',
    _ =>
      '${at.day.toString().padLeft(2, '0')}/'
          '${at.month.toString().padLeft(2, '0')}',
  };
}

/// «Automazioni» fra le destinazioni, con lo stato accanto: quante sono
/// attive e quando parte la prossima, e quante sono da sistemare.
///
/// La riga ha la misura delle altre (è una [_Row]): la lista deve stare in
/// una finestra vera senza scorrere (vedi i test della sidebar), quindi la
/// lettura sta a destra sulla stessa riga e si accorcia per entrarci,
/// invece di andare a capo.
class _AutomationsRow extends ConsumerWidget {
  final VoidCallback onTap;

  const _AutomationsRow({required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final readout = sidebarAutomationsReadout(
      ref.watch(automationsSummaryProvider),
      ref.watch(automationClockProvider),
      l10n: context.l10n,
    );
    return _Row(
      key: const ValueKey('auto.sidebar.row'),
      icon: AppIcons.scheduledWork,
      label: context.l10n.sbAutomations,
      onTap: onTap,
      trailingFills: true,
      trailing: readout == null ? null : _AutomationsReadout(readout: readout),
    );
  }
}

/// La lettura a destra della riga: la variante più lunga che ci sta, e il
/// pallino quando c'è un tono.
class _AutomationsReadout extends StatelessWidget {
  final SidebarAutomationsReadout readout;

  const _AutomationsReadout({required this.readout});

  static final _style = TextStyle(
    color: Colors.white.withValues(alpha: 0.66),
    fontSize: 12,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final tone = readout.tone;
    final scaler = MediaQuery.textScalerOf(context);
    // Si misura con lo stile con cui il testo si disegna davvero, famiglia
    // del carattere compresa: misurato con quella di ripiego, sceglieva la
    // variante più corta anche dove la più lunga ci stava.
    final style = DefaultTextStyle.of(context).style.merge(_style);
    return Semantics(
      label: readout.spoken,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final room = constraints.maxWidth - (tone == null ? 0 : 13);
            final text = _longestThatFits(
              readout.variants,
              room,
              style,
              scaler,
            );
            return Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (tone != null) ...[
                  Container(
                    key: const ValueKey('auto.sidebar.dot'),
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tone,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    text,
                    key: const ValueKey('auto.sidebar.readout'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _style,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _longestThatFits(
    List<String> variants,
    double room,
    TextStyle style,
    TextScaler scaler,
  ) {
    for (final variant in variants) {
      final painter = TextPainter(
        text: TextSpan(text: variant, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      if (width <= room) return variant;
    }
    return variants.last;
  }
}

/// The last minute of a measure (30 readings at 2 s) and its value now.
/// Muted while the machine is fine, amber from 75 %, red from 90 — the
/// same thresholds as the vitals in the top bar.
class _Readout extends StatelessWidget {
  final double? percent;
  final List<double> series;
  final String spoken;

  const _Readout({
    required this.percent,
    required this.spoken,
    this.series = const [],
  });

  @override
  Widget build(BuildContext context) {
    final p = percent;
    final tone = p == null
        ? Colors.white.withValues(alpha: 0.55)
        : p >= 90
        ? HudTheme.danger
        : p >= 75
        ? HudTheme.amber
        : Colors.white.withValues(alpha: 0.6);
    final recent = series.length > 30
        ? series.sublist(series.length - 30)
        : series;
    return Semantics(
      label: p == null
          ? context.l10n.sbUnavailable(spoken)
          : context.l10n.sbPercent(spoken, p.round()),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (recent.length >= 2) ...[
              Sparkline(
                values: recent,
                color: p != null && p >= 75
                    ? tone
                    : HudTheme.indigo.withValues(alpha: 0.9),
              ),
              const SizedBox(width: 8),
            ],
            SizedBox(
              width: 34,
              child: Text(
                p == null ? '—' : '${p.round()}%',
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: tone,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CpuReadout extends ConsumerWidget {
  const _CpuReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(systemMetricsProvider);
    final series = ref.watch(machineHistoryProvider.select((h) => h.cpu));
    return _Readout(
      percent: m.hasReading ? m.cpuUsage : null,
      series: series,
      spoken: 'carico',
    );
  }
}

class _RamReadout extends ConsumerWidget {
  const _RamReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(systemMetricsProvider);
    final series = ref.watch(machineHistoryProvider.select((h) => h.ram));
    return _Readout(
      percent: m.hasReading ? m.memoryUsage : null,
      series: series,
      spoken: 'in uso',
    );
  }
}

class _GpuReadout extends ConsumerWidget {
  const _GpuReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Il kernel può non esporre l'occupazione GPU: allora «—», non zero.
    final busy = ref.watch(gpuMetricsProvider)?.busyPercent;
    final series = ref.watch(machineHistoryProvider.select((h) => h.gpuBusy));
    return _Readout(
      percent: busy?.toDouble(),
      series: series,
      spoken: 'carico',
    );
  }
}

class _DiskReadout extends ConsumerWidget {
  const _DiskReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Lo spazio non cambia in un minuto: niente traccia, solo il numero.
    final m = ref.watch(systemMetricsProvider);
    return _Readout(
      percent: m.hasReading ? m.diskUsage : null,
      spoken: 'occupato',
    );
  }
}
