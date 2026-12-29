import '../../../core/browser/browser_backend.dart';
import '../../../core/gateway/gateway_client.dart';
import '../../../core/model_params/model_profile.dart';
import '../../../core/services/device_link/linked_device.dart';
import '../../../core/services/comfyui_client.dart';
import '../../../core/services/device_pairing.dart';
import '../../../core/services/ds4_model.dart';
import '../../../core/services/local_ai_presets.dart';
import 'autonomy_level.dart';
import '../../../core/services/voice_input_service.dart';
import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../automation/models/automation_enums.dart';

/// Il punto d'incontro predefinito: il Worker del relay di BrainiacPlus,
/// pubblicato il 2026-12-09 sull'account Cloudflare della persona.
/// Una stringa vuota nelle impostazioni lo spegne.
const kDefaultRelayUrl = 'https://brainiac-relay.brainiac-relay.workers.dev';

/// Extended settings model with multi-service support

class ExtendedAppSettings {
  // AI Services

  /// The address of the «Personalizzato» engine — NOT Ollama's, which is
  /// fixed at [LocalAiPresets.ollamaBaseUrl]. The name predates the presets;
  /// the key stays so old settings files keep loading. Only the custom
  /// preset reads it.
  final String? ollamaEndpoint;

  /// The model chosen under Ollama, and the Ollama reserve's model while
  /// [aiFallbackModel] is unset.
  final String? ollamaModelName;

  /// The model «Personalizzato» asks its server for, a name from its
  /// `/v1/models`. Its own since 2026-11-21: before, Personalizzato and
  /// Ollama shared [ollamaModelName], and choosing one moved the other (and,
  /// without [aiFallbackModel], the Ollama reserve).
  final String? customModelName;

  /// The reserve engine the user chose ('ollama' | 'ds4' | 'llamacpp'), or
  /// null for the preset's default pairing ([LocalAiPresets.fallbackFor]).
  final String? aiFallbackBackend;

  /// The model an Ollama reserve asks for, picked from what Ollama lists.
  /// Null = [ollamaModelName], the behavior before the choice existed.
  final String? aiFallbackModel;

  /// Where the agent's `search` tool finds the user's SearXNG. Only plain
  /// http on the loopback is ever asked (the search service enforces it);
  /// empty, or any other address, skips SearXNG and starts at DuckDuckGo.
  final String researchSearxngEndpoint;

  /// The container of `~/ai/compose/search.yml`; a literal here so the model
  /// does not import the search service.
  static const defaultSearxng = 'http://127.0.0.1:8888';

  /// NotebookLM notebooks used as shared libraries («biblioteche»): asked by
  /// every research of a project linked to NotebookLM, whichever the project.
  /// Ids as NotebookLM gives them, without the `notebooks/` before.
  final List<String> researchSharedNotebooks;

  /// Il lettore delle immagini in Ollama, per i messaggi CON immagini (es.
  /// qwen3-vl:4b). Chi le legge davvero lo dice una regola sola,
  /// `imageRouteFor` (`core/model_catalog/image_route.dart`): se il modello
  /// di chat dichiara di leggerle, le legge lui (con
  /// [visionUseChatEngine] acceso, o senza lettore); altrimenti questo
  /// lettore. Vuoto = nessun lettore in Ollama: con un modello di chat che
  /// legge solo testo le immagini non partono, e la chat lo dice (una NOTA
  /// al modello e «Immagine non letta» sotto il messaggio) invece di
  /// fingere di vederle.
  final String ollamaVisionModel;

  /// Quando il modello di chat dichiara di leggere le immagini, le legge
  /// lui (acceso, il default): nessun secondo modello nella GPU. Spento, le
  /// immagini vanno a [ollamaVisionModel] in Ollama. Con un modello di chat
  /// che legge solo testo non conta: legge il lettore, o nessuno.
  final bool visionUseChatEngine;

  /// Il motore dei modelli di immagine: [imageBackendNone] o
  /// [imageBackendComfyui]. Di default nessuno: finché non lo scegli, la app
  /// non interroga ComfyUI.
  final String imageBackend;

  /// L'indirizzo di ComfyUI. La app interroga solo il loopback: lo controlla
  /// [ComfyUiClient.refusalFor] prima di ogni richiesta. ComfyUI stesso può
  /// esporre la porta su tutte le interfacce (vedi `comfy.yml`).
  final String imageEndpoint;

  /// Il checkpoint scelto per ComfyUI, con il nome che ComfyUI gli dà
  /// (es. `sdxl/juggernaut.safetensors`). Vuoto = nessuno.
  final String imageModel;

  /// Valori di [imageBackend]: nessun motore, o ComfyUI.
  static const imageBackendNone = 'none';
  static const imageBackendComfyui = 'comfyui';

  /// Local AI backend preset id: 'ollama' | 'ds4' | 'llamacpp' | 'custom'.
  /// Resolution logic lives in `lib/core/services/local_ai_presets.dart`.
  final String? aiBackendPreset;

  /// Cartelle aggiuntive in cui cercare progetti, oltre alle due di default
  /// (agent_workspace e ~/sviluppo). Vuota = solo i default.
  final List<String> projectRoots;

  /// Whether the LLM client may silently fail over to the preset's secondary
  /// backend on connection failure. Default true = historical behavior.
  final bool aiFailoverEnabled;

  /// Whether the in-app Prometheus exporter serves agent-run metrics on
  /// :9464 (loopback only). Default true: it is read-only
  /// numbers, unreachable from the LAN.
  final bool metricsExporterEnabled;

  /// Whether every agent run is exported as an OTLP span to the openlit
  /// collector on 127.0.0.1:4318. Default true: loopback-only, and a down
  /// collector degrades to a silent skipped POST.
  final bool otlpExportEnabled;

  /// Where Rizzo Flow runs when started from the settings: a
  /// [DecisionEngineDevice] name. Stored as text so an unknown value from
  /// another build degrades to «auto» instead of failing the load.
  final String decisionEngineDevice;

  /// The GGUF qwenctl loads for Qwen: a `QwenModel` name, passed to the
  /// script as `QWEN_MODEL`. Text, as [decisionEngineDevice]: an unknown
  /// value reads as `normale`.
  final String qwenModel;

  /// The GGUF DS4 loads, a file in its `gguf/` folder, chosen in the engine
  /// card's menu; empty: `ds4flash.gguf`, as before (2026-11-20).
  final String ds4Model;

  /// Above this P(destructive) the decision engine asks before an agent
  /// command runs. 0.85 was chosen on 22 real commands (see
  /// `kRiskyCommandThreshold`); the settings offer 0.65 and 0.95 around it.
  final double decisionEngineThreshold;

  /// Whether the Core speaks assistant replies aloud (local piper TTS).
  /// Default false: outgoing audio is opt-in, always.
  final bool voiceRepliesEnabled;

  /// Whether Bram's recorded welcome phrases play in the first-run wizard
  /// (`BrandVoicePlayer`). Default true: they are part of the welcome, and
  /// the wizard header and Settings → Voce turn them off.
  final bool brandVoiceEnabled;

  /// Whether Brainiac («lei», `lib/core/widgets/brainiac/`) gives the Core
  /// a face on the dashboard, in the first-run tour and in an empty chat.
  /// Default true; off, the sphere comes back (Settings → Voce).
  final bool brainiacGuideEnabled;

  /// Whether the Core leaves its dashboard tile and floats over the app as
  /// Brainiac (`CoreOverlay`): draggable, flying slowly, its state in her
  /// pose and light. Default true (the person's ask, 2026-12-18); needs
  /// [brainiacGuideEnabled].
  final bool coreOverlayEnabled;

  /// Audio source the microphone button records from (a PipeWire node name),
  /// or null to let the audio server pick. An explicit choice is honoured
  /// even when it is a monitor: the user knows what they asked for.
  final String? voiceInputDeviceId;

  /// Which microphone the assistant listens through.
  ///
  /// Local by default and only ever changed on purpose: pairing a phone must
  /// not silently take the desk microphone away, and switching to the phone
  /// must be a thing you chose rather than a consequence you discover.
  final MicSource micSource;

  /// The phones and tablets allowed to send audio to this desktop, each
  /// with its own token.
  ///
  /// Empty is the default and means the link port stays shut unless an
  /// invite is on screen. A microphone reachable over the network is a
  /// microphone anyone on the network can open, so it does not exist until
  /// someone has scanned a QR. Il vecchio `pairedDevice` si migra qui come
  /// dispositivo legacy (vedi [LinkedDevice.fromLegacy]): resta finché la
  /// persona non lo scollega, ma dal 2026-11-22 non si collega più e non
  /// tiene aperta la porta.
  final List<LinkedDevice> linkedDevices;

  /// I client del gateway (Claude Code, Claude Desktop): solo l'impronta
  /// del token, mai il token. Il gateway li riceve con `clients.set`.
  final List<GatewayClient> gatewayClients;

  /// Il punto d'incontro dei telefoni fuori casa (il Worker di `relay/`),
  /// come base `https://…`. Vuoto = spento: i telefoni passano solo dalla
  /// rete di casa. Spento lo è solo per scelta della persona (`relayOff`
  /// nel file): un vuoto scritto dalle versioni di prima, quando spento era
  /// il predefinito, torna al punto d'incontro nostro. Spec
  /// `2026-12-08-device-relay-cloudflare-design.md`.
  final String relayUrl;

  /// Vero dopo che l'avvio ha revocato un collegamento vecchio di Claude
  /// Code (HTTP col token nel comando, della parte A): la card di
  /// «Client collegati» lo dice finché la persona non preme «Ho capito».
  final bool gatewayLegacyRevoked;

  /// Un collegamento vecchio di Claude Desktop è stato revocato all'avvio:
  /// la card lo dice una volta.
  final bool gatewayDesktopLegacyRevoked;

  /// Freezes the HUD's animations and drops its blurs.
  ///
  /// Measured on this machine with the toggle flipped and the app restarted
  /// either way: 25,3% of one core with the animation, 22,1% without —
  /// about three points, not the twenty-odd I had guessed before measuring.
  /// The remaining twenty-two are something else and I have not attributed
  /// them yet; a debug build is a plausible part of it.
  ///
  /// Worth having anyway: the design database lists animation and blur as
  /// this style's cost drivers and reduced-motion among its accessibility
  /// requirements, and honouring the system setting is not optional.
  final bool powerSaveEnabled;

  /// The Core lives on the screen, outside the window: drawn by the GNOME
  /// extension, or in a window of its own on macOS and Windows, above every
  /// other (spec 2026-12-29-one-core-design). On, and there: the app draws no
  /// other Core.
  final bool coreOnScreen;

  /// The chat of the PC has the `computer` tool: it moves the mouse, types,
  /// reads the windows and runs commands directly on the system, without
  /// the sandbox of `run` and without asking (the person's choice of
  /// 2026-12-14). Off until the person turns it on.
  final bool computerControl;

  /// How much the assistant may do without being asked.
  ///
  /// Replaces the separate always-on-microphone switch: one concept, one
  /// setting. The scattered version made "do nothing on your own" a thing
  /// you had to assemble from three places and hope you had found them all.
  ///
  /// A new install starts at [AutonomyLevel.assisted]: the microphone opens
  /// only after the person picks «Proattivo» (privacy by default, art. 25
  /// GDPR; on Linux nothing else asks before an app opens the microphone).
  final AutonomyLevel autonomyLevel;

  /// Whether the microphone stays open so the assistant can be addressed by
  /// name. Derived, not stored: it is what the level means.
  bool get ambientListeningEnabled => autonomyLevel.allowsAmbientListening;

  /// Language code handed to whisper (`it`, `en`, … or `auto`).
  ///
  /// Defaults to Italian rather than auto-detection: whisper guesses the
  /// language from the first moments of a clip, and on a short spoken
  /// sentence it guesses badly — Italian mistaken for Spanish produces a
  /// Spanish transcript, a Spanish reply, and a Spanish-sounding Core.
  final String voiceInputLanguage;

  /// MCP servers the user configured. Empty = the agent has only its built-in
  /// tools, which is the default and today's behavior.
  ///
  /// Each entry launches a local process with the user's permissions when the
  /// agent starts, so this list is a trust boundary, not just configuration.
  final List<McpServerConfig> mcpServers;

  /// Per-agent `(backend, model)` assignments, keyed by agent persona id.
  /// Empty = every persona uses the app-wide preset above.
  ///
  /// Entries for personas that no longer exist are kept, not pruned: if the
  /// persona comes back, so does the user's choice. Resolution lives in
  /// `LocalAiPresets.resolveForAgent`.
  final Map<String, AgentModelOverride> agentModelOverrides;

  /// Come risponde ogni uso del modello (Chat, Agente, Sfondo e team,
  /// Ricerca, Strumenti rapidi) e la messa a punto di ogni motore. Assente
  /// = [ModelProfiles.defaults], che sono i numeri di sempre; il JSON è
  /// indulgente e conserva le chiavi che questa build non conosce.
  final ModelProfiles modelProfiles;

  /// Il motore del browser dello strumento `browser`: Playwright (il
  /// default di sempre) o Chrome DevTools. Una scelta personale, letta a
  /// ogni apertura del browser. Vedi `core/browser/browser_backend.dart`.
  final String browserBackend;

  /// Solo con Chrome DevTools: se le pagine e il modello possono far girare
  /// JavaScript (`evaluate_script`). Spento di default.
  final bool browserAllowScripts;

  /// Il binario di Chrome scelto a mano per il Chrome di BrainiacPlus; vuoto
  /// = si cerca da soli (vedi `chromeCandidates`).
  final String browserExecutablePath;

  /// Chrome del Chrome di BrainiacPlus senza finestra. Spento di default.
  final bool browserHeadless;

  /// Porta di debug fissa del Chrome di BrainiacPlus; 0 = la sceglie Chrome.
  final int browserDebugPort;

  /// Il profilo del Chrome di BrainiacPlus di default (cartella
  /// `~/.brainiac/browser/<nome>`).
  final String browserProfileName;

  /// Telemetria e statistiche di Chrome spente (acceso di default).
  final bool browserTelemetryOff;

  /// Se BrainiacPlus deve avviarsi da solo al login (solo Linux — vedi
  /// `LinuxDesktopIntegration`). Default vero: chi ha scelto la voce
  /// continua se l'ascolto sopravvive a un riavvio, non solo alla
  /// chiusura della finestra.
  final bool linuxAutostartEnabled;

  /// L'autopilota della modalità Agente: un compito che si ferma (al
  /// limite di passi, per un motore che non risponde, per un «fatto» non
  /// verificato) capisce perché e riparte da solo, entro questi tetti.
  /// Acceso di default: è la richiesta da cui nasce. Spento, si ferma come
  /// prima e aspetta «Continua».
  final bool autopilotEnabled;

  /// Minuti di lavoro per compito, prima di chiedere.
  final int autopilotMaxMinutes;

  /// Segmenti (da 12 passi) per compito, prima di chiedere.
  final int autopilotMaxSegments;

  /// Migliaia di token generati per compito, prima di chiedere. Vale solo
  /// se il motore riporta l'uso; altrimenti vale il tetto di tempo.
  final int autopilotMaxGeneratedK;

  // Preferences
  final bool notificationsEnabled;
  final bool autoRefreshMetrics;
  final int refreshInterval;
  final String theme;
  final bool automationEnabled;
  final bool retryFailedTasks;
  final int maxRetries;

  const ExtendedAppSettings({
    this.ollamaEndpoint,
    this.ollamaModelName,
    this.customModelName,
    this.aiFallbackBackend,
    this.aiFallbackModel,
    this.researchSearxngEndpoint = defaultSearxng,
    this.researchSharedNotebooks = const [],
    this.ollamaVisionModel = '',
    this.visionUseChatEngine = true,
    this.imageBackend = imageBackendNone,
    this.imageEndpoint = ComfyUiClient.defaultBaseUrl,
    this.imageModel = '',
    this.aiBackendPreset,
    this.projectRoots = const [],
    this.aiFailoverEnabled = true,
    this.metricsExporterEnabled = true,
    this.otlpExportEnabled = true,
    this.decisionEngineDevice = 'auto',
    this.qwenModel = 'normale',
    this.ds4Model = '',
    this.decisionEngineThreshold = 0.85,
    this.voiceRepliesEnabled = false,
    this.brandVoiceEnabled = true,
    this.brainiacGuideEnabled = true,
    this.coreOverlayEnabled = true,
    this.voiceInputDeviceId,
    this.voiceInputLanguage = VoiceInputService.defaultLanguage,
    this.autonomyLevel = AutonomyLevel.assisted,
    this.powerSaveEnabled = false,
    this.coreOnScreen = true,
    this.computerControl = false,
    this.linkedDevices = const [],
    this.gatewayClients = const [],
    this.relayUrl = kDefaultRelayUrl,
    this.gatewayLegacyRevoked = false,
    this.gatewayDesktopLegacyRevoked = false,
    this.micSource = MicSource.local,
    this.mcpServers = const [],
    this.agentModelOverrides = const {},
    this.modelProfiles = ModelProfiles.defaults,
    this.browserBackend = kBrowserBackendPlaywright,
    this.browserAllowScripts = false,
    this.browserExecutablePath = '',
    this.browserHeadless = false,
    this.browserDebugPort = 0,
    this.browserProfileName = kBrowserDefaultProfileName,
    this.browserTelemetryOff = true,
    this.linuxAutostartEnabled = true,
    this.autopilotEnabled = true,
    this.autopilotMaxMinutes = 90,
    this.autopilotMaxSegments = 8,
    this.autopilotMaxGeneratedK = 300,
    this.notificationsEnabled = true,
    this.autoRefreshMetrics = true,
    this.refreshInterval = 5,
    this.theme = 'system',
    this.automationEnabled = true,
    this.retryFailedTasks = true,
    this.maxRetries = 3,
  });

  /// Se per questo servizio c'è una credenziale. Nessuna, dal 2026-10-01:
  /// i servizi collegati sono stati tolti e le loro credenziali — salvate
  /// in chiaro — non vengono più lette né scritte. Resta per i modelli di
  /// automazione (messi da parte), che chiedono ancora se un servizio è
  /// pronto: la risposta onesta è «solo custom».
  bool isServiceConfigured(ServiceProvider service) =>
      service == ServiceProvider.custom;

  /// Get all configured services
  List<ServiceProvider> get configuredServices {
    return ServiceProvider.values
        .where((service) => isServiceConfigured(service))
        .toList();
  }

  /// Helper getters
  bool get hasOllamaEndpoint =>
      ollamaEndpoint != null && ollamaEndpoint!.isNotEmpty;
  bool get hasOllamaModelName =>
      ollamaModelName != null && ollamaModelName!.isNotEmpty;

  /// Where the app-wide requests go, reserve included. Every reader of the
  /// reserve must use this: a call site that resolves without the reserve
  /// choice would show one route while the client takes another.
  /// The id DS4 gives the chosen model ([ds4Model]) in `/v1/models`, what
  /// the requests to DS4 name; DeepSeek V4 Flash for none or for a file the
  /// catalog does not know.
  String get ds4ModelId =>
      Ds4Model.fromFile(ds4Model)?.serverId ?? LocalAiPresets.ds4Model;

  LocalAiTarget get aiTarget => LocalAiPresets.resolve(
    presetId: aiBackendPreset,
    ds4ModelId: ds4ModelId,
    customEndpoint: ollamaEndpoint,
    ollamaModel: ollamaModelName,
    customModelName: customModelName,
    fallbackBackendId: aiFallbackBackend,
    fallbackModel: aiFallbackModel,
  );

  ExtendedAppSettings copyWith({
    String? ollamaEndpoint,
    String? ollamaModelName,
    String? customModelName,
    String? aiFallbackBackend,
    String? aiFallbackModel,

    /// copyWith cannot pass null to mean "clear": these flags do.
    bool clearCustomEndpoint = false,
    bool clearFallbackBackend = false,
    bool clearFallbackModel = false,
    String? researchSearxngEndpoint,
    List<String>? researchSharedNotebooks,
    String? ollamaVisionModel,
    bool? visionUseChatEngine,
    String? imageBackend,
    String? imageEndpoint,
    String? imageModel,
    String? aiBackendPreset,
    List<String>? projectRoots,
    bool? aiFailoverEnabled,
    bool? metricsExporterEnabled,
    bool? otlpExportEnabled,
    String? decisionEngineDevice,
    String? qwenModel,
    String? ds4Model,
    double? decisionEngineThreshold,
    bool? voiceRepliesEnabled,
    bool? brandVoiceEnabled,
    bool? brainiacGuideEnabled,
    bool? coreOverlayEnabled,
    String? voiceInputDeviceId,
    String? voiceInputLanguage,
    AutonomyLevel? autonomyLevel,
    bool? powerSaveEnabled,
    bool? coreOnScreen,
    bool? computerControl,
    List<LinkedDevice>? linkedDevices,
    List<GatewayClient>? gatewayClients,
    String? relayUrl,
    bool? gatewayLegacyRevoked,
    bool? gatewayDesktopLegacyRevoked,
    MicSource? micSource,

    /// copyWith cannot pass null to mean "clear": this flag does.
    bool clearVoiceInputDevice = false,
    List<McpServerConfig>? mcpServers,
    Map<String, AgentModelOverride>? agentModelOverrides,
    ModelProfiles? modelProfiles,
    String? browserBackend,
    bool? browserAllowScripts,
    String? browserExecutablePath,
    bool? browserHeadless,
    int? browserDebugPort,
    String? browserProfileName,
    bool? browserTelemetryOff,
    bool? linuxAutostartEnabled,
    bool? autopilotEnabled,
    int? autopilotMaxMinutes,
    int? autopilotMaxSegments,
    int? autopilotMaxGeneratedK,
    bool? notificationsEnabled,
    bool? autoRefreshMetrics,
    int? refreshInterval,
    String? theme,
    bool? automationEnabled,
    bool? retryFailedTasks,
    int? maxRetries,
  }) {
    return ExtendedAppSettings(
      ollamaEndpoint: clearCustomEndpoint
          ? null
          : (ollamaEndpoint ?? this.ollamaEndpoint),
      ollamaModelName: ollamaModelName ?? this.ollamaModelName,
      customModelName: customModelName ?? this.customModelName,
      aiFallbackBackend: clearFallbackBackend
          ? null
          : (aiFallbackBackend ?? this.aiFallbackBackend),
      aiFallbackModel: clearFallbackModel
          ? null
          : (aiFallbackModel ?? this.aiFallbackModel),
      researchSearxngEndpoint:
          researchSearxngEndpoint ?? this.researchSearxngEndpoint,
      researchSharedNotebooks:
          researchSharedNotebooks ?? this.researchSharedNotebooks,
      ollamaVisionModel: ollamaVisionModel ?? this.ollamaVisionModel,
      visionUseChatEngine: visionUseChatEngine ?? this.visionUseChatEngine,
      imageBackend: imageBackend ?? this.imageBackend,
      imageEndpoint: imageEndpoint ?? this.imageEndpoint,
      imageModel: imageModel ?? this.imageModel,
      aiBackendPreset: aiBackendPreset ?? this.aiBackendPreset,
      projectRoots: projectRoots ?? this.projectRoots,
      aiFailoverEnabled: aiFailoverEnabled ?? this.aiFailoverEnabled,
      metricsExporterEnabled:
          metricsExporterEnabled ?? this.metricsExporterEnabled,
      otlpExportEnabled: otlpExportEnabled ?? this.otlpExportEnabled,
      decisionEngineDevice: decisionEngineDevice ?? this.decisionEngineDevice,
      qwenModel: qwenModel ?? this.qwenModel,
      ds4Model: ds4Model ?? this.ds4Model,
      decisionEngineThreshold:
          decisionEngineThreshold ?? this.decisionEngineThreshold,
      voiceRepliesEnabled: voiceRepliesEnabled ?? this.voiceRepliesEnabled,
      brandVoiceEnabled: brandVoiceEnabled ?? this.brandVoiceEnabled,
      brainiacGuideEnabled: brainiacGuideEnabled ?? this.brainiacGuideEnabled,
      coreOverlayEnabled: coreOverlayEnabled ?? this.coreOverlayEnabled,
      voiceInputDeviceId: clearVoiceInputDevice
          ? null
          : (voiceInputDeviceId ?? this.voiceInputDeviceId),
      voiceInputLanguage: voiceInputLanguage ?? this.voiceInputLanguage,
      autonomyLevel: autonomyLevel ?? this.autonomyLevel,
      powerSaveEnabled: powerSaveEnabled ?? this.powerSaveEnabled,
      coreOnScreen: coreOnScreen ?? this.coreOnScreen,
      computerControl: computerControl ?? this.computerControl,
      linkedDevices: linkedDevices ?? this.linkedDevices,
      gatewayClients: gatewayClients ?? this.gatewayClients,
      relayUrl: relayUrl ?? this.relayUrl,
      gatewayLegacyRevoked: gatewayLegacyRevoked ?? this.gatewayLegacyRevoked,
      gatewayDesktopLegacyRevoked:
          gatewayDesktopLegacyRevoked ?? this.gatewayDesktopLegacyRevoked,
      micSource: micSource ?? this.micSource,
      mcpServers: mcpServers ?? this.mcpServers,
      agentModelOverrides: agentModelOverrides ?? this.agentModelOverrides,
      modelProfiles: modelProfiles ?? this.modelProfiles,
      browserBackend: browserBackend ?? this.browserBackend,
      browserAllowScripts: browserAllowScripts ?? this.browserAllowScripts,
      browserExecutablePath:
          browserExecutablePath ?? this.browserExecutablePath,
      browserHeadless: browserHeadless ?? this.browserHeadless,
      browserDebugPort: browserDebugPort ?? this.browserDebugPort,
      browserProfileName: browserProfileName ?? this.browserProfileName,
      browserTelemetryOff: browserTelemetryOff ?? this.browserTelemetryOff,
      linuxAutostartEnabled:
          linuxAutostartEnabled ?? this.linuxAutostartEnabled,
      autopilotEnabled: autopilotEnabled ?? this.autopilotEnabled,
      autopilotMaxMinutes: autopilotMaxMinutes ?? this.autopilotMaxMinutes,
      autopilotMaxSegments: autopilotMaxSegments ?? this.autopilotMaxSegments,
      autopilotMaxGeneratedK:
          autopilotMaxGeneratedK ?? this.autopilotMaxGeneratedK,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      autoRefreshMetrics: autoRefreshMetrics ?? this.autoRefreshMetrics,
      refreshInterval: refreshInterval ?? this.refreshInterval,
      theme: theme ?? this.theme,
      automationEnabled: automationEnabled ?? this.automationEnabled,
      retryFailedTasks: retryFailedTasks ?? this.retryFailedTasks,
      maxRetries: maxRetries ?? this.maxRetries,
    );
  }

  factory ExtendedAppSettings.fromJson(Map<String, dynamic> json) {
    return ExtendedAppSettings(
      ollamaEndpoint: json['ollamaEndpoint'] as String?,
      ollamaModelName: json['ollamaModelName'] as String?,
      // Chiave assente = un file scritto prima del modello suo (2026-11-21):
      // il modello che Personalizzato divideva con Ollama, se lo usava.
      // La chiave scritta, anche null, ferma la copia.
      customModelName: _customModelNameFromJson(json),
      // Chiavi assenti = un file scritto prima della scelta: la riserva di
      // sempre, col modello scelto sotto Ollama.
      aiFallbackBackend: json['aiFallbackBackend'] as String?,
      aiFallbackModel: json['aiFallbackModel'] as String?,
      // Chiave assente = un file scritto prima della ricerca: il SearXNG di
      // sempre sul loopback.
      researchSearxngEndpoint:
          json['researchSearxngEndpoint'] as String? ?? defaultSearxng,
      // Chiave assente (o non una lista): nessuna biblioteca condivisa.
      researchSharedNotebooks: [
        if (json['researchSharedNotebooks'] case final List ids)
          for (final id in ids)
            if (id is String && id.isNotEmpty) id,
      ],
      ollamaVisionModel: json['ollamaVisionModel'] as String? ?? '',
      // Chiave assente = un file scritto prima della scelta: legge il
      // modello di chat, quando dichiara di leggere le immagini.
      visionUseChatEngine: json['visionUseChatEngine'] as bool? ?? true,
      // Chiave assente (o un valore che questa build non conosce) = nessun
      // motore di immagini: quello che c'era prima delle immagini.
      imageBackend: _imageBackendFromJson(json['imageBackend']),
      imageEndpoint: _stringOr(
        json['imageEndpoint'],
        ComfyUiClient.defaultBaseUrl,
      ),
      imageModel: _stringOr(json['imageModel'], ''),
      aiBackendPreset: json['aiBackendPreset'] as String?,
      projectRoots: (json['projectRoots'] as List?)?.cast<String>() ?? const [],
      aiFailoverEnabled: json['aiFailoverEnabled'] as bool? ?? true,
      metricsExporterEnabled: json['metricsExporterEnabled'] as bool? ?? true,
      otlpExportEnabled: json['otlpExportEnabled'] as bool? ?? true,
      decisionEngineDevice: json['decisionEngineDevice'] as String? ?? 'auto',
      qwenModel: json['qwenModel'] as String? ?? 'normale',
      ds4Model: json['ds4Model'] as String? ?? '',
      // Chiave assente = un file scritto prima della scelta: la soglia di
      // sempre. Fuori da (0, 1) non è una soglia.
      decisionEngineThreshold: switch (json['decisionEngineThreshold']) {
        final num t when t > 0 && t < 1 => t.toDouble(),
        _ => 0.85,
      },
      voiceRepliesEnabled: json['voiceRepliesEnabled'] as bool? ?? false,
      brandVoiceEnabled: json['brandVoiceEnabled'] as bool? ?? true,
      brainiacGuideEnabled: json['brainiacGuideEnabled'] as bool? ?? true,
      coreOverlayEnabled: json['coreOverlayEnabled'] as bool? ?? true,
      voiceInputDeviceId: json['voiceInputDeviceId'] as String?,
      voiceInputLanguage:
          json['voiceInputLanguage'] as String? ??
          VoiceInputService.defaultLanguage,
      // Un'installazione precedente aveva solo l'interruttore del microfono:
      // acceso significava proattivo, spento assistito.
      powerSaveEnabled: json['powerSaveEnabled'] as bool? ?? false,
      // A key of its own since 29/12/2026: the old one was off unless turned
      // on, and the Core out there is now the main one.
      coreOnScreen: json['coreIsOutside'] as bool? ?? true,
      computerControl: json['computerControl'] as bool? ?? false,
      micSource:
          MicSource.byName(json['micSource'] as String?) ?? MicSource.local,
      linkedDevices: _linkedDevicesFromJson(json),
      gatewayClients: _gatewayClientsFromJson(json),
      relayUrl: _relayUrlFromJson(json),
      gatewayLegacyRevoked: json['gatewayLegacyRevoked'] as bool? ?? false,
      gatewayDesktopLegacyRevoked:
          json['gatewayDesktopLegacyRevoked'] as bool? ?? false,
      autonomyLevel:
          AutonomyLevel.byName(json['autonomyLevel'] as String?) ??
          ((json['ambientListeningEnabled'] as bool? ?? false)
              ? AutonomyLevel.proactive
              : AutonomyLevel.assisted),
      // Absent key = no servers: every settings file written before MCP
      // existed reads back as "built-in tools only".
      mcpServers: McpServerConfig.decodeList(json['mcpServers']),
      // Absent key = no assignments: every settings file written before this
      // feature reads back as "everything on the global preset".
      agentModelOverrides: AgentModelOverride.decodeMap(
        json['agentModelOverrides'],
      ),
      // Chiave assente (o illeggibile) = un file scritto prima dei
      // parametri del modello: i numeri di sempre.
      modelProfiles: ModelProfiles.fromJson(json['modelProfiles']),
      // Chiave assente = un file scritto prima del browser: Playwright, come
      // sempre. Un motore sconosciuto torna il default, senza errore.
      browserBackend: browserBackendOrDefault(json['browserBackend']),
      browserAllowScripts: json['browserAllowScripts'] as bool? ?? false,
      // Chiavi assenti = file scritti prima: il default di ogni scelta.
      browserExecutablePath: browserExecutablePathOrDefault(
        json['browserExecutablePath'],
      ),
      browserHeadless: json['browserHeadless'] as bool? ?? false,
      browserDebugPort: browserDebugPortOrDefault(json['browserDebugPort']),
      browserProfileName: browserProfileNameOrDefault(
        json['browserProfileName'],
      ),
      browserTelemetryOff: json['browserTelemetryOff'] as bool? ?? true,
      linuxAutostartEnabled: json['linuxAutostartEnabled'] as bool? ?? true,
      // Chiave assente = un file scritto prima dell'autopilota: acceso, coi
      // tetti di default.
      autopilotEnabled: json['autopilotEnabled'] as bool? ?? true,
      autopilotMaxMinutes: json['autopilotMaxMinutes'] as int? ?? 90,
      autopilotMaxSegments: json['autopilotMaxSegments'] as int? ?? 8,
      autopilotMaxGeneratedK: json['autopilotMaxGeneratedK'] as int? ?? 300,
      notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
      autoRefreshMetrics: json['autoRefreshMetrics'] as bool? ?? true,
      refreshInterval: json['refreshInterval'] as int? ?? 5,
      theme: json['theme'] as String? ?? 'system',
      automationEnabled: json['automationEnabled'] as bool? ?? true,
      retryFailedTasks: json['retryFailedTasks'] as bool? ?? true,
      maxRetries: json['maxRetries'] as int? ?? 3,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'projectRoots': projectRoots,
      'ollamaEndpoint': ollamaEndpoint,
      'ollamaModelName': ollamaModelName,
      // Sempre, anche null: è la chiave presente che ferma la copia da
      // ollamaModelName (vedi _customModelNameFromJson).
      'customModelName': customModelName,
      'aiFallbackBackend': aiFallbackBackend,
      'aiFallbackModel': aiFallbackModel,
      'researchSearxngEndpoint': researchSearxngEndpoint,
      'researchSharedNotebooks': researchSharedNotebooks,
      'ollamaVisionModel': ollamaVisionModel,
      'visionUseChatEngine': visionUseChatEngine,
      'imageBackend': imageBackend,
      'imageEndpoint': imageEndpoint,
      'imageModel': imageModel,
      'aiBackendPreset': aiBackendPreset,
      'aiFailoverEnabled': aiFailoverEnabled,
      'metricsExporterEnabled': metricsExporterEnabled,
      'otlpExportEnabled': otlpExportEnabled,
      'decisionEngineDevice': decisionEngineDevice,
      'qwenModel': qwenModel,
      'ds4Model': ds4Model,
      'decisionEngineThreshold': decisionEngineThreshold,
      'voiceRepliesEnabled': voiceRepliesEnabled,
      'brandVoiceEnabled': brandVoiceEnabled,
      'brainiacGuideEnabled': brainiacGuideEnabled,
      'coreOverlayEnabled': coreOverlayEnabled,
      'voiceInputDeviceId': voiceInputDeviceId,
      'voiceInputLanguage': voiceInputLanguage,
      'autonomyLevel': autonomyLevel.name,
      'powerSaveEnabled': powerSaveEnabled,
      'coreIsOutside': coreOnScreen,
      'computerControl': computerControl,
      'linkedDevices': [for (final d in linkedDevices) d.toJson()],
      'gatewayClients': [for (final c in gatewayClients) c.toJson()],
      'relayUrl': relayUrl,
      // Spento per scelta: senza questo segno, un vuoto è quello che le
      // versioni di prima salvavano come predefinito.
      'relayOff': relayUrl.trim().isEmpty,
      'gatewayLegacyRevoked': gatewayLegacyRevoked,
      'gatewayDesktopLegacyRevoked': gatewayDesktopLegacyRevoked,
      'micSource': micSource.name,
      'mcpServers': McpServerConfig.encodeList(mcpServers),
      'agentModelOverrides': AgentModelOverride.encodeMap(agentModelOverrides),
      'modelProfiles': modelProfiles.toJson(),
      'browserBackend': browserBackend,
      'browserAllowScripts': browserAllowScripts,
      'browserExecutablePath': browserExecutablePath,
      'browserHeadless': browserHeadless,
      'browserDebugPort': browserDebugPort,
      'browserProfileName': browserProfileName,
      'browserTelemetryOff': browserTelemetryOff,
      'linuxAutostartEnabled': linuxAutostartEnabled,
      'autopilotEnabled': autopilotEnabled,
      'autopilotMaxMinutes': autopilotMaxMinutes,
      'autopilotMaxSegments': autopilotMaxSegments,
      'autopilotMaxGeneratedK': autopilotMaxGeneratedK,
      'notificationsEnabled': notificationsEnabled,
      'autoRefreshMetrics': autoRefreshMetrics,
      'refreshInterval': refreshInterval,
      'theme': theme,
      'automationEnabled': automationEnabled,
      'retryFailedTasks': retryFailedTasks,
      'maxRetries': maxRetries,
    };
  }
}

/// Il motore di immagini dal JSON: solo i valori che questa build conosce;
/// tutto il resto è «nessuno», così un file di un'altra build non rompe il
/// caricamento.
String _imageBackendFromJson(Object? raw) =>
    raw == ExtendedAppSettings.imageBackendComfyui
    ? ExtendedAppSettings.imageBackendComfyui
    : ExtendedAppSettings.imageBackendNone;

/// Una stringa dal JSON, o [fallback] se la chiave manca o non è testo.
String _stringOr(Object? raw, String fallback) =>
    raw is String ? raw : fallback;

/// Una stringa dal JSON, o null se la chiave manca o non è testo.
String? _stringOrNull(Object? raw) => raw is String ? raw : null;

/// Il modello di Personalizzato dal JSON. La chiave scritta vince, anche
/// null o un valore che non è testo (che si legge null): la sua presenza
/// ferma la copia. Senza la chiave, il file è di prima del 2026-11-21,
/// quando Personalizzato e Ollama dividevano `ollamaModelName`: si copia
/// solo se Personalizzato lo usava, cioè era il motore in uso, o un agente
/// stava su Personalizzato senza un modello suo (`resolveForAgent` gli dava
/// quel campo). Altrimenti quel campo era solo di Ollama: nessuna copia.
String? _customModelNameFromJson(Map<String, dynamic> json) {
  if (json.containsKey('customModelName')) {
    return _stringOrNull(json['customModelName']);
  }
  final preset = json['aiBackendPreset'];
  final inUse =
      preset is String && LocalAiPresets.parse(preset) == LocalAiBackend.custom;
  final agentOnIt = AgentModelOverride.decodeMap(json['agentModelOverrides'])
      .values
      .any(
        (o) =>
            LocalAiPresets.parse(o.backendId) == LocalAiBackend.custom &&
            (o.model == null || o.model!.trim().isEmpty),
      );
  return inUse || agentOnIt ? _stringOrNull(json['ollamaModelName']) : null;
}

/// I client del gateway dal JSON: le voci rovinate si saltano, un file
/// senza la chiave dà l'elenco vuoto.
List<GatewayClient> _gatewayClientsFromJson(Map<String, dynamic> json) {
  final list = json['gatewayClients'];
  if (list is! List) return const [];
  return [
    for (final item in list)
      if (item is Map) ?GatewayClient.fromJson(Map<String, dynamic>.from(item)),
  ];
}

/// I dispositivi collegati dal JSON delle impostazioni. Un file di prima di
/// v2 ha solo `pairedDevice`: diventa un dispositivo legacy, che resta
/// nell'elenco finché la persona non lo scollega (cancellarlo non è
/// nostro). Dal 2026-11-22 non si collega più: il desktop rifiuta la v1.
/// Quando c'è la lista, la lista vince (il vecchio campo non si scrive più).
List<LinkedDevice> _linkedDevicesFromJson(Map<String, dynamic> json) {
  final list = json['linkedDevices'];
  if (list is List) {
    return [
      for (final item in list)
        if (item is Map)
          ?LinkedDevice.fromJson(Map<String, dynamic>.from(item)),
    ];
  }
  final old = json['pairedDevice'];
  final legacy = PairedDevice.fromJson(
    old is Map ? Map<String, dynamic>.from(old) : null,
  );
  return legacy == null ? const [] : [LinkedDevice.fromLegacy(legacy)];
}

/// L'indirizzo del punto d'incontro salvato. Fino al 2026-12-09 il
/// predefinito era vuoto (spento) e ogni salvataggio lo scriveva così:
/// senza il segno `relayOff` un vuoto non è una scelta, e vale il nostro.
String _relayUrlFromJson(Map<String, dynamic> json) {
  final stored = json['relayUrl'];
  if (stored is! String) return kDefaultRelayUrl;
  if (stored.trim().isNotEmpty) return stored;
  return json['relayOff'] == true ? '' : kDefaultRelayUrl;
}
