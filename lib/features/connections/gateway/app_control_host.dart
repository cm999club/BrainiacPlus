/// L'app aperta, guidata da un client MCP attraverso il gateway (Claude
/// Code, Claude Desktop): l'[AppControl] che il server MCP del cuore usa per
/// gli strumenti `app_*` e `chat_*`.
///
/// Nessuna strada nuova per cambiare lo stato: le pagine si aprono come dal
/// menu ([AppRoutes.navigateTo], [NavigationService]), i progetti come dalla
/// finestra «Progetti» staccata ([projectOpenRequestProvider]), i comandi
/// sono quelli che le pagine registrano per la voce
/// ([voiceActionRegistryProvider]), i messaggi passano da `sendComposed` come
/// dal composer. Le regole di sicurezza sono in `app_control.dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/feature_flags.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/navigation/navigation_service.dart';
import '../../../core/services/close_reminder.dart' show RunningWorkItem;
import '../../../core/services/notification_service.dart' show navigatorKey;
import '../../../core/window/screen_capture.dart';
import '../../../routes/app_routes.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/controllers/chat_scope.dart';
import '../../ai_assistant/controllers/chat_sessions_controller.dart';
import '../../ai_assistant/mcp/app_control.dart';
import '../../ai_assistant/models/agent_mode.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../dashboard/controllers/chat_overlay_request_provider.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../dashboard/controllers/window_bus_provider.dart';
import '../../voice/voice_actions.dart';

/// Una pagina di [AppControl.pages] e la rotta che apre. [route] null: la
/// chat, che vive sulla plancia e si apre con [chatOverlayRequestProvider].
class AppControlRoute {
  const AppControlRoute(this.id, this.label, this.route, {this.enabled = true});
  final String id;
  final String label;
  final String? route;
  final bool enabled;
}

/// Le pagine che un client può aprire. Una tabella sola: lo schema dello
/// strumento, la descrizione e l'host la leggono da qui. Le schede messe da
/// parte (feature flag) non ci sono.
const kAppControlRoutes = [
  AppControlRoute('dashboard', 'Plancia', AppRoutes.dashboard),
  AppControlRoute('chat', 'Chat', null),
  AppControlRoute(
    'automations',
    'Automazioni',
    AppRoutes.automation,
    enabled: kAutomationsEnabled,
  ),
  AppControlRoute(
    'terminal',
    'Terminale',
    AppRoutes.terminal,
    enabled: kTerminalEnabled,
  ),
  AppControlRoute(
    'files',
    'File',
    AppRoutes.fileManager,
    enabled: kFileManagerEnabled,
  ),
  AppControlRoute(
    'automation_new',
    'Nuova automazione',
    AppRoutes.automationCreate,
    enabled: kAutomationsEnabled,
  ),
  AppControlRoute('projects', 'Progetti', AppRoutes.projects),
  AppControlRoute('packages', 'Pacchetti', AppRoutes.packages),
  AppControlRoute('craft_apps', 'App creative', AppRoutes.craftApps),
  AppControlRoute('connections', 'Connessioni', AppRoutes.connections),
  AppControlRoute('agent_runs', 'Run degli agenti', AppRoutes.agentRuns),
  AppControlRoute(
    'knowledge_graph',
    'Grafo della conoscenza',
    AppRoutes.knowledgeGraph,
  ),
  AppControlRoute('usage', 'Consumi', AppRoutes.usage),
  AppControlRoute(
    'workspace3d',
    'Workspace V.3D',
    AppRoutes.workspace3d,
    enabled: kWorkspace3dEnabled,
  ),
  AppControlRoute('phone_mic', 'Microfono del telefono', AppRoutes.phoneMic),
  AppControlRoute('cpu', 'Processore', AppRoutes.cpuDetail),
  AppControlRoute('ram', 'Memoria', AppRoutes.ramDetail),
  AppControlRoute('gpu', 'Scheda grafica', AppRoutes.gpuDetail),
  AppControlRoute('disk', 'Disco', AppRoutes.diskDetail),
  AppControlRoute('settings', 'Impostazioni', AppRoutes.settings),
  AppControlRoute(
    'settings_engine',
    'Impostazioni · Motore',
    AppRoutes.settingsAI,
  ),
  AppControlRoute(
    'settings_agent',
    'Impostazioni · Agente',
    AppRoutes.settingsAgent,
  ),
  AppControlRoute(
    'settings_tools',
    'Impostazioni · Strumenti',
    AppRoutes.settingsTools,
  ),
  AppControlRoute(
    'settings_voice',
    'Impostazioni · Voce',
    AppRoutes.settingsVoice,
  ),
  AppControlRoute(
    'settings_phones',
    'Impostazioni · Telefoni',
    AppRoutes.settingsDevices,
  ),
  AppControlRoute(
    'settings_system',
    'Impostazioni · Sistema',
    AppRoutes.settingsSystem,
  ),
];

/// Le rotte dell'app che un client non apre, ognuna col perché. Ogni altra
/// rotta di [AppRoutes.getRoutes] dev'essere in [kAppControlRoutes]: lo
/// controlla un test, così una pagina nuova non resta fuori.
const kAppControlExcludedRoutes = {
  AppRoutes.home: 'è la plancia: «dashboard»',
  AppRoutes.aiChat: 'la chat vive sulla plancia: «chat»',
  AppRoutes.setupWizard: 'il primo avvio lo fa la persona',
  AppRoutes.settingsApiKeys: 'stessa scheda di settings_engine',
  AppRoutes.settingsAutomation: 'stessa scheda di settings_agent',
  AppRoutes.settingsAppearance: 'stessa scheda di settings_system',
};

/// Quanto aspetta una domanda alla persona prima di valere «no»: il client
/// non resta appeso a un PC lasciato solo.
const kAppControlAskTimeout = Duration(minutes: 2);

/// Come la persona risponde a una domanda di un client: vero solo col suo
/// clic. Sostituibile nei test.
typedef AppControlAsk =
    Future<bool> Function({required String title, required String body});

class AppControlHost implements AppControl {
  AppControlHost(this._ref, {AppControlAsk? ask}) : _ask = ask ?? askByClick;

  final Ref _ref;
  final AppControlAsk _ask;

  /// Un invio sta attraversando i suoi await: un secondo aspetterebbe sullo
  /// stato sbagliato.
  bool _sending = false;

  @override
  List<AppControlPage> get pages => [
    for (final r in kAppControlRoutes)
      if (r.enabled) AppControlPage(r.id, r.label),
  ];

  @override
  Future<Map<String, Object?>> state() async {
    final chat = _ref.read(aiChatControllerProvider);
    final tasks = _ref.read(backgroundAgentQueueProvider).tasks;
    final open = [
      for (final t in tasks)
        if (!_ended.contains(t.status)) t,
    ];
    return {
      'top_route': topRouteName(),
      'project': _ref.read(activeProjectProvider),
      'chat': {
        'session_id': _ref.read(activeChatSessionIdProvider),
        'mode': _ref.read(agentModeProvider).name,
        'busy': _busy,
        'messages': chat.messages.length,
      },
      'queue': [
        for (final t in open.take(10))
          {
            'id': t.id,
            'status': t.status.name,
            'project': t.projectPath,
            'request': RunningWorkItem.shorten(t.prompt),
          },
      ],
      'actions': _ref.read(voiceActionRegistryProvider.notifier).all.length,
    };
  }

  @override
  Future<String> openPage(String id) async {
    final page = kAppControlRoutes
        .where((r) => r.enabled && r.id == id)
        .firstOrNull;
    if (page == null) {
      throw AppControlRefusal(
        '$id non è una pagina che si apre da qui. Le pagine: '
        '${pages.map((p) => p.id).join(', ')}.',
      );
    }
    final route = page.route;
    if (route == null) {
      // La chat sta sulla plancia: prima giù fino alla shell, poi la si apre.
      if (!await NavigationService().navigateFromAnywhere(
        NavigationService.tabDashboard,
      )) {
        throw const AppControlRefusal(
          'La pagina aperta non si è lasciata chiudere (modifiche non '
          'salvate?): la chat non si è aperta.',
        );
      }
      final request = _ref.read(chatOverlayRequestProvider.notifier);
      request.state = request.state + 1;
      return 'Aperta: ${page.label}.';
    }
    final context = navigatorKey.currentContext;
    if (context == null) {
      throw const AppControlRefusal('La finestra dell\'app non è pronta.');
    }
    unawaited(AppRoutes.navigateTo<void>(context, route));
    return 'Aperta: ${page.label}.';
  }

  @override
  Future<String> back() async {
    final navigator = navigatorKey.currentState;
    if (navigator == null || !navigator.canPop()) {
      return 'Niente da chiudere: sei già sulla plancia.';
    }
    final from = topRouteName();
    // maybePop: una pagina con modifiche non salvate chiede da sé.
    final popped = await navigator.maybePop();
    if (!popped) {
      throw const AppControlRefusal(
        'La pagina non si è lasciata chiudere (modifiche non salvate?).',
      );
    }
    return 'Chiusa ${from ?? 'la pagina'}: ora in cima c\'è '
        '${topRouteName() ?? 'la plancia'}.';
  }

  @override
  Future<String> openProject(String projectPath) async {
    final projects = await _ref.read(workspaceProjectsProvider.future);
    final wanted = _canonical(projectPath);
    final match = projects
        .where((p) => p.path == projectPath || _canonical(p.path) == wanted)
        .firstOrNull;
    if (match == null) {
      throw AppControlRefusal(
        '$projectPath non è fra i progetti della plancia: l\'app non lo apre.',
      );
    }
    _ref.read(projectOpenRequestProvider.notifier).state = match.path;
    return 'Aperto il progetto ${match.name}.';
  }

  @override
  List<AppControlAction> actions() => [
    for (final a in _ref.read(voiceActionRegistryProvider.notifier).all)
      AppControlAction(
        id: a.id,
        label: a.label,
        needsClick: a.needsClick,
        blocked: _blockedOf(a),
      ),
  ];

  String? _blockedOf(VoiceAction a) {
    try {
      return a.blocked?.call();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> runAction(String id) async {
    final action = _ref
        .read(voiceActionRegistryProvider.notifier)
        .all
        .where((a) => a.id == id)
        .firstOrNull;
    if (action == null) {
      throw AppControlRefusal(
        '$id non c\'è adesso: i comandi cambiano con la pagina aperta, '
        'rileggili con app_actions.',
      );
    }
    final why = _blockedOf(action);
    if (why != null) throw AppControlRefusal(why);
    if (action.needsClick &&
        !await _ask(
          title: action.label,
          body: 'Claude chiede di farlo. Confermi?',
        )) {
      throw const AppControlRefusal(
        'La persona non ha confermato: il comando non è partito.',
      );
    }
    final said = await action.run();
    return said.isEmpty ? 'Fatto: ${action.label}.' : said;
  }

  static const _ended = {
    TaskStatus.completed,
    TaskStatus.failed,
    TaskStatus.cancelled,
    TaskStatus.interrupted,
  };

  bool get _busy =>
      _ref.read(chatTaskRunningProvider) ||
      _ref.read(aiChatControllerProvider).isLoading;

  static const _busyRefusal = AppControlRefusal(
    'Il Core sta lavorando: aspetta che finisca (app_state, chat.busy) o '
    'fermalo con chat_stop.',
  );

  @override
  Future<Map<String, Object?>> chatSend(
    String text, {
    String? projectPath,
    bool newChat = false,
  }) async {
    if (text.trim().isEmpty) {
      throw const AppControlRefusal('Il messaggio è vuoto.');
    }
    if (_busy || _sending) throw _busyRefusal;
    _sending = true;
    try {
      var project = _ref.read(activeProjectProvider);
      if (projectPath != null &&
          _canonical(projectPath) != _canonical(project)) {
        await openProject(projectPath);
        project = await _waitForScope(projectPath);
      }
      if (newChat) {
        final sessions = _ref.read(chatSessionsProvider(project).notifier);
        await sessions.ready;
        await sessions.newSession();
      }
      // Dopo gli await: il Core può aver cominciato a lavorare nel mentre.
      if (_busy) throw _busyRefusal;
      final mode = _ref.read(agentModeProvider);
      if (mode.executesTools &&
          !await _ask(
            title: 'Far lavorare l\'agente?',
            body:
                'Claude vuole scrivere nella chat in modalità ${mode.name}, '
                'dove l\'agente esegue:\n\n«${_preview(text)}»',
          )) {
        throw const AppControlRefusal(
          'La persona non ha consentito: il messaggio non è partito. In '
          'modalità Chat parte senza chiedere.',
        );
      }
      if (_busy) throw _busyRefusal;
      final session = _ref.read(activeChatSessionIdProvider);
      unawaited(
        _ref
            .read(aiChatControllerProvider.notifier)
            .sendComposed(text)
            .catchError((Object _) {}),
      );
      return {
        'accepted': true,
        'project_path': project,
        'session_id': session,
        'mode': mode.name,
      };
    } finally {
      _sending = false;
    }
  }

  /// La chat segue il progetto che si apre: aspetta che ci sia arrivata.
  Future<String?> _waitForScope(String projectPath) async {
    final wanted = _canonical(projectPath);
    for (var i = 0; i < 30; i++) {
      final scope = _ref.read(activeProjectProvider);
      if (_canonical(scope) == wanted) return scope;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const AppControlRefusal(
      'Il progetto si è aperto ma la chat non l\'ha seguito: il messaggio '
      'non è partito.',
    );
  }

  @override
  Future<String> chatStop() async {
    final chat = _ref.read(aiChatControllerProvider.notifier);
    if (chat.canStopReply) {
      chat.stopReply();
      return 'Fermata la risposta: resta quella arrivata finora.';
    }
    if (_ref.read(aiChatControllerProvider).isLoading) {
      chat.stopAgentTask();
      return 'Il compito si ferma dopo il passo in corso: una parte del '
          'lavoro potrebbe essere già applicata.';
    }
    return 'Non c\'era niente da fermare.';
  }

  @override
  Future<AppControlShot?> screenshot({int width = kAppShotDefaultWidth}) async {
    final shot = await captureAppScreen(
      targetWidth: width,
      maxBytes: 4 * 1024 * 1024,
    );
    if (shot == null) return null;
    return AppControlShot(
      png: shot.png,
      width: shot.width,
      height: shot.height,
    );
  }

  static String _preview(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.length <= 280 ? line : '${line.substring(0, 280)}…';
  }

  static String? _canonical(String? path) {
    if (path == null) return null;
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }
}

/// Il nome della rotta in cima al navigatore principale ('/' è la shell).
/// `popUntil` con un predicato vero al primo colpo non chiude niente: è il
/// modo di guardare la cima senza un osservatore (che vivrebbe in
/// `main.dart`).
String? topRouteName() {
  final navigator = navigatorKey.currentState;
  if (navigator == null) return null;
  String? name;
  navigator.popUntil((route) {
    name = route.settings.name ?? route.runtimeType.toString();
    return true;
  });
  return name;
}

/// La domanda di un client alla persona: un dialogo sul PC, vero solo col
/// clic su «Conferma». Dopo [kAppControlAskTimeout] senza risposta si
/// chiude da solo e vale no.
Future<bool> askByClick({required String title, required String body}) async {
  final navigator = navigatorKey.currentState;
  final context = navigatorKey.currentContext;
  if (navigator == null || context == null) return false;
  final route = DialogRoute<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('app-control.ask'),
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          key: const ValueKey('app-control.ask.no'),
          autofocus: true,
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10n.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('app-control.ask.yes'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10n.vkConfirm),
        ),
      ],
    ),
  );
  final answer = navigator.push(route);
  final timer = Timer(kAppControlAskTimeout, () {
    if (route.isActive) navigator.removeRoute(route, false);
  });
  try {
    return await answer ?? false;
  } finally {
    timer.cancel();
  }
}

/// L'app aperta, per il server MCP del gateway.
final appControlProvider = Provider<AppControl>((ref) => AppControlHost(ref));
