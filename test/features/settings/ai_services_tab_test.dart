import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/local_ai_installer.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/theme/glassmorphism.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/model_params_page.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/agent_tab.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/agent_models_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/autopilot_card.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/ai_services_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/engine_advanced.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_probe_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_editor.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_summary.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/request_preview.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_model_shop.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/reading_images_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/routing_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:flutter/foundation.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/ollama_family_models.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/heretic/heretic_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/lophius/lophius_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_models_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_small_card.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';

import '../../support/engine_control_fakes.dart';
import '../../support/find_tooltip.dart';
import 'images_fakes.dart';

import '../../core/services/cloud/cloud_bridge_support.dart' as cloud;

/// The space that does not break a line: a number and its unit stay
/// together («5 min», «≈ 90 s»).
const _n = '\u00A0';

/// Fake runner so the injected DS4 control service never spawns a process.
/// A script answers `log` with [log] (what `ds4ctl log` prints), every other
/// command with nothing.
class _FakeRunner implements ProcessRunner {
  const _FakeRunner([this.log = '']);

  final String log;

  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => ProcessRunResult(
    exitCode: 0,
    stdout: a.join(' ') == 'log' ? log : '',
    stderr: '',
  );
}

/// L'installazione di Ollama finta: nessun processo, risponde «installato».
class _FakeInstaller extends LocalAiInstaller {
  const _FakeInstaller();

  @override
  Future<LocalAiCommandResult> installOllama({
    required LocalAiInstallMethod method,
  }) async => const LocalAiCommandResult(exitCode: 0, output: 'installato');
}

/// Il pull di Ollama (`/api/pull`) che riesce subito.
FakeOllamaPullClient _pullDone() =>
    FakeOllamaPullClient(answer: const PullDone());

/// Ollama non risponde: lo stato di una macchina dove va ancora installato.
Future<bool> _ollamaDown() async => false;

/// Ollama in uso, nessun modello scelto.
const _ollama = ExtendedAppSettings(aiBackendPreset: 'ollama');

/// La sonda dei motori: nessuno risponde, come in un test senza server.
const _allDown = EngineLive(
  up: {
    LocalAiBackend.ollama: false,
    LocalAiBackend.ds4: false,
    LocalAiBackend.llamacpp: false,
  },
);

/// La sonda dei motori: risponde solo Ollama.
const _ollamaUp = EngineLive(
  up: {
    LocalAiBackend.ollama: true,
    LocalAiBackend.ds4: false,
    LocalAiBackend.llamacpp: false,
  },
);

/// Seeds the settings state without touching real storage.
class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

OllamaModelInfo _catalogEntry(
  String name, {
  Set<LocalAiBackend>? backends,
  double? sizeGB = 4.0,
  int? vramRequiredMB = 4096,
}) => OllamaModelInfo(
  name: name,
  displayName: name,
  description: 'test entry',
  sizeGB: sizeGB,
  vramRequiredMB: vramRequiredMB,
  tags: const ['test'],
  rating: ModelRecommendationRating.good,
  reason: 'fits',
  backends: backends,
);

/// Runs [body] with the debug target platform forced to Linux and the
/// viewport sized for the tab's wide-desktop layout — reset via `finally`
/// (not `addTearDown`), because `addTearDown` callbacks run *after*
/// `TestWidgetsFlutterBinding`'s own end-of-test invariant check, which
/// would otherwise fail the test with "The value of a foundation debug
/// variable was changed by the test."
///
/// 1280 is wide enough to trigger the wide layout (>= Breakpoints.wide,
/// 1200).
void _testWideDesktop(
  String description,
  Future<void> Function(WidgetTester tester) body, {
  Size size = const Size(1280, 900),
  bool skip = false,
}) {
  testWidgets(skip: skip, description, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}

Future<void> _pumpTab(
  WidgetTester tester, {
  required ExtendedAppSettings settings,
  List<OllamaModelInfo> allRated = const [],
  List<OllamaModelInfo> recommended = const [],
  List<OllamaModel> installed = const [],
  List<Override> extra = const [],
  Future<bool> Function() ollamaProbe = _ollamaDown,
  // Lunga: fuori dai test sul rinfresco, la sonda risponde una volta.
  Duration ollamaRefresh = const Duration(hours: 1),
  bool qwenScript = false,
  bool ds4Script = false,
  String ds4Log = '',
  CloudEngineStore? cloudStore,
  OllamaPullClient? pullClient,
  int diskFree = 1870 * gib,
  OllamaUnit? unit = OllamaUnit.missing,
  EngineLive live = _allDown,
  EngineLive Function()? liveNow,
  // COME RISPONDE sta nella scheda Agente (2026-12-14): le sue prove
  // montano quella, con gli stessi finti.
  Widget tab = const AIServicesTab(),
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: _tabOverrides(
        settings: settings,
        cloudStore: cloudStore,
        allRated: allRated,
        recommended: recommended,
        installed: installed,
        extra: extra,
        ollamaProbe: ollamaProbe,
        ollamaRefresh: ollamaRefresh,
        qwenScript: qwenScript,
        ds4Script: ds4Script,
        ds4Log: ds4Log,
        pullClient: pullClient,
        diskFree: diskFree,
        unit: unit,
        live: live,
        liveNow: liveNow,
      ),
      child: MaterialApp(home: Scaffold(body: tab)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// La colonna del layout largo (flex 55 = sinistra, 45 = destra) che
/// contiene [what]; null fuori dalle due colonne, a tutta larghezza.
int? _columnOf(WidgetTester tester, Finder what) {
  final columns = find.ancestor(
    of: what,
    matching: find.byWidgetPredicate(
      (w) => w is Expanded && (w.flex == 55 || w.flex == 45),
    ),
  );
  if (columns.evaluate().isEmpty) return null;
  return tester.widget<Expanded>(columns.first).flex;
}

/// Se [focused] sta nella colonna destra del layout largo (flex 45).
bool _inRightColumn(BuildContext focused) {
  var right = false;
  focused.visitAncestorElements((e) {
    final w = e.widget;
    if (w is Expanded && w.flex == 45) right = true;
    return !right;
  });
  return right;
}

/// Le due colonne del layout largo.
final _wideColumns = find.byWidgetPredicate(
  (w) => w is Expanded && (w.flex == 55 || w.flex == 45),
);

/// La riga «Registro del motore».
final _logRow = find.byKey(const ValueKey('engine.logLink'));

/// La riga «Parametri del modello».
final _paramsRow = find.byKey(const ValueKey('agent.paramsLink'));

/// Il binario di ds4 che la riga del registro e la sua pagina leggono: sul
/// disco, e nessun processo lo esegue. Che lo script ci sia lo dice
/// `ds4Script` di [_pumpTab]: il servizio è la sola fonte, e la scheda lo
/// legge da lì (ds4ControlAvailableProvider).
final _ds4Binary = [
  ds4BinaryInfoProvider.overrideWithValue(
    Ds4BinaryInfo(
      path: '/home/tester/ai/ds4/ds4-server',
      exists: true,
      sizeBytes: 9345008,
      modified: DateTime(2026, 7, 13, 2, 38),
      running: false,
      runningReplaced: false,
    ),
  ),
];

/// Porta [what] sullo schermo: la lista costruisce solo ciò che si vede, e
/// si scende finché non c'è.
Future<void> _reveal(WidgetTester tester, Finder what) async {
  await tester.scrollUntilVisible(
    what,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// Porta [what] sullo schermo e lo tocca; poi lascia finire il passaggio di
/// pagina.
Future<void> _tapAndSettle(WidgetTester tester, Finder what) async {
  await _reveal(tester, what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// Esc, come la tastiera: la pagina dedicata torna alla scheda.
Future<void> _escape(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

/// Se la sezione [title] mostra il suo contenuto (aperta) o solo la testata.
/// Whether the primary focus is [what] or inside it.
bool _focusInside(Finder what) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final target = what.evaluate().single;
  if (focused == target) return true;
  var inside = false;
  focused.visitAncestorElements((e) {
    inside = e == target;
    return !inside;
  });
  return inside;
}

/// What the screen reader is told, in order (engine_deck_test.dart's
/// `hearing`).
List<String> _hearing(WidgetTester t) {
  final heard = <String>[];
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final Object text},
      }) {
        heard.add('$text');
      }
      return null;
    },
  );
  addTearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      null,
    ),
  );
  return heard;
}

bool _isOpen(WidgetTester tester, String title) =>
    tester
        .widget<AnimatedCrossFade>(
          find
              .descendant(
                of: find.widgetWithText(CollapsibleSection, title),
                matching: find.byType(AnimatedCrossFade),
              )
              .first,
        )
        .crossFadeState ==
    CrossFadeState.showSecond;

/// Il mondo finto della scheda, anche per chi costruisce da sé il proprio
/// [ProviderContainer] per farlo sopravvivere alla scheda.
/// [onInstalledRead] conta ogni lettura degli installati di Ollama.
List<Override> _tabOverrides({
  required ExtendedAppSettings settings,
  List<OllamaModelInfo> allRated = const [],
  List<OllamaModelInfo> recommended = const [],
  List<OllamaModel> installed = const [],
  List<Override> extra = const [],
  Future<bool> Function() ollamaProbe = _ollamaDown,
  Duration ollamaRefresh = const Duration(hours: 1),
  void Function()? onInstalledRead,
  // Se `qwenctl` c'è: il registro di Qwen si mostra solo allora.
  bool qwenScript = false,
  // Se `ds4ctl` c'è: il registro di DS4 si mostra solo allora.
  bool ds4Script = false,
  // Quello che stampa `ds4ctl log`.
  String ds4Log = '',
  // I progetti col motore cloud: nessuno, senza.
  CloudEngineStore? cloudStore,
  // Chi risponde ai pull di Ollama (`/api/pull`): di base falliscono, nei
  // test non c'è rete. Passa per imagesFakes, che lo sovrascrive una volta.
  OllamaPullClient? pullClient,
  // Lo spazio libero di ogni disco, per imagesFakes.
  int diskFree = 1870 * gib,
  // L'unità `ollama.service`: di base non c'è, la macchina dove Ollama va
  // ancora installato; null: non ha ancora risposto.
  OllamaUnit? unit = OllamaUnit.missing,
  // Chi risponde, per la sonda dei motori che leggono le card, l'installazione
  // e «Modelli di Ollama»: di base nessuno, come senza server. [liveNow], se
  // c'è, a ogni giro invece di [live].
  EngineLive live = _allDown,
  EngineLive Function()? liveNow,
}) => [
  ...extra,
  extendedSettingsProvider.overrideWith((ref) => _SeedSettings(settings)),
  // Mai il ~/.brainiac vero: la scelta dei progetti e la loro spesa.
  cloudEngineStoreProvider.overrideWithValue(
    cloudStore ?? const CloudEngineStore(home: '/home/tester'),
  ),
  cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
  ds4ControlServiceProvider.overrideWithValue(
    Ds4ControlService(
      runner: _FakeRunner(ds4Log),
      home: '/home/tester',
      isLinux: true,
      pathExists: (p) => ds4Script && p.endsWith('/ds4ctl'),
    ),
  ),
  backendLiveStatusProvider.overrideWith(
    (ref) async => BackendLiveStatus.online,
  ),
  // La nota del motore legge anche la sonda dei due motori: quella vera
  // chiamerebbe le porte locali e lascerebbe il suo timer di 15 s a test
  // finito.
  backendStatusProvider.overrideWith(
    (ref) async => (primary: true, fallback: null),
  ),
  // Nessuna sonda vera verso 127.0.0.1:11434 da un test.
  ollamaProbeProvider.overrideWithValue(ollamaProbe),
  // Né verso gli altri motori: il selettore li sonda tutti.
  engineProbeProvider.overrideWithValue(
    EngineProbe(
      getJson: (_) async => null,
      telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
    ),
  ),
  enginesLiveRefreshProvider.overrideWithValue(null),
  enginesLiveProvider.overrideWith((ref) async => liveNow?.call() ?? live),
  // Nessun systemctl, pkexec o /proc veri: l'unità di Ollama, il suo
  // servizio e i processi dei motori.
  ...engineMachineFakes(unit: unit),
  // Né l'API nativa di Ollama: l'inventario dei modelli la legge.
  ollamaAdminProvider.overrideWithValue(
    OllamaAdmin(
      getJson: (_) async => null,
      postJson: (_, _) async => null,
      deleteJson: (_, _) async => false,
    ),
  ),
  ollamaInventoryRefreshProvider.overrideWithValue(null),
  // Né verso Rizzo Flow: con i motori in cima la sua card entra nella
  // lista costruita appena si scorre.
  decisionEngineAvailableProvider.overrideWith((ref) async => false),
  ollamaReachableRefreshProvider.overrideWithValue(ollamaRefresh),
  // No real qwenctl/rizzoctl from a widget test (and no machine-
  // dependent result): the scripts are «not installed» here, unless the
  // test asks for qwenctl — then it «is there», and runs the fake runner.
  localServerControlProvider.overrideWithValue(
    LocalServerControl(
      runner: _FakeRunner(),
      home: '/home/tester',
      isLinux: true,
      pathExists: (p) => qwenScript && p.endsWith('/qwenctl'),
    ),
  ),
  hardwareInfoProvider.overrideWith(
    (ref) async => HardwareInfo(
      totalMemoryMB: 16384,
      cpuCores: 8,
      cpuModel: 'test-cpu',
      osName: 'linux',
      osVersion: 'test',
    ),
  ),
  // Né `nlm` (parla con l'account Google dell'utente) né il SearXNG veri:
  // la sezione «Ricerca» li sonda appena nasce.
  notebookLmClientProvider.overrideWithValue(
    NotebookLmClient(run: (_, _) async => ProcessResult(1, 0, '[]', '')),
  ),
  searxngProbeProvider.overrideWithValue((_) async => false),
  recommendedModelsProvider.overrideWith((ref) async => recommended),
  allRatedModelsProvider.overrideWith((ref) async => allRated),
  ollamaAvailableModelsProvider.overrideWith((ref, endpoint) async {
    onInstalledRead?.call();
    return installed;
  }),
  // The machine the image cards rate models on: no sysfs, df or Ollama.
  ...imagesFakes(pullClient: pullClient, diskFree: diskFree),
  // The image engine: no docker process, no ComfyUI; its deck's small
  // cards read their workflows, nodes and suggestions as given.
  ...imageFakes(deck: deckReads()),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Motore with the deck', () {
    // Reordered 2026-12-14 («ancora troppe informazioni»): under the engine
    // deck, a row with «Instradamento» (55) on the left and, on the right
    // (45), «Progetti con motore cloud» then IMMAGINI (the machine and
    // «Leggere le immagini»); then MODELLI across (Ollama's installation and
    // «Modelli di Ollama»); then MOTORE DELLE IMMAGINI with its deck and the
    // model workshop. COME RISPONDE is in the Agente tab.
    for (final comfy in [false, true]) {
      _testWideDesktop('wide${comfy ? ', ComfyUI in use' : ''}: the deck; '
          'the route row with IMMAGINI beside; MODELLI; MOTORE DELLE '
          'IMMAGINI; OFFICINA', (t) async {
        await _pumpTab(
          t,
          settings: ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            imageBackend: comfy
                ? ExtendedAppSettings.imageBackendComfyui
                : ExtendedAppSettings.imageBackendNone,
          ),
        );
        double top(Finder f) => t.getTopLeft(f).dy;
        final route = top(find.byKey(const ValueKey('Instradamento')));
        final cloud = top(
          find.byKey(const ValueKey('Progetti con motore cloud')),
        );
        final imageEngine = top(
          find.byKey(const ValueKey('engine.group.imageEngine')),
        );
        final models = top(find.byKey(const ValueKey('engine.group.models')));
        final images = top(find.byKey(const ValueKey('engine.group.images')));
        final tops = [
          top(find.byType(EngineDeck)),
          route,
          models,
          top(find.byKey(const ValueKey('Modelli di Ollama'))),
          imageEngine,
          top(find.byType(ImageEngineDeck)),
          top(find.byKey(const ValueKey('engine.group.heretic'))),
        ];
        expect(tops, orderedEquals([...tops]..sort()));
        expect(tops.toSet(), hasLength(tops.length));
        // The route row: side by side, level at the top; IMMAGINI under the
        // cloud projects, in the right column.
        expect(cloud, moreOrLessEquals(route, epsilon: 1));
        expect(images, greaterThan(cloud));
        expect(_columnOf(t, find.byType(RoutingSection)), 55);
        expect(_columnOf(t, find.text('Progetti con motore cloud')), 45);
        expect(
          _columnOf(t, find.byKey(const ValueKey('engine.group.images'))),
          45,
        );
        expect(_columnOf(t, find.text('Leggere le immagini')), 45);
        // The decks, MODELLI and the workshop across.
        for (final f in [
          find.byType(EngineDeck),
          find.byType(ImageEngineDeck),
          find.byKey(const ValueKey('engine.group.imageEngine')),
          find.byKey(const ValueKey('engine.group.models')),
          find.text('Installazione di Ollama'),
          find.byKey(const ValueKey('Modelli di Ollama')),
          find.byType(HereticCard),
          find.byType(LophiusCard),
        ]) {
          expect(_columnOf(t, f), isNull, reason: '$f');
        }
        // MODELLI under the whole route row.
        expect(
          models,
          greaterThan(
            t
                .getBottomLeft(find.byKey(const ValueKey('engine.row.routing')))
                .dy,
          ),
        );
        // COME RISPONDE moved to Agente.
        expect(find.byType(ProfileSummary), findsNothing);
        expect(_paramsRow, findsNothing);
        // «Creare immagini» is gone: the image engine is its deck.
        expect(find.text('Creare immagini'), findsNothing);
        expect(
          find.byType(ImageEngineSmallCard),
          comfy ? findsNWidgets(3) : findsNothing,
        );
        expect(find.byKey(const ValueKey('engine.logLink')), findsNothing);
        expect(t.takeException(), isNull);
        // Tall: the finders see only what is on the screen.
      }, size: const Size(1280, 9000));
    }

    _testWideDesktop(
      'narrow: the engine, MODELLI, IMMAGINI, then the GPU programs, stacked',
      (t) async {
        await _pumpTab(
          t,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );
        double top(Finder f) => t.getTopLeft(f).dy;
        final tops = [
          top(find.byType(EngineDeck)),
          top(find.byKey(const ValueKey('Instradamento'))),
          top(find.text('Progetti con motore cloud')),
          top(find.byKey(const ValueKey('engine.group.models'))),
          top(find.byKey(const ValueKey('Modelli di Ollama'))),
          top(find.byKey(const ValueKey('Installazione di Ollama'))),
          top(find.byKey(const ValueKey('engine.group.images'))),
          top(find.byKey(const ValueKey('Leggere le immagini'))),
          top(find.byKey(const ValueKey('engine.group.imageEngine'))),
          top(find.byType(ImageEngineDeck)),
          top(find.byType(HereticCard)),
          top(find.byType(LophiusCard)),
        ];
        expect(tops, orderedEquals([...tops]..sort()));
        expect(tops.toSet(), hasLength(tops.length));
        expect(_wideColumns, findsNothing);
        expect(find.text('Creare immagini'), findsNothing);
        expect(_isOpen(t, 'Modelli di Ollama'), isTrue);
        expect(find.byType(ProfileSummary), findsNothing);
      },
      size: const Size(800, 9000),
    );

    _testWideDesktop('«Tutti i modelli» brings «Modelli di Ollama» into view', (
      t,
    ) async {
      await _pumpTab(
        t,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        live: _ollamaUp,
      );
      await t.tap(find.byKey(const ValueKey('engine.allModels')));
      await t.pumpAndSettle();
      expect(
        t
            .getRect(find.byType(Scrollable).first)
            .contains(
              t.getTopLeft(find.byKey(const ValueKey('Modelli di Ollama'))),
            ),
        isTrue,
      );
    });

    // Review UX-9: the link only scrolled. The focus stayed on it, off
    // screen, Orca heard nothing, and a folded section stayed folded.
    _testWideDesktop('«Tutti i modelli» moves the focus into «Modelli di '
        'Ollama», and Orca hears it', (t) async {
      final heard = _hearing(t);
      await _pumpTab(
        t,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        live: _ollamaUp,
      );
      await t.tap(find.byKey(const ValueKey('engine.allModels')));
      await t.pumpAndSettle();
      expect(
        _focusInside(find.byKey(const ValueKey('Modelli di Ollama'))),
        isTrue,
      );
      expect(heard, contains('Modelli di Ollama'));
    });

    _testWideDesktop('narrow: «Tutti i modelli» opens «Modelli di Ollama» when '
        'it was folded, on its header', (t) async {
      await _pumpTab(
        t,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        live: _ollamaUp,
      );
      // Built, wherever it is in the long column.
      final header = find
          .descendant(
            of: find.widgetWithText(
              CollapsibleSection,
              'Modelli di Ollama',
              skipOffstage: false,
            ),
            matching: find.byType(InkWell, skipOffstage: false),
            skipOffstage: false,
          )
          .first;
      await t.ensureVisible(header);
      await t.pumpAndSettle();
      await t.tap(header);
      await t.pumpAndSettle();
      expect(_isOpen(t, 'Modelli di Ollama'), isFalse);
      final link = find.byKey(
        const ValueKey('engine.allModels'),
        skipOffstage: false,
      );
      await t.ensureVisible(link);
      await t.pumpAndSettle();
      await t.tap(link);
      await t.pumpAndSettle();
      expect(_isOpen(t, 'Modelli di Ollama'), isTrue);
      expect(_focusInside(header), isTrue);
    }, size: const Size(800, 2400));

    for (final (width, wide) in [(1200.0, true), (1199.0, false)]) {
      _testWideDesktop(
        '${width.toInt()} px: ${wide ? 'two columns' : 'one column'}, nothing '
        'overflows',
        (t) async {
          await _pumpTab(
            t,
            settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
          );
          expect(_wideColumns, wide ? findsWidgets : findsNothing);
          expect(t.takeException(), isNull);
        },
        size: Size(width, 9000),
      );
    }

    _testWideDesktop('Personalizzato remote: the amber note between the deck '
        'and Instradamento', (t) async {
      await _pumpTab(
        t,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://10.0.0.5:8000/v1',
          customModelName: 'gpt-oss:20b',
        ),
      );
      final note = t
          .getTopLeft(find.byKey(const ValueKey('engine.remoteNote')))
          .dy;
      expect(note, greaterThan(t.getBottomLeft(find.byType(EngineDeck)).dy));
      expect(
        note,
        lessThan(t.getTopLeft(find.byKey(const ValueKey('Instradamento'))).dy),
      );
    });
  });

  // 'detail chips render honest unknown size/VRAM' moved with the catalog
  // to «Modelli di Ollama» (ollama_model_shop_test.dart: «the picked
  // model's card»).

  // The model of each engine, «Prova la connessione» with its result, and
  // Personalizzato's address with its «Salva» live in the engine deck now:
  // their cases moved to widgets/ai/engine_deck/ (engine_model_section_,
  // engine_card_actions_ and engine_deck_test.dart).

  _testWideDesktop('nessuna «Cartella dei modelli» che non cambia niente: '
      'la leggeva solo `ollama pull`, e i modelli li salva il demone', (
    tester,
  ) async {
    // Un file scritto quando il campo c'era: la chiave è ancora lì, e la
    // pagina non deve farla rivivere.
    await _pumpTab(
      tester,
      settings: ExtendedAppSettings.fromJson({
        'aiBackendPreset': 'ollama',
        'ollamaModelsPath': '/data/ollama',
      }),
    );

    expect(find.text('Cartella dei modelli'), findsNothing);
    expect(find.widgetWithText(TextField, '/data/ollama'), findsNothing);
  });

  // La cartella dei modelli di Ollama non dice niente di un altro server.
  _testWideDesktop('Personalizzato verso un altro server: nessuna nota su '
      'OLLAMA_MODELS', (tester) async {
    await _pumpTab(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'custom',
        ollamaEndpoint: 'http://10.0.0.5:8000',
        customModelName: 'qwen3:32b',
      ),
    );

    expect(find.textContaining('OLLAMA_MODELS'), findsNothing);
  });

  group('l\'esito dell\'installazione sta con i suoi pulsanti', () {
    // Il «Registro» era una scheda in fondo alla pagina, con lo stesso nome
    // e la stessa icona del registro di DS4, e annunciava anche cose già
    // visibili («Motore cambiato…»).
    _testWideDesktop('cambiare motore non scrive niente da nessuna parte', (
      tester,
    ) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      );

      await tester.tap(find.text('Personalizzato'));
      await tester.pump();
      // Il pannello stava in fondo, e la lista costruisce solo ciò che si
      // vede: si va fino all'ultima riga prima di cercarlo.
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      for (var i = 0; i < 3; i++) {
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pump();
      }

      expect(find.textContaining('Motore cambiato'), findsNothing);
      expect(find.text('Registro'), findsNothing);
    });

    // Lo scaricamento di un modello non sta più qui: il suo esito resta in
    // «Modelli di Ollama», con lo scaricamento (il gruppo che segue).
    _testWideDesktop('l\'aggiornamento risponde dentro la sezione dei '
        'pulsanti di installazione', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        // «Aggiorna Ollama» c'è con Ollama che risponde.
        live: _ollamaUp,
        extra: [
          localAiInstallerProvider.overrideWithValue(const _FakeInstaller()),
        ],
      );

      // Il pulsante, «Aggiorna Ollama» o «Aggiorno Ollama…».
      final update = find.byWidgetPredicate(
        (w) => w is SettingsAction && w.label.startsWith('Aggiorn'),
      );
      await tester.scrollUntilVisible(
        find.text('Aggiorna Ollama'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiorna Ollama'));
      await tester.pump();
      await tester.pump();

      // La sezione per tipo, non per titolo: il titolo cambierà.
      final section = find.ancestor(
        of: update,
        matching: find.byType(CollapsibleSection),
      );
      expect(
        find.descendant(
          of: section,
          matching: find.text('Esito dell\'installazione'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: section, matching: find.text('installato')),
        findsOneWidget,
      );
      expect(find.text('Registro'), findsNothing);
    });

    // Nel layout stretto la sezione si apre e si chiude, e la lista smonta
    // ciò che esce dallo schermo: chi saliva a guardare la testata durante
    // uno scaricamento lungo, tornando giù trovava la sezione richiusa e
    // l'esito nascosto. Prima stava in una scheda sempre aperta.
    _testWideDesktop(
      'stretto: l\'esito resta in vista dopo essere saliti e ridiscesi',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          // «Aggiorna Ollama» c'è con Ollama che risponde.
          live: _ollamaUp,
          extra: [
            localAiInstallerProvider.overrideWithValue(const _FakeInstaller()),
          ],
        );
        final scrollable = find.byType(Scrollable).first;
        final list = tester.state<ScrollableState>(scrollable);
        // La sezione chiude ora il gruppo MODELLI, non più la pagina: si
        // scende fino a lei, non fino in fondo.
        Future<void> toSection() async {
          await tester.scrollUntilVisible(
            find.text('Installazione di Ollama'),
            300,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
        }

        await toSection();
        await tester.tap(find.text('Installazione di Ollama'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Aggiorna Ollama'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Aggiorna Ollama').hitTestable());
        await tester.pumpAndSettle();
        final esito = find.text('Esito dell\'installazione').hitTestable();
        expect(esito, findsOneWidget);

        list.position.jumpTo(0);
        await tester.pumpAndSettle();
        // Salita in cima la sezione esce dalla lista, che la smonta.
        expect(find.text('Installazione di Ollama'), findsNothing);
        await toSection();
        await tester.ensureVisible(find.text('Esito dell\'installazione'));
        await tester.pumpAndSettle();

        expect(esito, findsOneWidget);
      },
      // 800: sotto Breakpoints.wide, il layout a sezioni richiudibili.
      size: const Size(800, 900),
    );

    // La nota del motore spento manda a «Installazione di Ollama»: nel
    // layout stretto era una riga chiusa in fondo alla pagina, e chi ci
    // arrivava doveva ancora aprirla per trovare «Installa Ollama».
    _testWideDesktop('stretto, Ollama spento: la sezione si apre da sola', (
      tester,
    ) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      );
      // Chiude il gruppo MODELLI, non più la pagina: si scende fino a lei.
      await tester.scrollUntilVisible(
        find.text('Installazione di Ollama'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Installa Ollama'));
      await tester.pumpAndSettle();

      expect(find.text('Installa Ollama').hitTestable(), findsOneWidget);
    }, size: const Size(900, 900));
  });

  // L'ordine di lettura va per righe: da «Prova la connessione» Tab
  // passava alle righe di «Modelli», nella colonna di destra alla stessa
  // altezza, e tornava al motore decisioni solo dopo. Il motore decisioni
  // ora sta nella scheda Agente (agent_tab_test.dart), e «Prova la
  // connessione» nel mazzo dei motori, sopra le colonne: da lì Tab finisce
  // il mazzo ed entra nella colonna del motore, con l'instradamento.
  _testWideDesktop(
    'largo: Tab finisce la colonna del motore prima di passare ai modelli',
    (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:32b',
        ),
        installed: [
          OllamaModel(name: 'qwen3:32b', modifiedAt: DateTime(2026)),
          OllamaModel(name: 'llama3:8b', modifiedAt: DateTime(2026)),
        ],
      );
      await tester.pump();

      Focus.of(
        tester.element(find.text('Prova la connessione')),
      ).requestFocus();
      await tester.pump();

      String? firstReached;
      for (var i = 0; i < 40 && firstReached == null; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) continue;
        if (focused.findAncestorWidgetOfExactType<RoutingSection>() != null) {
          firstReached = 'Instradamento';
        } else if (_inRightColumn(focused)) {
          firstReached = 'destra';
        }
      }
      expect(firstReached, 'Instradamento');
    },
    size: const Size(1400, 900),
  );

  // Le due colonne sono due gruppi del fuoco: dal mazzo dei motori, in
  // cima, Tab finisce la colonna dell'instradamento — i progetti cloud,
  // senza un progetto, non hanno fermate — prima di entrare in quella
  // destra (le immagini), e solo dopo scende a «Modelli di Ollama», a tutta
  // larghezza sotto le due.
  _testWideDesktop(
    'largo: Tab va dal mazzo all\'instradamento, poi alle immagini a '
    'destra, e poi ai modelli di Ollama',
    (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
        qwenScript: true,
        installed: [
          OllamaModel(name: 'qwen3:32b', modifiedAt: DateTime(2026)),
          OllamaModel(name: 'llama3:8b', modifiedAt: DateTime(2026)),
        ],
        live: _ollamaUp,
      );
      await tester.pump();
      expect(_logRow, findsNothing);

      /// Il pezzo della scheda dove sta [focused], o null fuori da tutti.
      String? regionOf(BuildContext focused) {
        String? region;
        focused.visitAncestorElements((e) {
          final w = e.widget;
          region = switch (w) {
            EngineDeck() => 'motore',
            RoutingSection() => 'instradamento',
            Expanded(flex: 45) => 'immagini',
            OllamaModelsSection() => 'modelli',
            _ => null,
          };
          return region == null;
        });
        return region;
      }

      Focus.of(
        tester.element(find.text('Prova la connessione')),
      ).requestFocus();
      await tester.pump();

      final order = ['motore'];
      for (var i = 0; i < 200 && order.last != 'modelli'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        final region = focused == null ? null : regionOf(focused);
        if (region != null && region != order.last) order.add(region);
      }
      expect(order, ['motore', 'instradamento', 'immagini', 'modelli']);
    },
    // Alta: la lista costruisce tutta la scheda, e Tab la percorre intera.
    size: const Size(1400, 6000),
  );

  // Il registro di ogni motore si apre da «Log» nella sua card
  // (engine_card_actions_test.dart), e il binario di ds4 sostituito lo dice
  // la card stessa (engine_big_card_test.dart): la riga sotto
  // l'instradamento non c'è più, e la colonna del motore è l'instradamento
  // con i progetti cloud.
  group('la colonna del motore', () {
    // I progetti col motore cloud stanno nel gruppo del motore, accanto
    // all'instradamento: è un'eccezione a dove va una richiesta. Sotto di
    // loro, nella colonna destra, IMMAGINI (2026-12-14).
    _testWideDesktop('largo: i progetti cloud accanto all\'instradamento, '
        'in cima alla colonna destra', (tester) async {
      final home = Directory.systemTemp.createTempSync('tab_cloud');
      addTearDown(() => home.deleteSync(recursive: true));
      final store = CloudEngineStore(home: home.path)
        ..write(
          '/p/alfa',
          ProjectCloudEngine(
            provider: CloudProviderId.anthropic,
            model: 'claude-opus-5-5',
            acceptedAt: DateTime(2026, 11, 1),
          ),
        );
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        extra: _ds4Binary,
        ds4Script: true,
        cloudStore: store,
      );

      final section = find.widgetWithText(
        CollapsibleSection,
        'Progetti con motore cloud',
      );
      expect(_columnOf(tester, section), 45);
      expect(
        find.text('Si accende dal pannello «Motore AI» del progetto'),
        findsOneWidget,
      );
      final routing = find.widgetWithText(CollapsibleSection, 'Instradamento');
      expect(_columnOf(tester, routing), 55);
      // Accanto all'instradamento, alla stessa altezza, in cima alla sua
      // colonna; sotto di lei, nella stessa colonna, chi legge le immagini.
      expect(
        tester.getTopLeft(section).dy,
        moreOrLessEquals(tester.getTopLeft(routing).dy),
      );
      final images = find.byKey(const ValueKey('engine.group.images'));
      expect(_columnOf(tester, images), 45);
      expect(
        tester.getTopLeft(images).dy,
        greaterThan(tester.getBottomLeft(section).dy),
      );
      // Dopo la riga, MODELLI.
      final row = find.byKey(const ValueKey('engine.row.routing'));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('engine.group.models'))).dy,
        greaterThan(tester.getBottomLeft(row).dy),
      );
      expect(find.text('Anthropic · claude-opus-5-5'), findsOneWidget);
      expect(_logRow, findsNothing);
    }, size: const Size(1280, 4000));

    /// Brings [engine] up in the deck, then makes it the engine in use
    /// with «Usa questo motore».
    Future<void> use(WidgetTester tester, LocalAiBackend engine) async {
      final small = find.byKey(ValueKey('engine-tile-${engine.name}'));
      await tester.ensureVisible(small);
      await tester.pumpAndSettle();
      await tester.tap(small);
      await tester.pumpAndSettle();
      // In Ollama's list a tap on a model is the «Usa».
      final use = engine == LocalAiBackend.ollama
          ? find.byWidgetPredicate(
              (w) =>
                  w is EngineModelRow &&
                  '${w.key}'.contains('ollama-model.item'),
            )
          : find.byKey(const ValueKey('engine.use'));
      await tester.ensureVisible(use);
      await tester.pumpAndSettle();
      await tester.tap(use);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    // Passando da Ollama a DS4 il binario entrava al posto che era del
    // motore decisioni: senza una chiave ne ereditava lo stato chiuso, e
    // una sezione senza freccia restava chiusa per sempre. La sezione
    // chiusa che il cambio non deve aprire resta «Leggere le immagini».
    _testWideDesktop(
      'stretto: passando a DS4 «Leggere le immagini» resta chiusa',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          extra: _ds4Binary,
          ds4Script: true,
        );
        await use(tester, LocalAiBackend.ds4);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AIServicesTab)),
        );
        expect(container.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
        expect(
          _isOpen(tester, 'Leggere le immagini'),
          isFalse,
          reason:
              '«Leggere le immagini» non eredita lo stato di un\'altra '
              'sezione',
        );
      },
      // Alta abbastanza perché tutto stia a schermo: una sezione chiusa
      // non si tocca perché è chiusa, non perché è fuori vista.
      size: const Size(800, 5000),
    );

    // Il verso opposto: tornando a Ollama la sezione chiusa resta chiusa.
    _testWideDesktop(
      'stretto: tornando a Ollama «Leggere le immagini» non si apre da '
      'sola',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            ollamaModelName: 'qwen3:8b',
          ),
          extra: _ds4Binary,
          ds4Script: true,
        );
        expect(_isOpen(tester, 'Leggere le immagini'), isFalse);

        await use(tester, LocalAiBackend.ollama);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AIServicesTab)),
        );
        expect(
          container.read(extendedSettingsProvider).aiBackendPreset,
          'ollama',
        );
        expect(_isOpen(tester, 'Leggere le immagini'), isFalse);
      },
      size: const Size(800, 5000),
    );
  });

  // Il campo vision aveva un titolo tutto suo, «MODELLO VISION
  // (immagini)», maiuscolo e spaziato come un occhiello, con un'icona
  // Material, e il testo mostrava i backtick di `ollama pull`. Poi le due
  // sezioni del gruppo si chiamavano «Modello per le immagini» e
  // «Immagini»: due modelli diversi, uno che legge e uno che crea, con nomi
  // che non lo dicevano (spec 2026-11-20-images-settings, «Layout»). Ora un
  // verbo per titolo.
  group('le immagini: due lavori, un verbo per titolo', () {
    Finder section(String title) => find.byWidgetPredicate(
      (w) => w is CollapsibleSection && w.title == title,
    );
    Finder header() => find.byKey(const ValueKey('engine.group.images'));
    Finder strip() => find.byKey(const ValueKey('images.machine'));

    // «Creare immagini» non c'è più: crearle è il motore delle immagini,
    // con il suo gruppo e il suo mazzo (spec 2026-11-23-image-engine-deck,
    // §6). IMMAGINI tiene chi le legge, e lo dice.
    _testWideDesktop('largo: «Leggere le immagini», con icona e sottotitolo, '
        'testo senza Markdown; «Creare immagini» non c\'è più', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      );

      expect(find.text('MODELLO VISION (immagini)'), findsNothing);
      for (final old in [
        'Modello per le immagini',
        'Immagini',
        'Creare immagini',
      ]) {
        expect(section(old), findsNothing, reason: old);
      }
      expect(find.text('Modello per le immagini'), findsNothing);
      expect(
        tester.widget<SettingsGroupHeader>(header()).description,
        'Chi legge le immagini che alleghi in chat. Per crearle c\'è il '
        'motore delle immagini.',
      );
      for (final (title, icon, subtitle) in [
        (
          'Leggere le immagini',
          AppIcons.visibilityOn,
          'Chi guarda le immagini che alleghi in chat',
        ),
      ]) {
        expect(section(title), findsOneWidget, reason: title);
        // La chiave segue il titolo: aperta o chiusa è uno stato suo.
        expect(find.byKey(ValueKey(title)), findsOneWidget, reason: title);
        expect(
          find.descendant(of: section(title), matching: find.byIcon(icon)),
          findsOneWidget,
          reason: title,
        );
        expect(
          find.descendant(of: section(title), matching: find.text(subtitle)),
          findsOneWidget,
          reason: title,
        );
      }
      expect(find.textContaining('`'), findsNothing);
      // Who reads attached images now, at the top of the section; the old
      // prose with a fixed `ollama pull qwen2.5vl:7b` is gone.
      final status = find.byKey(const ValueKey('reading.status'));
      await tester.ensureVisible(status);
      await tester.pump();
      expect(status.hitTestable(), findsOneWidget);
      expect(find.textContaining('qwen2.5vl'), findsNothing);
      // Tall: the engine deck stands above the two columns.
    }, size: const Size(1280, 4000));

    // Il modello vision lo serve sempre Ollama: con DS4 la sezione
    // «Modelli» diventa una nota sul modello fisso, e il campo non deve
    // sparire con lei.
    _testWideDesktop(
      'stretto, con DS4: chiusa, e aprendola c\'è il campo',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        );

        // Sotto i quattro motori la lista non l'ha ancora costruita.
        await tester.scrollUntilVisible(
          find.text('Leggere le immagini'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(section('Leggere le immagini'), findsOneWidget);
        final status = find.byKey(const ValueKey('reading.status'));
        expect(status.hitTestable(), findsNothing);

        await tester.ensureVisible(find.text('Leggere le immagini'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Leggere le immagini'));
        await tester.pumpAndSettle();
        expect(find.byType(ReadingImagesSection), findsOneWidget);
        await tester.ensureVisible(status);
        await tester.pumpAndSettle();
        expect(status.hitTestable(), findsOneWidget);
      },
      // 800: sotto Breakpoints.wide, il layout a sezioni richiudibili.
      size: const Size(800, 1400),
    );

    // Nel layout stretto la sezione nasce chiusa, nel largo sempre aperta
    // nella colonna di destra della riga MODELLI | IMMAGINI; in tutti e due
    // la striscia della macchina sta subito sotto l'intestazione IMMAGINI,
    // prima della sezione: sono i fatti su cui si giudicano i modelli.
    for (final (width, wide) in [(1400.0, true), (720.0, false)]) {
      _testWideDesktop(
        '${wide ? 'largo' : 'stretto'}: la macchina sotto IMMAGINI, la '
        'sezione ${wide ? 'aperta a destra' : 'chiusa'}',
        (tester) async {
          await _pumpTab(
            tester,
            settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
          );

          expect(header(), findsOneWidget);
          expect(strip(), findsOneWidget);
          double top(Finder f) => tester.getTopLeft(f).dy;
          // Subito sotto: niente fra l'intestazione e la striscia.
          expect(
            top(strip()),
            moreOrLessEquals(tester.getBottomLeft(header()).dy, epsilon: 1),
          );
          expect(tester.getTopLeft(strip()).dx, tester.getTopLeft(header()).dx);
          for (final title in ['Leggere le immagini']) {
            expect(
              top(section(title)),
              greaterThanOrEqualTo(tester.getBottomLeft(strip()).dy),
              reason: title,
            );
            expect(_isOpen(tester, title), wide, reason: title);
            expect(_columnOf(tester, section(title)), wide ? 45 : null);
          }
          expect(_columnOf(tester, strip()), wide ? 45 : null);
        },
        size: Size(width, 9000),
      );
    }
  });

  // La scheda più lunga era l'unica senza occhielli di gruppo, mentre
  // Voce e Generali li hanno: nel layout stretto sette righe chiuse tutte
  // uguali, una dopo l'altra. Poi i gruppi furono cinque, col solo nome
  // (PARAMETRI DEL MODELLO, MANUTENZIONE): poi i quattro della spec
  // 2026-11-19-settings-ia, ognuno con la riga che dice a cosa risponde; ora
  // cinque, col motore delle immagini subito sotto il motore (spec
  // 2026-11-23-image-engine-deck, §6); poi sei, con l'officina dei modelli
  // (Heretic) sotto il motore delle immagini (spec 2026-12-05-heretic).
  group('la scheda Motore raggruppa le sezioni come dice la spec', () {
    // L'ordine del 2026-12-14: il motore, i suoi modelli e chi legge le
    // immagini, poi i programmi della GPU che non rispondono in chat.
    // COME RISPONDE sta nella scheda Agente.
    const motore = ('MOTORE', 'Quale programma risponde, e dove.');
    const modelli = (
      'MODELLI',
      'Installare Ollama, scaricare modelli, vedere cosa c\'è sul disco.',
    );
    const immagini = (
      'IMMAGINI',
      'Chi legge le immagini che alleghi in chat. Per crearle c\'è il '
          'motore delle immagini.',
    );
    const motoreImmagini = (
      'MOTORE DELLE IMMAGINI',
      'Il programma che crea immagini e video sulla tua GPU, e cosa sa '
          'fare.',
    );
    const officina = (
      'OFFICINA DEI MODELLI',
      'Programmi che cambiano un modello, o ci guardano dentro, senza '
          'addestrarlo.',
    );
    // Nel layout largo IMMAGINI sta nella colonna destra accanto
    // all'instradamento, quindi prima di MODELLI nell'ordine del codice.
    const narrowGroups = [motore, modelli, immagini, motoreImmagini, officina];
    const wideGroups = [motore, immagini, modelli, motoreImmagini, officina];

    Finder header(String label) =>
        find.widgetWithText(SettingsGroupHeader, label);
    // Per titolo: «Immagini» è anche una riga dell'instradamento.
    Finder section(String title) => find.byWidgetPredicate(
      (w) => w is CollapsibleSection && w.title == title,
    );

    /// Le intestazioni, con le parole della spec e nel loro ordine; nessun
    /// occhiello nudo, nessun gruppo di prima.
    void expectHeaders(WidgetTester tester, List<(String, String)> groups) {
      final headers = tester
          .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
          .toList();
      expect([for (final h in headers) (h.label, h.description)], groups);
      for (final (label, description) in groups) {
        expect(
          find.descendant(of: header(label), matching: find.text(description)),
          findsOneWidget,
          reason: label,
        );
      }
      expect(find.byType(SettingsSectionLabel), findsNothing);
      for (final old in [
        'PARAMETRI DEL MODELLO',
        'MANUTENZIONE',
        'AGENTI',
        'COME RISPONDE',
      ]) {
        expect(find.text(old), findsNothing, reason: old);
      }
    }

    _testWideDesktop(
      'stretto: cinque gruppi, in ordine, ogni sezione nel suo',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );

        expectHeaders(tester, narrowGroups);
        double top(Finder f) => tester.getTopLeft(f).dy;
        final tops = [for (final (g, _) in narrowGroups) top(header(g))];
        expect(tops, orderedEquals([...tops]..sort()));
        expect(top(find.byType(EngineDeck)), greaterThan(tops[0]));
        expect(top(section('Instradamento')), lessThan(tops[1]));
        expect(top(section('Progetti con motore cloud')), lessThan(tops[1]));
        // «Modelli» non c'è più: il modello di ogni motore sta nella sua
        // card.
        expect(section('Modelli'), findsNothing);
        for (final s in ['Modelli di Ollama', 'Installazione di Ollama']) {
          expect(top(section(s)), greaterThan(tops[1]), reason: s);
          expect(top(section(s)), lessThan(tops[2]), reason: s);
        }
        expect(section('Creare immagini'), findsNothing);
        expect(top(section('Leggere le immagini')), greaterThan(tops[2]));
        expect(top(section('Leggere le immagini')), lessThan(tops[3]));
        expect(top(find.byType(ImageEngineDeck)), greaterThan(tops[3]));
        expect(top(find.byType(ImageEngineDeck)), lessThan(tops[4]));
        // Heretic, nell'officina, in fondo.
        expect(top(find.byType(HereticCard)), greaterThan(tops[4]));
        expect(find.byType(ProfileSummary), findsNothing);
      },
      // Alta abbastanza perché la lista costruisca anche il fondo.
      size: const Size(720, 9000),
    );

    _testWideDesktop(
      'largo: IMMAGINI accanto all\'instradamento; MODELLI, MOTORE DELLE '
      'IMMAGINI e OFFICINA a tutta larghezza sotto',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );

        expectHeaders(tester, wideGroups);
        expect(_columnOf(tester, header('MOTORE')), isNull);
        expect(_columnOf(tester, find.byType(EngineDeck)), isNull);
        expect(_columnOf(tester, find.byType(RoutingSection)), 55);
        expect(_columnOf(tester, header('IMMAGINI')), 45);
        expect(_columnOf(tester, header('MODELLI')), isNull);
        expect(_columnOf(tester, header('MOTORE DELLE IMMAGINI')), isNull);
        expect(_columnOf(tester, find.byType(ImageEngineDeck)), isNull);
        expect(_columnOf(tester, header('OFFICINA DEI MODELLI')), isNull);
        expect(_columnOf(tester, find.byType(HereticCard)), isNull);
        double top(Finder f) => tester.getTopLeft(f).dy;
        expect(
          top(section('Leggere le immagini')),
          greaterThan(top(header('IMMAGINI'))),
        );
        // MODELLI sotto tutte e due le colonne.
        for (final column in _wideColumns.evaluate()) {
          expect(
            top(header('MODELLI')),
            greaterThan(tester.getBottomLeft(find.byWidget(column.widget)).dy),
          );
        }
        expect(
          top(header('MOTORE DELLE IMMAGINI')),
          greaterThan(tester.getBottomLeft(section('Modelli di Ollama')).dy),
        );
        expect(
          top(find.byType(HereticCard)),
          greaterThan(tester.getBottomLeft(find.byType(ImageEngineDeck)).dy),
        );
        expect(section('Modelli'), findsNothing);
      },
      size: const Size(1400, 8200),
    );
  });

  // Nel layout stretto, a sezioni chiuse, l'icona e il titolo sono tutto
  // ciò che si vede: «Modelli per agente» e «Server MCP» avevano lo
  // stesso robot, una dopo l'altra, e altre icone dicevano altro
  // (l'impaginazione per l'osservabilità, le scintille per i consigliati,
  // un ingranaggio per il sistema operativo, un pacco per la dimensione).
  group('ogni sezione ha la sua icona, e le icone dicono quello che '
      'mostrano', () {
    _testWideDesktop(
      'stretto: nessuna icona ripetuta fra le testate',
      (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );

        final sections = tester
            .widgetList<CollapsibleSection>(find.byType(CollapsibleSection))
            .toList();
        final icons = [for (final s in sections) s.icon];
        // Erano undici: l'editor del profilo e le tre sezioni sotto di lui
        // sono nella pagina dei parametri, dove la stessa regola vale
        // (model_params_page_test.dart); «Creare immagini» è diventata il
        // mazzo del motore delle immagini, che non è una sezione. «Come risponde» è nella scheda Agente.
        expect(icons.length, greaterThanOrEqualTo(5));
        expect(icons.toSet().length, icons.length);
        // L'icona dell'osservabilità («non l'impaginazione») si controlla
        // dove la sezione sta ora: la scheda Sistema (system_tab_test.dart).
      },
      // Alta abbastanza perché la lista costruisca anche il fondo.
      size: const Size(720, 9000),
    );

    // 'i consigliati col pollice, dimensione col disco, quantizzazione con
    // l'info' moved with the recommended models and the catalog to «Modelli
    // di Ollama» (ollama_model_shop_test.dart): the size and the
    // quantization are on the card of the model picked there.
  });

  // «Ricerca» (e browser, server MCP) sta nella scheda Strumenti: le sue
  // prove sono in tools_tab_test.dart.

  // COME RISPONDE: con cosa gira ogni uso, e la riga verso la pagina dove lo
  // si cambia. Dal 2026-12-14 nella scheda Agente, accanto a SQUADRA: le
  // prove restano qui, coi finti del motore che il riepilogo legge. L'editor del profilo e le tre sezioni chiuse sotto di lui
  // (Avanzato, Anteprima, Prova) erano qui, nel gruppo PARAMETRI DEL
  // MODELLO: ora sono nella pagina «Parametri del modello», e le loro prove
  // in screens/pages/model_params_page_test.dart. Qui resta il riepilogo,
  // ultimo gruppo della scheda come nella spec, a tutta larghezza in quello
  // largo.
  group('COME RISPONDE: il riepilogo e la riga verso i parametri', () {
    Future<void> checkGroup(WidgetTester tester, {required bool wide}) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        tab: const AgentTab(),
      );

      final sections = tester
          .widgetList<CollapsibleSection>(find.byType(CollapsibleSection))
          .toList();
      final titles = [for (final s in sections) s.title];
      final summary = titles.indexOf('Come risponde, uso per uso');
      // L'ultima sezione della scheda Agente, dopo la squadra.
      expect(summary, titles.length - 1);
      expect(summary, greaterThan(titles.indexOf('Modelli per agente')));
      // Le manopole sono già dell'Autonomia, nella stessa scheda.
      expect(sections[summary].icon, AppIcons.responseProfiles);
      // Dice cosa aggiungono le righe, non quello che l'occhiello del
      // gruppo ha appena detto.
      expect(
        sections[summary].subtitle,
        'Una riga per uso: chi risponde e quanto può durare sul motore di '
        'adesso. Tocca un uso per cambiarne il profilo',
      );
      final group = tester.widget<SettingsGroupHeader>(
        find.byKey(const ValueKey('agent.group.response')),
      );
      expect(
        sections[summary].subtitle,
        isNot(startsWith(group.description.replaceAll('.', ''))),
      );
      // Aperto, e senza freccia: è il gruppo, non il suo dettaglio.
      expect(sections[summary].collapsible, isFalse);
      // Cinque righe, una per profilo.
      for (final id in ModelProfileId.values) {
        expect(find.byKey(Key('params-row-${id.name}')), findsOneWidget);
      }

      // L'editor e le tre sezioni sotto di lui sono nella pagina.
      for (final type in [
        ProfileEditor,
        EngineAdvanced,
        RequestPreview,
        ParamProbePanel,
      ]) {
        expect(find.byType(type), findsNothing, reason: '$type');
      }
      for (final title in [
        'Avanzato per motore',
        'Anteprima della richiesta',
        'Prova sul motore',
      ]) {
        expect(find.text(title), findsNothing, reason: title);
      }
      expect(find.textContaining('Profilo: '), findsNothing);

      // La riga verso la pagina, subito sotto il riepilogo.
      expect(_paramsRow, findsOneWidget);
      final row = tester.widget<SettingsLinkRow>(_paramsRow);
      expect(row.title, 'Parametri del modello');
      expect(row.icon, AppIcons.edit);
      final summaryRect = tester.getRect(find.byType(ProfileSummary));
      expect(tester.getTopLeft(_paramsRow).dy, greaterThan(summaryRect.bottom));
      expect(tester.getTopLeft(_paramsRow).dx, lessThan(summaryRect.left));

      // Nella colonna destra nel layout largo, sotto la squadra; nella
      // colonna leggibile in quello stretto.
      if (wide) {
        final team = tester.getRect(find.byType(AgentModelsSection));
        expect(summaryRect.left, moreOrLessEquals(team.left, epsilon: 20));
        expect(summaryRect.top, greaterThan(team.bottom));
        expect(
          summaryRect.left,
          greaterThan(tester.getRect(find.byType(AutopilotCard)).right),
        );
      } else {
        expect(summaryRect.width, lessThan(Breakpoints.readableForm));
      }
    }

    _testWideDesktop(
      'largo: nella colonna destra, sotto la squadra',
      (tester) => checkGroup(tester, wide: true),
      size: const Size(1400, 4000),
    );

    _testWideDesktop(
      'stretto: dopo la squadra, il riepilogo aperto e la riga',
      (tester) => checkGroup(tester, wide: false),
      size: const Size(720, 9000),
    );

    _testWideDesktop('la riga apre la pagina sul profilo scelto, ed Esc torna '
        'alla scheda', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        tab: const AgentTab(),
      );

      await _tapAndSettle(tester, _paramsRow);
      expect(find.byType(ModelParamsPage), findsOneWidget);
      expect(find.text('Parametri del modello'), findsOneWidget);
      expect(find.text('Profilo: Chat'), findsOneWidget);

      await _escape(tester);
      expect(find.byType(ModelParamsPage), findsNothing);
      expect(_paramsRow.hitTestable(), findsOneWidget);
    }, size: const Size(1400, 2400));

    _testWideDesktop('la riga si apre anche da tastiera', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        tab: const AgentTab(),
      );
      await _reveal(tester, _paramsRow);

      // Il fuoco dell'onda della riga: il titolo sta sotto di lei.
      Focus.of(
        tester.element(
          find.descendant(
            of: _paramsRow,
            matching: find.text('Parametri del modello'),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byType(ModelParamsPage), findsOneWidget);
    }, size: const Size(1400, 2400));

    // Prima il tocco apriva il profilo nell'editor sotto il riepilogo: ora
    // l'editor è nella pagina, e il tocco la apre su quel profilo.
    for (final (layout, size) in [
      ('largo', const Size(1400, 2400)),
      ('stretto', const Size(800, 2400)),
    ]) {
      _testWideDesktop('$layout: un tocco su una riga sceglie il profilo e '
          'apre la pagina su di lui', (tester) async {
        await _pumpTab(
          tester,
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          tab: const AgentTab(),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgentTab)),
        );

        await _tapAndSettle(
          tester,
          find.byKey(const Key('params-row-research')),
        );

        expect(
          container.read(selectedModelProfileProvider),
          ModelProfileId.research,
        );
        expect(find.byType(ModelParamsPage), findsOneWidget);
        expect(find.text('Profilo: Ricerca'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('params-editor')),
            matching: find.textContaining('Approfondisci: le domande'),
          ),
          findsOneWidget,
        );

        await _escape(tester);
        expect(find.byType(ModelParamsPage), findsNothing);
      }, size: size);
    }

    // La pagina si apriva in cima, sulle stesse cinque righe: a 1280×720
    // dell'editor si vedeva solo il titolo. Chi tocca una riga viene per
    // quel profilo; chi tocca «Parametri del modello» parte dalla scelta.
    _testWideDesktop('una riga del riepilogo apre la pagina sull\'editor, la '
        'riga «Parametri del modello» dall\'alto', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        tab: const AgentTab(),
      );
      Finder pageList() => find
          .descendant(
            of: find.byType(ModelParamsPage),
            matching: find.byType(Scrollable),
          )
          .first;

      await _tapAndSettle(tester, find.byKey(const Key('params-row-agent')));
      final title = find.text('Profilo: Agente');
      expect(title.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(title).dy - tester.getRect(pageList()).top,
        lessThan(60),
      );
      await _escape(tester);

      await _tapAndSettle(tester, _paramsRow);
      expect(tester.state<ScrollableState>(pageList()).position.pixels, 0);
      expect(
        find
            .descendant(
              of: find.byType(ModelParamsPage),
              matching: find.byKey(const Key('params-row-chat')),
            )
            .hitTestable(),
        findsOneWidget,
      );
    }, size: const Size(1280, 720));

    // La pagina si apre sul profilo scelto adesso, non su quello con cui
    // si era aperta la prima volta.
    _testWideDesktop('tornati alla scheda, un\'altra riga apre la pagina sul '
        'suo profilo, non su quello di prima', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        tab: const AgentTab(),
      );

      await _tapAndSettle(tester, find.byKey(const Key('params-row-research')));
      expect(find.text('Profilo: Ricerca'), findsOneWidget);
      await _escape(tester);

      await _tapAndSettle(tester, find.byKey(const Key('params-row-agent')));
      expect(find.byType(ModelParamsPage), findsOneWidget);
      expect(find.text('Profilo: Agente'), findsOneWidget);
      expect(find.text('Profilo: Ricerca'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('params-editor')),
          matching: find.textContaining('Ogni passo della modalità Agente'),
        ),
        findsOneWidget,
      );
      await _escape(tester);

      // E la riga «Parametri del modello» apre l'ultimo scelto.
      await _tapAndSettle(tester, _paramsRow);
      expect(find.text('Profilo: Agente'), findsOneWidget);
    }, size: const Size(1400, 2400));

    // Un cambio fatto nella pagina passa dalle impostazioni: il riepilogo
    // della scheda lo mostra appena si torna, senza ricaricare niente.
    _testWideDesktop('un cambio nella pagina si vede nel riepilogo, tornati '
        'alla scheda', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        tab: const AgentTab(),
      );
      String chatDetail() =>
          (tester.widget(find.byKey(const Key('params-row-chat-detail')))
                  as Text)
              .data!;
      expect(chatDetail(), isNot(contains('tempo massimo 5${_n}min')));

      await _tapAndSettle(tester, _paramsRow);
      await _reveal(tester, find.byKey(const Key('time-limit-300')));
      await tester.tap(find.byKey(const Key('time-limit-300')));
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ModelParamsPage)),
      );
      expect(
        container
            .read(extendedSettingsProvider)
            .modelProfiles
            .profileFor(ModelProfileId.chat)
            .timeLimit,
        const Duration(minutes: 5),
      );
      // Il riepilogo in cima alla pagina lo segue già.
      expect(chatDetail(), contains('tempo massimo 5${_n}min'));

      await _escape(tester);
      expect(find.byType(ModelParamsPage), findsNothing);
      expect(chatDetail(), contains('tempo massimo 5${_n}min'));
      // Tall enough for the whole tab: the summary is read where it is
      // seen, and the deck grows with its notes (the engine in use down
      // names its reserve); the image engine's deck stands above the
      // MODELLI | IMMAGINI row.
    }, size: const Size(1400, 4600));
  });

  // «Il tuo sistema» bilanciava le due colonne: a sinistra con Ollama,
  // dove a destra c'è la lista lunga dei modelli; a destra con DS4, dove a
  // sinistra ci sono i registri. È andato nella scheda Sistema
  // (system_tab_test.dart): le colonne restano, il motore a sinistra (col
  // registro, quando c'è) e i modelli e le immagini a destra, qualunque sia
  // il motore.
  group('le colonne del layout largo', () {
    // Sopra la scheda, nell'app, c'è una testata fissa (barra del titolo,
    // striscia delle schede) che non scorre. Per l'ordine di lettura le due
    // colonne, scorse in su, stavano nella sua stessa fascia: Tab passava
    // da «Registro del motore», l'ultima voce della colonna sinistra, alle
    // schede in alto, e solo dopo alla colonna destra; e la prima voce della
    // destra, ormai sopra lo schermo, prendeva il fuoco senza vedersi.
    // Nella riga dell'instradamento: l'instradamento a sinistra, i progetti
    // cloud, la macchina e il lettore a destra.
    _testWideDesktop('Tab finisce la colonna sinistra e passa alla destra, '
        'senza la testata in mezzo, e ogni voce delle colonne si vede', (
      tester,
    ) async {
      const header = ValueKey('testata');
      await tester.pumpWidget(
        ProviderScope(
          overrides: _tabOverrides(
            settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
            extra: _ds4Binary,
            ds4Script: true,
          ),
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Come la barra del titolo e la striscia delle schede:
                  // pulsanti da un bordo all'altro, fermi sopra la scheda.
                  Row(
                    key: header,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final name in ['marchio', 'Motore', 'Agente', '×'])
                        TextButton(onPressed: () {}, child: Text(name)),
                    ],
                  ),
                  const Expanded(child: AIServicesTab()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      Rect rectOf(Finder f) => tester.getRect(f);
      final headerRect = rectOf(find.byKey(header));
      // Also below the screen.
      Rect column(int flex) => rectOf(
        find.descendant(
          of: find.byKey(
            const ValueKey('engine.row.routing'),
            skipOffstage: false,
          ),
          matching: find.byWidgetPredicate(
            (w) => w is Expanded && w.flex == flex,
            skipOffstage: false,
          ),
          skipOffstage: false,
        ),
      );
      final viewport = rectOf(
        find
            .descendant(
              of: find.byType(AIServicesTab),
              matching: find.byType(Scrollable),
            )
            .first,
      );

      // Il giro di Tab, voce per voce: in quale zona sta ogni fermata.
      final zones = <String>[];
      for (var i = 0; i < 90; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final node = FocusManager.instance.primaryFocus!;
        final r = node.rect;
        final String zone;
        if (headerRect.contains(r.center)) {
          zone = 'testata';
        } else if (column(55).contains(r.center)) {
          zone = 'sinistra';
        } else if (column(45).contains(r.center)) {
          zone = 'destra';
        } else {
          zone = 'altro';
        }
        if (zone == 'sinistra' || zone == 'destra') {
          expect(
            viewport.overlaps(r),
            isTrue,
            reason: 'fermata $i, $zone: $r fuori da $viewport',
          );
        }
        if (zones.isEmpty || zones.last != zone) zones.add(zone);
        if (zones.where((z) => z == 'destra').isNotEmpty && zone != 'destra') {
          break;
        }
      }

      final left = zones.indexOf('sinistra');
      final right = zones.indexOf('destra');
      expect(left, isNot(-1), reason: '$zones');
      expect(right, left + 1, reason: 'dopo la sinistra, la destra: $zones');
      expect(
        zones.where((z) => z == 'sinistra').length,
        1,
        reason: 'la colonna sinistra in un passaggio solo: $zones',
      );
    }, size: const Size(1280, 800));

    // Where each section sits, and the 1200-pixel edge of the two columns:
    // «Motore with the deck» at the top of this file.

    // La colonna destra teneva anche l'elenco dei modelli di Ollama, che
    // cresce con quello che c'è sul disco: con Qwen e otto modelli in
    // Ollama finiva più di mille pixel sotto la sinistra, che restava
    // vuota. Ora l'elenco sta sotto le colonne: il disco di Ollama non
    // allunga più la colonna destra, qualunque sia il motore.
    for (final preset in ['llamacpp', 'ollama']) {
      _testWideDesktop('$preset: i modelli sul disco di Ollama non allungano '
          'la colonna destra', (tester) async {
        Future<(double, double)> measure(
          List<OllamaInstalledModel> disk,
        ) async {
          await _pumpTab(
            tester,
            settings: ExtendedAppSettings(aiBackendPreset: preset),
            extra: [ollamaInventoryProvider.overrideWith((ref) async => disk)],
            qwenScript: true,
            live: _ollamaUp,
          );
          await tester.pump(const Duration(milliseconds: 100));
          // Its height: the deck above it grows with Ollama's models when
          // Ollama is the engine looked at, and moves the columns down. The
          // right column of the route row.
          final right = tester
              .getSize(
                find.descendant(
                  of: find.byKey(const ValueKey('engine.row.routing')),
                  matching: find.byWidgetPredicate(
                    (w) => w is Expanded && w.flex == 45,
                  ),
                ),
              )
              .height;
          final list = tester
              .getSize(
                find.byWidgetPredicate(
                  (w) =>
                      w is CollapsibleSection && w.title == 'Modelli di Ollama',
                ),
              )
              .height;
          return (right, list);
        }

        final (emptyRight, emptyList) = await measure(const []);
        // Una scheda nuova, col suo ProviderScope: gli override di quello di
        // prima non si riscrivono.
        await tester.pumpWidget(const SizedBox());
        final (fullRight, fullList) = await measure([
          for (var i = 0; i < 8; i++)
            OllamaInstalledModel(
              name: 'modello-$i:32b',
              sizeBytes: 20 * 1024 * 1024 * 1024,
              family: 'qwen3',
              parameterSize: '32.8B',
              quantization: 'Q4_K_M',
              capabilities: const ['completion', 'tools'],
              contextLength: 40960,
            ),
        ]);

        // L'elenco è cresciuto, la colonna no.
        expect(fullList, greaterThan(emptyList + 300));
        expect(fullRight, moreOrLessEquals(emptyRight));
      }, size: const Size(1280, 9000));
    }
  });

  // «Servizi cloud» su Linux diceva quasi sempre «nessuno»: la sezione non
  // c'è più, e la sua sola informazione vera — un Personalizzato fuori da
  // questa macchina — è una nota ambra sotto la testata del motore. Fuori
  // da Linux la scheda dice la stessa frase in «Dove gira l'AI».
  group('dove gira l\'AI', () {
    const note = ValueKey('engine.remoteNote');

    // The section stood near the bottom of the tab, and the list builds
    // lazily: at 1280×900 the bottom of the tab was never built, so these
    // checks passed whether or not the section was there. Tall enough that
    // the whole tab is built, and checked to be.
    _testWideDesktop('no «Setup» that saves a key into the void, and no '
        '«Servizi cloud» section saying «none» on Linux', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );

      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .maxScrollExtent,
        0,
        reason: 'the whole tab is built',
      );
      expect(find.text('Servizi cloud'), findsNothing);
      expect(find.text('Setup'), findsNothing);
      expect(find.text('OpenAI'), findsNothing);
      expect(find.byKey(note), findsNothing);
    }, size: const Size(1280, 6000));

    // «Nessun dato che esce» era scritto sempre, anche con Personalizzato
    // puntato su un server di un altro: lì la promessa è falsa. I preset
    // restano in locale per scelta; l'indirizzo scritto a mano no.
    Future<void> pumpCustom(WidgetTester tester, String endpoint) => _pumpTab(
      tester,
      settings: ExtendedAppSettings(
        aiBackendPreset: 'custom',
        ollamaEndpoint: endpoint,
      ),
    );

    // The amber note under the deck, before the route: «Motore with the
    // deck» at the top of this file.

    _testWideDesktop('personalizzato in loopback: nessuna nota', (
      tester,
    ) async {
      await pumpCustom(tester, 'http://127.0.0.1:8000');

      expect(find.textContaining('non è su questa macchina'), findsNothing);
      expect(find.byKey(note), findsNothing);
      expect(find.text('Un server fuori da questa macchina'), findsNothing);
    });

    for (final (endpoint, remote) in [
      ('https://api.example.com', true),
      ('http://127.0.0.1:8000', false),
    ]) {
      testWidgets('fuori da Linux, personalizzato '
          '${remote ? 'remoto' : 'in loopback'}: «Dove gira l\'AI» dice la '
          'stessa frase', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await pumpCustom(tester, endpoint);

          expect(find.text('Dove gira l\'AI'), findsOneWidget);
          final warning = find.textContaining('non è su questa macchina');
          if (remote) {
            expect(find.textContaining('nessun dato che esce'), findsNothing);
            expect(warning, findsOneWidget);
            expect(tester.widget<Text>(warning).style?.color, HudTheme.amber);
            expect(
              find.text('Un server fuori da questa macchina'),
              findsOneWidget,
            );
          } else {
            expect(find.textContaining('nessun dato che esce'), findsOneWidget);
            expect(warning, findsNothing);
            expect(
              find.text('Un server fuori da questa macchina'),
              findsNothing,
            );
            expect(find.text('Solo su questa macchina'), findsOneWidget);
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  });

  // Trovare e scaricare un modello sta in «Modelli di Ollama»
  // (ollama_model_shop_test.dart, dove sono passati i casi di questo
  // gruppo): l'installazione tiene Installa e Aggiorna, e l'esito di uno
  // scaricamento resta con lo scaricamento.
  group('the downloads live in «Modelli di Ollama»', () {
    _testWideDesktop('«Installazione di Ollama» keeps only Installa and '
        'Aggiorna', (t) async {
      await _pumpTab(
        t,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:32b',
        ),
        live: _ollamaUp,
      );
      final install = find.byKey(const ValueKey('Installazione di Ollama'));
      expect(
        find.descendant(of: install, matching: find.text('Aggiorna Ollama')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: install,
          matching: find.byWidgetPredicate(
            (w) => w is SettingsAction && w.label.startsWith('Scarica'),
          ),
        ),
        findsNothing,
      );
      // Tall: the installation opens MODELLI, under the two decks.
    }, size: const Size(1280, 4000));

    _testWideDesktop('a download\'s outcome stays with the shop, not under '
        'the installation', (t) async {
      await _pumpTab(
        t,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:32b',
        ),
        live: _ollamaUp,
        recommended: [_catalogEntry('mistral:7b')],
        pullClient: _pullDone(),
      );
      // Under the columns: built, but off screen until brought into view.
      // With Ollama in use a recommended pull becomes the chat model, and
      // its button and outcome say so (review UX-3).
      const tip = 'Scarica mistral:7b con Ollama e usalo nella chat';
      await t.ensureVisible(findTooltip(tip, skipOffstage: false));
      await t.pumpAndSettle();
      await t.tap(findTooltip(tip));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(OllamaModelShop),
          matching: find.text(
            'Scaricato mistral:7b: ora la chat usa questo modello.',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Esito dell\'installazione'), findsNothing);
    });
  });

  // Il sottotitolo di «Modelli per agente» si prova nella scheda Agente
  // (agent_tab_test.dart), dove la sezione sta ora.

  // «Installa il runtime» e «Installa con snap» c'erano sempre, anche con
  // Ollama acceso; «runtime» è gergo, e niente diceva che i pulsanti
  // lanciano lo script ufficiale o snap con la password di amministratore.
  // La sonda è su Ollama, non sul motore scelto: con DS4 selezionato la
  // spia del motore non dice niente di Ollama.
  group('installare Ollama solo quando non risponde', () {
    Future<void> toInstallSection(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.text('Installazione di Ollama'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
    }

    _testWideDesktop('risponde: lo dice, e offre solo l\'aggiornamento', (
      tester,
    ) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        live: _ollamaUp,
      );
      await toInstallSection(tester);

      expect(find.textContaining('già installato'), findsOneWidget);
      expect(find.text('Installa Ollama'), findsNothing);
      expect(find.text('Installa con snap'), findsNothing);
      final update = find.byWidgetPredicate(
        (w) => w is SettingsAction && w.label == 'Aggiorna Ollama',
      );
      expect(update, findsOneWidget);
      expect(tester.widget<SettingsAction>(update).weight, ActionWeight.quiet);
    });

    _testWideDesktop('non risponde: i due modi di installarlo, e cosa '
        'chiedono', (tester) async {
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );
      await toInstallSection(tester);

      expect(find.text('Installa Ollama'), findsOneWidget);
      expect(find.text('Installa con snap'), findsOneWidget);
      expect(find.textContaining('password di amministratore'), findsOneWidget);
      expect(find.textContaining('già installato'), findsNothing);
      expect(find.text('Installa il runtime'), findsNothing);
    });

    _testWideDesktop('mentre controlla: nessun pulsante di installazione', (
      tester,
    ) async {
      final probe = Completer<bool>();
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        ollamaProbe: () => probe.future,
        unit: null,
      );
      await toInstallSection(tester);

      expect(find.text('Controllo se Ollama risponde…'), findsOneWidget);
      expect(find.text('Installa Ollama'), findsNothing);
      expect(find.text('Aggiorna Ollama'), findsNothing);

      // La sonda finisce: il limite di 2 s non resta un timer in sospeso.
      probe.complete(false);
      await tester.pump();
    });

    _testWideDesktop('dopo l\'installazione la sonda si ripete', (
      tester,
    ) async {
      var reads = 0;
      await _pumpTab(
        tester,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        liveNow: () => reads++ > 0 ? _ollamaUp : _allDown,
        unit: OllamaUnit.missing,
        extra: [
          localAiInstallerProvider.overrideWithValue(const _FakeInstaller()),
        ],
      );
      await toInstallSection(tester);

      await tester.tap(find.text('Installa Ollama'));
      await tester.pumpAndSettle();

      expect(find.textContaining('già installato'), findsOneWidget);
      expect(find.text('Installa Ollama'), findsNothing);
    });

    // Con «Ferma» nella card, un Ollama fermo è normale: l'installazione non
    // lo tratta più come mancante (uno snap litigherebbe col servizio per
    // la porta 11434).
    group('Ollama stopped or missing', () {
      Finder inInstall(Finder f) => find.descendant(
        of: find.byKey(const ValueKey('Installazione di Ollama')),
        matching: f,
      );

      _testWideDesktop('Ollama stopped, its service there: «Ollama è fermo», '
          'no install button', (t) async {
        await _pumpTab(
          t,
          settings: _ollama,
          live: _allDown,
          unit: OllamaUnit.present,
        );
        await toInstallSection(t);
        expect(
          inInstall(
            find.text(
              'Ollama è fermo: è installato come servizio di sistema e si '
              'avvia con «Avvia Ollama» nella card di Ollama.',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Installa Ollama'), findsNothing);
        expect(find.text('Installa con snap'), findsNothing);
      });

      _testWideDesktop('no service and no answer: Installa and Installa con '
          'snap, as before', (t) async {
        await _pumpTab(
          t,
          settings: _ollama,
          live: _allDown,
          unit: OllamaUnit.missing,
        );
        await toInstallSection(t);
        expect(find.text('Installa Ollama'), findsOneWidget);
        expect(find.text('Installa con snap'), findsOneWidget);
      });

      _testWideDesktop('a masked service: no install button, and how to '
          'unmask it', (t) async {
        await _pumpTab(
          t,
          settings: _ollama,
          live: _allDown,
          unit: OllamaUnit.masked,
        );
        await toInstallSection(t);
        expect(
          inInstall(find.text(OllamaServiceControl.maskedNote)),
          findsOneWidget,
        );
        expect(find.text('Installa Ollama'), findsNothing);
      });

      _testWideDesktop('the section follows the engines\' probe, up and '
          'down', (t) async {
        var up = false;
        await _pumpTab(
          t,
          settings: _ollama,
          liveNow: () => up ? _ollamaUp : _allDown,
          unit: OllamaUnit.missing,
        );
        await toInstallSection(t);
        expect(find.text('Installa Ollama'), findsOneWidget);
        up = true;
        ProviderScope.containerOf(
          t.element(find.byType(AIServicesTab)),
        ).invalidate(enginesLiveProvider);
        // One frame for Riverpod to ask again, one for the answer to show.
        await t.pump();
        await t.pump();
        await t.pump();
        expect(find.textContaining('già installato'), findsOneWidget);
        expect(find.text('Installa Ollama'), findsNothing);

        up = false;
        ProviderScope.containerOf(
          t.element(find.byType(AIServicesTab)),
        ).invalidate(enginesLiveProvider);
        await t.pump();
        await t.pump();
        await t.pump();
        expect(find.textContaining('già installato'), findsNothing);
        expect(find.text('Installa Ollama'), findsOneWidget);
      });

      _testWideDesktop('while the unit has not answered, Ollama down: no '
          'install button yet', (t) async {
        await _pumpTab(t, settings: _ollama, live: _allDown, unit: null);
        await toInstallSection(t);
        expect(find.text('Controllo se Ollama risponde…'), findsOneWidget);
        expect(find.text('Installa Ollama'), findsNothing);
      });

      _testWideDesktop(
        'stretto, Ollama stopped with its service there: «Installazione di '
        'Ollama» stays closed',
        (t) async {
          await _pumpTab(
            t,
            settings: _ollama,
            live: _allDown,
            unit: OllamaUnit.present,
          );
          expect(_isOpen(t, 'Installazione di Ollama'), isFalse);
        },
        size: const Size(720, 9000),
      );

      _testWideDesktop(
        'stretto, Ollama missing: «Installazione di Ollama» opens by itself',
        (t) async {
          await _pumpTab(
            t,
            settings: _ollama,
            live: _allDown,
            unit: OllamaUnit.missing,
          );
          expect(_isOpen(t, 'Installazione di Ollama'), isTrue);
        },
        size: const Size(720, 9000),
      );
    });
  });

  // Fuori da Linux la scheda era due GlassCard senza testata: il testo
  // diceva «nessuna chiave da inserire» e la nota sotto «Su Android
  // servono le chiavi API». Si contraddicevano, e mancava il titolo che
  // la scheda ha su Linux.
  // Le parole nuove della scheda — le righe sotto gli occhielli dei gruppi
  // e le righe verso le pagine, col loro riassunto — si leggono anche nel
  // tema chiaro, dove la schermata dipinge il gradiente indaco-viola sotto
  // tutto (settings_light_theme_contrast_test.dart misura il resto): almeno
  // 4,5:1, il colore del testo sul pixel appena a sinistra.
  group('le parole nuove si leggono nei due temi', () {
    /// La scheda con DS4 e il suo script nel tema [dark], sul gradiente e
    /// sotto la striscia delle schede come nell'app; torna il contrasto di
    /// un testo sul suo fondo. La riga del registro non c'è più: il log si
    /// apre da «Log» nella card del motore.
    Future<double Function(Finder)> pumpOnGradient(
      WidgetTester tester, {
      required bool dark,
      // La riga «Parametri del modello» sta nella scheda Agente.
      Widget tab = const AIServicesTab(),
    }) async {
      final page = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: _tabOverrides(
            settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
            extra: _ds4Binary,
            ds4Script: true,
          ),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            home: Scaffold(
              body: RepaintBoundary(
                key: page,
                child: Builder(
                  // Come ModernSettingsScreen: il tema in uso sceglie il
                  // gradiente.
                  builder: (context) => Container(
                    decoration: AppTheme.backgroundGradient(
                      Theme.of(context).brightness == Brightness.dark,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 185),
                      child: tab,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      late ByteData bytes;
      late int width;
      await tester.runAsync(() async {
        final image = await tester
            .renderObject<RenderRepaintBoundary>(find.byKey(page))
            .toImage();
        bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        width = image.width;
        image.dispose();
      });
      Color at(Offset p) {
        final i = (p.dy.floor() * width + p.dx.floor()) * 4;
        return Color.fromARGB(
          bytes.getUint8(i + 3),
          bytes.getUint8(i),
          bytes.getUint8(i + 1),
          bytes.getUint8(i + 2),
        );
      }

      return (text) {
        expect(text, findsOneWidget);
        final ink = tester
            .renderObject<RenderParagraph>(text)
            .text
            .style!
            .color!;
        final r = tester.getRect(text);
        final ground = at(Offset(r.left - 3, r.center.dy));
        return contrastRatio(Color.alphaBlend(ink, ground), ground);
      };
    }

    /// L'occhiello e la riga di ogni gruppo.
    Map<String, Finder> headerWords(WidgetTester tester) => {
      for (final header in tester.widgetList<SettingsGroupHeader>(
        find.byType(SettingsGroupHeader),
      ))
        for (final words in [header.label, header.description])
          words: find.descendant(
            of: find.byWidget(header),
            matching: find.text(words),
          ),
    };

    /// Le parole delle due righe: il titolo, o ([secondary]) il sottotitolo
    /// e il riassunto.
    Map<String, Finder> rowWords(
      WidgetTester tester, {
      required bool secondary,
    }) => {
      for (final row in [_paramsRow])
        for (final words in switch (tester.widget<SettingsLinkRow>(row)) {
          final link when secondary => [link.subtitle, ?link.summary],
          final link => [link.title],
        })
          words: find.descendant(of: row, matching: find.text(words)),
    };

    void expectAllRead(
      Map<String, Finder> words,
      double Function(Finder) ratioOf,
    ) {
      expect(words, isNotEmpty);
      for (final MapEntry(key: what, value: text) in words.entries) {
        final ratio = ratioOf(text);
        expect(
          ratio,
          greaterThanOrEqualTo(wcagAaRatio),
          reason: '$what: ${ratio.toStringAsFixed(2)}:1',
        );
      }
    }

    for (final dark in [false, true]) {
      _testWideDesktop(
        'tema ${dark ? 'scuro' : 'chiaro'}: gli occhielli, la loro riga e '
        'il titolo delle righe',
        (tester) async {
          var ratioOf = await pumpOnGradient(tester, dark: dark);
          expectAllRead(headerWords(tester), ratioOf);
          ratioOf = await pumpOnGradient(
            tester,
            dark: dark,
            tab: const AgentTab(),
          );
          expectAllRead({
            ...headerWords(tester),
            ...rowWords(tester, secondary: false),
          }, ratioOf);
        },
        size: const Size(1400, 4800),
      );
    }

    _testWideDesktop('tema scuro: il sottotitolo e il riassunto delle righe', (
      tester,
    ) async {
      final ratioOf = await pumpOnGradient(
        tester,
        dark: true,
        tab: const AgentTab(),
      );
      expectAllRead(rowWords(tester, secondary: true), ratioOf);
    }, size: const Size(1400, 4800));

    // Sottotitolo e riassunto sono bianco al 60 %: sulla card del tema
    // chiaro al 50 % misuravano 4,2-4,3:1. Ora nel tema chiaro la card è
    // più piena (`SettingsCard.panelAlphaOf`) e le stesse parole si leggono.
    _testWideDesktop('tema chiaro: il sottotitolo e il riassunto delle righe', (
      tester,
    ) async {
      final ratioOf = await pumpOnGradient(
        tester,
        dark: false,
        tab: const AgentTab(),
      );
      expectAllRead(rowWords(tester, secondary: true), ratioOf);
    }, size: const Size(1400, 4800));
  });

  group('fuori da Linux la scheda AI ha la sua testata', () {
    testWidgets('Android: «Dove gira l\'AI» in una SettingsCard, con una nota '
        'che non la contraddice', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await _pumpTab(tester, settings: const ExtendedAppSettings());

        // Era «Servizi cloud»: la stessa frase, sotto il nome di quello
        // che dice.
        expect(find.text('Dove gira l\'AI'), findsOneWidget);
        expect(find.text('Servizi cloud'), findsNothing);
        expect(find.text('MOTORE'), findsOneWidget);
        // L'intestazione del gruppo, con la sua riga, come su Linux; e
        // nessuno degli altri gruppi, che fuori da Linux non hanno niente.
        final header = tester.widget<SettingsGroupHeader>(
          find.byType(SettingsGroupHeader),
        );
        expect(header.label, 'MOTORE');
        expect(header.description, 'Quale programma risponde, e dove.');
        expect(_logRow, findsNothing);
        expect(_paramsRow, findsNothing);
        expect(find.byType(GlassCard), findsNothing);
        expect(
          find.text(
            'Su Android l\'AI locale non gira: qui non c\'è niente da '
            'scaricare né chiavi da inserire.',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Su Android servono le chiavi API'),
          findsNothing,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('Mac e Windows', () {
    for (final os in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('${os.name}: larga, i motori prendono la larghezza e i '
          'modelli vengono sotto', (tester) async {
        debugDefaultTargetPlatformOverride = os;
        tester.view.physicalSize = const Size(1480, 2400);
        tester.view.devicePixelRatio = 1.0;
        try {
          await _pumpTab(tester, settings: const ExtendedAppSettings());

          final engines = tester.getTopLeft(find.text('MOTORE'));
          final models = tester.getTopLeft(find.text('MODELLI'));
          expect(models.dx, engines.dx);
          expect(models.dy, greaterThan(engines.dy));
          expect(
            tester.getSize(find.byType(EngineDeck)).width,
            greaterThan(740),
          );
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
          tester.view.reset();
        }
      });
    }

    testWidgets('stretta: la rotella scorre anche nella parte vuota a '
        'destra della colonna', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1100, 500);
      tester.view.devicePixelRatio = 1.0;
      try {
        await _pumpTab(tester, settings: const ExtendedAppSettings());
        final before = tester
            .getTopLeft(find.text('MOTORE', skipOffstage: false))
            .dy;

        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: Offset(1050, 300),
            scrollDelta: Offset(0, 120),
          ),
        );
        await tester.pump();

        expect(
          tester.getTopLeft(find.text('MOTORE', skipOffstage: false)).dy,
          before - 120,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
        tester.view.reset();
      }
    });
  });
}
