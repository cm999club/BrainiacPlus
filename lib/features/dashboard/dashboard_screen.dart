import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/bar/core_elsewhere.dart';
import '../workspace3d/providers/room_agent_provider.dart';
import '../connections/echo/echo_hub.dart' show echoHubSyncProvider;
import '../connections/whatsapp/whatsapp_providers.dart'
    show whatsappSchedulerProvider;
import '../ai_assistant/controllers/ambient_listening_provider.dart';
import '../ai_assistant/mcp/mcp_providers.dart';
import '../ai_assistant/mcp/mcp_spool_provider.dart';
import '../../core/platform/ui_command_spool_provider.dart';
import '../../core/providers/linux_desktop_integration_provider.dart';
import '../connections/gateway/gateway_providers.dart';
import '../../core/providers/linux_window_lifecycle_provider.dart';
import 'controllers/window_bus_provider.dart';
import 'control_center/control_center_host.dart';
import '../companion/companion_host.dart' show companionStartProvider;
import 'controllers/chat_overlay_request_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../core/config/feature_flags.dart';
import '../../core/platform/primary_shortcut.dart';
import '../../core/navigation/automation_navigation_service.dart';
import '../../core/navigation/navigation_service.dart';
import '../terminal/terminal_screen.dart';
import '../automation/screens/automation_main_screen.dart';
import '../file_manager/file_manager_screen.dart';
import '../settings/screens/modern_settings_screen.dart';
import '../settings/settings_tabs.dart';
import '../ai_assistant/observability/metrics_providers.dart';
import '../ai_assistant/vault/vault_sync.dart';
import '../automation/controllers/automation_scheduler.dart';
import '../settings/providers/comfy_queue_watch.dart';
import '../settings/providers/extended_settings_provider.dart';
import 'widgets/hud/core_overlay.dart';
import 'widgets/hud/hud_background.dart';
import 'widgets/hud/dashboard_island.dart';
import '../../core/widgets/bar/island_bar.dart';
import 'widgets/hud/docked_composer.dart';
import '../ai_assistant/widgets/chat/chat_workspace.dart';
import 'board/board_controller.dart';
import '../ai_assistant/widgets/agents/background_agents_panel.dart'
    show showAgentsSheet;
import 'widgets/hud/dashboard_shortcuts.dart';
import 'widgets/new_project/new_project_wizard.dart';
import 'providers/project_creation_controller.dart';
import 'widgets/hud/jarvis_dashboard.dart';
import 'widgets/hud/projects_panel.dart' show openProjectDetail;
import 'controllers/projects_provider.dart';
import '../craft_apps/craft_context_sync.dart';
import '../craft_apps/craft_mcp_controller.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

// Bottom breathing room for scrolling screens. It was the height of a
// floating bottom bar (100) that no longer exists — every list ended in
// dead space. The name stays so the screens that use it need not change.
const double kBottomNavHeight = 24.0;

class DashboardScreen extends ConsumerStatefulWidget {
  final int? initialTabIndex;
  final int? initialSettingsTabIndex;

  /// Il vecchio indice di sotto-scheda delle automazioni (0 lista, 1
  /// modelli, 2 nuova), come lo portano ancora le rotte: diventa
  /// un'intenzione ([AutomationIntent.fromIndex]).
  final int? initialAutomationTabIndex;

  /// Dove apre la pagina delle automazioni se la shell nasce su di lei;
  /// vince su [initialAutomationTabIndex]. Porta anche cosa precompilare
  /// nell'editor (`/automation/create` dalla chat).
  final AutomationIntent? initialAutomationIntent;

  const DashboardScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialSettingsTabIndex = 0,
    this.initialAutomationTabIndex = 0,
    this.initialAutomationIntent,
  });

  const DashboardScreen.withIndex({
    super.key,
    this.initialTabIndex = 0,
    this.initialSettingsTabIndex = 0,
    this.initialAutomationTabIndex = 0,
    this.initialAutomationIntent,
  });

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  int _currentIndex = 0;

  /// La conversazione aperta al centro della finestra, al posto della
  /// plancia. Prima era un foglio che saliva dal fondo e copriva l'85%
  /// dello schermo: si leggeva di sbieco e si chiudeva per sbaglio.
  bool _chatOpen = false;
  int _settingsTabIndex = 0;

  /// Sale a ogni porta verso una scheda delle impostazioni (la barra
  /// laterale, una rotta, un rimando): la schermata ci va anche quando è
  /// quella che [_settingsTabIndex] ricorda già. La striscia e i salti
  /// dentro le impostazioni muovono la scheda senza passare di qui, e prima
  /// una porta verso la scheda ricordata non faceva niente
  /// (`ModernSettingsScreen.tabRequest`).
  int _settingsTabRequest = 0;

  /// L'intenzione della prima pagina delle automazioni, se la shell nasce
  /// su di lei. Vale una volta: tornando sulla scheda più tardi si riparte
  /// dalla lista, non si riapre l'editor della chat di un'ora prima.
  AutomationIntent _automationIntent = AutomationIntent.list;

  /// This shell's entry in NavigationService: added in initState, removed
  /// (only this one) in dispose.
  late final ShellHandle _shell = ShellHandle(
    selectTab: (tabIndex, {settingsTab}) {
      final index = _sanitizeMainIndex(tabIndex);
      if (index != NavigationService.tabDashboard) _leaveEditMode();
      setState(() {
        _currentIndex = index;
        if (settingsTab != null) {
          _settingsTabIndex = _sanitizeSettingsIndex(settingsTab);
          _settingsTabRequest++;
        }
      });
    },
    goHome: () {
      final chatOpen = _chatOpen;
      if (_currentIndex != NavigationService.tabDashboard) {
        setState(() => _currentIndex = NavigationService.tabDashboard);
      }
      // Dalla conversazione alla plancia: come la sua chiusura, il cursore
      // torna nel composer.
      if (chatOpen) _closeChat();
    },
    openChat: _openChat,
    route: () => mounted ? ModalRoute.of(context) : null,
  );

  @override
  void initState() {
    super.initState();
    _currentIndex = _sanitizeMainIndex(widget.initialTabIndex ?? 0);
    _settingsTabIndex = _sanitizeSettingsIndex(
      widget.initialSettingsTabIndex ?? 0,
    );
    if (_currentIndex == NavigationService.tabAutomation) {
      _automationIntent =
          widget.initialAutomationIntent ??
          AutomationIntent.fromIndex(widget.initialAutomationTabIndex);
      // Dopo il primo frame la pagina l'ha già presa.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _automationIntent = AutomationIntent.list,
      );
    }
    NavigationService().attachShell(_shell);
  }

  /// Whether this shell is on screen, from its route's [TickerMode]: it
  /// turns off once an opaque page pushed above (a project, the CPU detail)
  /// has covered the shell. Dialogs, sheets and menus are not opaque, so
  /// the catalogue, the size dialog and the ⋯ menu leave it alone. The
  /// app's `AppRouteObserver` would say the same, but main.dart builds it
  /// inline and nobody can subscribe to it.
  ValueListenable<TickerModeData>? _tickerMode;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(tickerMode, _tickerMode)) {
      _tickerMode?.removeListener(_onTickerModeChanged);
      _tickerMode = tickerMode..addListener(_onTickerModeChanged);
    }
  }

  bool get _covered => !(_tickerMode?.value.enabled ?? true);

  /// A page now covers the board: edit mode ends there, and the drag still
  /// waiting for its debounce is written at once.
  void _onTickerModeChanged() {
    if (!_covered) return;
    // Heard while the overlay rebuilds: a provider changes after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _covered) _leaveEditMode();
    });
  }

  /// Edits the board only where it is seen: leaving it (another tab, a page
  /// pushed over it) ends edit mode, and `boardControllerProvider` writes
  /// what is pending at once — the app may quit before the debounce runs.
  void _leaveEditMode() =>
      ref.read(boardEditModeProvider.notifier).state = false;

  @override
  void dispose() {
    _tickerMode?.removeListener(_onTickerModeChanged);
    // Only this shell: a pushed shell being popped used to wipe the
    // registration of the shell below it.
    NavigationService().detachShell(_shell);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Eager-init of the Prometheus exporter and its event wiring — same
    // pattern as the agents badge below eager-initing the queue: the shell
    // is the one widget alive on every tab.
    ref.watch(metricsExporterProvider);
    ref.watch(metricsWiringProvider);
    // Il vault Obsidian (F6): un'esportazione completa ~20 s dopo l'avvio.
    ref.watch(vaultSyncStartupProvider);
    // Scheduled automations only exist while something holds their cron:
    // the shell is the one widget alive on every tab. Con le automazioni
    // messe da parte il cron NON viene tenuto vivo: un'automazione che
    // scatta senza un posto dove vederla è peggio di una che non scatta.
    if (kAutomationsEnabled) ref.watch(automationSchedulerProvider);
    // Tiene i pannelli staccati allineati alla coda vera.
    ref.watch(agentsPublisherProvider);
    // L'orecchio si apre all'avvio, se c'è un microfono vero da cui sentire.
    ref.watch(ambientListeningSyncProvider);
    // Riconcilia l'avvio automatico Linux con l'impostazione a ogni avvio
    // (e ogni volta che l'utente la cambia) — la shell è l'unico widget
    // vivo su tutte le schede.
    ref.watch(linuxAutostartSyncProvider);
    // Il gateway Go parte solo se il registro ha almeno un client, e lo
    // segue: la shell è il widget vivo su tutte le schede.
    ref.watch(gatewaySyncProvider);
    // La stanza 3D si presenta all'agente della chat (`workspace3d`).
    ref.watch(roomDeskSyncProvider);
    // Gli invii WhatsApp programmati (già confermati dalla persona) partono
    // all'ora giusta finché l'app è aperta.
    ref.watch(whatsappSchedulerProvider);
    // Gli Echo collegati restano in ascolto finché l'app è aperta.
    ref.watch(echoHubSyncProvider);
    // Svuota la buca del server MCP: solo l'app può accodare davvero,
    // perché la coda vive nella sua memoria.
    ref.watch(mcpSpoolDrainProvider);
    // I server MCP si collegano all'avvio, non la prima volta che si apre
    // Impostazioni → Strumenti → «Server MCP»: il runner della chat vede i
    // loro strumenti dal primo invio. Ascoltata e non osservata: la connessione
    // passa da «in corso» a «pronta» a ogni salvataggio dei server, e la
    // shell non ha niente da ridisegnare per questo.
    ref.listen(mcpConnectionProvider, (_, _) {});
    // I server delle app creative seguono le cartelle dei progetti: una
    // radice aggiunta in impostazioni riscrive i loro --filesystem.
    ref.watch(craftMcpRootsSyncProvider);
    ref.watch(craftContextSnapshotSyncProvider);
    // Svuota la buca dei comandi dell'interfaccia: su Wayland nessuno da
    // fuori può dare il fuoco a questa finestra, quindi un comando che
    // l'app esegue da sé è l'unica strada onesta.
    ref.watch(uiCommandSpoolProvider);
    // Registra l'handler di brainiac/window una volta all'avvio — la
    // shell è l'unico widget vivo su tutte le schede.
    ref.watch(linuxWindowLifecycleStartProvider);
    // Il centro di controllo della tray: le righe vive del menu e, a
    // finestra aperta, quello che mostra.
    ref.watch(controlCenterStartProvider);
    // Un lavoro lanciato dalla pagina di ComfyUI mette in pausa il modello
    // di testo come una generazione dell'app: insieme riempiono la scheda.
    ref.watch(comfyQueueWatchProvider);
    // Il Core sullo schermo, disegnato dall'estensione GNOME.
    ref.watch(companionStartProvider);
    // Dice una volta cosa «Esci davvero» ha interrotto l'ultima volta.
    ref.watch(closeReminderStartProvider);
    // Chi non ha il BuildContext del bottom sheet (la striscia del
    // sentito) chiede qui: la shell apre l'overlay della chat.
    ref.listen(chatOverlayRequestProvider, (previous, next) {
      if (previous != null && next != previous) _openChat();
    });
    // La modifica della plancia si fa sulla plancia: chiude la chat e torna
    // alla scheda da qualunque porta arrivi (Ctrl+Shift+P, la sidebar).
    ref.listen(boardEditModeProvider, (_, on) {
      if (on) {
        setState(() {
          _currentIndex = NavigationService.tabDashboard;
          _chatOpen = false;
        });
      }
    });
    // Una finestra «Progetti» staccata chiede di aprire un progetto: il
    // dettaglio si apre qui, dove vivono chat e runner.
    ref.listen(projectOpenRequestProvider, (_, path) {
      if (path != null) _openProjectByPath(path);
    });
    // A creation that ends while its wizard is closed says so here.
    ref.listen(projectCreationProvider, (prev, next) {
      if (prev?.isRunning != true || next.isRunning) return;
      if (ref.read(newProjectWizardOpenProvider)) return;
      final name = next.projectName ?? context.l10n.dsTheProject;
      final path = next.projectPath;
      final ok = next.phase == CreationPhase.done;
      if (next.phase == CreationPhase.cancelled) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? (next.verifyOk == false
                      ? context.l10n.dsCreatedVerifyFail(name)
                      : context.l10n.dsReady(name))
                : context.l10n.dsInterrupted(name, next.message ?? ''),
          ),
          action: ok && path != null
              ? SnackBarAction(
                  label: 'Apri',
                  onPressed: () => _openProjectByPath(path),
                )
              : SnackBarAction(
                  label: 'Dettagli',
                  onPressed: () => NewProjectWizard.show(context, resume: true),
                ),
        ),
      );
    });

    // Il Binario accende il posto in cui sei: lo sa la shell, dopo il frame
    // (la barra non può ricostruirsi mentre si costruisce lei).
    final view = (tab: _currentIndex, chat: _chatOpen);
    if (_shell.view.value != view) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _shell.view.value = view;
      });
    }

    return Scaffold(
      body: Container(
        decoration: AppTheme.backgroundGradient(isDark),
        // Le scorciatoie vivevano dentro la plancia: aperte le
        // Impostazioni, Ctrl+, e Ctrl+Shift+P erano tasti morti, e Ctrl+B
        // non si poteva nemmeno promettere. Qui valgono su ogni scheda.
        //
        // Il nodo a fuoco sale con loro, e deve: CallbackShortcuts vede un
        // tasto solo se risale dal nodo che ha il fuoco, e il nodo della
        // plancia moriva a ogni cambio di scheda (la chiave del
        // KeyedSubtree cambia) lasciando il fuoco alla radice, sopra
        // queste scorciatoie.
        child: CallbackShortcuts(
          bindings: dashboardShortcuts(
            focusComposer: () =>
                ref.read(dockedComposerFocusProvider).requestFocus(),
            openChats: _toggleChat,
            openSidebar: () => IslandBar.openCurrent(context),
            closeChat: () {
              // Esc esce dalla modifica prima di ogni altra cosa.
              final edit = ref.read(boardEditModeProvider.notifier);
              if (edit.state) {
                edit.state = false;
                return;
              }
              if (_chatOpen) _closeChat();
            },
            openAgents: () => showAgentsSheet(context),
            openSettings: () => _shell.selectTab(NavigationService.tabSettings),
            customize: () =>
                ref.read(boardEditModeProvider.notifier).state = true,
            showHelp: () => showShortcutsHelp(context),
            newProject: () => NewProjectWizard.show(context),
            // Ctrl+J solo con l'area accesa, come la sua riga nel foglio.
            openAutomations: isTabEnabled(NavigationService.tabAutomation)
                ? () => _shell.selectTab(NavigationService.tabAutomation)
                : null,
          ),
          child: Focus(
            autofocus: true,
            onKeyEvent: _undoOnBoard,
            child: Stack(
              children: [
                // Main content based on selected tab. The switch is an HUD cut:
                // a fast fade with a hint of vertical drift — panels feel like
                // holograms swapping, not pages navigating. Reduced motion → an
                // instant cut.
                AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.008),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(
                    // Settings is keyed by its sub-tab too: asking for /settings/ai
                    // while already in Settings must land on the AI tab. Asking
                    // again for the sub-tab it was keyed with keeps the key: the
                    // request counter moves the strip there instead.
                    key: ValueKey(
                      _currentIndex == NavigationService.tabSettings
                          ? 'settings/$_settingsTabIndex'
                          : '$_currentIndex',
                    ),
                    child: _buildContent(),
                  ),
                ),

                // Il Core fuori dalla sua scheda: Brainiac vola sopra
                // l'app, su ogni scheda; con la chat aperta si fa da parte,
                // perché un clic su di lei apre proprio quella.
                if (_coreFloats && !_chatOpen)
                  const Positioned.fill(child: CoreOverlay()),

                // Il fondo è della chat (DockedComposer, dentro la
                // plancia): dove si va sta nel Binario a sinistra, cosa si
                // può fare nell'Isola in alto.
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Ctrl+Z annulla sulla plancia in modifica. Qui e non fra i tasti della
  /// shell: quelli vincono sempre, e un campo di testo perderebbe il suo.
  KeyEventResult _undoOnBoard(FocusNode node, KeyEvent event) {
    if (!ref.read(boardEditModeProvider) ||
        !primaryActivator(
          LogicalKeyboardKey.keyZ,
        ).accepts(event, HardwareKeyboard.instance)) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.findAncestorStateOfType<EditableTextState>() != null) {
      return KeyEventResult.ignored;
    }
    ref.read(boardControllerProvider.notifier).undo();
    return KeyEventResult.handled;
  }

  bool get _coreFloats =>
      !coreElsewhere(context, ref) &&
      ref.watch(
        extendedSettingsProvider.select(
          (s) => s.brainiacGuideEnabled && s.coreOverlayEnabled,
        ),
      );

  Widget _buildContent() {
    switch (_currentIndex) {
      case 0:
        return _buildDashboardContent();
      // Messe da parte (lib/core/config/feature_flags.dart): se l'indice
      // arriva comunque — da una rotta vecchia o da uno stato salvato —
      // si atterra sulla plancia invece che su una schermata a metà.
      case 1:
        if (kTerminalEnabled) return const TerminalScreen();
        return _buildDashboardContent();
      case 2:
        if (kAutomationsEnabled) {
          return AutomationMainScreen(initialIntent: _automationIntent);
        }
        return _buildDashboardContent();
      case 3:
        if (kFileManagerEnabled) return const FileManagerScreen();
        return _buildDashboardContent();
      case 4:
        return ModernSettingsScreen(
          initialTabIndex: _settingsTabIndex,
          tabRequest: _settingsTabRequest,
        );
      default:
        return _buildDashboardContent();
    }
  }

  int _sanitizeMainIndex(int value) {
    if (value < 0) return 0;
    if (value > 4) return 4;
    // Una scheda messa da parte non è una destinazione valida.
    if (!isTabEnabled(value)) return NavigationService.tabDashboard;
    return value;
  }

  int _sanitizeSettingsIndex(int value) => SettingsTab.sanitize(value);

  Widget _buildDashboardContent() {
    // Jarvis-style command HUD: holographic vitals over a technical grid.
    // L'intestazione grande è stata sostituita dalla riga alta della
    // plancia (chat, vitali, stato, impostazioni) e dal composer fisso
    // in fondo: il marchio non vale una fascia da 70px su una schermata
    // che si usa, non si contempla.
    // Scorciatoie e nodo a fuoco stanno nel guscio, non qui: così valgono
    // anche sulle Impostazioni.
    return HudBackground(
      child: SafeArea(
        child: Column(
          children: [
            DashboardIsland(chatOpen: _chatOpen),
            Expanded(
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                child: _chatOpen
                    ? const ChatWorkspace(key: ValueKey('chat'))
                    : const JarvisDashboard(key: ValueKey('plancia')),
              ),
            ),
            // La chat ha il suo composer: due campi uguali uno sopra
            // l'altro sarebbero una domanda su quale usare.
            if (!_chatOpen) const DockedComposer(),
          ],
        ),
      ),
    );
  }

  Future<void> _openProjectByPath(String path) async {
    ref.read(projectOpenRequestProvider.notifier).state = null;
    final projects = await ref.read(workspaceProjectsProvider.future);
    if (!mounted) return;
    final match = projects.where((p) => p.path == path).firstOrNull;
    if (match == null) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.l10n.dsNotFound(path))));
      return;
    }
    if (_currentIndex != NavigationService.tabDashboard) {
      setState(() => _currentIndex = NavigationService.tabDashboard);
    }
    openProjectDetail(context, ref, match);
  }

  void _openChat() {
    // La chat prende il posto della plancia: la modifica finisce (e scrive).
    ref.read(boardEditModeProvider.notifier).state = false;
    if (_chatOpen && _currentIndex == NavigationService.tabDashboard) return;
    setState(() {
      _chatOpen = true;
      // Chiesta da un'altra scheda (la voce, un comando): la conversazione
      // vive sulla plancia.
      _currentIndex = NavigationService.tabDashboard;
    });
  }

  void _toggleChat() => _chatOpen ? _closeChat() : _openChat();

  void _closeChat() {
    setState(() => _chatOpen = false);
    // Chiusa la conversazione, il prossimo messaggio è a un tasto: il
    // cursore torna nel composer della plancia. Solo su desktop: sul
    // telefono farebbe saltare su la tastiera.
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
    if (desktop && _currentIndex == NavigationService.tabDashboard) {
      // Dopo il frame: il composer della plancia rientra nell'albero solo
      // col prossimo build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(dockedComposerFocusProvider).requestFocus();
      });
    }
  }
}
