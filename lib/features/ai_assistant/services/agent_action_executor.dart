import '../../../routes/app_routes.dart';
import '../../../core/config/feature_flags.dart';
import '../models/agent_task.dart';

/// How an [AgentAction] is executed.
enum AgentActionKind {
  /// Navigates to a screen via a named route.
  navigation,

  /// Mutates app state (e.g. refreshing providers) without navigating.
  state,

  /// No known way to execute this action id.
  unsupported,
}

/// Resolves [AgentAction]s produced by the Action Agent into app navigation.
///
/// Keeps the pipeline decoupled from Flutter navigation: agents emit abstract
/// action ids, this class owns the id → route table. Actions without a route
/// (e.g. refresh_metrics, which mutates state instead of navigating) return
/// null and are simply not offered as navigation chips.
class AgentActionExecutor {
  static const _routes = <String, String>{
    'open_dashboard': AppRoutes.dashboard,
    'show_cpu': AppRoutes.cpuDetail,
    'show_ram': AppRoutes.ramDetail,
    'show_disk': AppRoutes.diskDetail,
    'show_gpu': AppRoutes.gpuDetail,
    // Le schermate messe da parte escono dalla tabella: senza rotta,
    // routeFor() torna null e il chip non viene offerto — è il contratto
    // già scritto qui sopra, e impedisce che un suggerimento della chat
    // mandi il Navigator contro una rotta non registrata.
    if (kTerminalEnabled) 'open_terminal': AppRoutes.terminal,
    'open_packages': AppRoutes.packages,
    'open_craft_apps': AppRoutes.craftApps,
    // «Apri Instagram» e «Apri Facebook» portavano qui, a una pagina che
    // non apre né l'uno né l'altro: tolti, senza rotta non si offrono.
    if (kAutomationsEnabled) ...{
      'open_automation': AppRoutes.automation,
      'new_task': AppRoutes.automationCreate,
      'new_backup_task': AppRoutes.automationCreate,
    },
    if (kFileManagerEnabled) 'open_file_manager': AppRoutes.fileManager,
    'open_settings': AppRoutes.settings,
    'open_ai_settings': AppRoutes.settingsAI,
    'open_chat': AppRoutes.aiChat,
  };

  /// Ogni rotta che un'azione della chat può davvero aprire. Esposta
  /// perché il test la confronti con le rotte registrate invece di
  /// tenere una lista a mano che invecchia.
  static Set<String> get navigableRoutes => _routes.values.toSet();

  /// Action ids that mutate app state instead of navigating. Their concrete
  /// effect is owned by the widget layer (which has provider access) via the
  /// SuggestedActionsBar onStateAction callback.
  static const _stateActions = <String>{'refresh_metrics'};

  /// Route for [action], or null when it does not map to a screen.
  String? routeFor(AgentAction action) => _routes[action.id];

  bool isNavigable(AgentAction action) => _routes.containsKey(action.id);

  AgentActionKind kindOf(AgentAction action) {
    if (_routes.containsKey(action.id)) return AgentActionKind.navigation;
    if (_stateActions.contains(action.id)) return AgentActionKind.state;
    return AgentActionKind.unsupported;
  }
}
