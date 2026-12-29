import 'package:material_ui/material_ui.dart';
import '../features/voice/voice_key.dart';
import '../core/config/feature_flags.dart';
import '../core/navigation/automation_navigation_service.dart';
import '../core/navigation/navigation_service.dart';
import '../features/automation/services/automation_create_args.dart';
import '../features/settings/settings_tabs.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/dashboard/screens/projects_screen.dart';
import '../features/dashboard/screens/cpu_detail_screen.dart';
import '../features/dashboard/screens/ram_detail_screen.dart';
import '../features/dashboard/screens/disk_detail_screen.dart';
import '../features/dashboard/screens/gpu_detail_screen.dart';
import '../features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import '../features/connections/connections_screen.dart';
import '../features/craft_apps/craft_apps_screen.dart';
import '../features/terminal/terminal_screen.dart';
import '../features/file_manager/file_manager_screen.dart';
import '../features/packages/packages_screen.dart';
import '../features/ai_assistant/screens/agent_runs_screen.dart';
import '../features/ai_assistant/models/agent_ref.dart';
import '../features/ai_assistant/usage/usage_screen.dart';
import '../features/ai_assistant/screens/ai_chat_screen.dart';
import '../features/onboarding/screens/setup_wizard_screen.dart';
import '../features/phone/phone_mic_screen.dart';
import '../features/workspace3d/screens/workspace3d_screen.dart';

/// App routes configuration with named routes and navigation utilities
class AppRoutes {
  AppRoutes._(); // Private constructor to prevent instantiation

  // ========== MAIN ROUTES ==========

  /// Dashboard - Main screen
  static const String home = '/';
  static const String dashboard = '/dashboard';

  // ========== FEATURE ROUTES ==========

  /// Terminal screen
  static const String terminal = '/terminal';

  /// Automation screen
  static const String automation = '/automation';

  /// File Manager screen
  static const String fileManager = '/file-manager';

  /// Packages screen
  static const String packages = '/packages';

  /// AI Assistant screen
  static const String aiChat = '/ai-chat';

  /// Settings screen
  static const String settings = '/settings';

  // ========== DETAIL ROUTES ==========

  /// CPU detail screen
  static const String cpuDetail = '/cpu-detail';

  /// RAM detail screen
  static const String ramDetail = '/ram-detail';

  /// Disk detail screen
  static const String diskDetail = '/disk-detail';

  /// GPU detail screen
  static const String gpuDetail = '/gpu-detail';

  /// Every project of the workspace, on a page of its own: «Progetti» of the
  /// Binario.
  static const String projects = '/projects';

  /// Knowledge graph (agent memory) screen
  static const String knowledgeGraph = '/knowledge-graph';

  /// Come collegare BrainiacPlus a un altro assistente via MCP.
  static const String connections = '/connections';

  /// Le app creative della suite ArtCraft (Flatpak): quali ci sono, e Apri.
  static const String craftApps = '/craft-apps';

  /// Agent run history (observability) screen
  static const String agentRuns = '/agent-runs';

  /// Token, corrente e risparmio dell'AI locale rispetto al cloud.
  static const String usage = '/usage';
  static const String phoneMic = '/phone-mic';

  /// Workspace V.3D: la plancia alternativa, una stanza 3D col Core al
  /// centro ([kWorkspace3dEnabled]).
  static const String workspace3d = '/workspace-3d';

  // ========== FUTURE ROUTES (Placeholder) ==========

  /// Automation create/edit
  static const String automationCreate = '/automation/create';
  static const String automationEdit = '/automation/edit';

  /// File Manager with path parameter
  static const String fileManagerPath = '/file-manager/path';

  /// Settings sub-pages: one per tab, plus the older names that chat chips
  /// and agent actions still send. Each lands on its tab
  /// ([settingsSubRoutes]).
  static const String settingsApiKeys = '/settings/api-keys';
  static const String settingsAI = '/settings/ai';
  static const String settingsAutomation = '/settings/automation';
  static const String settingsAppearance = '/settings/appearance';
  static const String settingsAgent = '/settings/agent';
  static const String settingsTools = '/settings/tools';
  static const String settingsVoice = '/settings/voice';
  static const String settingsDevices = '/settings/devices';
  static const String settingsSystem = '/settings/system';

  /// La scheda delle impostazioni su cui atterra ogni sottorotta.
  ///
  /// Una tabella sola, per la mappa delle rotte ([getRoutes]) e per il
  /// cambio di scheda nella shell ([shellTabFor]): prima le due liste erano
  /// scritte a mano, e `/settings/automation` e `/settings/api-keys`
  /// finivano nella pagina «Non ancora». Le chiavi cloud stavano nella
  /// scheda AI, oggi Motore; l'aspetto in Generali, oggi Sistema; le
  /// automazioni sono quanto l'assistente fa da solo, cioè Agente.
  static const Map<String, int> settingsSubRoutes = {
    settingsAI: SettingsTab.engine,
    settingsApiKeys: SettingsTab.engine,
    settingsAgent: SettingsTab.agent,
    settingsAutomation: SettingsTab.agent,
    settingsTools: SettingsTab.tools,
    settingsVoice: SettingsTab.voice,
    settingsDevices: SettingsTab.devices,
    settingsSystem: SettingsTab.system,
    settingsAppearance: SettingsTab.system,
  };

  /// Setup Wizard
  static const String setupWizard = '/setup-wizard';

  /// About & Help
  static const String about = '/about';
  static const String help = '/help';

  // ========== ROUTE GENERATION ==========

  /// Get all app routes map
  static Map<String, WidgetBuilder> getRoutes() {
    return {
      // Main
      home: (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        if (args is Map<String, int>) {
          return VoiceKeyHost(
            child: DashboardScreen.withIndex(
              initialTabIndex: args['tabIndex'] ?? 0,
              initialSettingsTabIndex: args['settingsTabIndex'] ?? 0,
              initialAutomationTabIndex: args['automationTabIndex'] ?? 0,
            ),
          );
        }
        // Ctrl+M in every section (P5 v2): after the setup wizard the
        // dashboard comes from here, not from home_for_platform.
        return const VoiceKeyHost(child: DashboardScreen());
      },
      dashboard: (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        if (args is Map<String, int>) {
          return VoiceKeyHost(
            child: DashboardScreen.withIndex(
              initialTabIndex: args['tabIndex'] ?? 0,
              initialSettingsTabIndex: args['settingsTabIndex'] ?? 0,
              initialAutomationTabIndex: args['automationTabIndex'] ?? 0,
            ),
          );
        }
        // Ctrl+M in every section (P5 v2): after the setup wizard the
        // dashboard comes from here, not from home_for_platform.
        return const VoiceKeyHost(child: DashboardScreen());
      },

      // Features. Le schermate messe da parte non hanno rotta: un deep
      // link vecchio non deve atterrare su una schermata scaffalata
      // (vedi core/config/feature_flags.dart).
      if (kTerminalEnabled) terminal: (context) => const TerminalScreen(),
      // Le automazioni sono una scheda della shell: queste due rotte servono
      // solo dove una shell non c'è ancora (altrimenti [navigateTo] cambia
      // scheda). L'intero di `/automation` è il vecchio indice di
      // sotto-scheda; gli argomenti di `/automation/create` (istruzione,
      // nome, cron) finiscono nell'editor precompilato.
      if (kAutomationsEnabled)
        automation: (context) => DashboardScreen.withIndex(
          initialTabIndex: NavigationService.tabAutomation,
          initialAutomationIntent: automationIntentFor(
            automation,
            ModalRoute.of(context)?.settings.arguments,
          ),
        ),
      if (kAutomationsEnabled)
        automationCreate: (context) => DashboardScreen.withIndex(
          initialTabIndex: NavigationService.tabAutomation,
          initialAutomationIntent: automationIntentFor(
            automationCreate,
            ModalRoute.of(context)?.settings.arguments,
          ),
        ),
      if (kFileManagerEnabled)
        fileManager: (context) => const FileManagerScreen(),
      packages: (context) => const PackagesScreen(),
      aiChat: (context) => const AiChatScreen(),
      settings: (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        final settingsTabIndex = args is int ? args : SettingsTab.engine;
        return DashboardScreen.withIndex(
          initialTabIndex: NavigationService.tabSettings,
          initialSettingsTabIndex: settingsTabIndex,
        );
      },

      // Le sottorotte delle impostazioni: ognuna sulla sua scheda
      // (settingsSubRoutes), dove una shell non c'è ancora.
      for (final MapEntry(key: route, value: tab) in settingsSubRoutes.entries)
        route: (context) => DashboardScreen.withIndex(
          initialTabIndex: NavigationService.tabSettings,
          initialSettingsTabIndex: tab,
        ),

      // Details
      cpuDetail: (context) => const CpuDetailScreen(),
      ramDetail: (context) => const RamDetailScreen(),
      diskDetail: (context) => const DiskDetailScreen(),
      gpuDetail: (context) => const GpuDetailScreen(),
      projects: (context) => const ProjectsScreen(),
      knowledgeGraph: (context) => const KnowledgeGraphScreen(),
      connections: (context) => ConnectionsScreen(),
      craftApps: (context) => const CraftAppsScreen(),
      agentRuns: (context) => const AgentRunsScreen(),
      usage: (context) => const UsageScreen(),
      phoneMic: (context) => const PhoneMicScreen(),
      if (kWorkspace3dEnabled)
        // Il chip dell'ufficio nella testata della plancia porta l'agente
        // di cui aprire la Scheda.
        workspace3d: (context) => Workspace3dScreen(
          openAgent: switch (ModalRoute.of(context)?.settings.arguments) {
            final AgentRef agent => agent,
            _ => null,
          },
        ),

      // Onboarding
      setupWizard: (context) => const SetupWizardScreen(),

      // Test screens
    };
  }

  // ========== NAVIGATION HELPERS ==========

  /// Navigate to route by name.
  ///
  /// The dashboard and the settings live INSIDE the shell. When a shell is
  /// already up, those routes switch its tab instead of pushing a second
  /// DashboardScreen on top — the copy had no way back, stacked again on
  /// every chat chip, and (before the shell registry) broke navigation for
  /// the shell below once popped.
  ///
  /// [tabEnabled] dice quali schede sono accese ([isTabEnabled]); i test
  /// passano le due strade, qualunque cosa dicano i flag.
  static Future<T?> navigateTo<T>(
    BuildContext context,
    String routeName, {
    Object? arguments,
    bool Function(int tab) tabEnabled = isTabEnabled,
  }) {
    final shellTab = shellTabFor(routeName, arguments);
    // Una scheda messa da parte non si apre da una rotta. Prima
    // `/automation` con l'area spenta cambiava scheda, e la shell, che non
    // la costruisce, mostrava la plancia senza dire niente: ora va al
    // Navigator, che non la conosce e lo dice («Pagina non trovata»).
    if (shellTab != null && !tabEnabled(shellTab.tab)) {
      return Navigator.pushNamed<T>(context, routeName, arguments: arguments);
    }
    // Le automazioni dalla shell che c'è, con l'intenzione (lista, modelli,
    // nuova e cosa precompilare): prima un chip della chat spingeva una
    // seconda DashboardScreen intera, con una barra «Automazioni» sopra.
    final automationIntent = automationIntentFor(routeName, arguments);
    if (automationIntent != null && NavigationService().shell != null) {
      return openAutomations(context, automationIntent).then((_) => null);
    }
    if (shellTab != null && NavigationService().shell != null) {
      // Asks the pages it takes away first (LeaveGuards).
      return NavigationService()
          .navigateToTab(
            context,
            shellTab.tab,
            settingsTab: shellTab.settingsTab,
          )
          .then((_) => null);
    }
    return Navigator.pushNamed<T>(context, routeName, arguments: arguments);
  }

  /// The shell tab a route name stands for, or null for a real page.
  static ({int tab, int? settingsTab})? shellTabFor(
    String routeName,
    Object? arguments,
  ) {
    final settingsTab = settingsSubRoutes[routeName];
    if (settingsTab != null) {
      return (tab: NavigationService.tabSettings, settingsTab: settingsTab);
    }
    switch (routeName) {
      case home:
      case dashboard:
        return (tab: NavigationService.tabDashboard, settingsTab: null);
      case settings:
        return (
          tab: NavigationService.tabSettings,
          settingsTab: arguments is int ? arguments : SettingsTab.engine,
        );
      case automation:
      case automationCreate:
        return (tab: NavigationService.tabAutomation, settingsTab: null);
    }
    return null;
  }

  /// Dove porta [routeName] dentro la pagina delle automazioni, o null se
  /// non è una rotta delle automazioni.
  ///
  /// `/automation` con un intero è il vecchio indice di sotto-scheda (1 i
  /// modelli, 2 una nuova); `/automation/create` apre l'editor, precompilato
  /// con quello che gli argomenti portano e che regge
  /// ([AutomationCreateArgs.from]).
  static AutomationIntent? automationIntentFor(
    String routeName,
    Object? arguments,
  ) => switch (routeName) {
    automation => AutomationIntent.fromIndex(arguments is int ? arguments : 0),
    automationCreate => AutomationIntent.create(
      AutomationCreateArgs.from(arguments),
    ),
    _ => null,
  };

  /// Navigate to route and remove all previous routes
  static Future<T?> navigateAndRemoveUntil<T>(
    BuildContext context,
    String routeName, {
    Object? arguments,
  }) {
    return Navigator.pushNamedAndRemoveUntil<T>(
      context,
      routeName,
      (route) => false,
      arguments: arguments,
    );
  }

  /// Replace current route with new route
  static Future<T?> replaceWith<T>(
    BuildContext context,
    String routeName, {
    Object? arguments,
  }) {
    return Navigator.pushReplacementNamed<T, Object?>(
      context,
      routeName,
      arguments: arguments,
    );
  }

  /// Go back
  static void goBack(BuildContext context, [Object? result]) {
    Navigator.pop(context, result);
  }

  /// Check if can go back
  static bool canGoBack(BuildContext context) {
    return Navigator.canPop(context);
  }

  // ========== ROUTE TRANSITIONS ==========

  /// Custom page route with slide transition
  static Route<T> slideRoute<T>(Widget page, {RouteSettings? settings}) {
    return PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        const begin = Offset(1.0, 0.0);
        const end = Offset.zero;
        const curve = Curves.easeInOut;

        var tween = Tween(
          begin: begin,
          end: end,
        ).chain(CurveTween(curve: curve));

        return SlideTransition(position: animation.drive(tween), child: child);
      },
    );
  }

  /// Custom page route with fade transition
  static Route<T> fadeRoute<T>(Widget page, {RouteSettings? settings}) {
    return PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }

  /// Custom page route with scale transition
  static Route<T> scaleRoute<T>(Widget page, {RouteSettings? settings}) {
    return PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        const curve = Curves.easeInOut;
        var tween = Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: curve));

        return ScaleTransition(scale: animation.drive(tween), child: child);
      },
    );
  }
}

/// Route information class for advanced routing
class RouteInfo {
  final String name;
  final String title;
  final IconData? icon;
  final String? description;

  const RouteInfo({
    required this.name,
    required this.title,
    this.icon,
    this.description,
  });
}

/// Collection of all app routes with metadata
class AppRoutesList {
  AppRoutesList._();

  static const List<RouteInfo> mainRoutes = [
    RouteInfo(
      name: AppRoutes.dashboard,
      title: 'Dashboard',
      description: 'System monitoring and overview',
    ),
    // Le schermate messe da parte non compaiono nel catalogo: è da qui
    // che l'assistente pesca le destinazioni da proporre in chat, e
    // proporre una rotta non registrata sarebbe un vicolo cieco.
    if (kTerminalEnabled)
      RouteInfo(
        name: AppRoutes.terminal,
        title: 'Terminal',
        description: 'Command line interface',
      ),
    if (kAutomationsEnabled)
      RouteInfo(
        name: AppRoutes.automation,
        title: 'Automazioni',
        description: 'Quello che l\'assistente fa da solo, e quando',
      ),
    if (kFileManagerEnabled)
      RouteInfo(
        name: AppRoutes.fileManager,
        title: 'Files',
        description: 'File system browser',
      ),
    RouteInfo(
      name: AppRoutes.packages,
      title: 'Packages',
      description: 'Package management',
    ),
    RouteInfo(
      name: AppRoutes.aiChat,
      title: 'AI Assistant',
      description: 'Chat with AI assistant',
    ),
    RouteInfo(
      name: AppRoutes.settings,
      title: 'Settings',
      description: 'App configuration',
    ),
  ];

  static const List<RouteInfo> detailRoutes = [
    RouteInfo(
      name: AppRoutes.cpuDetail,
      title: 'CPU Details',
      description: 'CPU usage and processes',
    ),
    RouteInfo(
      name: AppRoutes.ramDetail,
      title: 'RAM Details',
      description: 'Memory usage and processes',
    ),
    RouteInfo(
      name: AppRoutes.diskDetail,
      title: 'Disk Details',
      description: 'Storage usage and partitions',
    ),
  ];
}
