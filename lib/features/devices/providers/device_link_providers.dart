import 'dart:math';

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/internet_status.dart';
import '../../../core/services/device_link/device_link_server.dart';
import '../../../core/services/device_link/link_upload.dart';
import '../../../core/services/device_link/phone_inbox.dart';
import '../../../core/model_catalog/fit.dart' show diskVerdict;
import '../../dashboard/providers/project_git_facts_provider.dart';
import '../../settings/providers/machine_providers.dart'
    show machineProbeProvider;
import '../../../core/l10n/l10n.dart';
import '../phone_api/phone_project_create.dart';
import '../phone_api/phone_project_creations.dart';
import 'package:path/path.dart' as p;
import '../../../core/services/device_link/link_identity.dart';
import '../../../core/services/device_link/linked_device.dart';
import '../../../core/services/device_pairing.dart';
import '../../ai_assistant/controllers/ambient_listening_provider.dart'
    show audioBindAddressesProvider;
import '../../ai_assistant/controllers/ai_chat_controller.dart'
    show AiChatState, activeProjectProvider, aiChatControllerProvider;
import '../../ai_assistant/controllers/interaction_broker_provider.dart';
import '../../ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import '../../ai_assistant/controllers/chat_sessions_controller.dart'
    show
        activeChatSessionIdProvider,
        chatSessionsDirProvider,
        chatSessionsProvider;
import '../../dashboard/services/workspace_scanner.dart' show WorkspaceProject;
import '../../dashboard/controllers/machine_expert_provider.dart';
import '../../dashboard/controllers/projects_provider.dart'
    show workspaceScannerProvider;
import '../../settings/providers/ambient_ear_toggle.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/model_namer_provider.dart';
import '../../ai_assistant/services/agent_tool_executor.dart' show PhoneTarget;
import '../../ai_assistant/models/agent_mode.dart';
import '../../../core/services/notification_service.dart'
    show systemNotifierProvider;
import '../phone_api/phone_agent_access.dart';
import '../phone_api/phone_browser.dart';
import '../widgets/allow_agent_dialog.dart';
import '../phone_api/phone_chat_actions.dart';
import 'relay_providers.dart' show p2pHostProvider, relayCredentialsProvider;
import '../../../core/services/device_link/relay/relay_protocol.dart'
    show RelayEndpoint;
import '../phone_api/phone_event_bridge.dart';
import '../target/device_target.dart';
import '../../dashboard/providers/project_identity_provider.dart';
import '../phone_api/phone_brand.dart';
import '../phone_api/phone_session_api.dart';
import '../phone_api/phone_status.dart';
import '../phone_api/phone_project_engine.dart';
import '../phone_api/phone_threads.dart';
import '../phone_api/phone_models.dart';
import '../../ai_assistant/threads/project_threads_provider.dart';
import '../../settings/providers/cloud_engine_providers.dart'
    show projectCloudEngineProvider, projectMonthSpendProvider;
import '../../../core/providers/inference_activity_provider.dart'
    show inferenceActivityProvider;
import '../../settings/providers/llm_client_provider.dart'
    show backendStatusProvider;
import '../../ai_assistant/controllers/background_agents_provider.dart'
    show backgroundAgentQueueProvider;
import '../../dashboard/controllers/system_metrics_provider.dart'
    show systemMetricsProvider;
import '../../dashboard/controllers/machine_history_provider.dart';
import '../../dashboard/controllers/system_metrics_provider.dart';
import '../phone_api/automation_rows.dart';
import '../phone_api/machine_figures.dart';
import '../../automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// L'orologio del collegamento: iniettabile perché scadenze e «visto 5
/// minuti fa» si provano senza aspettare dieci minuti veri.
final linkClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// La porta dei telefoni. Fissa in produzione (è dentro i QR già
/// scansionati); 0 nei test, così la suite non si contende la 9465 con
/// l'app aperta.
final deviceLinkPortProvider = Provider<int>((_) => 9465);

/// L'invito del QR sullo schermo, o null. Solo in memoria: un riavvio lo
/// annulla, e scade da solo dopo [pairingInviteTtl].
class PairingInviteController extends StateNotifier<PairingInvite?> {
  PairingInviteController(this._clock) : super(null);

  final DateTime Function() _clock;
  Timer? _expiry;

  /// Speso ma non ancora ritirato: il telefono l'ha usato e il salvataggio
  /// è in corso. Non è stato (cambiarlo chiuderebbe la porta a metà
  /// appaiamento), ma vale per chi lo vuole usare: il server lo legge da
  /// [usable], e così anche un server ricostruito nel frattempo lo sa.
  String? _spentCode;

  /// L'invito che si può ancora usare, o null.
  PairingInvite? get usable {
    final invite = state;
    return invite == null || invite.code == _spentCode ? null : invite;
  }

  void markSpent(String code) => _spentCode = code;

  /// Un invito nuovo sostituisce il precedente: un QR alla volta.
  PairingInvite create() {
    final invite = PairingInvite.generate(now: _clock());
    _expiry?.cancel();
    _expiry = Timer(invite.remainingAt(_clock()), () {
      if (mounted && identical(state, invite)) state = null;
    });
    state = invite;
    return invite;
  }

  void cancel() {
    _expiry?.cancel();
    _expiry = null;
    state = null;
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }
}

final pairingInviteProvider =
    StateNotifierProvider<PairingInviteController, PairingInvite?>(
      (ref) => PairingInviteController(ref.watch(linkClockProvider)),
    );

/// Il certificato di questo computer per i telefoni, creato la prima volta
/// in `~/.brainiac/device_link/`. Null se non si può (openssl assente): la
/// porta allora resta chiusa, mai aperta in chiaro.
final linkIdentityProvider = FutureProvider<LinkIdentity?>((ref) async {
  final home = userHomeDir();
  if (home == null || home.isEmpty) return null;
  return loadOrCreateLinkIdentity(dir: '$home/.brainiac/device_link');
});

/// Il motore adesso, dalla misura di inferenza: la chiamata in corso, o l'ultima
/// finita per la velocità e il modello.
PhoneEngineInput _engineNow(Ref ref) {
  final snap = ref.read(inferenceActivityProvider).value;
  // Modello e velocità vengono dalla STESSA chiamata: mai il modello di una e
  // la velocità di un'altra. Una chiamata senza byte da un minuto non è «in
  // elaborazione»: è appesa.
  final current = snap.current;
  final busy =
      current != null &&
      (current.silentFor ?? Duration.zero) < const Duration(seconds: 60);
  final call = current ?? snap.lastCompleted;
  final rate = current != null
      ? current.tokensPerSecond
      : snap.lastCompleted?.finalTokensPerSecond;
  return PhoneEngineInput(
    busy: busy,
    model: call == null
        ? null
        : ref.read(modelNamerProvider)(call.backendUrl, call.model),
    // Un tasso non finito (o negativo) non esce: il telefono non lo disegna.
    tokensPerSecond: rate != null && rate.isFinite && rate >= 0 ? rate : null,
  );
}

/// Un elenco di progetti riletto al più ogni [ttl]: lo stato della Home lo chiede
/// ogni dieci secondi, e la scansione del workspace non va rifatta a ogni colpo.
Future<List<WorkspaceProject>> Function() memoRecentProjects(
  Future<List<WorkspaceProject>> Function() scan, {
  Duration ttl = const Duration(seconds: 60),
}) {
  DateTime? at;
  List<WorkspaceProject>? last;
  return () async {
    final now = DateTime.now();
    if (last != null && at != null && now.difference(at!) < ttl) return last!;
    last = await scan();
    at = now;
    return last!;
  };
}

/// Quello che il telefono legge del PC. I progetti si rileggono a ogni
/// richiesta (un elenco in cache rifiuterebbe come `badProject` il
/// progetto appena creato) e le chat stanno dove le tiene il PC.
final phoneSessionApiProvider = Provider<PhoneSessionApi>(
  (ref) => PhoneSessionApi(
    projects: () => ref.read(workspaceScannerProvider).scan(),
    recentProjects: memoRecentProjects(
      () => ref.read(workspaceScannerProvider).scan(),
    ),
    chatsDir: () => ref.read(chatSessionsDirProvider)(),
    machine: (part) => ref.read(machineSnapshotCollectorProvider).collect(part),
    automations: () async {
      final gate = ref.read(automationGateProvider);
      final now = DateTime.now();
      return [
        for (final a
            in ref.read(automationControllerProvider).activeAutomations)
          phoneAutomationRow(a, gate: gate, now: now),
      ];
    },
    automationCreate: (draft, by) async {
      final now = DateTime.now();
      final refusal = phoneCreateRefusal(
        ref.read(automationControllerProvider).activeAutomations,
        draft,
      );
      if (refusal != null) throw PhoneApiError('refused', refusal);
      final id = newPhoneAutomationId(now, Random.secure());
      final saved = await ref
          .read(automationControllerProvider.notifier)
          .createAutomation(
            phoneCreatedAutomation(draft, by: by, now: now, id: id),
          );
      return saved ? id : null;
    },
    automationPause: (id) async {
      final current = ref
          .read(automationControllerProvider)
          .activeAutomations
          .where((a) => a.id == id)
          .firstOrNull;
      if (current == null) return PhonePauseOutcome.missing;
      if (!current.isActive) return PhonePauseOutcome.paused;
      final ok = await ref
          .read(automationControllerProvider.notifier)
          .toggleAutomation(id);
      return ok ? PhonePauseOutcome.paused : PhonePauseOutcome.failed;
    },
    automationRun: (id) async {
      final current = ref
          .read(automationControllerProvider)
          .activeAutomations
          .where((a) => a.id == id)
          .firstOrNull;
      if (current == null) return PhoneRunOutcome.missing;
      // In pausa non parte: «Esegui ora» anticipa un'attività accesa, non
      // la accende (quello resta del PC).
      if (!current.isActive) return PhoneRunOutcome.paused;
      final start = await ref
          .read(automationControllerProvider.notifier)
          .executeAutomation(id);
      return switch (start) {
        RunStart.started => PhoneRunOutcome.started,
        RunStart.alreadyRunning => PhoneRunOutcome.alreadyRunning,
        RunStart.unconfirmed => PhoneRunOutcome.unconfirmed,
        RunStart.failed => PhoneRunOutcome.failed,
      };
    },
    brand: PhoneBrand(
      onSaved: (project) {
        // Solo se qualcuno la mostra: il provider si rilegge da sé quando
        // nasce.
        if (ref.exists(projectIdentityProvider(project))) {
          ref.read(projectIdentityProvider(project).notifier).reload();
        }
      },
    ),
    machineFigures: (part) => buildMachineFigures(
      part,
      ref.read(systemMetricsProvider),
      ref.read(machineHistoryProvider),
    ),
    status: (chatErrors) async {
      final metrics = ref.read(systemMetricsProvider);
      final engines = ref.read(backendStatusProvider).valueOrNull;
      // Una lettura non ancora fatta arriva a zero: senza memoria totale
      // non è una misura, e il telefono disegna «—», non «0%».
      final read = metrics.totalMemoryMB > 0;
      return PhoneStatusInput(
        coreBusy:
            ref.read(chatTaskRunningProvider) ||
            ref.read(aiChatControllerProvider).isLoading,
        coreProject: ref.read(activeProjectProvider),
        tasks: ref.read(backgroundAgentQueueProvider).tasks,
        enginePrimary: engines?.primary,
        engineFallback: engines?.fallback,
        cpuPercent: read ? metrics.cpuUsage : null,
        memoryPercent: read ? metrics.memoryUsage : null,
        diskPercent: read && metrics.totalDiskGB > 0 ? metrics.diskUsage : null,
        chatErrors: chatErrors,
        engine: _engineNow(ref),
        internet: ref.read(internetStatusProvider),
      );
    },
    // Lo stesso git delle card dei progetti: in coda, in cache per percorso.
    gitFacts: (path) => ref.read(projectGitFactsProvider(path).future),
    // Solo lettura: fornitore, modello, tetto e spesa del mese. Mai la chiave.
    projectEngine: (path) => phoneProjectEngineJson(
      ref.read(projectCloudEngineProvider(path)),
      spentUsd: ref.read(projectMonthSpendProvider(path)),
    ),
    pendingInteractions: () => ref.read(interactionBrokerProvider).pending,
    // Solo la chat che il PC mostra può rispondere adesso: le altre no.
    isRunning: (project, sessionId) {
      if (project != ref.read(activeProjectProvider) ||
          sessionId != ref.read(activeChatSessionIdProvider)) {
        return false;
      }
      return ref.read(chatTaskRunningProvider) ||
          ref.read(aiChatControllerProvider).isLoading;
    },
    answerInteraction: (id, answer) =>
        ref.read(interactionBrokerProvider).answer(id, answer),
  ),
);

/// Quello che il telefono può fare sulla chat del PC.
final phoneChatActionsProvider = Provider<PhoneChatActions>(
  (ref) => PhoneChatActions(
    read: ref.read,
    api: ref.watch(phoneSessionApiProvider),
    deviceOf: (id) {
      for (final d in ref.read(extendedSettingsProvider).linkedDevices) {
        if (d.id == id) return d;
      }
      return null;
    },
  ),
);

/// Il dispositivo collegato con quell'id, come lo legge il PC adesso.
LinkedDevice? _linkedDeviceOf(Ref ref, String deviceId) {
  for (final d in ref.read(extendedSettingsProvider).linkedDevices) {
    if (d.id == deviceId) return d;
  }
  return null;
}

/// Cosa risponde `link.info`: il punto d'incontro acceso, o null.
Future<Map<String, Object?>> linkInfoOf(Ref ref) async {
  final url = ref.read(extendedSettingsProvider).relayUrl.trim();
  if (url.isEmpty) return {'relay': null};
  final credentials = await ref.read(relayCredentialsProvider.future);
  final endpoint = RelayEndpoint.tryParse(url, credentials?.room);
  return {
    'relay': endpoint == null
        ? null
        : {'base': endpoint.base.toString(), 'room': endpoint.room},
  };
}

/// Instrada una richiesta di una sessione dati: azioni sulla chat da una
/// parte, letture dall'altra. Ogni metodo che non c'è qui è `unknownMethod`:
/// il telefono non ha altre porte sul computer.
Future<Map<String, Object?>> routePhoneRequest(
  Ref ref,
  String deviceId,
  String method,
  Map<String, Object?> params, {
  required void Function(String event, Map<String, Object?> data) broadcast,
}) {
  switch (method) {
    case 'link.info':
      // Le strade di questo computer, per un telefono già collegato: chi si
      // è collegato prima del punto d'incontro lo impara qui, in casa, senza
      // un QR nuovo. La sessione è già autenticata (token e impronta).
      return linkInfoOf(ref);
    case 'p2p.offer':
      // La strada diretta: l'offerta WebRTC arriva dentro questa sessione,
      // già autenticata dal token e dall'impronta; la risposta torna qui.
      final sdp = params['sdp'];
      if (sdp is! String || sdp.isEmpty) {
        throw const PhoneApiError('badOffer', 'L\'offerta non è valida.');
      }
      return ref
          .read(p2pHostProvider)
          .answer(deviceId, sdp)
          .then<Map<String, Object?>>(
            (answer) => {'sdp': answer},
            onError: (Object e) => throw const PhoneApiError(
              'p2pUnavailable',
              'La strada diretta non è disponibile adesso.',
            ),
          );
    case 'chat.new':
      return ref.read(phoneChatActionsProvider).newChat(params['project']).then(
        (created) {
          // Il progetto della chat nuova può non essere quello che il PC
          // mostra (il ponte ascolta solo quello): gli altri telefoni lo
          // sanno da qui.
          broadcast('chats.changed', {'project': params['project']});
          return created;
        },
      );
    case 'chat.rename':
      final title = params['title'];
      if (title is! String) {
        throw const PhoneApiError('badText', 'Il titolo non è testo.');
      }
      return ref
          .read(phoneChatActionsProvider)
          .rename(params['project'], params['sessionId'], title)
          .then((renamed) {
            broadcast('chats.changed', {'project': params['project']});
            return renamed;
          });
    case 'chat.stop':
      return ref
          .read(phoneChatActionsProvider)
          .stop(params['project'], params['sessionId']);
    case 'chat.send':
      final text = params['text'];
      if (text is! String) {
        throw const PhoneApiError('badText', 'Il messaggio non è testo.');
      }
      return ref
          .read(phoneChatActionsProvider)
          .send(
            deviceId,
            params['project'],
            params['sessionId'],
            text,
            // Da «Segui il PC»: solo nella chat che il PC mostra, senza
            // spostarlo. Facoltativo: un telefono di prima non lo manda.
            follow: params['follow'] == true,
          );
    case 'status.get':
      // Il prompt dei compiti in coda esce solo a un telefono con il permesso.
      final statusCanRun = _linkedDeviceOf(ref, deviceId)?.canRunAgent == true;
      return ref
          .read(phoneSessionApiProvider)
          .handle(method, params)
          .then((r) => phoneStatusForDevice(r, canRunAgent: statusCanRun));
    case 'interactions.list':
      // Anche chi non può rispondere vede le richieste: lo dice il PC, così
      // la card si legge soltanto invece di scoprirlo all'invio.
      final canAnswer = _linkedDeviceOf(ref, deviceId)?.canRunAgent == true;
      return ref
          .read(phoneSessionApiProvider)
          .handle(method, params)
          .then((r) => {...r, 'canAnswer': canAnswer});
    case 'interaction.answer':
      // Rispondere a una domanda fa andare avanti l'agente: come il permesso
      // di farlo lavorare, anche una risposta dal telefono lo richiede.
      if (_linkedDeviceOf(ref, deviceId)?.canRunAgent != true) {
        throw const PhoneApiError(
          'refused',
          'Da questo telefono l\'agente non può andare avanti: il permesso è '
              'spento nel pannello del computer.',
        );
      }
      return ref.read(phoneSessionApiProvider).handle(method, params);
    case 'browser.view':
    case 'browser.input':
      // La pagina che l'agente ha passato alla persona: vederla e toccarla
      // chiede lo stesso permesso di rispondere alla sua card.
      if (_linkedDeviceOf(ref, deviceId)?.canRunAgent != true) {
        throw const PhoneApiError(
          'refused',
          'Da questo telefono non si può prendere il browser: il permesso è '
              'spento nel pannello del computer.',
        );
      }
      return PhoneBrowserApi(
        ref.read(browserHandoffsProvider),
      ).handle(method, params);
    case 'automations.list':
      // Come canAnswer: il telefono sa prima di scrivere se da lì si crea
      // un'attività, con la stessa regola di automations.create, invece di
      // scoprirlo all'invio.
      final listedBy = _linkedDeviceOf(ref, deviceId);
      final canCreate = phoneMayCreateAutomations(listedBy);
      final canPause = phoneMayPauseAutomations(listedBy);
      final canRun = phoneMayRunAutomations(listedBy);
      return ref
          .read(phoneSessionApiProvider)
          .handle(method, params)
          .then(
            (r) => {
              ...r,
              'canCreate': canCreate,
              'canPause': canPause,
              'canRun': canRun,
            },
          );
    case 'project.overview':
      // «Affida un compito» sa prima se l'agente lavorerà davvero o
      // conversa soltanto: la stessa regola dell'invio in chat.
      final hubCanRun = _linkedDeviceOf(ref, deviceId)?.canRunAgent == true;
      return ref
          .read(phoneSessionApiProvider)
          .handle(method, params)
          .then((r) => {...r, 'canRunAgent': hubCanRun});
    case 'project.brand':
      final canEdit = phoneMayEditBrand(_linkedDeviceOf(ref, deviceId));
      return ref
          .read(phoneSessionApiProvider)
          .handle(method, params)
          .then((r) => {...r, 'canEdit': canEdit});
    case 'project.brand.set':
      return ref
          .read(phoneSessionApiProvider)
          .setBrand(params, by: _linkedDeviceOf(ref, deviceId))
          .then((r) => {...r, 'canEdit': true});
    case 'automations.pause':
      return ref
          .read(phoneSessionApiProvider)
          .pauseAutomation(params, by: _linkedDeviceOf(ref, deviceId));
    case 'automations.run':
      // Far partire un'attività fa lavorare l'agente: lo stesso permesso di
      // crearla, e solo se il PC l'ha già accesa.
      return ref
          .read(phoneSessionApiProvider)
          .runAutomation(params, by: _linkedDeviceOf(ref, deviceId));
    case 'automations.create':
      // Un'attività accesa fa lavorare l'agente da sola: crearla chiede lo
      // stesso permesso, e l'attività ricorda da quale telefono viene.
      return ref
          .read(phoneSessionApiProvider)
          .createAutomation(params, by: _linkedDeviceOf(ref, deviceId));
    case 'target.get':
      return Future.value({'target': ref.read(deviceTargetProvider).toJson()});
    case 'target.set':
      // Un telefono sceglie sé stesso o il PC: mai un altro telefono.
      final wanted = params['target'];
      if (wanted != 'pc' && wanted != deviceId) {
        throw const PhoneApiError(
          'badTarget',
          'Da questo telefono si sceglie il computer o il telefono stesso.',
        );
      }
      return ref
          .read(deviceTargetProvider.notifier)
          .select(DeviceTarget.fromJson(wanted))
          .then((_) => {'target': ref.read(deviceTargetProvider).toJson()});
    case 'focus.get':
      return Future.value(ref.read(phoneChatActionsProvider).focus());
    case 'threads.list':
    case 'threads.get':
    case 'threads.message':
    case 'threads.resolve':
      return _phoneThreads(ref, deviceId, method, params);
    case 'models.get':
    case 'models.download':
    case 'models.cancelDownload':
    case 'models.load':
    case 'models.unload':
    case 'models.delete':
    case 'models.use':
    case 'engine.start':
    case 'engine.stop':
    case 'engine.model':
    case 'engine.use':
      // Guardare i modelli lo fa ogni dispositivo collegato; cambiarli
      // cambia chi risponde e cosa sta sul disco: come far lavorare l'agente.
      return ref
          .read(phoneModelsProvider)
          .handle(
            method,
            params,
            canManage: _linkedDeviceOf(ref, deviceId)?.canRunAgent == true,
          );
    case 'agent.access':
    case 'agent.access.ask':
    case 'agent.mode':
      return Future.sync(
        () => ref.read(phoneAgentAccessProvider).handle(method, deviceId),
      );
    case 'project.recipes':
      return Future.value(
        phoneProjectRecipesJson(
          l10n: ref.read(appL10nProvider),
          canRun: _linkedDeviceOf(ref, deviceId)?.canRunAgent == true,
        ),
      );
    case 'project.create':
      return _createProjectFromPhone(ref, deviceId, params);
    case 'project.creation':
      return Future.value(
        ref.read(phoneProjectCreationsProvider).status(params['creation']),
      );
    default:
      return ref.read(phoneSessionApiProvider).handle(method, params);
  }
}

/// I thread di un progetto dal telefono. Leggere li legge ogni telefono
/// collegato; scrivere a un thread o deciderne la fine fa lavorare (o
/// fermare) l'agente, e chiede lo stesso permesso di `chat.send` in Agente.
Future<Map<String, Object?>> _phoneThreads(
  Ref ref,
  String deviceId,
  String method,
  Map<String, Object?> params,
) async {
  final project = await ref
      .read(phoneSessionApiProvider)
      .knownProject(params['project']);
  if (project == null) {
    throw const PhoneApiError(
      'badProject',
      'Questo non è un progetto del computer.',
    );
  }
  final canRun = _linkedDeviceOf(ref, deviceId)?.canRunAgent == true;
  final threads = ref.read(phoneThreadsProvider);
  if (method == 'threads.list') {
    return {...await threads.list(project), 'canRunAgent': canRun};
  }
  if (method == 'threads.get') {
    return {
      ...await threads.get(project, params['thread']),
      'canRunAgent': canRun,
    };
  }
  if (!canRun) {
    throw const PhoneApiError(
      'refused',
      'Da questo telefono i thread si leggono soltanto: «Può far lavorare '
          'l\'agente» è spento nel pannello del computer.',
    );
  }
  final result = method == 'threads.message'
      ? await threads.message(project, params['thread'], params['text'])
      : await threads.resolve(project, params['thread'], params['accepted']);
  return {...result, 'canRunAgent': canRun};
}

/// Come il computer chiede alla persona se un telefono può far lavorare
/// l'agente: un dialogo, e un avviso di sistema per la finestra nascosta.
/// Sostituibile nei test.
final askAgentAccessProvider = Provider<AskAgentAccess>(
  (ref) => (device) {
    if (ref.read(extendedSettingsProvider).notificationsEnabled) {
      final t = ref.read(appL10nProvider);
      unawaited(
        ref
            .read(systemNotifierProvider)
            .show(title: t.ldvPhoneAsksQ(device.name), body: t.ldvPhoneAsksBody)
            .catchError((Object _) {}),
      );
    }
    return askAllowAgent(device.name, timeout: kAgentAccessAskTimeout);
  },
);

/// Il permesso chiesto dal telefono: `agent.access`, `agent.access.ask`,
/// `agent.mode`. Dei cambi avvisa [phoneEventBridgeProvider].
final phoneAgentAccessProvider = Provider<PhoneAgentAccess>(
  (ref) => PhoneAgentAccess(
    device: (id) => _linkedDeviceOf(ref, id),
    ask: (device) => ref.read(askAgentAccessProvider)(device),
    allow: (id) => ref.read(deviceLinkActionsProvider).setCanRunAgent(id, true),
    mode: () => ref.read(agentModeProvider),
    setAgentMode: () =>
        ref.read(agentModeProvider.notifier).state = AgentMode.agent,
    changed: () => _tellAgentAccess(ref),
    clock: ref.read(linkClockProvider),
  ),
);

/// Il permesso o la modalità possono essere cambiati: i telefoni rileggono
/// `agent.access`. L'evento non dice di chi: ognuno chiede del suo.
void _tellAgentAccess(Ref ref) {
  final server = ref.read(deviceLinkServerProvider);
  if (server.sessionCount > 0) {
    server.broadcast('agent.access', <String, Object?>{});
  }
}

/// Chi risponde ai thread del telefono. Sostituibile nei test.
final phoneThreadsProvider = Provider<PhoneThreads>(
  (ref) => PhoneThreads(
    controller: ref.read(projectThreadsProvider.notifier),
    tasks: () => ref.read(threadQueueTasksProvider),
    cancel: (id) => ref.read(threadCancelTaskProvider)(id),
  ),
);

/// `project.create`: un progetto nella prima cartella dei progetti, con la
/// stessa creazione del wizard e della chat. Con `outcome` risponde subito e
/// si segue con `project.creation`; un telefono di prima aspetta la fine.
Future<Map<String, Object?>> _createProjectFromPhone(
  Ref ref,
  String deviceId,
  Map<String, Object?> params,
) async {
  final ask = readPhoneProjectCreate(
    params,
    l10n: ref.read(appL10nProvider),
    canRun: _linkedDeviceOf(ref, deviceId)?.canRunAgent == true,
  );
  final creations = ref.read(phoneProjectCreationsProvider);
  return params['outcome'] == null
      ? creations.createAndWait(ask)
      : creations.begin(ask);
}

/// Dove aspettano i file in arrivo dai telefoni prima di passare nel
/// progetto: `~/.brainiac/uploads`, che dentro un `run` è in sola lettura.
final phoneInboxProvider = Provider<PhoneInbox>((ref) {
  final probe = ref.read(machineProbeProvider);
  return PhoneInbox(
    partsDir: p.join(
      userHomeDir() ?? Directory.systemTemp.path,
      '.brainiac',
      'uploads',
    ),
    freeBytes: probe.diskFreeBytes,
    verdict: diskVerdict,
  );
});

/// Apre il posto di un file mandato dal telefono: il progetto dev'essere
/// uno del computer, come per ogni richiesta del telefono.
Future<LinkUploadSink> openPhoneUpload(
  Ref ref,
  String deviceId,
  String project,
  String name,
  int size,
) async {
  final path = await ref.read(phoneSessionApiProvider).knownProject(project);
  if (path == null) {
    throw const PhoneApiError(
      'badProject',
      'Questo non è un progetto del computer.',
    );
  }
  return ref
      .read(phoneInboxProvider)
      .open(deviceId: deviceId, projectPath: path, name: name, size: size);
}

/// Gli indirizzi su cui ascoltare, uguali se dicono gli stessi indirizzi
/// nello stesso ordine.
class _BindAddresses {
  _BindAddresses(this.list);

  final List<InternetAddress> list;
  late final String _key = [for (final a in list) a.address].join(',');

  @override
  bool operator ==(Object other) =>
      other is _BindAddresses && other._key == _key;

  @override
  int get hashCode => _key.hashCode;
}

/// Il server dei telefoni. Ricostruito quando cambiano gli indirizzi della
/// macchina (tailnet accesa, Wi-Fi cambiata): il vecchio chiude, il nuovo
/// riapre se c'è ancora un consenso.
final deviceLinkServerProvider = Provider<DeviceLinkServer>((ref) {
  final clock = ref.watch(linkClockProvider);
  late final DeviceLinkServer server;
  server = DeviceLinkServer(
    loadSecurity: () async =>
        (await ref.read(linkIdentityProvider.future))?.context(),
    // Per valore, non per lista: un refresh degli indirizzi (Riverpod avvisa
    // anche quando cambia solo isLoading, e ogni volta arriva una lista
    // nuova) ricostruiva il server, cioè richiudeva e ribindava la 9465.
    bindAddresses: ref
        .watch(audioBindAddressesProvider.select(_BindAddresses.new))
        .list,
    devices: () => ref.read(extendedSettingsProvider).linkedDevices,
    invite: () => ref.read(pairingInviteProvider.notifier).usable,
    onPaired: (device) async {
      final invites = ref.read(pairingInviteProvider.notifier);
      // Speso subito, ritirato dopo il salvataggio: ritirarlo ora (stato
      // null, nessun dispositivo ancora salvato) chiuderebbe la porta col
      // telefono a metà appaiamento.
      final spent = invites.usable?.code;
      if (spent != null) invites.markSpent(spent);
      final settings = ref.read(extendedSettingsProvider);
      final others = [
        for (final d in settings.linkedDevices)
          if (d.id != device.id) d,
      ];
      await ref
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            settings.copyWith(
              linkedDevices: [...others, device],
              // Il primo telefono collegato diventa la sorgente
              // dell'orecchio: inquadrare il QR È l'intenzione di parlargli
              // da lì. Dal secondo in poi la scelta già fatta resta. Un
              // collegamento di prima non conta: non si collega più.
              micSource: others.linkable.isEmpty ? MicSource.phone : null,
            ),
          );
      invites.cancel();
    },
    onSeen: (id, at) {
      final settings = ref.read(extendedSettingsProvider);
      unawaited(
        ref
            .read(extendedSettingsProvider.notifier)
            .setSettings(
              settings.copyWith(
                linkedDevices: [
                  for (final d in settings.linkedDevices)
                    d.id == id ? d.copyWith(lastSeenAt: at) : d,
                ],
              ),
            ),
      );
    },
    onRequest: (deviceId, method, params) => routePhoneRequest(
      ref,
      deviceId,
      method,
      params,
      broadcast: (event, data) => server.broadcast(event, data),
    ),
    onUpload: (deviceId, project, name, size) =>
        openPhoneUpload(ref, deviceId, project, name, size),
    clock: clock,
    port: ref.watch(deviceLinkPortProvider),
  );
  ref.onDispose(server.dispose);
  return server;
});

/// Tiene la porta aperta se e solo se c'è un consenso: un invito sullo
/// schermo o almeno un dispositivo che può collegarsi (una riga legacy no).
/// Zittisce subito un dispositivo scollegato mentre parla.
final deviceLinkPortSyncProvider = Provider<void>((ref) {
  final server = ref.watch(deviceLinkServerProvider);
  final invite = ref.watch(pairingInviteProvider);
  // Solo chi può collegarsi: un legacy non tiene aperta la porta, e un id
  // che non è qui, se parlasse o avesse una sessione, verrebbe zittito come
  // uno scollegato.
  final ids = ref.watch(
    extendedSettingsProvider.select(
      (s) => [for (final d in s.linkedDevices.linkable) d.id].join(','),
    ),
  );
  final linked = ids.isEmpty ? const <String>[] : ids.split(',');

  final talking = server.streamingDeviceId;
  if (talking != null && !linked.contains(talking)) {
    unawaited(server.dropDevice(talking));
  }
  // Le sessioni dati di un dispositivo che non c'è più (tolto per una via
  // che non è `unlink`) finiscono subito: nessun evento dopo lo
  // scollegamento.
  for (final id in server.sessionDeviceIds) {
    if (!linked.contains(id)) unawaited(server.dropDevice(id));
  }
  // Senza certificato open() non apre: un ripiego in chiaro rimetterebbe
  // il token sulla Wi-Fi di casa.
  if (invite != null || linked.isNotEmpty) {
    unawaited(server.open());
  } else {
    unawaited(server.close());
  }
});

/// Gli indirizzi su cui la porta dei telefoni non si è aperta, col motivo.
/// Prima un bind perso restava muto: il telefono da quella rete diceva
/// «BrainiacPlus è chiuso» con l'app aperta, e sul computer niente lo
/// spiegava.
final linkUnboundAddressesProvider = StreamProvider<Map<String, String>>((
  ref,
) async* {
  final server = ref.watch(deviceLinkServerProvider);
  yield server.unboundAddresses;
  await for (final _ in server.portChanges) {
    yield server.unboundAddresses;
  }
});

/// L'id del dispositivo che sta trasmettendo adesso, o null.
final streamingDeviceProvider = StreamProvider<String?>((ref) async* {
  final server = ref.watch(deviceLinkServerProvider);
  yield server.streamingDeviceId;
  await for (final _ in server.clientChanges) {
    yield server.streamingDeviceId;
  }
});

/// Ogni dispositivo appena appaiato, quando succede.
final lastPairedDeviceProvider = StreamProvider<LinkedDevice>(
  (ref) => ref.watch(deviceLinkServerProvider).paired,
);

/// Le azioni sui dispositivi, in un posto solo: pannello, foglio e wizard
/// fanno le stesse cose allo stesso modo.
class DeviceLinkActions {
  DeviceLinkActions(this._ref);

  final Ref _ref;

  /// Scollega un dispositivo. L'ultimo che si collega e se ne va riporta
  /// l'orecchio al microfono locale: «telefono» scelto senza telefoni, o coi
  /// soli collegamenti di prima, sarebbe un orecchio acceso e sordo.
  Future<void> unlink(String id) async {
    final settings = _ref.read(extendedSettingsProvider);
    final rest = [
      for (final d in settings.linkedDevices)
        if (d.id != id) d,
    ];
    await _ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(
            linkedDevices: rest,
            micSource: rest.linkable.isEmpty ? MicSource.local : null,
          ),
        );
    await _ref.read(deviceLinkServerProvider).dropDevice(id);
  }

  /// Il permesso di far lavorare l'agente dal telefono, per dispositivo.
  /// Vale dal messaggio successivo: chi invia lo rilegge a ogni invio.
  Future<void> setCanRunAgent(String id, bool value) async {
    final settings = _ref.read(extendedSettingsProvider);
    await _ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(
            linkedDevices: [
              for (final d in settings.linkedDevices)
                d.id == id ? d.copyWith(canRunAgent: value) : d,
            ],
          ),
        );
  }

  /// «Ascolta dal telefono»: sorgente telefono e orecchio acceso, insieme.
  /// Mai fatto da solo: lo chiede un pulsante che dice cosa fa.
  Future<void> listenFromPhone() async {
    final settings = _ref.read(extendedSettingsProvider);
    if (settings.micSource != MicSource.phone) {
      await _ref
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(micSource: MicSource.phone));
    }
    setAmbientEar(_ref.read, on: true);
  }
}

final deviceLinkActionsProvider = Provider<DeviceLinkActions>(
  DeviceLinkActions.new,
);

/// Vero quando l'orecchio ascolta davvero dai telefoni: acceso, sorgente
/// telefono, almeno un dispositivo che si collega (un legacy no). Il foglio
/// lo usa per avvisare prima che il telefono si senta dire `notListening`.
final listeningFromPhonesProvider = Provider<bool>((ref) {
  final settings = ref.watch(extendedSettingsProvider);
  return settings.ambientListeningEnabled &&
      shouldUseNetworkMic(settings.micSource, settings.linkedDevices);
});

/// Quale chat il PC ha già detto a ogni telefono: fuori dal ponte, perché
/// il ponte si rifà col server (indirizzi cambiati) e un telefono che torna
/// sulla chat che mostra già non deve rileggerla.
final phoneFocusMemoryProvider = Provider<PhoneFocusMemory>(
  (ref) => PhoneFocusMemory(),
);

/// Quello che succede nella chat del PC, spinto ai telefoni con una
/// sessione aperta. Tenuto vivo da [ambientListeningSyncProvider], come la
/// porta. Senza sessioni ricorda solo l'ultimo stato: nessun lavoro per un
/// telefono che non c'è, e quello che si collega lo riceve all'arrivo.
final phoneEventBridgeProvider = Provider<void>((ref) {
  final server = ref.watch(deviceLinkServerProvider);
  final bridge = PhoneEventBridge(
    broadcast: server.broadcast,
    hasSessions: () => server.sessionCount > 0,
    clock: ref.read(linkClockProvider),
    focusMemory: ref.watch(phoneFocusMemoryProvider),
  );
  ref.onDispose(bridge.dispose);

  // Una domanda che nasce o si chiude: i telefoni con una sessione aperta
  // rileggono le card, senza aspettare di riaprire la chat.
  final questions = ref.read(interactionBrokerProvider).changes.listen((_) {
    if (server.sessionCount > 0) {
      server.broadcast('interaction.changed', <String, Object?>{});
    }
  });
  ref.onDispose(questions.cancel);

  // Il permesso acceso o spento dal pannello, e la modalità della chat.
  ref.listen(
    extendedSettingsProvider.select(
      (s) => [
        for (final d in s.linkedDevices)
          if (d.canRunAgent) d.id,
      ].join(','),
    ),
    (_, _) => _tellAgentAccess(ref),
  );
  ref.listen(agentModeProvider, (_, _) => _tellAgentAccess(ref));

  // Un thread che cambia (aperto, un giro finito, accettato): i telefoni
  // rileggono la sezione «Thread» del progetto che hanno davanti.
  ref.listen(projectThreadsProvider, (_, _) {
    if (server.sessionCount > 0) {
      server.broadcast('thread.changed', <String, Object?>{});
    }
  });

  // Un telefono che torna non ha sentito niente mentre era via: riceve, lui
  // solo, quale chat mostra il PC e se il Core lavora.
  final arrivals = server.sessionOpened.listen(
    (session) => bridge.onSessionOpened(session.deviceId, session.send),
  );
  ref.onDispose(arrivals.cancel);

  String? project() => ref.read(activeProjectProvider);

  void chatState(AiChatState state) =>
      bridge.onChatState(messages: state.messages, loading: state.isLoading);

  // Progetto e sessione cambiano in due notifiche: la chat mostrata si
  // legge una volta, dopo che si sono assestate, o a metà salta fuori una
  // chat che non esiste (il progetto nuovo con la sessione di prima).
  var focusPending = false;
  void focusMaybeChanged() {
    if (focusPending) return;
    focusPending = true;
    scheduleMicrotask(() {
      focusPending = false;
      bridge.onFocus(
        project: project(),
        sessionId: ref.read(activeChatSessionIdProvider),
      );
    });
  }

  // Letto subito: la base è la chat com'è adesso, non la sua storia.
  bridge.onFocus(
    project: project(),
    sessionId: ref.read(activeChatSessionIdProvider),
  );
  chatState(ref.read(aiChatControllerProvider));
  ref.listen(aiChatControllerProvider, (_, next) => chatState(next));
  ref.listen(activeProjectProvider, (_, _) => focusMaybeChanged());
  ref.listen(activeChatSessionIdProvider, (_, _) => focusMaybeChanged());
  // Anche subito: un compito partito prima del ponte (ricostruito col server)
  // è in corso, e il telefono che si collega deve saperlo.
  ref.listen(chatTaskRunningProvider, (_, running) {
    bridge.onTaskRunning(running);
  }, fireImmediately: true);
  ref.listen(deviceTargetProvider, (_, target) {
    bridge.onTargetChanged(target.toJson());
  });
  // Internet del computer: il telefono in casa resta collegato anche quando
  // la linea cade, e il suo pallino cambia subito.
  ref.listen(internetStatusProvider, (_, status) {
    if (server.sessionCount > 0) {
      server.broadcast('internet.changed', <String, Object?>{
        'internet': phoneInternetJson(status),
      });
    }
  });

  // Le chat della chat libera e del progetto mostrato; il cambio di
  // progetto riaggancia il secondo. Le chat nuove create dal telefono in
  // altri progetti le annuncia l'instradamento.
  ref.listen(chatSessionsProvider(null), (_, _) {
    bridge.onSessionsChanged(null);
  });
  ProviderSubscription<Object?>? scoped;
  void listenScoped() {
    scoped?.close();
    final scope = project();
    if (scope == null) {
      scoped = null;
      return;
    }
    scoped = ref.listen(chatSessionsProvider(scope), (_, _) {
      bridge.onSessionsChanged(scope);
    });
  }

  listenScoped();
  ref.listen(activeProjectProvider, (_, _) => listenScoped());
  ref.onDispose(() => scoped?.close());
});

/// I dispositivi che hanno una sessione dati aperta adesso: quelli che il
/// selettore dice «online» e su cui l'agente può lavorare.
final onlinePhonesProvider = StreamProvider<Set<String>>((ref) async* {
  final server = ref.watch(deviceLinkServerProvider);
  yield server.sessionDeviceIds;
  await for (final _ in server.sessionChanges) {
    yield server.sessionDeviceIds;
  }
});

/// I telefoni scegliibili come bersaglio: collegati col protocollo v2. Il
/// collegamento di prima non apre sessioni dati, quindi non può lavorare.
final targetDevicesProvider = Provider<List<LinkedDevice>>(
  (ref) => [
    for (final d in ref.watch(
      extendedSettingsProvider.select((s) => s.linkedDevices),
    ))
      if (!d.legacy) d,
  ],
);

/// Il telefono su cui l'agente lavora **adesso**, o null: letto a ogni
/// chiamata dello strumento `phone`, perché la persona cambia il selettore
/// a metà run senza ricostruire niente. Null se il bersaglio è il PC o il
/// dispositivo non è più collegato.
final agentPhoneTargetProvider = Provider<PhoneTarget? Function()>(
  (ref) => () {
    final target = ref.read(deviceTargetProvider);
    final id = target.deviceId;
    if (id == null) return null;
    LinkedDevice? device;
    for (final d in ref.read(extendedSettingsProvider).linkedDevices) {
      if (d.id == id && !d.legacy) device = d;
    }
    if (device == null) return null;
    return PhoneTarget(
      name: device.name,
      call: (method, params) =>
          ref.read(deviceLinkServerProvider).request(id, method, params),
    );
  },
);
