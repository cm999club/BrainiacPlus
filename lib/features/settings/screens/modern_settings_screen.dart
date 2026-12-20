import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/navigation/go_home.dart';
import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/providers/linux_desktop_integration_provider.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/brand_home_button.dart';
import '../../../core/widgets/sidebar_button.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../providers/ai_health_provider.dart';
import '../providers/ds4_providers.dart';
import '../providers/voice_status_provider.dart';
import '../settings_tabs.dart';
import '../widgets/settings_card.dart';
import '../widgets/settings_focus.dart';
import '../widgets/settings_section_label.dart';
import 'tabs/agent_tab.dart';
import 'tabs/ai_services_tab.dart';
import 'tabs/devices_tab.dart';
import 'tabs/system_tab.dart';
import 'tabs/tools_tab.dart';
import 'tabs/voice_tab.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';

/// Verde «funziona», lo stesso già in uso nella plancia e nel tour.
const Color _ok = HudTheme.ok;

/// Le impostazioni, nella stessa luce del resto dell'app.
///
/// Sei schede, ognuna una domanda: Motore (con cosa ragiona), Agente
/// (quanto fa da solo e cosa chiede), Strumenti (cosa può usare), Voce
/// (come ascolta e come parla), Telefoni (quali sono collegati e cosa
/// fanno), Sistema (aspetto, avvio, diagnostica, informazioni). Erano tre —
/// AI, Voce, Generali — e chi cercava «browser», «MCP» o «telefono» non
/// sapeva in quale guardare (spec
/// docs/superpowers/specs/2026-11-19-settings-ia-design.md). I «servizi
/// collegati» (social) sono stati tolti il 2026-10-01: nessun servizio era
/// mai configurabile davvero (il test di connessione era simulato) e i
/// token finivano in chiaro. «About» — marchio, versione, una riga — vive
/// in fondo a Sistema.
///
/// La striscia delle schede riporta lo stato dei sottosistemi che possono
/// davvero rompersi: da lì sai che il motore non risponde senza dover
/// entrare a chiederlo — o che risponde ma non ha il modello scelto, e
/// allora ogni risposta fallisce lo stesso. Sistema mostra il pallino solo
/// se l'avvio automatico non è riuscito: Generali prima non l'aveva mai,
/// «perché non ha niente che fallisca», ma l'avvio automatico può fallire.
/// Un pallino sempre acceso sarebbe decorazione; uno che compare solo sul
/// guasto no.
class ModernSettingsScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;

  /// Quante volte la shell ha chiesto una scheda ([initialTabIndex]): a ogni
  /// numero nuovo la striscia ci va, anche se la scheda chiesta è quella
  /// già aperta all'inizio.
  ///
  /// La shell ricorda la scheda che ha chiesto, non quella che si vede: la
  /// striscia e «vedi Telefoni» muovono solo il TabController di qui. Prima,
  /// aperta la Voce dalla barra laterale e passati ai Telefoni dalla riga,
  /// un secondo clic su «Voce» non faceva niente: la shell chiedeva la
  /// stessa scheda di prima, e lo schermo restava sui Telefoni.
  final int tabRequest;

  const ModernSettingsScreen({
    super.key,
    this.initialTabIndex = 0,
    this.tabRequest = 0,
  });

  /// Porta le impostazioni sulla scheda [tab], come un clic sulla striscia,
  /// e il fuoco della tastiera sulla sua linguetta: la pagina da cui si
  /// parte esce dallo schermo, e il fuoco non deve restarci (vedi
  /// [SettingsTabStrip.tabKeys]). Falso fuori da queste impostazioni:
  /// allora chi chiede ci arriva da sé.
  static bool showTab(BuildContext context, int tab) {
    final state = context.findAncestorStateOfType<_ModernSettingsScreenState>();
    if (state == null) return false;
    state._showTab(tab);
    return true;
  }

  @override
  ConsumerState<ModernSettingsScreen> createState() =>
      _ModernSettingsScreenState();
}

class _ModernSettingsScreenState extends ConsumerState<ModernSettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: SettingsTab.count,
    vsync: this,
    initialIndex: SettingsTab.sanitize(widget.initialTabIndex),
  );

  /// Le linguette della striscia, per darne il fuoco a una.
  final List<GlobalKey> _tabKeys = [
    for (var i = 0; i < SettingsTab.count; i++)
      GlobalKey(debugLabel: 'settings.tab.$i'),
  ];

  @override
  void didUpdateWidget(ModernSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Una porta verso la scheda che la shell ricorda già: la stessa chiave,
    // lo stesso stato, ma la striscia può essersi mossa intanto.
    if (widget.tabRequest != oldWidget.tabRequest) {
      _tabController.animateTo(SettingsTab.sanitize(widget.initialTabIndex));
    }
  }

  /// Vedi [ModernSettingsScreen.showTab].
  ///
  /// Il fuoco va sulla linguetta subito, non a fine animazione: la striscia
  /// non si muove. Lasciato sulla riga che ha chiesto il salto (era «vedi
  /// Telefoni» nella Voce) teneva in vita la pagina uscita dallo schermo: il
  /// Tab dopo andava su una sua riga invisibile, Invio apriva un dialogo
  /// sopra i Telefoni, Maiusc+Tab riportava le schede sulla Voce. Orca,
  /// dalla linguetta, sente quale scheda è aperta.
  void _showTab(int tab) {
    final index = SettingsTab.sanitize(tab);
    _tabController.animateTo(index);
    final tabContext = _tabKeys[index].currentContext;
    if (tabContext != null) Focus.maybeOf(tabContext)?.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    // Gli installati di Ollama sono una lettura fatta una volta, e fatta a
    // Ollama spento resta [] per tutta la sessione: prima, con DS4, Qwen o
    // Personalizzato scelti, «Modelli per agente» e il modello per le
    // immagini non offrivano mai i modelli di Ollama avviato dopo. Ora si
    // rileggono a ogni accensione, qualunque sia il motore. Qui e non nella
    // scheda Motore: la striscia delle schede, la salute nella barra
    // laterale e «Modelli per agente» (nella scheda Agente) leggono la
    // stessa lista anche mentre si guarda un'altra scheda, e TabBarView
    // smonta quella del motore.
    ref.listenManual<AsyncValue<bool>>(ollamaReachableProvider, (prev, next) {
      if (next.valueOrNull == true && prev?.valueOrNull != true) {
        ref.invalidate(
          ollamaAvailableModelsProvider(LocalAiPresets.ollamaBaseUrl),
        );
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Esc torna alla plancia: le impostazioni sono una scheda della shell,
    // non una rotta, e prima non c'era nessun modo di uscirne — né un
    // pulsante né un tasto.
    return DashboardEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: SafeArea(
            // La testata e il contenuto in un gruppo solo: il passo dalla
            // linguetta «Sistema» al primo controllo della scheda porta in
            // vista anche lui, al secondo giro col contenuto scorso in fondo.
            child: SettingsTraversalGroup(
              // stretch: con il centro di default la testata, larga quanto
              // il titolo, finiva a metà di una finestra larga — mentre la
              // striscia delle schede e i pannelli partono a 24.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SettingsTopBar(),
                  const _Header(),
                  SettingsTabStrip(
                    controller: _tabController,
                    tabKeys: _tabKeys,
                  ),
                  Expanded(
                    // Il velo del fuoco di default sulle righe era 1,4:1 sulla
                    // card: da tastiera non si capiva quale riga avesse il
                    // fuoco. Il bianco al 20% arriva a 1,9:1 — si vede, ma
                    // resta sotto 3:1; per arrivarci servirebbe il 35%, che
                    // si legge come «selezionata», non come fuoco. Solo
                    // nelle impostazioni, non nel tema dell'app intera.
                    child: Theme(
                      data: Theme.of(
                        context,
                      ).copyWith(focusColor: settingsRowFocusVeil),
                      // Il contenuto è un blocco solo per il Tab, dopo la
                      // testata e nell'ordine del codice, e ogni controllo si
                      // porta in vista quando prende il fuoco. Con l'ordine
                      // di lettura di default la testata fissa si mescolava
                      // col contenuto che scorre, e il fuoco finiva su
                      // controlli sopra la parte visibile (settings_focus.dart).
                      child: SettingsTraversalGroup(
                        // Nell'ordine di SettingsTab: engine, agent, tools,
                        // voice, devices, system.
                        child: TabBarView(
                          controller: _tabController,
                          children: const [
                            AIServicesTab(),
                            AgentTab(),
                            ToolsTab(),
                            VoiceTab(),
                            DevicesTab(),
                            SystemTab(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// La strada di casa, sempre nello stesso posto: il marchio a sinistra
/// porta alla plancia, la X a destra fa lo stesso per chi la cerca lì.
class SettingsTopBar extends StatelessWidget {
  const SettingsTopBar({super.key});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 520;
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 0),
        child: Row(
          children: [
            const SidebarButton(size: 22),
            BrandHomeButton(compact: narrow),
            const Spacer(),
            IconButton(
              tooltip: 'Torna alla plancia (Esc)',
              icon: const Icon(AppIcons.close, size: 20),
              color: Colors.white70,
              onPressed: () => goToDashboard(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 14),
      // Il nome della pagina e la frase sotto sono un titolo solo per chi
      // legge lo schermo: «Impostazioni, come ragiona…», a cui si salta.
      child: PageTitle(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Corallo pieno, come gli occhielli delle schede: al 70% era
            // 3,2:1 sulla pagina. Nel tema chiaro bianco, come loro.
            Stack(
              clipBehavior: Clip.none,
              children: [
                // Nel tema chiaro la parola sta sull'indaco da cui parte il
                // gradiente (#6366F1), dove il bianco arriva solo a 4,47:1.
                // Un velo del vetro delle card al 12%, appena più largo della
                // parola, la porta a 5,1:1 senza toccare il colore del
                // marchio né l'impaginazione: sborda dalla parola senza
                // occupare spazio. Nel tema scuro non serve, e non c'è.
                if (Theme.of(context).brightness == Brightness.light)
                  Positioned(
                    left: -8,
                    top: -3,
                    right: -8,
                    bottom: -3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: HudTheme.panel.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                Text(
                  context.l10n.settingsHeaderKicker,
                  style: TextStyle(
                    color: SettingsSectionLabel.colorOf(context),
                    fontFamily: 'monospace',
                    fontSize: 11,
                    letterSpacing: 2.5,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.settingsHeaderTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// La striscia delle schede. Ogni scheda che governa un sottosistema vivo
/// porta il proprio pallino di stato, letto dagli stessi provider che la
/// scheda usa dentro — nessuna seconda verità. Agente, Strumenti e Telefoni
/// non ne hanno: niente lì è uno stato che si rompe da solo.
class SettingsTabStrip extends ConsumerWidget {
  final TabController controller;

  /// Una chiave per linguetta, nell'ordine di SettingsTab: dal contesto di
  /// una, il fuoco della sua linguetta (`Focus.maybeOf`). Null: nessuna.
  final List<Key>? tabKeys;

  const SettingsTabStrip({super.key, required this.controller, this.tabKeys});

  /// Sotto questa larghezza della finestra la striscia scorre invece di
  /// stringere le sei etichette: a 800 px «Strumenti» e «Telefoni»
  /// finivano schiacciate contro i pallini.
  static const double scrollableBelow = 880;

  /// Il colore delle etichette delle schede non scelte: cinque su sei, sempre.
  ///
  /// Sulla notte del tema scuro il bianco al 55% sta a 5,5:1 sulla striscia.
  /// Nel tema chiaro la striscia è lo stesso vetro al 55% sul gradiente
  /// indaco-viola, e lo stesso bianco stava a 3,8-4,1:1, sotto 4,5:1 per
  /// un testo di 13 px: lì il bianco al 70%, 5,1:1 nel punto peggiore.
  static Color unselectedLabelColorOf(BuildContext context) =>
      Colors.white.withValues(
        alpha: Theme.of(context).brightness == Brightness.light ? 0.7 : 0.55,
      );

  Key? _keyOf(int tab) {
    final keys = tabKeys;
    return keys == null || tab >= keys.length ? null : keys[tab];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scrollable = MediaQuery.sizeOf(context).width < scrollableBelow;
    final voice = ref.watch(voiceStatusProvider).valueOrNull;
    // La regola vive in aiHealthProvider: la legge anche il pallino della
    // sidebar della chat, che prima ne aveva una sua.
    final ai = ref.watch(aiHealthProvider);
    final aiHealth = switch (ai.health) {
      AiHealth.ok => _Health.ok,
      AiHealth.warning => _Health.warning,
      AiHealth.down => _Health.down,
      AiHealth.unknown => _Health.unknown,
    };
    final aiReason = ai.reason;
    final voiceHealth = switch (voice) {
      null => _Health.unknown,
      _ when voice.canListen || voice.output.ready => _Health.ok,
      _ => _Health.down,
    };
    // Lo stesso esito che la riga di stato mostra dentro Sistema. Fuori
    // da Linux e sotto test il controller non gira e resta null.
    final l10n = context.l10n;
    final autostartFailed =
        ref.watch(linuxAutostartControllerProvider)?.failed == true;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: TabBar(
        controller: controller,
        // Scorrevole, le schede partono da sinistra e tengono la loro
        // larghezza; sopra, le sei si dividono la striscia come prima le tre.
        isScrollable: scrollable,
        tabAlignment: scrollable ? TabAlignment.start : null,
        // Segnata, non riempita. Era un gradiente corallo pieno: la cosa
        // più forte della pagina era «sei qui», più di ogni azione — e il
        // pallino «non risponde», corallo anche lui, ci spariva dentro.
        indicator: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HudTheme.accent.withValues(alpha: 0.55)),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        splashBorderRadius: BorderRadius.circular(12),
        labelColor: Colors.white,
        unselectedLabelColor: unselectedLabelColorOf(context),
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        // Nell'ordine di SettingsTab: engine, agent, tools, voice, devices,
        // system.
        tabs: [
          _StatusTab(
            key: _keyOf(SettingsTab.engine),
            label: l10n.settingsTabEngine,
            health: aiHealth,
            reason: aiReason,
          ),
          _StatusTab(
            key: _keyOf(SettingsTab.agent),
            label: l10n.settingsTabAgent,
            showDot: false,
          ),
          _StatusTab(
            key: _keyOf(SettingsTab.tools),
            label: l10n.settingsTabTools,
            showDot: false,
          ),
          _StatusTab(
            key: _keyOf(SettingsTab.voice),
            label: l10n.settingsTabVoice,
            health: voiceHealth,
          ),
          _StatusTab(
            key: _keyOf(SettingsTab.devices),
            label: l10n.settingsTabDevices,
            showDot: false,
          ),
          // Rosso, come la riga di stato che riassume: era ambra, «risponde
          // ma qualcosa non va», mentre dentro la stessa riga è rossa, come
          // ogni guasto nelle impostazioni.
          //
          // Il motivo è neutro: prima diceva «avvio automatico non
          // riuscito», ma il controller fallisce anche quando cade solo
          // l'icona del dock, perfino con l'avvio automatico spento.
          _StatusTab(
            key: _keyOf(SettingsTab.system),
            label: l10n.settingsTabSystem,
            health: _Health.down,
            reason: l10n.settingsTabSystemFailure,
            showDot: autostartFailed,
          ),
        ],
      ),
    );
  }
}

/// Lo stato di un sottosistema come lo dice il pallino. [warning] è
/// «risponde, ma qualcosa non va»: verde sarebbe una bugia, rosso un
/// allarme che non è.
///
/// [down] è rosso, come ogni guasto nelle impostazioni. Era corallo: il
/// colore di «acceso», e dentro la cornice corallo della scheda scelta.
enum _Health { ok, warning, down, unknown }

/// Una scheda con, se ha senso, il pallino del proprio stato.
/// [_Health.unknown] significa «non ancora saputo», non «rotto».
class _StatusTab extends StatelessWidget {
  final String label;
  final _Health health;
  final String? reason;
  final bool showDot;

  const _StatusTab({
    super.key,
    required this.label,
    this.health = _Health.unknown,
    this.reason,
    this.showDot = true,
  });

  @override
  Widget build(BuildContext context) {
    return Tab(
      height: 44,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label),
          if (showDot) ...[
            const SizedBox(width: 7),
            _Dot(health: health, reason: reason),
          ],
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final _Health health;

  /// Cosa dice il pallino a chi non lo vede, se c'è di più del suo stato.
  final String? reason;

  const _Dot({required this.health, this.reason});

  @override
  Widget build(BuildContext context) {
    final color = switch (health) {
      _Health.ok => _ok,
      _Health.warning => HudTheme.amber,
      _Health.down => HudTheme.danger,
      _Health.unknown => Colors.white.withValues(alpha: 0.22),
    };
    final label =
        reason ??
        switch (health) {
          _Health.ok => 'attivo',
          _Health.warning => 'da controllare',
          _Health.down => 'non risponde',
          _Health.unknown => 'in verifica',
        };
    return Semantics(
      label: label,
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          boxShadow: health == _Health.unknown
              ? null
              : [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 6)],
        ),
      ),
    );
  }
}
