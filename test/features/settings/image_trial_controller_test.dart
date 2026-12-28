// ImageTrialController (spec 2026-11-23-image-engine-deck, §14.1-14.2): one
// «Prova» at a time through the InferenceGate, on a ComfyUI faked at its
// transports (no port, no socket), a GPU sampler and a clock of the test's.
// The polls and the samples are 2 ms apart; the caps stay 5 and 15 minutes,
// and the clock jumps past them.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_graphs.dart';
import 'package:brainiac_plus/core/image_engine/comfy_state.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/core/image_engine/generation_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cancellation_signal.dart';
import 'package:brainiac_plus/features/ai_assistant/services/generation_tool.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/generation_desk.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_trial_controller.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/model_catalog/machine_fixtures.dart';
import 'images_fakes.dart';
import 'settings_screen_fakes.dart' show SeededSettings;

const _endpoint = 'http://127.0.0.1:8188';

/// What ComfyUI 0.46.0 says of every node the trial graphs use (Task 19's
/// fixture).
final _objectInfo = File(
  'test/fixtures/image_engine/object_info_trial.json',
).readAsStringSync();
final _nodes = parseObjectInfo(_objectInfo)!;

final _sd15 = catalogEntryById('sd15')!;
final _wan = catalogEntryById('wan22-ti2v-5b')!;

/// The file names [graph]'s loaders ask ComfyUI for.
Set<String> _namesIn(TrialGraph graph) => {
  for (final node in graph.prompt.values.cast<Map<String, Object?>>())
    for (final MapEntry(:key, :value)
        in (node['inputs']! as Map<String, Object?>).entries)
      if (const {
        'ckpt_name',
        'unet_name',
        'clip_name',
        'clip_name1',
        'clip_name2',
        'vae_name',
        'lora_name',
      }.contains(key))
        value! as String,
};

/// SD 1.5 and Wan 2.2 TI2V 5B ready on this machine: their files on the
/// disk, ComfyUI's loaders seeing them, every node a trial graph uses.
final TrialFacts _ready = (
  index: thisMachineIndex,
  loaderNames: loadersOnThisMachine.names,
  nodes: _nodes,
);

/// ComfyUI as the image engine, at its default address.
const _comfyui = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// The history ComfyUI writes for a prompt that went well: its file in
/// `output/brainiac`.
Map<String, Object?> _success(String filename, {bool animated = false}) => {
  'prompt': const <Object?>[],
  'outputs': {
    '9': {
      'images': [
        {'filename': filename, 'subfolder': 'brainiac', 'type': 'output'},
      ],
      if (animated) 'animated': [true],
    },
  },
  'status': {
    'status_str': 'success',
    'completed': true,
    'messages': const <Object?>[],
  },
};

/// ComfyUI on fake transports: what a trial asks and posts is kept, and
/// what ComfyUI answers is the test's to say. [down]: its port refuses
/// everything, as when it is stopped or restarting (a POST is still kept,
/// to count the tries).
class _Comfy {
  bool down = false;

  /// How many of the next `/queue` go unanswered, the rest of ComfyUI up: a
  /// ComfyUI slow for a moment.
  int silentPolls = 0;

  /// `/queue`: by default the trial's own prompt, running.
  ({int running, int pending}) queue = (running: 1, pending: 0);

  /// `/api/features` `server_boot_id`: it changes when ComfyUI restarts.
  String boot = 'boot-1';

  /// What ComfyUI's torch holds of the GPU, as `/system_stats` says it
  /// (`torch_vram_total` of the R9700): 2 MiB, no model, as on this
  /// machine idle; the models of its last job when larger (smart memory).
  /// Null: `/system_stats` does not answer.
  int? held = 2 * 1024 * 1024;

  /// `/history/<id>` once the prompt ended; null while it runs.
  Map<String, Object?>? entry;

  /// The prompt [succeed] ended: [entry] is only its history.
  String? ended;

  /// Every `/history` answer waits for it, when set: a ComfyUI slow to say
  /// how the prompt ended.
  Completer<void>? historyHold;

  /// What `/view` gives; null: nothing (a missing file, or over 64 MB).
  List<int>? image = const [137, 80, 78, 71];

  /// `POST /prompt` refused with this message (a 400), when set.
  String? refuse;

  /// The whole `/object_info`, for the real node facts provider.
  String? objectInfo;

  /// The GETs, in order: their path, and the query of `/view`.
  final reads = <String>[];
  final posts = <({String path, Map<String, Object?> body})>[];

  /// The graphs posted, in order.
  final graphs = <Map<String, Object?>>[];

  /// Every `/queue` asked, and those asked while [down].
  int queueReads = 0;
  int silentQueues = 0;

  /// The WebSocket of each trial, by the address it opened.
  final sockets = <Uri>[];
  StreamController<String>? socket;

  /// The ids of the last prompt posted.
  String? promptId;
  String? clientId;

  /// A record of the order things happened in, shared with the GPU.
  List<String>? log;

  ComfyUiClient client([String endpoint = _endpoint]) => fakeComfyClient(
    endpoint,
    get: _get,
    post: _post,
    getBytes: _bytes,
    socket: _socket,
  );

  Future<ComfyHttpReply> _get(Uri url, Duration timeout) async {
    reads.add(url.path);
    if (url.path == '/queue') {
      queueReads++;
      if (down || silentPolls > 0) {
        silentQueues++;
        if (!down) {
          silentPolls--;
          throw StateError('troppo lento');
        }
      }
    }
    if (down) throw StateError('porta chiusa');
    if (url.path == '/system_stats') {
      log?.add('GET /system_stats');
      final torch = held;
      if (torch == null) return const ComfyHttpReply(404, '');
      return ComfyHttpReply(
        200,
        jsonEncode({
          'system': {'comfyui_version': '0.46.0'},
          'devices': [
            {
              'name': 'cuda:0 AMD Radeon Graphics : native',
              'type': 'cuda',
              'index': 0,
              'vram_total': 34208743424,
              'vram_free': 30000000000,
              'torch_vram_total': torch,
              'torch_vram_free': 0,
            },
            {
              'name': 'cpu',
              'type': 'cpu',
              'index': null,
              'vram_total': 130144526336,
              'vram_free': 108973137920,
              'torch_vram_total': 130144526336,
              'torch_vram_free': 108973137920,
            },
          ],
        }),
      );
    }
    if (url.path == '/queue') {
      return ComfyHttpReply(
        200,
        jsonEncode({
          'queue_running': List.filled(queue.running, const <Object?>[]),
          'queue_pending': List.filled(queue.pending, const <Object?>[]),
        }),
      );
    }
    if (url.path == '/api/features') {
      return ComfyHttpReply(200, jsonEncode({'server_boot_id': boot}));
    }
    if (url.path == '/object_info' && objectInfo != null) {
      return ComfyHttpReply(200, objectInfo!);
    }
    if (url.path.startsWith('/history/')) {
      final id = url.pathSegments.last;
      final hold = historyHold;
      if (hold != null) await hold.future;
      final e = ended == null || ended == id ? entry : null;
      return ComfyHttpReply(200, jsonEncode(e == null ? {} : {id: e}));
    }
    return const ComfyHttpReply(404, '');
  }

  Future<ComfyHttpReply> _post(Uri url, String body, Duration timeout) async {
    final json = jsonDecode(body) as Map<String, Object?>;
    posts.add((path: url.path, body: json));
    log?.add('POST ${url.path}');
    if (down) throw StateError('porta chiusa');
    if (url.path == '/prompt') {
      promptId = json['prompt_id']! as String;
      clientId = json['client_id']! as String;
      graphs.add(json['prompt']! as Map<String, Object?>);
      final no = refuse;
      if (no != null) {
        return ComfyHttpReply(
          400,
          jsonEncode({
            'error': {'message': no},
          }),
        );
      }
      return ComfyHttpReply(
        200,
        jsonEncode({'prompt_id': promptId, 'number': 7, 'node_errors': {}}),
      );
    }
    return const ComfyHttpReply(200, '');
  }

  Future<List<int>?> _bytes(Uri url, Duration timeout, int maxBytes) async {
    reads.add('${url.path}?${url.query}');
    if (down) throw StateError('porta chiusa');
    return image;
  }

  Stream<String> _socket(Uri url) {
    sockets.add(url);
    final s = socket = StreamController<String>();
    return s.stream;
  }

  /// A message of the WebSocket for the last prompt.
  void send(String type, [Map<String, Object?> data = const {}]) => socket!.add(
    jsonEncode({
      'type': type,
      'data': {'prompt_id': promptId, ...data},
    }),
  );

  /// The prompt ends well: its history first, as ComfyUI writes it, then
  /// `execution_success` and the last `executing`.
  void succeed([String filename = 'prova_sd15_00001_.png']) {
    ended = promptId;
    entry = _success(filename, animated: filename.endsWith('.webp'));
    send('execution_success');
    send('executing', {'node': null});
  }

  /// The paths posted after the prompt, with their bodies.
  List<List<Object?>> get afterPrompt => [
    for (final p in posts.skip(1)) [p.path, p.body],
  ];

  int posted(String path) => posts.where((p) => p.path == path).length;
}

/// The app's gate, counting the trial's own turns: the chat takes its turn
/// and gives it back without being counted ([chatEnters], [chatLeaves]).
class _Gate extends InferenceGate {
  var enters = 0;
  var leaves = 0;

  @override
  void enter() {
    enters++;
    super.enter();
  }

  @override
  void leave() {
    leaves++;
    super.leave();
  }

  void chatEnters() => super.enter();
  void chatLeaves() => super.leave();
}

/// A ComfyUI client that breaks when the prompt goes: a fault of the app,
/// not ComfyUI's no.
class _BreaksOnSubmit extends ComfyUiClient {
  _BreaksOnSubmit(_Comfy c)
    : super(
        _endpoint,
        get: c._get,
        post: c._post,
        getBytes: c._bytes,
        socket: c._socket,
      );

  @override
  Future<ComfySubmit> submitPrompt(
    Map<String, Object?> graph, {
    required String promptId,
    required String clientId,
  }) async => throw StateError('rotto');
}

/// A ComfyUI client whose prompt reaches ComfyUI, and whose reply is lost:
/// ComfyUI queued it, the app heard a fault.
class _PostsThenBreaks extends ComfyUiClient {
  _PostsThenBreaks(_Comfy c)
    : super(
        _endpoint,
        get: c._get,
        post: c._post,
        getBytes: c._bytes,
        socket: c._socket,
      );

  @override
  Future<ComfySubmit> submitPrompt(
    Map<String, Object?> graph, {
    required String promptId,
    required String clientId,
  }) async {
    await super.submitPrompt(graph, promptId: promptId, clientId: clientId);
    throw StateError('risposta persa');
  }
}

/// The history ComfyUI writes for a prompt it interrupted while it ran.
Map<String, Object?> _interrupted() => {
  'prompt': const <Object?>[],
  'outputs': const <String, Object?>{},
  'status': {
    'status_str': 'error',
    'completed': false,
    'messages': [
      ['execution_interrupted', <String, Object?>{}],
    ],
  },
};

/// A trial controller on the fakes: ComfyUI is [comfy], the gate [gate],
/// the GPU uses [vram] bytes (null: unread), the clock says [clock]; the
/// outputs folder is ~/ai/outputs of /home/tester unless [outputs] says.
class _Rig {
  _Rig({
    TrialFacts? facts,
    this.activity,
    bool rocm = false,
    Map<String, int> measures = const {},
    String? outputs = '/home/tester/ai/outputs',
    ComfyUiClient Function(_Comfy comfy)? client,
  }) {
    comfy.log = log;
    final known = facts ?? _ready;
    controller = ImageTrialController(
      comfy: () => client == null ? comfy.client() : client(comfy),
      gate: gate,
      facts: () async => known,
      engineActivity: () => activity,
      vramUsed: () async {
        samples.add(vram);
        log.add('vram');
        return vram;
      },
      processVram: () async {
        processReads++;
        return procs;
      },
      compilesKernels: () async => rocm,
      measured: (id) async => measures[id],
      record: (id, bytes) => recorded[id] = bytes,
      outputsPath: () async => outputs,
      home: () => '/home/tester',
      now: () => clock,
      poll: const Duration(milliseconds: 2),
      sample: const Duration(milliseconds: 2),
    );
    addTearDown(controller.dispose);
  }

  final comfy = _Comfy();
  final gate = _Gate();
  final log = <String>[];
  ComfyActivity? activity;
  final recorded = <String, int>{};
  final samples = <int?>[];
  int? vram = 2 * gib;

  /// What the GPU's processes the app can read hold: ComfyUI's (null: no
  /// ComfyUI process is readable) and everyone else's; null: the processes
  /// are not read at all. By default ComfyUI is not readable and nobody
  /// else holds anything: the card's total is the measure.
  ({int? comfy, int others})? procs = (comfy: null, others: 0);

  /// How many times the processes were read: once at the start, then once
  /// at every sample, whichever way the trial measures.
  int processReads = 0;
  DateTime clock = DateTime(2026, 11, 24, 10, 40);
  late final ImageTrialController controller;

  TrialState get state => controller.state;

  /// The last trial started, to its end.
  Future<void> run = Future.value();

  /// Starts a trial of [recipe] (SD 1.5 by default).
  void begin([ModelCatalogEntry? recipe]) =>
      run = controller.run(recipe ?? _sd15);

  /// Starts a trial of [recipe] and waits until its prompt is posted.
  Future<void> start([ModelCatalogEntry? recipe]) async {
    begin(recipe);
    await _until(() => comfy.promptId != null, 'the prompt posted');
  }

  /// Its prompt begins to run, as ComfyUI's first `executing` says.
  Future<void> runs() async {
    comfy.send('executing', {'node': '4'});
    await _until(() => state.phase == TrialPhase.running, 'it runs');
  }

  /// The GPU uses [bytes] (null: unread) while its prompt runs, until two
  /// samples saw it (the processes are read at every sample).
  Future<void> holds(int? bytes) async {
    vram = bytes;
    final seen = processReads;
    await _until(() => processReads > seen + 1, 'two samples');
  }

  /// A few looks at ComfyUI go by.
  Future<void> looks([int n = 2]) async {
    final polls = comfy.queueReads;
    await _until(() => comfy.queueReads > polls + n, 'looks go on');
  }

  /// The gate as the trial left it: entered once, left once, free.
  void expectGateLeft() =>
      expect((gate.enters, gate.leaves, gate.busy), (1, 1, false));
}

/// Waits until [ok] holds, looking every millisecond, for at most 3 s.
Future<void> _until(bool Function() ok, [String what = 'the condition']) async {
  final watch = Stopwatch()..start();
  while (!ok()) {
    if (watch.elapsed > const Duration(seconds: 3)) fail('never: $what');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// A machine probe whose GPU uses [used] bytes of the R9700's 31,9 GB.
class _Probe extends FakeMachineProbe {
  int? used;
  final makers = <GpuMaker>[];

  @override
  Future<({int used, int total})?> gpuVram(GpuMaker maker) async {
    makers.add(maker);
    final u = used;
    return u == null ? null : (used: u, total: 34208743424);
  }
}

void main() {
  group('a generation', () {
    GenerationRequest ask(String prompt, {bool image = false}) =>
        GenerationRequest(
          prompt: prompt,
          seed: 7,
          spec: trialSpecs[image ? _wan.id : _sd15.id]!,
          startImage: image ? const [1, 2, 3] : null,
          startImageName: image ? 'brainiac_ab.png' : null,
        );

    test('several pieces, one after the other, the VRAM freed once', () async {
      final r = _Rig();
      final flow = r.controller.generate(_sd15, [ask('uno'), ask('due')]);
      await _until(() => r.comfy.graphs.length == 1, 'the first');
      final first = r.comfy.promptId;
      r.comfy.succeed('a_00001_.png');
      await _until(() => r.comfy.graphs.length == 2, 'the second');
      expect(r.comfy.promptId, isNot(first));
      expect(r.comfy.posted('/free'), 0, reason: 'the models stay for it');
      r.comfy.succeed('b_00001_.png');
      final outcome = await flow;
      expect(outcome.end.phase, TrialPhase.done);
      expect(
        [for (final m in outcome.made) m.savedAs],
        [endsWith('a_00001_.png'), endsWith('b_00001_.png')],
      );
      expect(jsonEncode(r.comfy.graphs.first), contains('uno'));
      expect(jsonEncode(r.comfy.graphs.last), contains('due'));
      expect(r.comfy.posted('/free'), 1);
      expect(r.recorded, isEmpty, reason: 'only a trial is a measure');
      r.expectGateLeft();
    });

    test('the second fails: the first is kept', () async {
      final r = _Rig();
      final flow = r.controller.generate(_sd15, [ask('uno'), ask('due')]);
      await _until(() => r.comfy.graphs.length == 1, 'the first');
      r.comfy
        ..succeed()
        ..refuse = 'no';
      final outcome = await flow;
      expect(outcome.made, hasLength(1));
      expect(outcome.end.phase, TrialPhase.failed);
      r.expectGateLeft();
    });

    test('the chat that asked does not wait for itself', () async {
      final r = _Rig();
      r.gate.chatEnters();
      final flow = r.controller.generate(_sd15, [
        ask('uno'),
      ], waitForChat: false);
      await _until(() => r.comfy.graphs.isNotEmpty, 'posted');
      r.comfy.succeed();
      expect((await flow).end.phase, TrialPhase.done);
      r.gate.chatLeaves();
    });

    test('from the background it waits for the chat, and can stop', () async {
      final r = _Rig();
      r.gate.chatEnters();
      final signal = CancellationSignal();
      final flow = r.controller.generate(_sd15, [ask('uno')], signal: signal);
      await pumpEventQueue();
      expect(r.comfy.graphs, isEmpty);
      signal.cancel();
      expect((await flow).end.phase, TrialPhase.stopped);
      r.gate.chatLeaves();
    });

    test(
      'stopped while it runs: interrupted, and the next flow goes',
      () async {
        final r = _Rig();
        final signal = CancellationSignal();
        final a = r.controller.generate(_sd15, [ask('uno')], signal: signal);
        final b = r.controller.generate(_sd15, [ask('due')]);
        await _until(() => r.comfy.graphs.length == 1, 'the first');
        signal.cancel();
        expect((await a).end.phase, TrialPhase.stopped);
        await _until(() => r.comfy.graphs.length == 2, 'the second');
        r.comfy.succeed();
        expect((await b).end.phase, TrialPhase.done);
      },
    );

    test('a first frame ComfyUI does not take: no video without it', () async {
      final r = _Rig(
        client: (c) => ComfyUiClient(
          _endpoint,
          get: c._get,
          post: c._post,
          getBytes: c._bytes,
          socket: c._socket,
          upload: (_, _, _, _) async => const ComfyHttpReply(500, ''),
        ),
      );
      final outcome = await r.controller.generate(_wan, [
        ask('onde', image: true),
      ]);
      expect(outcome.end.phase, TrialPhase.failed);
      expect(r.comfy.graphs, isEmpty);
    });
  });

  group('the copy', () {
    test('the words of the brief', () {
      expect(
        kTrialWaitingChat,
        'La chat sta usando il modello: la prova parte quando ha finito',
      );
      expect(trialAheadLine(1), 'ComfyUI ha 1 lavoro prima di questo');
      expect(trialAheadLine(3), 'ComfyUI ha 3 lavori prima di questo');
      expect(trialStepLine(3, 8), 'Passo 3 di 8');
      expect(
        kTrialFirstTime,
        'La prima volta ComfyUI compila i kernel: può metterci di più',
      );
      expect(kTrialImageReady, 'Prova finita: immagine pronta');
      expect(kTrialVideoReady, 'Prova finita: video pronto');
      expect(kTrialFreed, 'VRAM liberata');
      expect(
        trialCapLine(const Duration(minutes: 5)),
        'La prova ha superato 5 minuti: l\'ho fermata.',
      );
      expect(
        kTrialComfyGone,
        'ComfyUI non risponde più: la prova si è fermata.',
      );
      expect(
        kTrialChatBusy,
        'La chat usa la GPU insieme alla prova: tutte e due vanno più piano.',
      );
      expect(kTrialAlreadyRunning, 'C\'è già una prova in corso.');
    });

    test('a failure is the node and the first line of the exception', () {
      expect(
        trialFailureLine(
          'KSampler',
          'HIP out of memory. Tried to allocate 2.00 GiB\nTraceback (most '
              'recent call last):\n  File "execution.py"',
        ),
        'KSampler: HIP out of memory. Tried to allocate 2.00 GiB',
      );
      expect(trialFailureLine('', 'boom\nmore'), 'boom');
      expect(trialFailureLine('VAEDecode', ''), 'VAEDecode: errore');
      expect(trialFailureLine('', ''), 'ComfyUI ha dato un errore.');
    });

    test('where the trial is saved, with «~» for the home', () {
      const file = ComfyOutputFile(
        filename: 'prova_sd15_00001_.png',
        subfolder: 'brainiac',
      );
      expect(
        trialSavedAs(
          file,
          outputsPath: '/home/tester/ai/outputs/',
          home: '/home/tester',
        ),
        '~/ai/outputs/brainiac/prova_sd15_00001_.png',
      );
      expect(
        trialSavedAs(file, outputsPath: '/srv/comfy/out', home: '/home/tester'),
        '/srv/comfy/out/brainiac/prova_sd15_00001_.png',
      );
      // The compose does not say: ComfyUI's own folder.
      expect(
        trialSavedAs(file, outputsPath: null, home: '/home/tester'),
        'output/brainiac/prova_sd15_00001_.png',
      );
    });
  });

  group('the plan', () {
    test('a ready recipe: its graph names each file at the path ComfyUI '
        'finds it, saved in brainiac/', () {
      // SD 1.5 at its own path, at its exact size.
      final index = ModelFolderIndex(
        rootExists: true,
        files: const [
          IndexedFile(
            folder: 'checkpoints',
            relPath: 'sd15/v1-5-pruned-emaonly-fp16.safetensors',
            bytes: 2132696762,
          ),
        ],
      );
      final plan = trialPlanOf(
        _sd15,
        index: index,
        loaderNames: {
          'CheckpointLoaderSimple': {
            'sd15/v1-5-pruned-emaonly-fp16.safetensors',
          },
        },
        nodes: _nodes,
      );
      expect(plan.refusal, isNull);
      expect(plan.spec, same(trialSpecs['sd15']));
      final nodes = plan.graph!.prompt.values.cast<Map<String, Object?>>();
      Map<String, Object?> inputs(String type) =>
          nodes.firstWhere((n) => n['class_type'] == type)['inputs']!
              as Map<String, Object?>;
      expect(
        inputs('CheckpointLoaderSimple')['ckpt_name'],
        'sd15/v1-5-pruned-emaonly-fp16.safetensors',
      );
      expect(inputs('SaveImage')['filename_prefix'], 'brainiac/prova_sd15');
    });

    // Ruling R71 (light check of 8e1c008e, which replaced C5's «a copy at
    // another path is missing»): a copy at another path that ComfyUI
    // resolves to the file is what the graph names. C5 (ruling R58):
    // another file of its name where ComfyUI reads first, with no usable
    // copy, is what the trial would load.
    test('a copy at another path runs, named by that path; a file in the way '
        'says where', () {
      final copy = trialPlanOf(
        _sd15,
        index: const ModelFolderIndex(
          rootExists: true,
          files: [
            IndexedFile(
              folder: 'checkpoints',
              relPath: 'mine/v1-5-pruned-emaonly-fp16.safetensors',
              bytes: 2132696762,
            ),
          ],
        ),
        loaderNames: {
          'CheckpointLoaderSimple': {
            'mine/v1-5-pruned-emaonly-fp16.safetensors',
          },
        },
        nodes: _nodes,
      );
      expect(copy.refusal, isNull);
      expect(_namesIn(copy.graph!), {
        'mine/v1-5-pruned-emaonly-fp16.safetensors',
      });

      final z = catalogEntryById('z-image-turbo')!;
      final model = z.files.singleWhere((f) => f.folder == 'diffusion_models');
      final hidden = trialPlanOf(
        z,
        index: ModelFolderIndex(
          rootExists: true,
          files: [
            for (final f in z.files)
              IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes),
            IndexedFile(
              folder: 'unet',
              relPath: model.path,
              bytes: model.bytes - 1,
            ),
          ],
        ),
        loaderNames: null,
        nodes: _nodes,
      );
      expect(
        hidden.refusal,
        'Esiste già un ${model.fileName} diverso in unet: spostalo o '
        'rinominalo, poi controlla di nuovo.',
      );
    });

    // Light check of 8e1c008e (conv-recipe-copy-elsewhere), ruling R71:
    // the four recipes whose path has a subfolder, their files at the top
    // of their folders (where ComfyUI's own download and the workflows'
    // «Scarica i mancanti» put them), were refused with «Manca il file».
    test('copies at the top of their folders: the plan runs, and its graph '
        'names the bare names', () {
      for (final id in [
        'sd15',
        'sdxl-base-1.0',
        'flux1-dev-q6k-gguf',
        'wan22-ti2v-5b',
      ]) {
        final recipe = catalogEntryById(id)!;
        final names = {for (final f in recipe.files) f.fileName};
        final plan = trialPlanOf(
          recipe,
          index: ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in recipe.files)
                IndexedFile(
                  folder: f.folder,
                  relPath: f.fileName,
                  bytes: f.bytes,
                ),
            ],
          ),
          // ComfyUI's loaders list them by those names.
          loaderNames: {
            for (final node in const [
              'CheckpointLoaderSimple',
              'UNETLoader',
              'UnetLoaderGGUF',
              'CLIPLoader',
              'DualCLIPLoader',
              'VAELoader',
            ])
              node: names,
          },
          nodes: _nodes,
        );
        expect(plan.refusal, isNull, reason: id);
        expect(_namesIn(plan.graph!), names, reason: id);
      }
    });

    test('why a trial cannot start', () {
      TrialPlan plan(
        ModelCatalogEntry recipe, {
        ModelFolderIndex? index,
        Map<String, Set<String>>? loaders,
        NodeFacts? nodes,
      }) => trialPlanOf(
        recipe,
        index: index ?? thisMachineIndex,
        loaderNames: loaders ?? loadersOnThisMachine.names,
        nodes: nodes,
      );

      // A recipe with no trial of its own.
      final other = catalogEntryById('flux1-dev-q6k-gguf')!;
      final noSpec = ModelCatalogEntry(
        id: 'mia-ricetta',
        title: other.title,
        job: other.job,
        runtime: other.runtime,
        tier: other.tier,
        purpose: other.purpose,
        files: other.files,
        downloadBytes: other.downloadBytes,
        weightsBytes: other.weightsBytes,
        peakVramBytes: other.peakVramBytes,
        licence: other.licence,
        sources: other.sources,
        checkedOn: other.checkedOn,
      );
      expect(
        plan(noSpec, nodes: _nodes).refusal,
        'Questa ricetta non ha una prova.',
      );
      // ComfyUI does not say its nodes.
      expect(plan(_sd15).refusal, 'ComfyUI non risponde: la prova non parte.');
      // A file not on the disk.
      expect(
        plan(
          _sd15,
          index: const ModelFolderIndex(rootExists: true),
          nodes: _nodes,
        ).refusal,
        'Manca il file v1-5-pruned-emaonly-fp16.safetensors: scarica la '
        'ricetta prima.',
      );
      // A node this ComfyUI lacks: trialRefusal's words.
      expect(
        plan(
          _sd15,
          nodes: NodeFacts(
            nodes: _nodes.nodes.difference({'KSampler'}),
            apiNodes: const {},
            customPacks: const {},
          ),
        ).refusal,
        'Questo ComfyUI non ha il nodo KSampler',
      );
      // A file the loader does not list.
      expect(
        plan(_sd15, loaders: const {}, nodes: _nodes).refusal,
        'ComfyUI non vede il file v1-5-pruned-emaonly-fp16.safetensors',
      );
    });
  });

  group('the chat first', () {
    test('with the gate busy the trial waits, posting nothing; it posts '
        'once the gate is idle, and holds the gate to its end', () async {
      final r = _Rig()..gate.chatEnters();
      r.begin();
      await _until(() => r.state.phase == TrialPhase.waitingChat);
      expect(r.controller.running, isTrue);
      expect(r.state.line, kTrialWaitingChat);
      await pumpEventQueue();
      expect(r.comfy.posts, isEmpty);
      expect(r.comfy.sockets, isEmpty);
      expect(r.gate.enters, 0);

      r.gate.chatLeaves();
      await _until(() => r.comfy.promptId != null, 'the prompt posted');
      expect([for (final p in r.comfy.posts) p.path], ['/prompt']);
      expect(r.gate.enters, 1);
      expect(r.gate.busy, isTrue, reason: 'background tasks wait for it');
      expect(r.gate.leaves, 0);

      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      r.expectGateLeft();
      expect(r.controller.running, isFalse);
    });

    test('stopped while it waits: nothing posted, the gate never taken, '
        'the chat keeps it', () async {
      final r = _Rig()..gate.chatEnters();
      r.begin();
      await _until(() => r.state.phase == TrialPhase.waitingChat);
      await r.controller.stop();
      expect(r.state.phase, TrialPhase.stopped);
      expect(r.state.error, isNull);
      await r.run;
      expect(r.comfy.posts, isEmpty);
      expect((r.gate.enters, r.gate.leaves), (0, 0));
      expect(r.gate.busy, isTrue, reason: 'the chat still holds it');
      expect(r.controller.running, isFalse);
    });

    test('the chat starting during a trial sets chatBusy and does not stop '
        'it; the VRAM it shared is no measure', () async {
      final r = _Rig();
      await r.start();
      r.comfy.send('executing', {'node': '4'});
      expect(r.state.chatBusy, isFalse);
      r.gate.chatEnters();
      await _until(() => r.state.chatBusy, 'chatBusy');
      expect(r.state.phase, TrialPhase.running);
      r.vram = 20 * gib;
      final seen = r.samples.length;
      await _until(() => r.samples.length > seen + 1, 'a sample beside it');
      r.gate.chatLeaves();
      await _until(() => !r.state.chatBusy, 'chatBusy over');

      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.comfy.posted('/interrupt'), 0);
      expect(r.state.chatBusy, isFalse);
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
      r.expectGateLeft();
    });
  });

  group('one at a time', () {
    test('a second run while one runs is refused: «C\'è già una prova in '
        'corso.»; the first goes on', () async {
      final r = _Rig();
      await r.start();
      await r.controller.run(_wan);
      expect(r.state.error, kTrialAlreadyRunning);
      expect(r.state.recipeId, 'sd15');
      expect(r.state.phase, TrialPhase.queued);
      expect(r.comfy.posted('/prompt'), 1);
      expect(r.comfy.sockets, hasLength(1));
      expect(r.gate.enters, 1);

      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.error, isNull);
      expect(r.comfy.posted('/prompt'), 1);
    });

    test(
      'a trial is refused while ComfyUI starts, stops or restarts',
      () async {
        final r = _Rig(activity: ComfyActivity.restarting);
        await r.controller.run(_sd15);
        expect(r.state.phase, TrialPhase.failed);
        expect(
          r.state.error,
          'ComfyUI: c\'è un\'azione in corso (Riavvio…): riprova quando è '
          'finita.',
        );
        expect(r.comfy.posts, isEmpty);
        expect((r.gate.enters, r.gate.leaves), (0, 0));
        expect(r.controller.running, isFalse);
      },
    );

    test('each trial listens on a socket of its own', () async {
      final r = _Rig();
      await r.start();
      final firstClient = r.comfy.clientId;
      r.comfy.succeed();
      await r.run;
      r.comfy.promptId = null;
      await r.start();
      r.comfy.succeed();
      await r.run;
      expect(r.comfy.sockets, hasLength(2));
      final ids = [
        for (final s in r.comfy.sockets) s.queryParameters['clientId'],
      ];
      expect(ids.toSet(), hasLength(2));
      expect(ids, [firstClient, r.comfy.clientId]);
      expect(r.comfy.sockets.first.path, '/ws');
    });
  });

  group('a trial that goes well', () {
    test('progress 3/8 is «Passo 3 di 8»; execution_success reads /history, '
        'then /view, and gives the result', () async {
      final r = _Rig();
      final started = r.clock;
      await r.start();
      final id = r.comfy.promptId!;
      expect(r.state.phase, TrialPhase.queued);
      expect(r.state.startedAt, started);
      expect(r.state.recipeId, 'sd15');
      // The graph of SD 1.5, its checkpoint as the loader lists it.
      final graph = r.comfy.graphs.single.values.cast<Map<String, Object?>>();
      expect(
        graph.map((n) => n['class_type']),
        containsAll(['CheckpointLoaderSimple', 'KSampler', 'SaveImage']),
      );

      r.clock = r.clock.add(const Duration(seconds: 2));
      r.comfy.send('executing', {'node': '4'});
      r.comfy.send('progress', {'value': 3, 'max': 8, 'node': '5'});
      await _until(() => r.state.step == 3, 'step 3');
      expect(
        (r.state.phase, r.state.step, r.state.maxStep, r.state.ahead),
        (TrialPhase.running, 3, 8, null),
      );
      expect(r.state.line, 'Passo 3 di 8');

      r.clock = r.clock.add(const Duration(milliseconds: 6200));
      r.comfy.reads.clear();
      r.comfy.succeed();
      await r.run;
      final s = r.state;
      expect(s.phase, TrialPhase.done);
      expect(s.line, kTrialImageReady);
      expect(s.error, isNull);
      final result = s.result!;
      expect(result.bytes, [137, 80, 78, 71]);
      expect(result.video, isFalse);
      expect((result.width, result.height, result.steps), (512, 512, 20));
      expect(result.elapsed, const Duration(milliseconds: 6200));
      expect(result.savedAs, '~/ai/outputs/brainiac/prova_sd15_00001_.png');
      // Only the file the history named, from output, after the history.
      const view =
          '/view?filename=prova_sd15_00001_.png&subfolder=brainiac&type=output';
      expect(r.comfy.reads.where((p) => p.startsWith('/view')), [view]);
      expect(
        r.comfy.reads.lastIndexOf('/history/$id'),
        lessThan(r.comfy.reads.indexOf(view)),
      );
      r.expectGateLeft();
    });

    test('behind a job of the browser: «ComfyUI ha 1 lavoro prima di '
        'questo», until its own runs', () async {
      final r = _Rig()..comfy.queue = (running: 1, pending: 1);
      await r.start();
      await _until(() => r.state.ahead == 1, 'one job ahead');
      expect(r.state.phase, TrialPhase.queued);
      expect(r.state.line, 'ComfyUI ha 1 lavoro prima di questo');
      // A job of the browser posted after it is not ahead of it.
      r.comfy.queue = (running: 1, pending: 2);
      final polls = r.comfy.queueReads;
      await _until(() => r.comfy.queueReads > polls + 1, 'two more polls');
      expect(r.state.ahead, 1);

      r.comfy.queue = (running: 1, pending: 1);
      r.comfy.send('executing', {'node': '4'});
      await _until(() => r.state.phase == TrialPhase.running);
      expect(r.state.ahead, isNull);
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
    });

    test('a video: Wan 2.2 TI2V 5B saves an animated WebP, «Prova finita: '
        'video pronto»', () async {
      final r = _Rig();
      await r.start(_wan);
      final save = r.comfy.graphs.single.values
          .cast<Map<String, Object?>>()
          .firstWhere((n) => n['class_type'] == 'SaveAnimatedWEBP');
      expect(
        (save['inputs']! as Map)['filename_prefix'],
        'brainiac/prova_wan22-ti2v-5b',
      );
      r.comfy.succeed('prova_wan22-ti2v-5b_00001_.webp');
      await r.run;
      expect(r.state.line, kTrialVideoReady);
      final result = r.state.result!;
      expect(result.video, isTrue);
      expect((result.width, result.height, result.steps), (640, 352, 20));
      expect(
        result.savedAs,
        '~/ai/outputs/brainiac/prova_wan22-ti2v-5b_00001_.webp',
      );
    });

    test('the socket gone but ComfyUI still there: /history says how it '
        'ended; when, it does not, so no measure', () async {
      final r = _Rig();
      await r.start();
      await r.runs();
      await r.holds(6 * gib);
      unawaited(r.comfy.socket!.close());
      await r.looks();
      expect(r.controller.running, isTrue);
      r.comfy.entry = _success('prova_sd15_00001_.png');
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.result!.bytes, [137, 80, 78, 71]);
      // Its end came from a poll, up to a poll late: the next job of
      // ComfyUI may have begun meanwhile.
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('the end of the run before ComfyUI wrote its history: it waits for '
        'it', () async {
      final r = _Rig();
      await r.start();
      r.comfy.send('execution_success');
      final polls = r.comfy.queueReads;
      await _until(() => r.comfy.queueReads > polls + 1, 'polls go on');
      expect(r.controller.running, isTrue);
      r.comfy.entry = _success('prova_sd15_00001_.png');
      await r.run;
      expect(r.state.phase, TrialPhase.done);
    });

    test('on ROCm a recipe never measured says the kernels compile the '
        'first time; measured, or not ROCm, it does not', () async {
      var r = _Rig(rocm: true);
      await r.start();
      expect(r.state.firstTime, isTrue);
      r.comfy.succeed();
      await r.run;
      expect(r.state.firstTime, isFalse);

      r = _Rig(rocm: true, measures: const {'sd15': 3 * gib});
      await r.start();
      expect(r.state.firstTime, isFalse);
      r.comfy.succeed();
      await r.run;

      r = _Rig();
      await r.start();
      expect(r.state.firstTime, isFalse);
      r.comfy.succeed();
      await r.run;
    });
  });

  group('the measure', () {
    test('the peak sampled during the trial, less what the GPU used before '
        'it, is the measure, and it is kept', () async {
      final r = _Rig();
      await r.start();
      expect(r.samples.first, 2 * gib);
      expect(
        r.log.indexOf('vram'),
        lessThan(r.log.indexOf('POST /prompt')),
        reason: 'read before the prompt goes',
      );
      await r.runs();
      await r.holds(14 * gib);
      r.vram = 9 * gib;
      r.comfy.succeed();
      await r.run;
      expect(r.state.result!.measuredVramBytes, 12 * gib);
      expect(r.recorded, {'sd15': 12 * gib});
    });

    test('a GPU that is not read, or a peak no higher than before, is no '
        'measure', () async {
      var r = _Rig()..vram = null;
      await r.start();
      await r.runs();
      await r.holds(null);
      r.comfy.succeed();
      await r.run;
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);

      r = _Rig();
      await r.start();
      await r.runs();
      await r.holds(1 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('only while its own prompt runs: what the GPU held before its '
        'first event is not its own', () async {
      final r = _Rig();
      await r.start();
      // Something else holds 16 GB for a moment, before the prompt runs.
      r.vram = 18 * gib;
      await r.looks(4);
      r.vram = 2 * gib;
      await r.runs();
      await r.holds(6 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.result!.measuredVramBytes, 4 * gib);
      expect(r.recorded, {'sd15': 4 * gib});
    });

    test('a job of the browser ahead of it: what that job loads would be in '
        'the peak, so no measure', () async {
      final r = _Rig()..comfy.queue = (running: 1, pending: 1);
      await r.start();
      await _until(() => r.state.ahead == 1, 'one job ahead');
      // The job ahead loads its model while the trial waits, and ComfyUI
      // may keep it loaded while the trial runs.
      r.vram = 18 * gib;
      await r.looks();
      r.comfy.queue = (running: 1, pending: 0);
      await r.runs();
      await r.holds(20 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('a job of the browser queued behind it: no measure either', () async {
      final r = _Rig();
      await r.start();
      await r.runs();
      await r.holds(6 * gib);
      r.comfy.queue = (running: 1, pending: 1);
      await r.looks();
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('one last sample when its end is heard: what the prompt reserved in '
        'its last moment (the VAE) counts', () async {
      final r = _Rig();
      await r.start();
      await r.runs();
      await r.holds(6 * gib);
      // Reserved after the last periodic sample, still held at the end.
      r.vram = 8 * gib;
      r.comfy.succeed();
      await r.run;
      expect(r.state.result!.measuredVramBytes, 6 * gib);
      expect(r.recorded, {'sd15': 6 * gib});
    });

    test('the next job of ComfyUI loading after its own end is not in the '
        'measure, however late /history answers', () async {
      final r = _Rig();
      await r.start();
      await r.runs();
      await r.holds(6 * gib);
      r.comfy.historyHold = Completer();
      r.comfy.succeed();
      // Its end is heard: the last sample is taken then, and no more.
      await pumpEventQueue();
      // The next job loads while /history is still to answer.
      r.vram = 30 * gib;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      r.comfy.historyHold!.complete();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.samples, isNot(contains(30 * gib)));
      expect(r.state.result!.measuredVramBytes, 4 * gib);
      expect(r.recorded, {'sd15': 4 * gib});
    });
  });

  // Ruling R59 (review api-2): ComfyUI keeps the last job's models loaded
  // (smart memory). Weights it already holds are in `before`, so the peak
  // would add only what the trial computes: a measure far too small.
  group('ComfyUI\'s own memory before the prompt', () {
    test('ComfyUI holding the models of a job before: the trial runs, and '
        'nothing is recorded', () async {
      final r = _Rig()
        ..comfy.held = 7 * gib
        ..vram = 9 * gib;
      await r.start();
      await r.runs();
      await r.holds(10 * gib + gib ~/ 2);
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('ComfyUI\'s memory not known: nothing is recorded', () async {
      final r = _Rig()..comfy.held = null;
      await r.start();
      await r.runs();
      await r.holds(11 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('ComfyUI holding nothing: the measure is recorded, read just '
        'before the prompt', () async {
      final r = _Rig();
      await r.start();
      expect(
        r.log.indexOf('GET /system_stats'),
        allOf(isNonNegative, lessThan(r.log.indexOf('POST /prompt'))),
      );
      await r.runs();
      await r.holds(11 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.recorded, {'sd15': 9 * gib});
    });
  });

  // Ruling R60 (review api-3): what loads outside ComfyUI during a trial
  // (Qwen started from the deck, Ollama for another program) is not the
  // recipe's.
  group('loads outside ComfyUI', () {
    test('ComfyUI\'s own process readable: its own growth is the measure, '
        'whatever else loads meanwhile', () async {
      final r = _Rig()..procs = (comfy: gib ~/ 5, others: gib);
      await r.start();
      await r.runs();
      // Qwen starts from the deck: 21 GB more on the card.
      r.procs = (comfy: 9 * gib + gib ~/ 5, others: 21 * gib);
      await r.holds(30 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.result!.measuredVramBytes, 9 * gib);
      expect(r.recorded, {'sd15': 9 * gib});
    });

    test('ComfyUI not readable, another holder grew during the run: no '
        'measure', () async {
      final r = _Rig()..procs = (comfy: null, others: gib);
      await r.start();
      await r.runs();
      r.procs = (comfy: null, others: 21 * gib);
      await r.holds(30 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.state.result!.measuredVramBytes, isNull);
      expect(r.recorded, isEmpty);
    });

    test('ComfyUI not readable, nobody else grew: the card\'s total is the '
        'measure', () async {
      final r = _Rig()..procs = (comfy: null, others: gib);
      await r.start();
      await r.runs();
      await r.holds(11 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.recorded, {'sd15': 9 * gib});
    });

    test(
      'the processes not read at all: no measure on the card\'s total',
      () async {
        final r = _Rig()..procs = null;
        await r.start();
        await r.runs();
        await r.holds(11 * gib);
        r.comfy.succeed();
        await r.run;
        expect(r.state.result!.measuredVramBytes, isNull);
        expect(r.recorded, isEmpty);
      },
    );
  });

  group('after a trial', () {
    test('/free once at the end of a trial that went well: «VRAM '
        'liberata»', () async {
      final r = _Rig();
      await r.start();
      r.comfy.succeed();
      await r.run;
      expect(r.comfy.afterPrompt, [
        [
          '/free',
          {'unload_models': true, 'free_memory': true},
        ],
      ]);
      expect(r.state.freed, isTrue);
    });

    test('/free once after a failure too', () async {
      final r = _Rig();
      await r.start();
      r.comfy.send('execution_error', {
        'node_type': 'KSampler',
        'exception_message': 'boom',
      });
      await r.run;
      expect(r.state.phase, TrialPhase.failed);
      expect(r.comfy.posted('/free'), 1);
      expect(r.state.freed, isTrue);
    });
  });

  group('stop', () {
    test('stop() takes its prompt out of the queue and interrupts it, ends '
        'stopped, frees once and leaves the gate', () async {
      final r = _Rig();
      await r.start();
      final id = r.comfy.promptId!;
      r.comfy.send('progress', {'value': 1, 'max': 20});
      await _until(() => r.state.step == 1);
      await r.controller.stop();
      expect(r.state.phase, TrialPhase.stopped);
      expect(r.state.error, isNull);
      await r.run;
      expect(r.comfy.afterPrompt, [
        [
          '/queue',
          {
            'delete': [id],
          },
        ],
        [
          '/interrupt',
          {'prompt_id': id},
        ],
        [
          '/free',
          {'unload_models': true, 'free_memory': true},
        ],
      ]);
      r.expectGateLeft();
      expect(r.controller.running, isFalse);
      // Nothing more to stop.
      await r.controller.stop();
      expect(r.comfy.posts, hasLength(4));
    });

    test('interrupted in ComfyUI: stopped, and it says by whom', () async {
      final r = _Rig();
      await r.start();
      r.comfy.send('execution_interrupted');
      await r.run;
      expect(r.state.phase, TrialPhase.stopped);
      expect(r.state.error, 'La prova è stata fermata in ComfyUI.');
      r.expectGateLeft();
    });
  });

  group('a trial that fails', () {
    test('execution_error ends failed with «KSampler: <prima riga>»', () async {
      final r = _Rig();
      await r.start();
      final id = r.comfy.promptId!;
      r.comfy.send('execution_error', {
        'node_type': 'KSampler',
        'exception_message':
            'HIP out of memory. Tried to allocate 2.00 GiB\nTraceback (most '
            'recent call last):\n  File "execution.py", line 496',
      });
      await r.run;
      expect(r.state.phase, TrialPhase.failed);
      expect(
        r.state.error,
        'KSampler: HIP out of memory. Tried to allocate 2.00 GiB',
      );
      expect(r.state.line, r.state.error);
      expect(r.state.result, isNull);
      // Its own prompt only, then the VRAM.
      expect(
        [for (final p in r.comfy.afterPrompt) p.first],
        ['/queue', '/interrupt', '/free'],
      );
      expect(r.comfy.posts[1].body, {
        'delete': [id],
      });
      expect(r.recorded, isEmpty);
      r.expectGateLeft();
    });

    test('a failure /history tells, the socket gone', () async {
      final r = _Rig();
      await r.start();
      unawaited(r.comfy.socket!.close());
      r.comfy.entry = {
        'outputs': const <String, Object?>{},
        'status': {
          'status_str': 'error',
          'completed': false,
          'messages': [
            [
              'execution_error',
              {'node_type': 'VAEDecode', 'exception_message': 'boom\nmore'},
            ],
          ],
        },
      };
      await r.run;
      expect(r.state.error, 'VAEDecode: boom');
    });

    test('a prompt ComfyUI refuses ends failed with its words, and still '
        'cleans up after itself; it never ran, so nothing to free', () async {
      final r = _Rig()..comfy.refuse = 'Prompt outputs failed validation';
      await r.controller.run(_sd15);
      expect(r.state.phase, TrialPhase.failed);
      expect(r.state.error, 'Prompt outputs failed validation');
      // Review api-5: a /free would unload the person's own jobs' models.
      expect(
        [for (final p in r.comfy.afterPrompt) p.first],
        ['/queue', '/interrupt'],
      );
      expect(r.state.freed, isFalse);
      r.expectGateLeft();
    });

    test('an image /view does not give (missing, or over 64 MB) is a '
        'failure', () async {
      final r = _Rig()..comfy.image = null;
      await r.start();
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.failed);
      expect(
        r.state.error,
        'ComfyUI ha finito, ma l\'immagine non si legge: manca, o supera '
        '64 MB.',
      );
      expect(r.comfy.posted('/free'), 1);
      expect(r.recorded, isEmpty);
      r.expectGateLeft();
    });

    test('a history that names no output file (only a preview in temp): «non '
        'ha salvato», and /view reads nothing', () async {
      final r = _Rig();
      await r.start();
      r.comfy.entry = {
        'outputs': {
          '9': {
            'images': [
              {
                'filename': 'ComfyUI_temp_abcde_00001_.png',
                'subfolder': '',
                'type': 'temp',
              },
            ],
          },
        },
        'status': {
          'status_str': 'success',
          'completed': true,
          'messages': const <Object?>[],
        },
      };
      r.comfy.send('execution_success');
      await r.run;
      expect(r.state.phase, TrialPhase.failed);
      expect(
        r.state.error,
        'ComfyUI ha finito, ma non ha salvato l\'immagine.',
      );
      expect(r.state.result, isNull);
      expect(r.comfy.reads.where((p) => p.startsWith('/view')), isEmpty);
      expect(
        [for (final p in r.comfy.afterPrompt) p.first],
        ['/queue', '/interrupt', '/free'],
      );
      r.expectGateLeft();
    });

    test('a fault of the app after the prompt left: failed, freed, the gate '
        'left', () async {
      final r = _Rig(client: _BreaksOnSubmit.new);
      await r.controller.run(_sd15);
      expect(r.state.phase, TrialPhase.failed);
      expect(
        r.state.error,
        'La prova si è fermata per un errore: Bad state: rotto',
      );
      // Taken out of the queue in case it went in, never run: no /free.
      expect(r.comfy.posted('/interrupt'), 1);
      expect(r.comfy.posted('/free'), 0);
      expect(r.state.freed, isFalse);
      r.expectGateLeft();
      expect(r.controller.running, isFalse);
    });

    // C3 (re-review of fix A): `ran` came only from what the app heard
    // while it followed the prompt. One that ComfyUI ran with no event of
    // its own reaching the app was interrupted but never freed, its weights
    // left in the VRAM.
    test('the post broke after ComfyUI queued the prompt, which ran: its '
        'history at the cleanup says so, and /free', () async {
      final r = _Rig(client: _PostsThenBreaks.new)
        ..comfy.entry = _success('prova_sd15_00001_.png');
      await r.controller.run(_sd15);
      expect(r.state.phase, TrialPhase.failed);
      expect(r.comfy.posted('/interrupt'), 1);
      expect(r.comfy.posted('/free'), 1);
      expect(r.state.freed, isTrue);
      r.expectGateLeft();
    });

    test('stopped while its socket said nothing and ComfyUI ran it: its '
        'history at the cleanup says so, and /free', () async {
      final r = _Rig();
      final hold = r.comfy.historyHold = Completer<void>();
      await r.start();
      // ComfyUI ran it and stopped at the interrupt; nothing of it reached
      // the socket, and /history answers only now.
      r.comfy.entry = _interrupted();
      final stopped = r.controller.stop();
      await _until(() => r.comfy.posted('/interrupt') == 1, 'interrupted');
      hold.complete();
      await stopped;
      await r.run;
      expect(r.state.phase, TrialPhase.stopped);
      expect(r.comfy.posted('/free'), 1);
      expect(r.state.freed, isTrue);
      r.expectGateLeft();
    });

    test(
      'stopped while queued, its history empty at the cleanup: no /free',
      () async {
        final r = _Rig()..comfy.queue = (running: 1, pending: 1);
        final hold = r.comfy.historyHold = Completer<void>();
        int histories() =>
            r.comfy.reads.where((p) => p.startsWith('/history/')).length;
        await r.start();
        // The look that asks /history waits for it; no other look asks.
        await _until(() => histories() == 1, 'a look asks its history');
        final stopped = r.controller.stop();
        await _until(() => r.comfy.posted('/interrupt') == 1, 'interrupted');
        hold.complete();
        await stopped;
        await r.run;
        expect(histories(), 2, reason: 'its history asked at the cleanup');
        expect(r.comfy.posted('/free'), 0);
        expect(r.state.freed, isFalse);
      },
    );

    test('a refused plan ends failed before ComfyUI or the gate', () async {
      final r = _Rig(
        facts: (index: thisMachineIndex, loaderNames: null, nodes: null),
      );
      await r.controller.run(_sd15);
      expect(r.state.phase, TrialPhase.failed);
      expect(r.state.error, 'ComfyUI non risponde: la prova non parte.');
      expect(r.comfy.posts, isEmpty);
      expect(r.comfy.reads, isEmpty);
      expect((r.gate.enters, r.gate.leaves), (0, 0));
    });
  });

  group('the cap', () {
    test('past 5 minutes the trial stops itself: «La prova ha superato 5 '
        'minuti: l\'ho fermata.», with an interrupt', () async {
      final r = _Rig();
      await r.start();
      final id = r.comfy.promptId!;
      r.clock = r.clock.add(const Duration(minutes: 4, seconds: 59));
      final polls = r.comfy.queueReads;
      await _until(() => r.comfy.queueReads > polls + 2, 'polls go on');
      expect(r.controller.running, isTrue);

      r.clock = r.clock.add(const Duration(seconds: 1));
      await r.run;
      expect(r.state.phase, TrialPhase.failed);
      expect(r.state.error, 'La prova ha superato 5 minuti: l\'ho fermata.');
      // Capped while queued, it never ran: nothing of its own to free.
      expect(r.comfy.afterPrompt, [
        [
          '/queue',
          {
            'delete': [id],
          },
        ],
        [
          '/interrupt',
          {'prompt_id': id},
        ],
      ]);
      expect(r.state.freed, isFalse);
      r.expectGateLeft();
    });

    test('capped after its prompt ran: /free, «VRAM liberata»', () async {
      final r = _Rig();
      await r.start();
      await r.runs();
      r.clock = r.clock.add(const Duration(minutes: 5));
      await r.run;
      expect(r.state.error, 'La prova ha superato 5 minuti: l\'ho fermata.');
      expect(
        [for (final p in r.comfy.afterPrompt) p.first],
        ['/queue', '/interrupt', '/free'],
      );
      expect(r.state.freed, isTrue);
    });

    test('stopped while queued behind a job of the browser: out of the '
        'queue, and no /free', () async {
      final r = _Rig()..comfy.queue = (running: 1, pending: 1);
      await r.start();
      await _until(() => r.state.ahead == 1, 'one job ahead');
      await r.controller.stop();
      expect(r.state.phase, TrialPhase.stopped);
      expect(
        [for (final p in r.comfy.afterPrompt) p.first],
        ['/queue', '/interrupt'],
      );
      expect(r.state.freed, isFalse);
    });

    test('a video has 15', () async {
      final r = _Rig();
      await r.start(_wan);
      r.clock = r.clock.add(const Duration(minutes: 6));
      final polls = r.comfy.queueReads;
      await _until(() => r.comfy.queueReads > polls + 2, 'polls go on');
      expect(r.controller.running, isTrue);
      r.clock = r.clock.add(const Duration(minutes: 9));
      await r.run;
      expect(r.state.error, 'La prova ha superato 15 minuti: l\'ho fermata.');
      expect(r.comfy.posted('/interrupt'), 1);
    });
  });

  group('ComfyUI gone (review focus 1)', () {
    test('restarted from outside: the socket closes and /queue goes '
        'silent; the trial ends within one poll, leaves the gate, and never '
        'waits for its cap', () async {
      final r = _Rig();
      await r.start();
      r.comfy.send('progress', {'value': 2, 'max': 20});
      await _until(() => r.state.step == 2);
      final clock = r.clock;

      r.comfy.down = true;
      unawaited(r.comfy.socket!.close());
      await r.run.timeout(const Duration(seconds: 2));
      expect(r.state.phase, TrialPhase.failed);
      expect(r.state.error, kTrialComfyGone);
      expect(r.comfy.silentQueues, 1, reason: 'one poll');
      expect(r.clock, clock, reason: 'no time passed: not the cap');
      r.expectGateLeft();
      expect(r.controller.running, isFalse);
      // It still tried its own cleanup, once.
      expect(r.comfy.posted('/free'), 1);
      expect(r.state.freed, isFalse);
    });

    test(
      'back already, on a new boot: the prompt went with the old one',
      () async {
        final r = _Rig();
        await r.start();
        r.comfy.boot = 'boot-2';
        unawaited(r.comfy.socket!.close());
        await r.run.timeout(const Duration(seconds: 2));
        expect(r.state.error, kTrialComfyGone);
        expect(r.comfy.silentQueues, 0);
        r.expectGateLeft();
      },
    );

    // A ComfyUI whose event loop stalls for a while, or a queue over its
    // cap, leaves /queue silent with the socket still open: only silence
    // that lasts about 20 s, by the trial's own clock, ends it (final
    // review M3).
    test('with its socket still open, a silent /queue may be a slow '
        'ComfyUI: the trial goes on until 20 s of silence', () async {
      final r = _Rig();
      await r.start();
      r.comfy.down = true;
      await r.looks(3);
      expect(r.controller.running, isTrue, reason: 'polls are no time');
      r.clock = r.clock.add(const Duration(seconds: 19));
      await r.looks(3);
      expect(r.controller.running, isTrue, reason: '19 s of silence');
      r.clock = r.clock.add(const Duration(seconds: 1));
      await r.run.timeout(const Duration(seconds: 2));
      expect(r.state.error, kTrialComfyGone);
      r.expectGateLeft();
      // Its own cleanup was tried, once; it never ran, so no /free.
      expect(r.comfy.posted('/interrupt'), 1);
      expect(r.comfy.posted('/free'), 0);
    });

    test('the silence must last: an answer between two silent spells '
        'starts it again', () async {
      final r = _Rig();
      await r.start();
      r.comfy.down = true;
      await r.looks();
      r.clock = r.clock.add(const Duration(seconds: 15));
      await r.looks();
      r.comfy.down = false;
      await r.looks();
      r.comfy.down = true;
      await r.looks();
      r.clock = r.clock.add(const Duration(seconds: 15));
      await r.looks();
      expect(r.controller.running, isTrue, reason: '15 s, then 15 s again');
      r.comfy.down = false;
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
    });

    // C4 (re-review of fix A): a /queue the app cannot read (a browser
    // queue over 8 MB, or slower than 2 s) while ComfyUI answers is not
    // ComfyUI gone: its jobs ahead are unknown, and the measure is dropped.
    test('a /queue unread while /system_stats answers: 30 s go by and the '
        'trial goes on, its jobs ahead unknown, no measure', () async {
      final r = _Rig();
      await r.start();
      r.comfy.silentPolls = 1 << 30;
      await r.looks(3);
      r.clock = r.clock.add(const Duration(seconds: 30));
      await r.looks(3);
      expect(r.controller.running, isTrue, reason: '30 s, ComfyUI answering');
      expect(r.state.ahead, isNull);
      await r.runs();
      await r.holds(9 * gib);
      r.comfy.succeed();
      await r.run;
      expect(r.state.phase, TrialPhase.done);
      expect(r.recorded, isEmpty, reason: 'its queue unread: no measure');
    });

    test(
      'one silent poll, then ComfyUI answers again: the trial goes on',
      () async {
        final r = _Rig();
        await r.start();
        r.comfy.silentPolls = 1;
        await _until(() => r.comfy.silentQueues == 1);
        final polls = r.comfy.queueReads;
        await _until(() => r.comfy.queueReads > polls + 2, 'polls go on');
        expect(r.controller.running, isTrue);
        r.comfy.succeed();
        await r.run;
        expect(r.state.phase, TrialPhase.done);
      },
    );
  });

  group('trialProcessVramOf', () {
    test('ComfyUI by its port, every other process summed', () {
      GpuProcessUsage process(
        String command,
        int bytes, {
        String card = 'card1',
      }) => GpuProcessUsage(
        pid: bytes,
        name: command.split(' ').first,
        command: command,
        card: card,
        vramBytes: bytes,
        gttBytes: 0,
      );
      final processes = [
        process('python main.py --listen 0.0.0.0 --port 8188', 9 * gib),
        process(
          'python main.py --listen 0.0.0.0 --port 8188',
          92 * 1024,
          card: 'card0',
        ),
        process('/usr/bin/gnome-shell', gib),
        process('llama-server --port 8081 -m qwen.gguf', 21 * gib),
      ];
      expect(trialProcessVramOf(processes, port: 8188), (
        comfy: 9 * gib + 92 * 1024,
        others: 22 * gib,
      ));
      // ComfyUI at another port: none of them is it.
      expect(trialProcessVramOf(processes, port: 8190), (
        comfy: null,
        others: 31 * gib + 92 * 1024,
      ));
      expect(trialProcessVramOf(const [], port: 8188), (
        comfy: null,
        others: 0,
      ));
    });
  });

  group('recipeVramProvider', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<RecipeVram> loaded(ProviderContainer c) async {
      final vram = c.read(recipeVramProvider.notifier);
      await vram.loaded;
      return vram;
    }

    test('a measure is kept, under image_recipe_vram_v1', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final vram = await loaded(c);
      vram.record('sd15', 3 * gib);
      expect(c.read(recipeVramProvider), {'sd15': 3 * gib});
      await vram.saved;
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(kRecipeVramPrefsKey)!), {
        'sd15': 3 * gib,
      });
      expect(kRecipeVramPrefsKey, 'image_recipe_vram_v1');
    });

    // Ruling R60: a wrong figure must be able to heal, so the latest
    // accepted measure stays, not the largest.
    test(
      'the latest stays, smaller or larger; nothing at or below zero',
      () async {
        final c = ProviderContainer();
        addTearDown(c.dispose);
        final vram = await loaded(c);
        vram.record('sd15', 29 * gib);
        vram.record('sd15', 9 * gib);
        vram.record('sdxl-base-1.0', 0);
        vram.record('z-image-turbo', -5);
        expect(c.read(recipeVramProvider), {'sd15': 9 * gib});
        vram.record('sd15', 10 * gib);
        expect(c.read(recipeVramProvider), {'sd15': 10 * gib});
        await vram.saved;
        final prefs = await SharedPreferences.getInstance();
        expect(jsonDecode(prefs.getString(kRecipeVramPrefsKey)!), {
          'sd15': 10 * gib,
        });
      },
    );

    test(
      'a measure taken while the saved ones load is newer: it stays',
      () async {
        SharedPreferences.setMockInitialValues({
          kRecipeVramPrefsKey: jsonEncode({
            'sd15': 29 * gib,
            'sdxl-base-1.0': gib,
          }),
        });
        final c = ProviderContainer();
        addTearDown(c.dispose);
        final vram = c.read(recipeVramProvider.notifier);
        vram.record('sd15', 9 * gib);
        await vram.loaded;
        expect(c.read(recipeVramProvider), {
          'sd15': 9 * gib,
          'sdxl-base-1.0': gib,
        });
      },
    );

    test(
      'a new start reads the measures back; a corrupt one is none',
      () async {
        SharedPreferences.setMockInitialValues({
          kRecipeVramPrefsKey: jsonEncode({
            'sd15': 3221225472,
            'sdxl-base-1.0': 'many',
            'flux2-klein-4b': -1,
          }),
        });
        final c = ProviderContainer();
        addTearDown(c.dispose);
        await loaded(c);
        expect(c.read(recipeVramProvider), {'sd15': 3221225472});

        SharedPreferences.setMockInitialValues({kRecipeVramPrefsKey: '{no'});
        final again = ProviderContainer();
        addTearDown(again.dispose);
        await loaded(again);
        expect(again.read(recipeVramProvider), isEmpty);
      },
    );

    test('the measures outlive the page that took them', () async {
      expect(
        recipeVramProvider,
        isA<NotifierProvider<RecipeVram, Map<String, int>>>(),
      );
      final c = ProviderContainer();
      addTearDown(c.dispose);
      (await loaded(c)).record('sd15', gib);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(recipeVramProvider), {'sd15': gib});
    });
  });

  group('the providers', () {
    test('5 minutes for an image, 15 for a video, a look every second', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(imageTrialTimingProvider), (
        image: const Duration(minutes: 5),
        video: const Duration(minutes: 15),
        poll: const Duration(seconds: 1),
        sample: const Duration(seconds: 1),
      ));
      // Not autoDispose: a trial goes on when the Motore page closes.
      expect(
        imageTrialProvider,
        isA<StateNotifierProvider<ImageTrialController, TrialState>>(),
      );
      expect(c.read(imageTrialProvider).phase, isNull);
    });

    test('the agent\'s request, on the app\'s own providers: a recipe that is '
        'ready, sized, and its bytes back', () async {
      SharedPreferences.setMockInitialValues({});
      final comfy = _Comfy()..objectInfo = _objectInfo;
      final probe = _Probe()..used = 2 * gib;
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeededSettings(_comfyui),
          ),
          ...imageFakes(
            comfy: comfy.client,
            setup: comfySetupOnThisMachine,
            recipeVram: null,
            trialTiming: (
              image: const Duration(minutes: 5),
              video: const Duration(minutes: 15),
              poll: const Duration(milliseconds: 2),
              sample: const Duration(milliseconds: 2),
            ),
          ),
          machineProbeProvider.overrideWithValue(probe),
          machineProfileProvider.overrideWith((ref) async => r9700),
          modelFolderIndexProvider.overrideWith(
            (ref) async => thisMachineIndex,
          ),
          comfyStatsProvider.overrideWith(
            (ref, endpoint) async => comfyOnThisMachine,
          ),
          comfyLoadersProvider.overrideWith(
            (ref, endpoint) async => loadersOnThisMachine,
          ),
          imageModelsFolderProvider.overrideWithValue((
            path: '/home/tester/ai/models/comfyui',
            home: '/home/tester',
          )),
        ],
      );
      addTearDown(c.dispose);
      final generate = c.read(generateMediaProvider(true))!;
      final none = await generate(
        const GenerationAsk(
          kind: GenerationKind.image,
          prompts: ['x'],
          recipe: 'nope',
        ),
      );
      expect(none.error, contains('sd15'), reason: 'what is ready is said');
      expect(comfy.graphs, isEmpty);

      final reply = generate(
        const GenerationAsk(
          kind: GenerationKind.image,
          prompts: ['un faro'],
          shape: FrameShape.landscape,
        ),
      );
      await _until(() => comfy.graphs.isNotEmpty, 'posted');
      final graph = jsonEncode(comfy.graphs.single);
      expect(graph, contains('un faro'));
      comfy.succeed();
      final made = await reply;
      expect(made.error, isNull);
      expect(made.files.single.extension, '.png');
      expect(made.files.single.bytes, comfy.image);
      final fromPhoto = await generate(
        const GenerationAsk(
          kind: GenerationKind.image,
          prompts: ['x'],
          recipe: 'sd15',
          startImage: [1, 2, 3],
        ),
      );
      expect(fromPhoto.error, contains('flux2-klein-4b'));
      expect(comfy.graphs, hasLength(1), reason: 'never from text instead');
      comfy.down = true;
      final off = await generate(
        const GenerationAsk(kind: GenerationKind.image, prompts: ['x']),
      );
      expect(off.error, contains('ComfyUI is not running'));
    });

    test('no tool without ComfyUI as the image engine', () {
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeededSettings(const ExtendedAppSettings()),
          ),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(generateMediaProvider(true)), isNull);
    });

    test('a trial on the app\'s own providers: Ferma waits for it, the '
        'gate is held, the measure lands in the prefs', () async {
      SharedPreferences.setMockInitialValues({});
      final comfy = _Comfy()..objectInfo = _objectInfo;
      final probe = _Probe()..used = 2 * gib;
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeededSettings(_comfyui),
          ),
          ...imageFakes(
            comfy: comfy.client,
            setup: comfySetupOnThisMachine,
            recipeVram: null,
            trialTiming: (
              image: const Duration(minutes: 5),
              video: const Duration(minutes: 15),
              poll: const Duration(milliseconds: 2),
              sample: const Duration(milliseconds: 2),
            ),
          ),
          machineProbeProvider.overrideWithValue(probe),
          machineProfileProvider.overrideWith((ref) async => r9700),
          modelFolderIndexProvider.overrideWith(
            (ref) async => thisMachineIndex,
          ),
          comfyStatsProvider.overrideWith(
            (ref, endpoint) async => comfyOnThisMachine,
          ),
          comfyLoadersProvider.overrideWith(
            (ref, endpoint) async => loadersOnThisMachine,
          ),
          imageModelsFolderProvider.overrideWithValue((
            path: '/home/tester/ai/models/comfyui',
            home: '/home/tester',
          )),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(imageTrialRunningProvider)(), isFalse);

      final run = c.read(imageTrialProvider.notifier).run(_sd15);
      await _until(() => comfy.promptId != null, 'the prompt posted');
      expect(c.read(imageTrialRunningProvider)(), isTrue);
      expect(c.read(inferenceGateProvider).busy, isTrue);
      expect(
        (await c.read(imageEngineControllerProvider.notifier).stop()).message,
        'C\'è una prova in corso: fermala prima.',
      );
      // The R9700 is AMD: ROCm compiles its kernels the first time.
      expect(c.read(imageTrialProvider).firstTime, isTrue);
      expect(probe.makers.toSet(), {GpuMaker.amd});
      // The graph went to the address of the settings, its file as listed.
      expect(comfy.sockets.single.host, '127.0.0.1');
      expect(comfy.reads, containsAll(['/api/features', '/object_info']));

      comfy.send('executing', {'node': '1'});
      await _until(
        () => c.read(imageTrialProvider).phase == TrialPhase.running,
        'it runs',
      );
      probe.used = 9 * gib;
      final asked = probe.makers.length;
      await _until(() => probe.makers.length > asked + 1, 'samples');
      comfy.succeed();
      await run;
      final s = c.read(imageTrialProvider);
      expect(s.phase, TrialPhase.done);
      expect(s.result!.savedAs, '~/ai/outputs/brainiac/prova_sd15_00001_.png');
      expect(s.result!.measuredVramBytes, 7 * gib);
      expect(c.read(imageTrialRunningProvider)(), isFalse);
      expect(c.read(inferenceGateProvider).busy, isFalse);

      final vram = c.read(recipeVramProvider.notifier);
      await vram.saved;
      expect(c.read(recipeVramProvider), {'sd15': 7 * gib});
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('image_recipe_vram_v1')!), {
        'sd15': 7 * gib,
      });
    });

    test('a trial is refused while the image engine controller acts', () async {
      final comfy = _Comfy();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..holds['start'] = Completer();
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeededSettings(_comfyui),
          ),
          ...imageFakes(docker: docker, comfy: comfy.client),
        ],
      );
      addTearDown(c.dispose);
      final starting = c.read(imageEngineControllerProvider.notifier).start();
      await pumpEventQueue();
      await c.read(imageTrialProvider.notifier).run(_sd15);
      final s = c.read(imageTrialProvider);
      expect(s.phase, TrialPhase.failed);
      expect(
        s.error,
        'ComfyUI: c\'è un\'azione in corso (Avvio…): riprova quando è '
        'finita.',
      );
      expect(comfy.posts, isEmpty);
      expect(c.read(imageTrialRunningProvider)(), isFalse);
      docker.holds['start']!.complete((ok: true, message: ''));
      await starting;
    });
  });
}
