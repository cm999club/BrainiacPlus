import 'package:material_ui/material_ui.dart';
import 'widgets/craft_l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/widgets/app_tiles.dart';
import '../../core/widgets/page_nav.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import '../settings/providers/extended_settings_provider.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';
import 'craft_suite_provider.dart';
import 'craft_suite_service.dart' show CraftLaunchResult;
import 'widgets/craft_agent_switch.dart';
import 'widgets/craft_app_card.dart';
import 'widgets/craft_app_tiles.dart';
import 'widgets/craft_launcher_panel.dart';
import '../../core/window/app_title_bar.dart';
import '../../core/window/page_title.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Le app creative di ArtCraft e il Launcher che le installa e le aggiorna.
///
/// L'elenco è quello del Launcher (il suo catalogo, le AppImage che ha
/// installato, i Flatpak): la pagina dice quali risultano installate **su
/// questa macchina**, le apre, e segue il Launcher dal vivo. Lo stato vive in
/// [craftSuiteProvider], lo stesso che usa l'agente, così la pagina e la
/// chat non raccontano due elenchi diversi.
class CraftAppsScreen extends ConsumerStatefulWidget {
  const CraftAppsScreen({super.key});

  @override
  ConsumerState<CraftAppsScreen> createState() => _CraftAppsScreenState();
}

class _CraftAppsScreenState extends ConsumerState<CraftAppsScreen> {
  /// Un'app installata o tolta dal Launcher mentre la pagina è aperta:
  /// tornando alla finestra si rilegge l'elenco, invece di mostrare quello
  /// di quando la pagina è nata.
  AppLifecycleListener? _lifecycle;

  /// Le app con un avvio in volo: `flatpak run` impiega un attimo e un
  /// avvio riuscito non dice niente, quindi un secondo clic aprirebbe una
  /// seconda finestra. Il loro «Apri» resta spento finché l'avvio risponde.
  final _launching = <String>{};

  final _search = TextEditingController();
  String _query = '';

  /// Griglia (le schede ricche) o lista (righe compatte), ricordata.
  AppTilesView _view = AppTilesView.grid;
  static const _viewPref = 'craft_apps_view_v1';

  Future<void> _loadView() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted && prefs.getString(_viewPref) == 'list') {
        setState(() => _view = AppTilesView.list);
      }
    } catch (_) {
      // Senza preferenze resta la griglia.
    }
  }

  Future<void> _setView(AppTilesView v) async {
    setState(() => _view = v);
    try {
      await (await SharedPreferences.getInstance()).setString(
        _viewPref,
        v.name,
      );
    } catch (_) {
      // Non ricordata: vale per questa visita.
    }
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    // Dopo il primo frame: un provider non si cambia mentre l'albero si
    // sta costruendo.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    _loadView();
  }

  @override
  void dispose() {
    _search.dispose();
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Come «Ricontrolla», spento mentre legge: tornare alla finestra con una
  /// lettura già in volo non ne lancia una seconda.
  void _refresh() {
    if (!mounted || ref.read(craftSuiteProvider).loading) return;
    ref.read(craftSuiteProvider.notifier).refresh();
  }

  Future<void> _open(CraftApp app) async {
    if (_launching.contains(app.id)) return;
    setState(() => _launching.add(app.id));
    // Preso prima dell'attesa: dopo, questo context può non esserci più.
    final messenger = ScaffoldMessenger.of(context);
    final CraftLaunchResult result;
    try {
      result = await ref.read(craftSuiteProvider.notifier).launch(app);
    } finally {
      _launching.remove(app.id);
      if (mounted) setState(() {});
    }
    // Un avvio riuscito non ha bisogno di parole: la finestra dell'app è
    // la risposta. Uno fallito sì, altrimenti il clic sembra perso.
    if (!mounted || result.ok) return;
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  /// Perché «Apri» è spento, scritto sulla scheda: un bottone grigio senza
  /// motivo sembra un guasto.
  String? _disabledReason(
    CraftApp app,
    CraftInstall? install,
    String? unavailable, {
    required bool listUnknown,
  }) {
    // Il motivo intero sta una volta sola nell'avviso in alto, non
    // ripetuto su tredici schede.
    if (unavailable != null) return context.l10n.cafNotLaunchable;
    // Con l'elenco ignoto «si installa dal Launcher» sarebbe un'affermazione
    // senza prova: l'app potrebbe esserci già.
    if (install != null || listUnknown) return null;
    return app.installHintIn(context.l10n);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final suite = ref.watch(craftSuiteProvider);
    final unavailable = ref.watch(craftSuiteServiceProvider).unavailableReason;
    final agentIds = enabledCraftIds(
      ref.watch(extendedSettingsProvider.select((s) => s.mcpServers)),
    );
    return PageEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: SafeArea(
            child: Column(
              children: [
                _header(loading: suite.loading),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    children: [
                      _intro(),
                      const SizedBox(height: 16),
                      // The Launcher too is only for Linux: elsewhere its
                      // «Installa» could only fail.
                      if (unavailable == null) ...[
                        const CraftLauncherPanel(),
                        const SizedBox(height: 18),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: AppSearchField(
                              key: const ValueKey('craft-search'),
                              controller: _search,
                              hint: context.l10n.cafSearch,
                              onChanged: (q) => setState(() => _query = q),
                            ),
                          ),
                          const SizedBox(width: 10),
                          AppViewToggle(view: _view, onChanged: _setView),
                        ],
                      ),
                      const SizedBox(height: 18),
                      if (unavailable != null) ...[
                        _Notice(
                          text: unavailable,
                          tone: HudTheme.amber,
                          icon: Icons.warning_amber_rounded,
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (suite.error != null) ...[
                        _Notice(
                          text: suite.error!,
                          tone: HudTheme.danger,
                          icon: Icons.error_outline,
                        ),
                        const SizedBox(height: 14),
                      ],
                      // Prima della prima lettura ogni scheda direbbe «non
                      // installata»: falso per il mezzo secondo che serve.
                      if (!suite.loaded)
                        Text(
                          context.l10n.cafCheckingApps,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.55),
                            fontSize: 12.5,
                          ),
                        )
                      else ...[
                        ..._sections(suite, unavailable, agentIds),
                        const SizedBox(height: 16),
                        _agentNote(),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header({required bool loading}) {
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            const PageNavCluster(),
            const SizedBox(width: 4),
            Expanded(
              child: PageTitle(
                child: Text(
                  context.l10n.cafScreenTitle,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 3,
                  ),
                ),
              ),
            ),
            IconButton(
              onPressed: loading ? null : _refresh,
              icon: const Icon(Icons.refresh, size: 18),
              color: Colors.white.withValues(alpha: 0.6),
              tooltip: context.l10n.cnRecheck,
            ),
          ],
        ),
      ),
    );
  }

  Widget _intro() {
    return Text(
      context.l10n.cafScreenIntro,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.72),
        fontSize: 13.5,
        height: 1.5,
      ),
    );
  }

  /// Detta una volta sotto le schede, non su ognuna: quanto costa ogni
  /// interruttore acceso, e dove si decide se l'agente agisce senza chiedere.
  Widget _agentNote() {
    return Text(
      context.l10n.cafToolsCost(context.l10n.spMcpServers),
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 12,
        height: 1.45,
      ),
    );
  }

  /// Installate prima, poi quelle che il Launcher offre e qui non ci sono.
  /// Con l'elenco ignoto una sola griglia: «non installata» sarebbe un
  /// indovinello.
  List<Widget> _sections(
    CraftSuiteState suite,
    String? unavailable,
    Set<String> agentIds,
  ) {
    // Una lettura fallita senza nessun elenco precedente: le app non sono
    // «assenti», sono ignote. Con un elenco buono di prima le schede
    // restano come erano, sotto l'avviso rosso.
    // Conta solo la parte Flatpak: le AppImage del Launcher si leggono
    // comunque, e non dicono niente dei Flatpak.
    final listUnknown = suite.error != null && !suite.flatpakKnown;
    final apps = [
      for (final a in suite.apps)
        if (craftAppMatches(a, _query)) a,
    ];
    if (apps.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            context.l10n.cafNoMatch(_query),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      ];
    }
    if (_view == AppTilesView.list) {
      // In lista le installate prima (ordine del catalogo dentro ciascun
      // gruppo): una riga per app, icona vera, gli stessi controlli.
      final ordered = [
        for (final a in apps)
          if (suite.isInstalled(a)) a,
        for (final a in apps)
          if (!suite.isInstalled(a)) a,
      ];
      return [
        CraftAppTiles(
          apps: ordered,
          view: AppTilesView.list,
          unavailable: unavailable,
          statusUnknown: listUnknown,
          agentIds: agentIds,
        ),
      ];
    }
    if (listUnknown) {
      return [_grid(apps, suite, unavailable, agentIds, listUnknown: true)];
    }
    final installed = [
      for (final a in apps)
        if (suite.isInstalled(a)) a,
    ];
    final missing = [
      for (final a in apps)
        if (!suite.isInstalled(a)) a,
    ];
    return [
      if (installed.isNotEmpty) ...[
        _sectionTitle(context.l10n.cafInstalled, installed.length),
        _grid(installed, suite, unavailable, agentIds),
        const SizedBox(height: 22),
      ],
      if (missing.isNotEmpty) ...[
        _sectionTitle(
          suite.hasLauncher ? context.l10n.cafInLauncher : 'Da installare',
          missing.length,
        ),
        _grid(missing, suite, unavailable, agentIds),
      ],
    ];
  }

  Widget _sectionTitle(String title, int count) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(
    List<CraftApp> apps,
    CraftSuiteState suite,
    String? unavailable,
    Set<String> agentIds, {
    bool listUnknown = false,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Come le schede dei progetti: quante ne stanno a una larghezza
        // leggibile, allargate a dividersi la riga.
        const gap = 12.0;
        const minCard = 240.0;
        final columns = ((constraints.maxWidth + gap) / (minCard + gap))
            .floor()
            .clamp(1, 4);
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final app in apps)
              SizedBox(
                width: width,
                child: CraftAppCard(
                  app: app,
                  install: suite.installed[app.id],
                  statusUnknown: listUnknown,
                  iconPath: suite.icons[app.id],
                  update: suite.updateFor(app),
                  disabledReason: _disabledReason(
                    app,
                    suite.installed[app.id],
                    unavailable,
                    listUnknown: listUnknown,
                  ),
                  // Con l'elenco ignoto «Apri» resta acceso: il controller
                  // non passa nessun elenco e il servizio ricontrolla da sé,
                  // poi risponde con il rifiuto vero in una SnackBar.
                  onOpen:
                      unavailable == null &&
                          (listUnknown || suite.isInstalled(app)) &&
                          !_launching.contains(app.id)
                      ? () => _open(app)
                      : null,
                  // Solo le app installate; e quella tolta col server ancora
                  // acceso, che altrimenti non si spegnerebbe più da qui.
                  extra: [
                    if (app.mcp != null &&
                        (suite.isInstalled(app) || agentIds.contains(app.id)))
                      CraftAgentSwitch(app: app),
                    // Aggiornare e installare sono del Launcher: la scheda
                    // ci porta, solo quando c'è da fare.
                    if (unavailable == null && !listUnknown)
                      if (suite.updateFor(app) != null)
                        CraftLauncherButton(
                          app: app,
                          label: suite.hasLauncher
                              ? context.l10n.cafUpdateInLauncher
                              : context.l10n.cafInstallToUpdate,
                        )
                      else if (!suite.isInstalled(app))
                        CraftLauncherButton(
                          app: app,
                          label: suite.hasLauncher
                              ? context.l10n.cafInstallFromLauncher
                              : context.l10n.cafInstallLauncher,
                        ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Un avviso sopra le schede: detto una volta, non ripetuto su ognuna.
class _Notice extends StatelessWidget {
  final String text;
  final Color tone;
  final IconData icon;

  const _Notice({required this.text, required this.tone, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tone.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: tone.withValues(alpha: 0.9)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: tone.withValues(alpha: 0.9),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
