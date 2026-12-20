// The big card of ComfyUI (spec 2026-11-23-image-engine-deck, §7, §8.3,
// §8.4, §9, §14): who it is, its state, what it says of itself, its
// actions, «Prova», and how they ended. Every door is faked (imagesFakes,
// imageFakes): no docker, no ComfyUI, no ~/ai, no GPU, nothing launched.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_graphs.dart';
import 'package:brainiac_plus/core/image_engine/comfy_state.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_setup_reader.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_probes_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_trial_controller.dart';
import 'package:brainiac_plus/features/settings/screens/pages/comfy_log_page.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_info.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/gpu_block_note.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/comfy_big_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/comfy_card_actions.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/comfy_info.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/trial_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/recipe_rows.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../core/model_catalog/machine_fixtures.dart';
import '../../../../../support/find_service_mark.dart';
import '../../../images_fakes.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// The settings held in memory: every save lands in [saved].
class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s, this.saved) : super(_NullStorage()) {
    state = s;
  }

  final List<ExtendedAppSettings> saved;

  @override
  Future<void> setSettings(ExtendedAppSettings settings) async {
    saved.add(settings);
    state = settings;
  }

  /// As the load from disk: the saved state arrives once all is drawn.
  void load(ExtendedAppSettings settings) => state = settings;
}

/// The controller as a test wants to find it: already doing [seed]'s
/// activity, since [seed]'s time, with [seed]'s last outcome. Its doors
/// answer nothing.
class _SeededController extends ImageEngineController {
  _SeededController(ImageEngineState seed)
    : super(
        docker: FakeComfyContainerControl(),
        answers: () async => false,
        freeVram: () async => false,
        trialRunning: () => false,
      ) {
    state = seed;
  }
}

const _comfy = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// What ComfyUI 0.46.0 said of itself on this machine (the fixture), with
/// 13,9 GB free on the R9700.
final ComfySystemStats _stats = () {
  final read = ComfyUiClient.parseSystemStats(
    File(
      'test/fixtures/image_engine/system_stats_0.46.json',
    ).readAsStringSync(),
  )!;
  final r9700 = read.devices.first;
  return ComfySystemStats(
    version: read.version,
    pytorch: read.pytorch,
    frontendVersion: read.frontendVersion,
    templatesVersion: read.templatesVersion,
    devices: [
      ComfyDevice(
        name: r9700.name,
        type: r9700.type,
        index: r9700.index,
        vramTotal: r9700.vramTotal,
        vramFree: 14925011354,
      ),
      ...read.devices.skip(1),
    ],
  );
}();

/// ComfyUI answering, with nothing in its queue.
final _on = ComfyLive(
  answers: true,
  stats: _stats,
  queue: (running: 0, pending: 0),
);

/// ComfyUI silent, with what Docker said of the container.
ComfyLive _silent(ContainerLookup container) =>
    ComfyLive(answers: false, container: container);

/// Runs nothing: the door below never gets as far as a command.
class _NoRun implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) => throw StateError('nessun processo nei test');
}

/// What the real door says on a machine with neither /usr/bin/docker nor
/// /usr/local/bin/docker.
Future<ContainerLookup> _noDocker() => ComfyContainerControl(
  runner: _NoRun(),
  home: '/home/tester',
  exists: (_) => false,
).inspect();

/// ComfyUI's process in its container, holding 0,4 GB of the GPU.
const _comfyProcess = GpuProcessUsage(
  pid: 4242,
  name: 'python',
  command: 'python main.py --listen 0.0.0.0 --port 8188',
  card: 'card1',
  vramBytes: 429496730,
  gttBytes: 0,
);

/// A trial controller that shows what the test says ([show]): a «Prova»
/// only puts its trial in ComfyUI's queue, nothing runs.
class _ShownTrial extends ImageTrialController {
  _ShownTrial(TrialState seed)
    : super(
        comfy: () => fakeComfyClient('http://127.0.0.1:8188'),
        gate: InferenceGate(),
        facts: () async => (index: null, loaderNames: null, nodes: null),
        engineActivity: () => null,
        vramUsed: () async => null,
        processVram: () async => null,
        compilesKernels: () async => false,
        measured: (_) async => null,
        record: (_, _) {},
        outputsPath: () async => null,
        home: () => '/home/tester',
      ) {
    state = seed;
  }

  void show(TrialState next) => state = next;

  @override
  Future<void> run(ModelCatalogEntry recipe) async =>
      state = TrialState(recipeId: recipe.id, phase: TrialPhase.queued);
}

/// The big card's «Prova».
SettingsAction _trialButton(WidgetTester t) =>
    t.widget<SettingsAction>(_key('image.engine.trial'));

/// Why the big card's «Prova» waits; null when it says nothing.
String? _trialWhy(WidgetTester t) {
  final line = _key('image.engine.trial.why');
  return line.evaluate().isEmpty ? null : t.widget<Text>(line).data;
}

/// «Prova» (or «Ferma la prova») on the row of recipe [id].
SettingsAction _rowTrial(WidgetTester t, String id) =>
    t.widget<SettingsAction>(_key('image.recipe.$id.trial'));

/// SD 1.5's trial, done: 512², 20 steps in 3,4 s, nothing measured.
final _sd15Done = TrialState(
  recipeId: 'sd15',
  phase: TrialPhase.done,
  freed: true,
  result: TrialResult(
    bytes: _png,
    video: false,
    width: 512,
    height: 512,
    steps: 20,
    elapsed: const Duration(milliseconds: 3400),
    savedAs: '~/ai/outputs/brainiac/prova_sd15_00001_.png',
  ),
);

/// A PNG of one pixel: what `/view` gives.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB'
  '0C8AAAAASUVORK5CYII=',
);

/// ComfyUI on fake transports for one trial (the trial controller's own
/// test fakes more): the prompt posted is kept, its WebSocket is the
/// test's ([send]), its `/queue` holds it alone, and its history says it
/// ended well once [succeed] says so. No port, no socket.
class _TrialComfy {
  StreamController<String>? _socket;
  String? promptId;
  Map<String, Object?>? _entry;

  /// The paths posted, in order.
  final posts = <String>[];

  ComfyUiClient client(String endpoint) => fakeComfyClient(
    endpoint,
    get: (url, timeout) async {
      if (url.path == '/queue') {
        return ComfyHttpReply(
          200,
          jsonEncode({
            'queue_running': [<Object?>[]],
            'queue_pending': <Object?>[],
          }),
        );
      }
      if (url.path == '/api/features') {
        return ComfyHttpReply(200, jsonEncode({'server_boot_id': 'boot-1'}));
      }
      if (url.path.startsWith('/history/')) {
        final e = _entry;
        return ComfyHttpReply(
          200,
          jsonEncode(
            e == null ? <String, Object?>{} : {url.pathSegments.last: e},
          ),
        );
      }
      return const ComfyHttpReply(404, '');
    },
    post: (url, body, timeout) async {
      posts.add(url.path);
      if (url.path == '/prompt') {
        final id = (jsonDecode(body) as Map<String, Object?>)['prompt_id'];
        promptId = id! as String;
        return ComfyHttpReply(
          200,
          jsonEncode({
            'prompt_id': promptId,
            'number': 1,
            'node_errors': <String, Object?>{},
          }),
        );
      }
      return const ComfyHttpReply(200, '{}');
    },
    getBytes: (url, timeout, maxBytes) async => _png,
    socket: (url) => (_socket = StreamController<String>()).stream,
  );

  /// A message of the WebSocket for the prompt posted.
  void send(String type, [Map<String, Object?> data = const {}]) =>
      _socket!.add(
        jsonEncode({
          'type': type,
          'data': {'prompt_id': promptId, ...data},
        }),
      );

  /// The prompt ends well: its history first, as ComfyUI writes it, then
  /// `execution_success` and the last `executing`.
  void succeed() {
    _entry = {
      'outputs': {
        '9': {
          'images': [
            {
              'filename': 'prova_sd15_00001_.png',
              'subfolder': 'brainiac',
              'type': 'output',
            },
          ],
        },
      },
      'status': {
        'status_str': 'success',
        'completed': true,
        'messages': <Object?>[],
      },
    };
    send('execution_success');
    send('executing', {'node': null});
  }
}

/// What ComfyUI 0.46.0 says of every node the trial graphs use.
final NodeFacts _trialNodes = parseObjectInfo(
  File('test/fixtures/image_engine/object_info_trial.json').readAsStringSync(),
)!;

/// ComfyUI as the image engine, SD 1.5 the recipe for the app.
final _sd15 = _comfy.copyWith(imageModel: 'recipe:sd15');

/// Frames of 5 ms until [ok] holds: the trial's looks are 5 ms apart
/// (imageFakes), and its fakes answer in microtasks.
Future<void> _until(
  WidgetTester t,
  bool Function() ok, [
  String what = 'the condition',
]) async {
  for (var i = 0; i < 200; i++) {
    if (ok()) return;
    await t.pump(const Duration(milliseconds: 5));
  }
  fail('never: $what');
}

/// ComfyUI's nodes: GGUF's loader among them only when [gguf].
NodeFacts _nodes({required bool gguf}) => NodeFacts(
  nodes: {
    'CheckpointLoaderSimple',
    'KSampler',
    'SaveImage',
    if (gguf) 'UnetLoaderGGUF',
  },
  apiNodes: const {},
  customPacks: {if (gguf) 'ComfyUI-GGUF'},
);

/// The card on its own, as the Motore tab will show it: the settings are
/// [settings] (every save in [saved]); ComfyUI is [live] (or each look of
/// [liveStream], for a test that flips it); Docker says
/// [docker]'s lookup (by default our container, running) and logs
/// [docker]'s log; ~/ai is [setup]; the nodes are [facts]; the GPU's
/// processes are [gpu]; the port is [exposed] or not, and comfy.yml is
/// there when [compose]; the controller is seeded with [engine] when
/// given; every «Apri …» lands in [opened]; ComfyUI's own port is [comfy].
/// What ComfyUI said of itself when the recipes were judged is [stats] and
/// [loaders] (null: it did not answer), the GPU is as [now]. With
/// [statsNow], [loadersNow] and [factsNow], each read asks them instead: a
/// ComfyUI started or stopped from a terminal. With [rows], the app's
/// recipe rows stand under the card, as the page «Funzioni» stands over it.
Future<ProviderContainer> _pump(
  WidgetTester t, {
  ExtendedAppSettings settings = _comfy,
  List<ExtendedAppSettings>? saved,
  ComfyLive? live,
  Stream<ComfyLive>? liveStream,
  FakeComfyContainerControl? docker,
  ComfySetup setup = comfySetupOnThisMachine,
  NodeFacts? facts,
  void Function()? factsRead,
  List<GpuProcessUsage> gpu = const [],
  bool exposed = false,
  bool compose = true,
  bool composePublishes = false,
  ImageEngineState? engine,
  List<Uri>? opened,
  ComfyUiClient Function(String endpoint) comfy = fakeComfyClient,
  ComfySystemStats? stats,
  ComfyLoaders? loaders,
  ComfySystemStats? Function()? statsNow,
  ComfyLoaders? Function()? loadersNow,
  NodeFacts? Function()? factsNow,
  bool rows = false,
  GpuNow? now = nowFree,
  FocusNode? heading,
  List<Override> extra = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(1000, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final c = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith(
        (ref) => _Seed(settings, saved ?? []),
      ),
      ...imagesFakes(
        comfyExposed: exposed,
        comfyComposeExists: compose,
        comfyComposePublishes: composePublishes,
        comfyStats: stats,
        comfyLoaders: loaders,
        comfyStatsNow: statsNow,
        comfyLoadersNow: loadersNow,
        now: now,
      ),
      ...imageFakes(
        live: live ?? _on,
        liveStream: liveStream,
        docker:
            docker ?? FakeComfyContainerControl(lookup: ourComfyContainer()),
        setup: setup,
        gpuProcesses: gpu,
        opened: opened,
        comfy: comfy,
      ),
      comfyNodeFactsProvider.overrideWith((ref) async {
        factsRead?.call();
        final read = factsNow;
        return read == null ? facts : read();
      }),
      imageModelsFolderProvider.overrideWithValue((
        path: '/home/tester/ai/models/comfyui',
        home: '/home/tester',
      )),
      if (engine != null)
        imageEngineControllerProvider.overrideWith(
          (ref) => _SeededController(engine),
        ),
      ...extra,
    ],
  );
  addTearDown(c.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      key: ObjectKey(c),
      container: c,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: rows
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ComfyBigCard(headingFocus: heading),
                        const SizedBox(height: 16),
                        const RecipeRows(),
                      ],
                    )
                  : ComfyBigCard(headingFocus: heading),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(t);
  return c;
}

/// A few frames: the fakes answer in microtasks. Never pumpAndSettle: a
/// busy pill spins for as long as it is shown.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 10));
  }
}

/// The info rows, label → value.
Map<String, String> _facts(WidgetTester t) => {
  for (final r in t.widgetList<EngineFactRow>(find.byType(EngineFactRow)))
    r.label: r.value,
};

Finder _key(String k) => find.byKey(ValueKey(k));

/// [label] on the state's pill.
Finder _pill(String label) =>
    find.descendant(of: find.byType(StatusPill), matching: find.text(label));

/// [text] in the open dialog.
Finder _inDialog(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

final _startCommand = find.byWidgetPredicate(
  (w) => w is SelectableText && w.data == comfyUiStartCommand,
);

/// What Ferma and Riavvia say when the app cannot read ComfyUI's queue.
const _unseenStop =
    'La app non vede cosa sta facendo ComfyUI: fermarlo può interrompere un '
    'lavoro in corso.';
const _unseenRestart =
    'La app non vede cosa sta facendo ComfyUI: riavviarlo può interrompere '
    'un lavoro in corso.';

const _lifecycle = [
  'image.engine.start',
  'image.engine.stop',
  'image.engine.restart',
];

const _none =
    'Nessun motore delle immagini in uso: la app non chiama ComfyUI e non '
    'legge la sua cartella.';

const _updates =
    'A ogni avvio ComfyUI si aggiorna da Internet (git pull e dipendenze): '
    'ci vogliono alcuni minuti.';

/// Our container's log over two starts, as `docker logs --timestamps`
/// gives it: yesterday's run with its errors, then the start at 10:00
/// (`State.StartedAt` 10:00:00.123456): pip, ComfyUI-GGUF's import failing
/// before «Starting server», and one error after it.
const _twoBoots =
    '2026-11-23T18:49:46.4Z Traceback (most recent call last):\n'
    '2026-11-23T18:49:46.4Z [ERROR] ieri\n'
    '2026-11-24T10:00:05.2Z Requirement already satisfied: torch\n'
    '2026-11-24T10:01:40.25Z Traceback (most recent call last):\n'
    '2026-11-24T10:01:40.25Z   File "/comfyui/nodes.py", line 2131, in '
    'load_custom_node\n'
    "2026-11-24T10:01:40.3Z ModuleNotFoundError: No module named 'gguf'\n"
    '2026-11-24T10:01:40.3Z Cannot import /comfyui/custom_nodes/ComfyUI-GGUF '
    'module for custom nodes\n'
    '2026-11-24T10:01:45Z Starting server\n'
    '2026-11-24T10:01:45Z To see the GUI go to: http://0.0.0.0:8188\n'
    '2026-11-24T10:03:12Z [ERROR] !!! Exception during processing !!!\n';

/// What the screen reader is told, in order (engine_lifecycle_actions_test).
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

void main() {
  group('the header', () {
    testWidgets('ComfyUI\'s logo at 40 px, and its name a heading for Orca', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await _pump(t);
      expect(findServiceMark([ServiceLogo.comfyUi], size: 40), findsOneWidget);
      expect(
        t.getSemantics(find.text('ComfyUI')),
        isSemantics(label: 'ComfyUI', isHeader: true),
      );
      semantics.dispose();
    });

    testWidgets('the heading takes the focus it is given', (t) async {
      final heading = FocusNode();
      addTearDown(heading.dispose);
      await _pump(t, heading: heading);
      heading.requestFocus();
      await t.pump();
      expect(heading.hasPrimaryFocus, isTrue);
      expect(
        find.ancestor(
          of: find.byWidgetPredicate(
            (w) => w is Focus && w.focusNode == heading,
          ),
          matching: _key('image.engine.card'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the recipe for the app: SD 1.5 from the old file name, '
        'none without one', (t) async {
      await _pump(
        t,
        settings: _comfy.copyWith(
          imageModel: 'sd15/v1-5-pruned-emaonly-fp16.safetensors',
        ),
      );
      expect(
        t.widget<Text>(_key('image.engine.recipe')).data,
        'Ricetta per la app: SD 1.5',
      );
      await _pump(t);
      expect(
        t.widget<Text>(_key('image.engine.recipe')).data,
        'nessuna ricetta scelta',
      );
    });

    testWidgets('the pill says each state', (t) async {
      final cases = <(String, ComfyLive, ImageEngineState?)>[
        ('Controllo…', const ComfyLive(), null),
        ('Acceso', _on, null),
        ('Si avvia', _silent(ourComfyContainer()), null),
        (
          'Si riavvia da solo',
          _silent(
            ourComfyContainer(restarting: true, exitCode: 1, restartCount: 2),
          ),
          null,
        ),
        ('Spento', _silent(ourComfyContainer(running: false)), null),
        (
          'Non installato',
          _silent(const ContainerLookup(ContainerVerdict.missing)),
          null,
        ),
        (
          'Docker non risponde',
          _silent(
            const ContainerLookup(
              ContainerVerdict.dockerUnavailable,
              reason: 'Docker non risponde: permesso negato',
            ),
          ),
          null,
        ),
        (
          'Avvio…',
          _silent(ourComfyContainer(running: false)),
          ImageEngineState(
            activity: ComfyActivity.starting,
            since: DateTime.now(),
          ),
        ),
        (
          'Arresto…',
          _on,
          ImageEngineState(
            activity: ComfyActivity.stopping,
            since: DateTime.now(),
          ),
        ),
        (
          'Riavvio…',
          _on,
          ImageEngineState(
            activity: ComfyActivity.restarting,
            since: DateTime.now(),
          ),
        ),
      ];
      // Every state of §8.4 has its case.
      expect(
        cases.map((c) => c.$1).toSet(),
        ComfyState.values.map(comfyStateLabel).toSet(),
      );
      for (final (label, live, engine) in cases) {
        await _pump(t, live: live, engine: engine);
        expect(_pill(label), findsOneWidget, reason: label);
      }
    });

    testWidgets('«In uso» with ComfyUI as the image engine', (t) async {
      await _pump(t);
      expect(find.text('In uso'), findsOneWidget);
    });
  });

  group('the info rows', () {
    testWidgets('«Dove vive», by what Docker says: our container; a '
        'container not ours named as such; «Non in Docker» for a ComfyUI '
        'that answers with no container or no Docker', (t) async {
      const notOurs = ContainerLookup(
        ContainerVerdict.notOurs,
        info: ComfyContainerInfo(
          running: true,
          status: 'running',
          service: 'comfyui',
          configFiles: ['/srv/other/compose.yml'],
        ),
      );
      const missing = ContainerLookup(ContainerVerdict.missing);
      const noDocker = ContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: permesso negato',
      );
      // (what Docker says, whether ComfyUI answers, the row)
      final cases = <(ContainerLookup, bool, String?)>[
        (
          ourComfyContainer(),
          true,
          'Container Docker comfyui, da ~/ai/compose/comfy.yml',
        ),
        (
          ourComfyContainer(running: false),
          false,
          'Container Docker comfyui, da ~/ai/compose/comfy.yml',
        ),
        (
          notOurs,
          true,
          'Container Docker comfyui, non da ~/ai/compose/comfy.yml',
        ),
        (
          notOurs,
          false,
          'Container Docker comfyui, non da ~/ai/compose/comfy.yml',
        ),
        (missing, true, 'Non in Docker'),
        (noDocker, true, 'Non in Docker'),
        // Silent with no container, or no Docker: nothing to say of where.
        (missing, false, null),
        (noDocker, false, null),
      ];
      for (final (lookup, answers, row) in cases) {
        await _pump(
          t,
          live: answers ? _on : _silent(lookup),
          docker: FakeComfyContainerControl(lookup: lookup),
        );
        expect(
          _facts(t)['Dove vive'],
          row,
          reason: '${lookup.verdict}, answers: $answers',
        );
      }
    });

    testWidgets('«Versione»: ComfyUI, PyTorch and what it is built for, the '
        'interface', (t) async {
      await _pump(t);
      expect(
        _facts(t)['Versione'],
        'ComfyUI 0.46.0 · PyTorch 2.10.0+rocm7.2.2 (ROCm) · interfaccia '
        '1.59.11',
      );
    });

    testWidgets('«Indirizzo»: only on this machine; the warning and its hint '
        'when the port answers from the network too', (t) async {
      await _pump(t);
      expect(_facts(t)['Indirizzo'], '127.0.0.1:8188, solo su questa macchina');
      expect(find.text(comfyExposedWarning(8188)), findsNothing);

      await _pump(t, exposed: true);
      expect(
        find.text(
          'ComfyUI risponde anche dalla rete (0.0.0.0:8188), senza password.',
        ),
        findsOneWidget,
      );
      expect(find.text(comfyListenHint), findsOneWidget);
      expect(find.text(comfyComposeHint), findsNothing);

      await _pump(t, exposed: true, composePublishes: true);
      expect(find.text(comfyComposeHint), findsOneWidget);
      expect(find.text(comfyListenHint), findsNothing);
    });

    testWidgets('«GPU»: the card it uses, what is free, what ComfyUI holds', (
      t,
    ) async {
      await _pump(t, gpu: const [_comfyProcess]);
      expect(
        _facts(t)['GPU'],
        'Usa la R9700 · libera 13,9 GB · ComfyUI ne tiene 0,4 GB',
      );
    });

    testWidgets('«Coda»: free, or what runs and waits', (t) async {
      await _pump(t);
      expect(_facts(t)['Coda'], 'libera');
      await _pump(
        t,
        live: ComfyLive(
          answers: true,
          stats: _stats,
          queue: (running: 1, pending: 2),
        ),
      );
      expect(_facts(t)['Coda'], '1 in corso, 2 in attesa');
    });

    testWidgets('«Nodi aggiunti»: ComfyUI-GGUF on the disk without its '
        'loader «non si carica»', (t) async {
      await _pump(t, facts: _nodes(gguf: false));
      expect(
        _facts(t)['Nodi aggiunti'],
        'ComfyUI-Manager · ComfyUI-GGUF (non si carica)',
      );
      await _pump(t, facts: _nodes(gguf: true));
      expect(_facts(t)['Nodi aggiunti'], 'ComfyUI-GGUF · ComfyUI-Manager');
    });

    testWidgets('«Uscite»: the folder of the images, and «Apri la cartella»', (
      t,
    ) async {
      final opened = <Uri>[];
      await _pump(t, opened: opened);
      expect(_facts(t)['Uscite'], '~/ai/outputs');
      await t.tap(_key('image.engine.outputs.open'));
      await t.pump();
      expect(opened, [Uri.file('/home/tester/ai/outputs')]);
    });

    testWidgets('«Avvio» only when every start updates ComfyUI', (t) async {
      await _pump(t);
      expect(_facts(t)['Avvio'], _updates);
      await _pump(
        t,
        setup: const ComfySetup(
          outputsPath: '/home/tester/ai/outputs',
          customNodeFolders: ['ComfyUI-GGUF', 'ComfyUI-Manager'],
        ),
      );
      expect(_facts(t).containsKey('Avvio'), isFalse);
      expect(find.text(_updates), findsNothing);
    });
  });

  group('the actions', () {
    testWidgets('off: «Avvia»; on: «Ferma», «Riavvia» and «Libera la VRAM»', (
      t,
    ) async {
      await _pump(t, live: _silent(ourComfyContainer(running: false)));
      expect(_key('image.engine.start'), findsOneWidget);
      expect(find.text('Avvia'), findsOneWidget);
      expect(_key('image.engine.stop'), findsNothing);
      expect(_key('image.engine.restart'), findsNothing);
      expect(_key('image.engine.free'), findsNothing);

      await _pump(t);
      expect(_key('image.engine.start'), findsNothing);
      expect(find.text('Ferma'), findsOneWidget);
      expect(find.text('Riavvia'), findsOneWidget);
      expect(find.text('Libera la VRAM'), findsOneWidget);
      expect(find.text('Log'), findsOneWidget);
      expect(find.text('Apri ComfyUI'), findsOneWidget);
      expect(find.text('Controlla di nuovo'), findsOneWidget);
    });

    testWidgets('«Libera la VRAM» only while ComfyUI answers', (t) async {
      await _pump(t, live: _silent(ourComfyContainer()));
      expect(_pill('Si avvia'), findsOneWidget);
      expect(_key('image.engine.stop'), findsOneWidget);
      expect(_key('image.engine.free'), findsNothing);
    });

    testWidgets('«Log» opens ComfyUI\'s log page', (t) async {
      await _pump(t);
      await t.tap(_key('image.engine.log'));
      await _settle(t);
      expect(find.byType(ComfyLogPage), findsOneWidget);
    });

    // Review ORD-4: ComfyUI loads its custom nodes before it prints
    // «Starting server», so a pack that fails to import (ComfyUI-GGUF's
    // ModuleNotFoundError) is an error of this start, printed before that
    // line. The start is the container's (`State.StartedAt`), against
    // Docker's stamps.
    testWidgets('«Log» carries the errors of the container\'s log since its '
        'last start, those before «Starting server» too, said to Orca', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await _pump(
        t,
        docker: FakeComfyContainerControl(
          lookup: ourComfyContainer(
            startedAt: DateTime.parse('2026-11-24T10:00:00.123456Z'),
          ),
          log: _twoBoots,
        ),
      );
      expect(
        find.descendant(
          of: _key('image.engine.log.badge'),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(
        t.getSemantics(_key('image.engine.log')),
        isSemantics(value: '2 errori nel log'),
      );
      await _pump(t);
      expect(_key('image.engine.log.badge'), findsNothing);
      semantics.dispose();
    });

    // Review control-3 (fix A's carry A3): the card does not drive our
    // container for an address on another port, so its log is not the log
    // of the ComfyUI in use.
    testWidgets('an address on a port the container does not publish: no '
        'badge, no docker logs, and «Log» only while that ComfyUI answers', (
      t,
    ) async {
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(
          startedAt: DateTime.parse('2026-11-24T10:00:00.123456Z'),
        ),
        log: _twoBoots,
      );
      await _pump(
        t,
        settings: _comfy.copyWith(imageEndpoint: 'http://127.0.0.1:8189'),
        docker: docker,
      );
      expect(_key('image.engine.log'), findsOneWidget);
      expect(_key('image.engine.log.badge'), findsNothing);
      expect(docker.calls, isNot(contains('logs')));

      await _pump(
        t,
        settings: _comfy.copyWith(imageEndpoint: 'http://127.0.0.1:8189'),
        live: _silent(ourComfyContainer()),
        docker: docker,
      );
      expect(_key('image.engine.log'), findsNothing);
      expect(docker.calls, isNot(contains('logs')));
    });

    testWidgets('«Apri ComfyUI» opens the saved address', (t) async {
      final opened = <Uri>[];
      await _pump(t, opened: opened);
      await t.tap(_key('image.engine.open'));
      await t.pump();
      expect(opened, [Uri.parse('http://127.0.0.1:8188/')]);
    });

    testWidgets('«Controlla di nuovo» reads ComfyUI again, with its '
        'templates and its nodes', (t) async {
      var templates = 0, nodes = 0;
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = await _pump(
        t,
        docker: docker,
        facts: _nodes(gguf: true),
        factsRead: () => nodes++,
        extra: [
          comfyTemplatesProvider.overrideWith((ref) async {
            templates++;
            return null;
          }),
        ],
      );
      c.listen(comfyTemplatesProvider, (_, _) {});
      await _settle(t);
      final inspects = docker.calls.where((v) => v == 'inspect').length;
      expect((templates, nodes), (1, 1));

      await t.tap(_key('image.engine.recheck'));
      await _settle(t);
      expect((templates, nodes), (2, 2));
      expect(
        docker.calls.where((v) => v == 'inspect').length,
        greaterThan(inspects),
      );
    });

    testWidgets('an action reads the templates and the nodes again too', (
      t,
    ) async {
      var templates = 0, nodes = 0;
      final c = await _pump(
        t,
        facts: _nodes(gguf: true),
        factsRead: () => nodes++,
        comfy: (endpoint) => fakeComfyClient(
          endpoint,
          post: (url, body, timeout) async => const ComfyHttpReply(200, '{}'),
        ),
        extra: [
          comfyTemplatesProvider.overrideWith((ref) async {
            templates++;
            return null;
          }),
        ],
      );
      c.listen(comfyTemplatesProvider, (_, _) {});
      await _settle(t);
      expect((templates, nodes), (1, 1));

      await t.tap(_key('image.engine.free'));
      await _settle(t);
      expect(
        c.read(imageEngineControllerProvider).last?.message,
        'VRAM liberata.',
      );
      expect((templates, nodes), (2, 2));
    });

    testWidgets('Docker that does not answer: no Avvia, Ferma, Riavvia; why, '
        'and the command to copy', (t) async {
      const denied = ContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: permesso negato',
      );
      await _pump(
        t,
        live: _silent(denied),
        docker: FakeComfyContainerControl(lookup: denied),
      );
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(find.text('Docker non risponde: permesso negato'), findsOneWidget);
      expect(_startCommand, findsOneWidget);
    });

    testWidgets('no container: no Avvia, Ferma, Riavvia, and the command to '
        'copy', (t) async {
      const missing = ContainerLookup(ContainerVerdict.missing);
      await _pump(
        t,
        live: _silent(missing),
        docker: FakeComfyContainerControl(lookup: missing),
      );
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(_startCommand, findsOneWidget);

      // Without comfy.yml the command would not work: not given.
      await _pump(
        t,
        live: _silent(missing),
        docker: FakeComfyContainerControl(lookup: missing),
        compose: false,
      );
      expect(_startCommand, findsNothing);
      expect(
        find.text('ComfyUI non risponde su 127.0.0.1:8188.'),
        findsOneWidget,
      );
    });

    // Review ORD-3: with no docker binary the pill said «Docker non
    // risponde» over «Docker non è installato», and the card offered a
    // docker compose command that cannot run.
    testWidgets('no Docker installed: the pill and the line under it agree, '
        'and no docker command to copy', (t) async {
      final none = await _noDocker();
      await _pump(
        t,
        live: _silent(none),
        docker: FakeComfyContainerControl(lookup: none),
      );
      expect(_pill('Non installato'), findsOneWidget);
      expect(find.text('Docker non è installato'), findsOneWidget);
      expect(_startCommand, findsNothing);
      expect(
        find.text('ComfyUI non risponde su 127.0.0.1:8188.'),
        findsOneWidget,
      );
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
    });

    // Fix A's carry A2 (review control-2): with `restart: unless-stopped`
    // Docker restarts a ComfyUI that dies, and says it runs meanwhile:
    // «Si avvia» stayed for as long as it kept dying.
    testWidgets('a container Docker restarts: the pill and a line say so, '
        'with the exit code, and Ferma and Riavvia stay', (t) async {
      final looping = ourComfyContainer(
        restarting: true,
        exitCode: 1,
        restartCount: 3,
      );
      await _pump(
        t,
        live: _silent(looping),
        docker: FakeComfyContainerControl(lookup: looping),
      );
      expect(_pill('Si riavvia da solo'), findsOneWidget);
      expect(_pill('Si avvia'), findsNothing);
      expect(
        t.widget<Text>(_key('image.engine.restarts')).data,
        'ComfyUI si è fermato (codice 1) e Docker lo ha riavviato 3 volte: '
        'guarda il log.',
      );
      expect(_key('image.engine.stop'), findsOneWidget);
      expect(_key('image.engine.restart'), findsOneWidget);
    });

    // Re-review minor 1: «Log» is hidden where the card does not drive the
    // container, so the line must not send the reader to it.
    testWidgets('the line says «guarda il log» only where the card offers '
        '«Log»', (t) async {
      final ours = ourComfyContainer(
        restarting: true,
        exitCode: 1,
        restartCount: 3,
      );
      await _pump(
        t,
        live: _silent(ours),
        docker: FakeComfyContainerControl(lookup: ours),
      );
      expect(_key('image.engine.log'), findsOneWidget);
      expect(
        t.widget<Text>(_key('image.engine.restarts')).data,
        endsWith('guarda il log.'),
      );

      const notOurs = ContainerLookup(
        ContainerVerdict.notOurs,
        info: ComfyContainerInfo(
          running: true,
          status: 'restarting',
          restarting: true,
          exitCode: 1,
          restartCount: 3,
          service: 'comfyui',
          configFiles: ['/srv/other/compose.yml'],
        ),
      );
      await _pump(
        t,
        live: _silent(notOurs),
        docker: FakeComfyContainerControl(lookup: notOurs),
      );
      expect(_key('image.engine.log'), findsNothing);
      expect(
        t.widget<Text>(_key('image.engine.restarts')).data,
        'ComfyUI si è fermato (codice 1) e Docker lo ha riavviato 3 volte.',
      );
    });

    testWidgets('…running again after Docker restarted it, the code gone: '
        'how many times', (t) async {
      final again = ourComfyContainer(restartCount: 1);
      await _pump(
        t,
        live: _silent(again),
        docker: FakeComfyContainerControl(lookup: again),
      );
      expect(_pill('Si riavvia da solo'), findsOneWidget);
      expect(
        t.widget<Text>(_key('image.engine.restarts')).data,
        'ComfyUI si è fermato e Docker lo ha riavviato una volta: guarda il '
        'log.',
      );
    });

    testWidgets('…while one Docker never restarted starts: «Si avvia», no '
        'line', (t) async {
      final fresh = ourComfyContainer(restartCount: 0);
      await _pump(
        t,
        live: _silent(fresh),
        docker: FakeComfyContainerControl(lookup: fresh),
      );
      expect(_pill('Si avvia'), findsOneWidget);
      expect(_key('image.engine.restarts'), findsNothing);
    });

    testWidgets('an address whose port the container does not publish: no '
        'Avvia, Ferma, Riavvia, and why', (t) async {
      await _pump(
        t,
        settings: _comfy.copyWith(imageEndpoint: 'http://127.0.0.1:8190'),
      );
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(
        find.text(
          'L\'indirizzo di ComfyUI non è quello del container: avvio e '
          'arresto non compaiono',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a container not ours: no Avvia, Ferma, Riavvia, and why', (
      t,
    ) async {
      const notOurs = ContainerLookup(
        ContainerVerdict.notOurs,
        info: ComfyContainerInfo(running: false, status: 'exited'),
      );
      await _pump(
        t,
        live: _silent(notOurs),
        docker: FakeComfyContainerControl(lookup: notOurs),
      );
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(find.text(ComfyContainerControl.notOursMessage), findsOneWidget);
    });

    testWidgets('«Nessuno»: only the compact card, which asks nothing, and '
        '«Usa ComfyUI»', (t) async {
      final saved = <ExtendedAppSettings>[];
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = await _pump(
        t,
        settings: const ExtendedAppSettings(),
        saved: saved,
        docker: docker,
      );
      expect(find.text(_none), findsOneWidget);
      expect(find.byType(EngineFactRow), findsNothing);
      expect(find.byType(StatusPill), findsNothing);
      expect(find.text('In uso'), findsNothing);
      expect(_key('image.endpoint'), findsNothing);
      for (final p in <ProviderBase<Object?>>[
        comfyLiveProvider,
        comfyContainerLookupProvider,
        comfyLogErrorsProvider,
        comfySetupProvider,
        comfyNodeFactsProvider,
        gpuProcessesProvider,
        recipeStatesProvider,
        modelFolderIndexProvider,
      ]) {
        expect(c.exists(p), isFalse, reason: '$p');
      }
      expect(docker.calls, isEmpty);

      await t.tap(find.text('Usa ComfyUI'));
      await _settle(t);
      expect(
        saved.single.imageBackend,
        ExtendedAppSettings.imageBackendComfyui,
      );
      expect(find.text(_none), findsNothing);
    });

    testWidgets('«Non usare» puts the image engine back to «Nessuno»', (
      t,
    ) async {
      final saved = <ExtendedAppSettings>[];
      await _pump(t, saved: saved);
      await t.tap(_key('image.engine.unuse'));
      await _settle(t);
      expect(saved.single.imageBackend, ExtendedAppSettings.imageBackendNone);
      expect(find.text(_none), findsOneWidget);
    });
  });

  // Review control-3: a stopped container's ports are its bindings
  // (HostConfig.PortBindings): the port rule of spec §8.1 holds for it too.
  test('comfyControl: a stopped container bound to another port drives '
      'nothing', () {
    final stopped = ContainerLookup(
      ContainerVerdict.ours,
      info: ComfyContainerInfo(
        running: false,
        status: 'exited',
        service: 'comfyui',
        configFiles: const ['/home/tester/ai/compose/comfy.yml'],
        publishedPorts: const [8188],
      ),
    );
    expect(
      comfyControl(stopped, endpoint: 'http://127.0.0.1:8189', answers: false),
      (
        drives: false,
        why:
            'L\'indirizzo di ComfyUI non è quello del container: avvio e '
            'arresto non compaiono',
      ),
    );
    expect(
      comfyControl(stopped, endpoint: 'http://127.0.0.1:8188', answers: false),
      (drives: true, why: null),
    );
  });

  group('the container across a port flip', () {
    testWidgets('started from the command, then answering: the card follows '
        'the container, not what Docker said when it came up', (t) async {
      const missing = ContainerLookup(ContainerVerdict.missing);
      final looks = StreamController<ComfyLive>();
      addTearDown(looks.close);
      final docker = FakeComfyContainerControl(lookup: missing);
      await _pump(t, liveStream: looks.stream, docker: docker);
      looks.add(_silent(missing));
      await _settle(t);
      expect(_startCommand, findsOneWidget);
      expect(_key('image.engine.stop'), findsNothing);

      // The person runs the command; the container comes up, logs an
      // error, and ComfyUI answers.
      docker
        ..lookup = ourComfyContainer()
        ..log = 'Starting server\nTraceback (most recent call last):\n';
      final inspects = docker.calls.where((v) => v == 'inspect').length;
      looks.add(_on);
      await _settle(t);
      expect(
        docker.calls.where((v) => v == 'inspect').length,
        greaterThan(inspects),
      );
      expect(
        _facts(t)['Dove vive'],
        'Container Docker comfyui, da ~/ai/compose/comfy.yml',
      );
      expect(_key('image.engine.why'), findsNothing);
      expect(_startCommand, findsNothing);
      expect(_key('image.engine.stop'), findsOneWidget);
      expect(_key('image.engine.restart'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('image.engine.log.badge'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('started from outside at another port: the port rule holds '
        'once ComfyUI answers', (t) async {
      // Stopped, our container publishes no port yet.
      const stopped = ContainerLookup(
        ContainerVerdict.ours,
        info: ComfyContainerInfo(
          running: false,
          status: 'exited',
          service: 'comfyui',
          configFiles: ['/home/tester/ai/compose/comfy.yml'],
        ),
      );
      final looks = StreamController<ComfyLive>();
      addTearDown(looks.close);
      final docker = FakeComfyContainerControl(lookup: stopped);
      await _pump(
        t,
        settings: _comfy.copyWith(imageEndpoint: 'http://127.0.0.1:8190'),
        liveStream: looks.stream,
        docker: docker,
      );
      looks.add(_silent(stopped));
      await _settle(t);
      expect(_key('image.engine.start'), findsOneWidget);

      // Started from a terminal: it publishes 8188, not the address's 8190.
      docker.lookup = ourComfyContainer();
      looks.add(_on);
      await _settle(t);
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(
        find.text(
          'L\'indirizzo di ComfyUI non è quello del container: avvio e '
          'arresto non compaiono',
        ),
        findsOneWidget,
      );
    });
  });

  group('the confirmations', () {
    testWidgets('Ferma with jobs in ComfyUI\'s queue asks first, naming '
        'them', (t) async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      await _pump(
        t,
        docker: docker,
        live: ComfyLive(
          answers: true,
          stats: _stats,
          queue: (running: 1, pending: 2),
        ),
      );
      await t.tap(_key('image.engine.stop'));
      await t.pump();
      expect(_inDialog('Fermare ComfyUI?'), findsOneWidget);
      expect(
        _inDialog(
          'ComfyUI sta lavorando (1 in corso, 2 in attesa): fermarlo li '
          'interrompe.',
        ),
        findsOneWidget,
      );
      await t.tap(_inDialog('Annulla'));
      await _settle(t);
      expect(docker.calls, isNot(contains('stop')));

      await t.tap(_key('image.engine.stop'));
      await t.pump();
      docker.lookup = ourComfyContainer(running: false);
      await t.tap(_inDialog('Ferma'));
      await _settle(t);
      expect(docker.calls, contains('stop'));
    });

    testWidgets('Ferma with an empty queue asks nothing', (t) async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      await _pump(t, docker: docker);
      docker.lookup = ourComfyContainer(running: false);
      await t.tap(_key('image.engine.stop'));
      await _settle(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(docker.calls, contains('stop'));
    });

    // Ruling R63: a queue the app cannot read is not an empty one. ComfyUI
    // answers and its /queue did not (over its 8 MB, or past its 2 s); or
    // the port is silent while our container runs («Si avvia»).
    final unknownQueues = <String, ComfyLive>{
      'a /queue that could not be read': ComfyLive(
        answers: true,
        stats: _stats,
      ),
      'ComfyUI starting by itself («Si avvia»)': _silent(ourComfyContainer()),
    };
    for (final MapEntry(key: what, value: live) in unknownQueues.entries) {
      testWidgets('Ferma with $what asks first, saying the app cannot see '
          'what ComfyUI does', (t) async {
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
        await _pump(t, docker: docker, live: live);
        await t.tap(_key('image.engine.stop'));
        await t.pump();
        expect(_inDialog('Fermare ComfyUI?'), findsOneWidget);
        expect(_inDialog(_unseenStop), findsOneWidget);
        await t.tap(_inDialog('Annulla'));
        await _settle(t);
        expect(docker.calls, isNot(contains('stop')));

        await t.tap(_key('image.engine.stop'));
        await t.pump();
        docker.lookup = ourComfyContainer(running: false);
        await t.tap(_inDialog('Ferma'));
        await _settle(t);
        expect(docker.calls, contains('stop'));
      });

      testWidgets('Riavvia with $what says the app cannot see what ComfyUI '
          'does', (t) async {
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
        await _pump(t, docker: docker, live: live);
        await t.tap(_key('image.engine.restart'));
        await t.pump();
        expect(_inDialog('Riavviare ComfyUI?'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining(_unseenRestart),
          ),
          findsOneWidget,
        );
        await t.tap(_inDialog('Annulla'));
        await _settle(t);
        expect(docker.calls, isNot(contains('stop')));
      });
    }

    testWidgets('Riavvia always asks, and says it updates ComfyUI', (t) async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      await _pump(t, docker: docker);
      await t.tap(_key('image.engine.restart'));
      await t.pump();
      expect(_inDialog('Riavviare ComfyUI?'), findsOneWidget);
      expect(
        _inDialog(
          'Riavviare aggiorna ComfyUI da Internet e ci mette alcuni minuti.',
        ),
        findsOneWidget,
      );
      // The queue read, and empty: no word about work.
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('interromp'),
        ),
        findsNothing,
      );
      expect(_inDialog('Riavvia'), findsOneWidget);
      await t.tap(_inDialog('Annulla'));
      await _settle(t);
      expect(docker.calls, isNot(contains('stop')));

      // Spec §8.3: always, whatever ~/ai says of the start.
      await _pump(t, setup: const ComfySetup());
      await t.tap(_key('image.engine.restart'));
      await t.pump();
      expect(
        _inDialog(
          'Riavviare aggiorna ComfyUI da Internet e ci mette alcuni minuti.',
        ),
        findsOneWidget,
      );
      await t.tap(_inDialog('Annulla'));
      await _settle(t);
    });
  });

  group('the outcomes', () {
    testWidgets('during a start: the time it has taken, and why it is long', (
      t,
    ) async {
      await _pump(
        t,
        live: _silent(ourComfyContainer()),
        engine: ImageEngineState(
          activity: ComfyActivity.starting,
          since: DateTime.now().subtract(
            const Duration(seconds: 92, milliseconds: 200),
          ),
        ),
      );
      expect(
        t.widget<Text>(_key('image.engine.elapsed')).data,
        'Avvio… 1:32: ComfyUI si aggiorna e installa le dipendenze',
      );
      // One busy button, whatever the probe says.
      expect(_key('image.engine.busy'), findsOneWidget);
      expect(_key('image.engine.stop'), findsNothing);
    });

    testWidgets('during a restart too, and whatever ~/ai says of the start', (
      t,
    ) async {
      await _pump(
        t,
        setup: const ComfySetup(),
        engine: ImageEngineState(
          activity: ComfyActivity.restarting,
          since: DateTime.now().subtract(
            const Duration(seconds: 45, milliseconds: 200),
          ),
        ),
      );
      expect(
        t.widget<Text>(_key('image.engine.elapsed')).data,
        'Riavvio… 0:45: ComfyUI si aggiorna e installa le dipendenze',
      );
    });

    testWidgets('the controller\'s last outcome stays under the actions', (
      t,
    ) async {
      await _pump(
        t,
        engine: const ImageEngineState(
          last: ImageEngineOutcome(
            ok: false,
            message: 'ComfyUI non risponde dopo 10 minuti: guarda il log.',
          ),
        ),
      );
      expect(
        t.widget<SelectableText>(_key('image.engine.outcome')).data,
        'ComfyUI non risponde dopo 10 minuti: guarda il log.',
      );
    });

    testWidgets('Avvia: Orca hears the start and how it ended', (t) async {
      final heard = _hearing(t);
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false),
      );
      await _pump(
        t,
        live: _silent(ourComfyContainer(running: false)),
        docker: docker,
        comfy: (endpoint) => fakeComfyClient(
          endpoint,
          get: (url, timeout) async => url.path == '/system_stats'
              ? ComfyHttpReply(
                  200,
                  File(
                    'test/fixtures/image_engine/system_stats_0.46.json',
                  ).readAsStringSync(),
                )
              : const ComfyHttpReply(404, ''),
        ),
      );
      await t.tap(_key('image.engine.start'));
      await _settle(t);
      expect(docker.calls, contains('start'));
      expect(
        heard,
        containsAllInOrder(['Avvio di ComfyUI in corso', 'ComfyUI acceso.']),
      );
      expect(
        t.widget<SelectableText>(_key('image.engine.outcome')).data,
        'ComfyUI acceso.',
      );
    });
  });

  group('the recipe, the name by hand and the address', () {
    testWidgets('the menu offers the ready recipes and saves recipe:<id>', (
      t,
    ) async {
      final saved = <ExtendedAppSettings>[];
      await _pump(t, saved: saved);
      await t.tap(_key('image.engine.recipe.menu'));
      await _settle(t);
      await t.tap(find.text('SDXL 1.0').last);
      await _settle(t);
      expect(saved.last.imageModel, 'recipe:sdxl-base-1.0');
      expect(
        t.widget<Text>(_key('image.engine.recipe')).data,
        'Ricetta per la app: SDXL 1.0',
      );
    });

    // Review ORD-6: its label was a Text of its own, so Orca heard only
    // «SD 1.5», nothing of what the menu sets.
    testWidgets('the recipe menu is read with its label, as the address '
        'field is', (t) async {
      final semantics = t.ensureSemantics();
      await _pump(t, settings: _sd15);
      final menu = t.getSemantics(_key('image.engine.recipe.menu')).label;
      expect(menu, contains('Ricetta per la app'));
      expect(menu, contains('SD 1.5'));
      expect(
        t.getSemantics(_key('image.endpoint')).label,
        contains('Indirizzo di ComfyUI'),
      );
      semantics.dispose();
    });

    testWidgets('a name by hand, saved with Invio', (t) async {
      final saved = <ExtendedAppSettings>[];
      await _pump(t, saved: saved);
      await t.tap(find.text('Nome a mano (avanzato)'));
      await _settle(t);
      await t.enterText(
        _key('image.model.free'),
        'sdxl/juggernaut.safetensors',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await _settle(t);
      expect(saved.last.imageModel, 'sdxl/juggernaut.safetensors');
      expect(
        t.widget<Text>(_key('image.engine.recipe')).data,
        'Nome a mano: sdxl/juggernaut.safetensors',
      );
    });

    testWidgets('a loopback address is saved, another is refused', (t) async {
      final saved = <ExtendedAppSettings>[];
      await _pump(t, saved: saved);
      await t.enterText(_key('image.endpoint'), 'https://example.com');
      await t.tap(_key('image.endpoint.save'));
      await _settle(t);
      expect(
        find.text('Solo http: ComfyUI in locale non usa https'),
        findsOneWidget,
      );
      expect(saved, isEmpty);

      await t.enterText(_key('image.endpoint'), 'http://localhost:8190');
      await t.tap(_key('image.endpoint.save'));
      await _settle(t);
      expect(saved.single.imageEndpoint, 'http://localhost:8190');
    });

    // From «Creare immagini» (image_models_section_test.dart), gone with
    // its section: a saved address the loopback rule refuses is said, and
    // nothing is asked of it.
    testWidgets('a saved address that is refused says «non usabile», with no '
        'state and no Avvia, Ferma, Riavvia', (t) async {
      await _pump(
        t,
        settings: _comfy.copyWith(imageEndpoint: 'https://example.com'),
      );
      expect(find.textContaining('Indirizzo non usabile'), findsOneWidget);
      expect(find.byType(StatusPill), findsNothing);
      for (final k in _lifecycle) {
        expect(_key(k), findsNothing, reason: k);
      }
    });

    testWidgets('an address saved later is not overwritten by the default', (
      t,
    ) async {
      final saved = <ExtendedAppSettings>[];
      final c = await _pump(t, saved: saved);

      // The load from disk arrives after the card is first built.
      (c.read(extendedSettingsProvider.notifier) as _Seed).load(
        _comfy.copyWith(
          imageEndpoint: 'http://localhost:8190',
          imageModel: 'recipe:sd15',
        ),
      );
      await _settle(t);

      expect(
        t.widget<TextField>(_key('image.endpoint')).controller!.text,
        'http://localhost:8190',
      );
      await t.tap(_key('image.endpoint.save'));
      await _settle(t);
      expect(saved.single.imageEndpoint, 'http://localhost:8190');
    });

    // Ruling R62 (review ORD-2): ComfyUI-GGUF on the disk but not
    // loading, as on this machine: ComfyUI has no UnetLoaderGGUF, so its
    // loaders list no GGUF file.
    final noGguf = (
      loaders: ComfyLoaders(
        names: {...loadersOnThisMachine.names}..remove('UnetLoaderGGUF'),
      ),
      facts: NodeFacts(
        nodes: {..._trialNodes.nodes}..remove('UnetLoaderGGUF'),
        apiNodes: const {},
        customPacks: const {},
      ),
    );

    testWidgets('ComfyUI without the GGUF loader: the GGUF recipe is not '
        'ready, nor offered in the menu', (t) async {
      final c = await _pump(
        t,
        stats: comfyOnThisMachine,
        loaders: noGguf.loaders,
        facts: noGguf.facts,
      );
      final flux = c
          .read(recipeStatesProvider)
          .value!
          .singleWhere((s) => s.recipe.id == 'flux1-dev-q6k-gguf');
      expect(flux.ready, isFalse);
      await t.tap(_key('image.engine.recipe.menu'));
      await _settle(t);
      expect(find.text('SDXL 1.0'), findsWidgets);
      expect(find.text('FLUX.1 dev (GGUF Q6_K)'), findsNothing);
      expect(
        find.byKey(
          const ValueKey('image.engine.recipe.item.flux1-dev-q6k-gguf'),
        ),
        findsNothing,
      );
    });

    testWidgets('ComfyUI without the GGUF loader, the GGUF recipe saved: '
        '«(non pronta)»', (t) async {
      await _pump(
        t,
        settings: _comfy.copyWith(imageModel: 'recipe:flux1-dev-q6k-gguf'),
        stats: comfyOnThisMachine,
        loaders: noGguf.loaders,
        facts: noGguf.facts,
      );
      expect(find.text('FLUX.1 dev (GGUF Q6_K) (non pronta)'), findsOneWidget);
    });

    testWidgets('the menu offers no video recipe: the app\'s recipe is for '
        'images (ruling R41)', (t) async {
      await _pump(t);
      await t.tap(_key('image.engine.recipe.menu'));
      await _settle(t);
      expect(find.text('SDXL 1.0'), findsWidgets);
      expect(find.text('Wan 2.2 TI2V 5B'), findsNothing);
    });
  });

  group('«Prova»', () {
    /// ComfyUI on as on this machine: its stats and loaders, every node a
    /// trial graph uses, SD 1.5 the recipe for the app unless [settings]
    /// says.
    Future<ProviderContainer> pumpReady(
      WidgetTester t, {
      ExtendedAppSettings? settings,
      NodeFacts? facts,
      ComfyLoaders loaders = loadersOnThisMachine,
      GpuNow? now = nowFree,
      ComfyUiClient Function(String endpoint) comfy = fakeComfyClient,
      List<Override> extra = const [],
    }) => _pump(
      t,
      settings: settings ?? _sd15,
      stats: comfyOnThisMachine,
      loaders: loaders,
      facts: facts ?? _trialNodes,
      now: now,
      comfy: comfy,
      extra: extra,
    );

    SettingsAction button(WidgetTester t) =>
        t.widget<SettingsAction>(_key('image.engine.trial'));

    String? why(WidgetTester t) {
      final line = _key('image.engine.trial.why');
      return line.evaluate().isEmpty ? null : t.widget<Text>(line).data;
    }

    testWidgets('ready: «Prova», with the fixed prompt under it', (t) async {
      await pumpReady(t);
      expect(button(t).label, 'Prova');
      expect(button(t).onPressed, isNotNull);
      expect(why(t), isNull);
      expect(
        t.widget<Text>(_key('image.engine.trial.prompt')).data,
        contains(kTrialPrompt),
      );
      // Nothing tried yet: no panel.
      expect(_key('image.engine.trial.panel'), findsNothing);
    });

    testWidgets('ComfyUI off: «Prova» waits, «ComfyUI è spento»', (t) async {
      await _pump(
        t,
        settings: _sd15,
        live: _silent(ourComfyContainer(running: false)),
        facts: _trialNodes,
      );
      expect(button(t).onPressed, isNull);
      expect(why(t), 'ComfyUI è spento');
    });

    // Review ORD-3: the pill says «Si avvia» for the minutes of every
    // start (git, pip): «ComfyUI è spento» under «Prova» contradicted it.
    testWidgets('ComfyUI starting by itself: «Prova» waits, «ComfyUI si sta '
        'avviando», as its pill says', (t) async {
      await _pump(
        t,
        settings: _sd15,
        live: _silent(ourComfyContainer()),
        facts: _trialNodes,
      );
      expect(_pill('Si avvia'), findsOneWidget);
      expect(button(t).onPressed, isNull);
      expect(why(t), 'ComfyUI si sta avviando');
    });

    testWidgets('ComfyUI restarted by Docker: «Prova» waits, «ComfyUI si '
        'riavvia da solo»', (t) async {
      await _pump(
        t,
        settings: _sd15,
        live: _silent(ourComfyContainer(restartCount: 2)),
        facts: _trialNodes,
      );
      expect(button(t).onPressed, isNull);
      expect(why(t), 'ComfyUI si riavvia da solo');
    });

    testWidgets('a name written by hand: «La prova gira solo con le ricette '
        'della app»', (t) async {
      await pumpReady(
        t,
        settings: _comfy.copyWith(imageModel: 'sdxl/juggernaut.safetensors'),
      );
      expect(button(t).onPressed, isNull);
      expect(why(t), 'La prova gira solo con le ricette della app');
    });

    testWidgets('no recipe chosen: «Prova» waits for one', (t) async {
      await pumpReady(t, settings: _comfy);
      expect(button(t).onPressed, isNull);
      expect(why(t), 'Scegli prima una ricetta per la app');
    });

    testWidgets('a recipe that fits only «a motore fermo»: «Prova» waits, '
        'with the note that frees the GPU under it', (t) async {
      await pumpReady(t, now: nowDs4At29);
      expect(button(t).onPressed, isNull);
      expect(t.widget(_key('image.engine.trial.block')), isA<GpuBlockNote>());
      expect(
        find.text('Ci sta, ma non adesso: DS4 tiene 29,8 GB della GPU.'),
        findsOneWidget,
      );
      expect(find.text('Ferma DS4'), findsOneWidget);
      // The note says why: no words of its own under «Prova».
      expect(why(t), isNull);
    });

    testWidgets('a node this ComfyUI lacks: «Prova» waits, in the words of '
        'the refusal', (t) async {
      await pumpReady(t, facts: _nodes(gguf: true));
      expect(button(t).onPressed, isNull);
      expect(why(t), 'Questo ComfyUI non ha il nodo CLIPTextEncode');
    });

    testWidgets('ComfyUI-GGUF not loaded: a GGUF recipe waits, in the words '
        'of «Usa»', (t) async {
      await pumpReady(
        t,
        settings: _comfy.copyWith(imageModel: 'recipe:flux1-dev-q6k-gguf'),
        loaders: ComfyLoaders(
          names: {...loadersOnThisMachine.names}..remove('UnetLoaderGGUF'),
        ),
      );
      expect(button(t).onPressed, isNull);
      expect(why(t), 'Serve il nodo ComfyUI-GGUF');
    });

    testWidgets('ComfyUI holding the GPU: its note frees its VRAM, and the '
        'outcome is said once, under the actions', (t) async {
      final c = await pumpReady(
        t,
        now: const GpuNow(
          totalBytes: 34208743424,
          usedBytes: 32212254720,
          holder: GpuHolder(
            kind: HolderKind.comfyui,
            label: 'ComfyUI',
            bytes: 31138512896,
          ),
        ),
      );
      expect(button(t).onPressed, isNull);
      await t.tap(find.text('Libera la VRAM di ComfyUI'));
      await _settle(t);
      final said = c.read(imageEngineControllerProvider).last!.message;
      expect(find.text(said), findsOneWidget);
      expect(_key('image.engine.trial.block'), findsOneWidget);
    });

    testWidgets('a tap tries the recipe for the app on ComfyUI: the panel '
        'follows it to its image, and Orca hears its start and its end', (
      t,
    ) async {
      final heard = _hearing(t);
      final comfy = _TrialComfy();
      final c = await pumpReady(t, comfy: comfy.client);
      await t.tap(_key('image.engine.trial'));
      await _until(t, () => comfy.promptId != null, 'the prompt posted');
      expect(button(t).busy, isTrue);
      expect(
        t.widget<Text>(_key('image.engine.trial.title')).data,
        'Prova di SD 1.5',
      );
      // The R9700 is AMD, SD 1.5 never measured: ROCm compiles its kernels.
      expect(find.text(kTrialFirstTime), findsOneWidget);

      comfy
        ..send('executing', {'node': '1'})
        ..send('progress', {'value': 3, 'max': 20});
      await _until(
        t,
        () => find.text('Passo 3 di 20').evaluate().isNotEmpty,
        'the third step',
      );
      expect(
        t
            .widget<LinearProgressIndicator>(
              _key('image.engine.trial.progress'),
            )
            .value,
        closeTo(3 / 20, 1e-9),
      );

      comfy.succeed();
      await _until(
        t,
        () => c.read(imageTrialProvider).phase == TrialPhase.done,
        'the end',
      );
      await _settle(t);
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Prova finita: immagine pronta',
      );
      final line = t.widget<Text>(_key('image.engine.trial.result')).data!;
      expect(line, startsWith('512×512 · 20 passi · '));
      // No measure from a GPU nobody read: no VRAM in the line (R44).
      expect(line, isNot(contains('VRAM')));
      expect(
        t.widget<SelectableText>(_key('image.engine.trial.saved')).data,
        '~/ai/outputs/brainiac/prova_sd15_00001_.png',
      );
      expect(find.text('VRAM liberata'), findsOneWidget);
      expect(_key('image.engine.trial.image'), findsOneWidget);
      expect(button(t).busy, isFalse);
      expect(comfy.posts, ['/prompt', '/free']);
      expect(heard.where((h) => h.startsWith('Prova')).toList(), [
        'Prova avviata: SD 1.5',
        'Prova finita: immagine pronta',
      ]);
    });

    testWidgets('a trial started from a recipe row shows on the card', (
      t,
    ) async {
      await pumpReady(
        t,
        extra: [
          imageTrialProvider.overrideWith(
            (ref) => _ShownTrial(
              const TrialState(
                recipeId: 'sdxl-base-1.0',
                phase: TrialPhase.running,
                step: 5,
                maxStep: 25,
              ),
            ),
          ),
        ],
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.title')).data,
        'Prova di SDXL 1.0',
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Passo 5 di 25',
      );
      expect(find.text('Ferma la prova'), findsOneWidget);
      // One trial at a time: the card's own waits for it.
      expect(button(t).busy, isTrue);
    });
  });

  // Fix round 1, gap 1: ComfyUI started or stopped from a terminal. The
  // probe sees it; what ComfyUI said of itself (its stats, the files its
  // loaders list, its nodes, its templates) is read again when the probe
  // flips, never at a look that does not.
  group('ComfyUI started or stopped from outside', () {
    testWidgets('the probe flips to answering: ComfyUI is read again, and '
        '«Prova» comes on in the card and on a ready row, without «Controlla '
        'di nuovo»', (t) async {
      var up = false;
      var stats = 0, loaders = 0, nodes = 0, templates = 0;
      final looks = StreamController<ComfyLive>();
      addTearDown(looks.close);
      final c = await _pump(
        t,
        settings: _sd15,
        liveStream: looks.stream,
        rows: true,
        statsNow: () {
          stats++;
          return up ? comfyOnThisMachine : null;
        },
        loadersNow: () {
          loaders++;
          return up ? loadersOnThisMachine : null;
        },
        factsNow: () => up ? _trialNodes : null,
        factsRead: () => nodes++,
        extra: [
          comfyTemplatesProvider.overrideWith((ref) async {
            templates++;
            return null;
          }),
        ],
      );
      c.listen(comfyTemplatesProvider, (_, _) {});
      looks.add(_silent(ourComfyContainer(running: false)));
      await _settle(t);
      expect(_trialWhy(t), 'ComfyUI è spento');
      expect(_rowTrial(t, 'sd15').onPressed, isNull);
      final before = (stats, loaders, nodes, templates);

      // Started from a terminal: the next look answers.
      up = true;
      looks.add(_on);
      await _settle(t);
      expect(stats, greaterThan(before.$1), reason: 'stats');
      expect(loaders, greaterThan(before.$2), reason: 'loaders');
      expect(nodes, greaterThan(before.$3), reason: 'nodes');
      expect(templates, greaterThan(before.$4), reason: 'templates');
      expect(_trialWhy(t), isNull);
      expect(_trialButton(t).onPressed, isNotNull);
      expect(_rowTrial(t, 'sd15').onPressed, isNotNull);
    });

    testWidgets('a look that does not flip reads nothing again; the flip to '
        'silent does', (t) async {
      var up = true;
      var stats = 0, loaders = 0, nodes = 0, templates = 0;
      final looks = StreamController<ComfyLive>();
      addTearDown(looks.close);
      final c = await _pump(
        t,
        settings: _sd15,
        liveStream: looks.stream,
        rows: true,
        statsNow: () {
          stats++;
          return up ? comfyOnThisMachine : null;
        },
        loadersNow: () {
          loaders++;
          return up ? loadersOnThisMachine : null;
        },
        factsNow: () => up ? _trialNodes : null,
        factsRead: () => nodes++,
        extra: [
          comfyTemplatesProvider.overrideWith((ref) async {
            templates++;
            return null;
          }),
        ],
      );
      c.listen(comfyTemplatesProvider, (_, _) {});
      looks.add(_on);
      await _settle(t);
      expect(_trialButton(t).onPressed, isNotNull);
      final reads = (stats, loaders, nodes, templates);

      // The next looks still answer, a job in ComfyUI's queue or not.
      looks
        ..add(_on)
        ..add(
          ComfyLive(
            answers: true,
            stats: _stats,
            queue: (running: 1, pending: 0),
          ),
        );
      await _settle(t);
      expect((stats, loaders, nodes, templates), reads);

      // Stopped from a terminal: the next look is silent.
      up = false;
      looks.add(_silent(ourComfyContainer(running: false)));
      await _settle(t);
      expect(stats, greaterThan(reads.$1), reason: 'stats');
      expect(loaders, greaterThan(reads.$2), reason: 'loaders');
      expect(nodes, greaterThan(reads.$3), reason: 'nodes');
      expect(templates, greaterThan(reads.$4), reason: 'templates');
      expect(_trialWhy(t), 'ComfyUI è spento');
      expect(_rowTrial(t, 'sd15').onPressed, isNull);
    });
  });

  // Fix round 1, gap 2: with «Nessuno» the card is compact; a trial still
  // shows there, and Orca still hears it. One panel at a time.
  group('a trial with «Nessuno»', () {
    testWidgets('the compact card shows a trial started from a recipe row, '
        'and Orca hears its start and its end, once each', (t) async {
      final heard = _hearing(t);
      final trial = _ShownTrial(const TrialState());
      await _pump(
        t,
        settings: const ExtendedAppSettings(),
        extra: [imageTrialProvider.overrideWith((ref) => trial)],
      );
      expect(find.text(_none), findsOneWidget);
      expect(find.byType(TrialPanel), findsOneWidget);
      // Before a trial the compact card is as it was.
      expect(_key('image.engine.trial.panel'), findsNothing);

      trial.show(const TrialState(recipeId: 'sd15', phase: TrialPhase.queued));
      await _settle(t);
      expect(
        t.widget<Text>(_key('image.engine.trial.title')).data,
        'Prova di SD 1.5',
      );
      trial.show(_sd15Done);
      await _settle(t);
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Prova finita: immagine pronta',
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.result')).data,
        '512×512 · 20 passi · 3,4 s',
      );
      expect(find.text(_none), findsOneWidget);
      expect(heard.where((h) => h.startsWith('Prova')).toList(), [
        'Prova avviata: SD 1.5',
        'Prova finita: immagine pronta',
      ]);
    });

    testWidgets('«Non usare» during a trial started from a row: the panel '
        'moves to the compact card, one at a time, and each word is said '
        'once', (t) async {
      final heard = _hearing(t);
      final trial = _ShownTrial(const TrialState());
      await _pump(
        t,
        settings: _sd15,
        stats: comfyOnThisMachine,
        loaders: loadersOnThisMachine,
        facts: _trialNodes,
        rows: true,
        extra: [imageTrialProvider.overrideWith((ref) => trial)],
      );
      await t.tap(_key('image.recipe.sd15.trial'));
      await _settle(t);
      expect(find.byType(TrialPanel), findsOneWidget);
      expect(
        t.widget<Text>(_key('image.engine.trial.title')).data,
        'Prova di SD 1.5',
      );

      await t.tap(_key('image.engine.unuse'));
      await _settle(t);
      expect(find.text(_none), findsOneWidget);
      expect(find.byType(TrialPanel), findsOneWidget);
      expect(_key('image.engine.trial.panel'), findsOneWidget);

      trial.show(_sd15Done);
      await _settle(t);
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Prova finita: immagine pronta',
      );
      expect(heard.where((h) => h.startsWith('Prova')).toList(), [
        'Prova avviata: SD 1.5',
        'Prova finita: immagine pronta',
      ]);
    });
  });
}
