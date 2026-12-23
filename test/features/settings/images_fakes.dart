// The image cards' view of the machine, replaced: no sysfs, no df, no
// nvidia-smi, no Ollama (`imagesFakes`); and the image engine's doors, no
// docker, no ComfyUI, no Hugging Face or Hugging Bay, no ~/ai, no GPU
// processes and no ~/.brainiac (`imageFakes`). Each is spread once into
// settingsScreenOverrides (settings_screen_fakes.dart), settings_png_test's
// `_overrides` and ai_services_tab_test's `_tabOverrides`. Riverpod asserts
// on a provider overridden twice in one scope: a test varies these values
// through the parameters, never by overriding the same providers again.
// Ollama's own API (`fakeOllamaAdmin`) is overridden by each harness beside
// them: some already had their own.
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/hugging_bay.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/image_engine/image_suggestions.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_setup_reader.dart';
import 'package:brainiac_plus/core/image_engine/io/image_engine_cache.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/io/hf_file_download.dart';
import 'package:brainiac_plus/core/model_catalog/io/machine_probe.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_probes_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_trial_controller.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/providers/reader_vram_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/model_catalog/machine_fixtures.dart';

/// No command ever runs.
class _NoProcess implements ProcessRunner {
  const _NoProcess();

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult.failed('nessun processo nei test');
}

/// A machine probe with fixed answers: no file, process or socket.
class FakeMachineProbe extends MachineProbe {
  FakeMachineProbe({this.fixedProfile = r9700, this.diskFree = 1870 * gib})
    : super(
        runner: const _NoProcess(),
        fsRoot: '/nonexistent-machine',
        home: '/home/tester',
        os: MachineOs.linux,
      );

  final MachineProfile fixedProfile;
  final int? diskFree;

  @override
  Future<MachineProfile> profile(HardwareInfo hw) async => fixedProfile;

  @override
  Future<int?> diskFreeBytes(String path) async => diskFree;

  @override
  String ollamaStorePath() => '/fake/ollama';

  @override
  Future<({int used, int total})?> gpuVram(GpuMaker maker) async => null;
}

/// Ollama's own API with canned answers and no socket.
class FakeOllamaAdmin extends OllamaAdmin {
  FakeOllamaAdmin({this.models, this.versionAnswer})
    : super(
        getJson: (_) async => null,
        postJson: (_, _) async => null,
        deleteJson: (_, _) async => false,
      );

  /// What `/api/tags` lists, with `/api/show` and `/api/ps` read in; null:
  /// Ollama does not answer.
  final List<OllamaInstalledModel>? models;
  final String? versionAnswer;

  @override
  Future<List<OllamaInstalledModel>?> installed() async => models;

  @override
  Future<String?> version() async => versionAnswer;

  /// What `/api/show` says of [model]: its capabilities, when Ollama has it.
  @override
  Future<Object?> show(String model) async {
    for (final m in models ?? const <OllamaInstalledModel>[]) {
      if (m.name == model) return {'capabilities': m.capabilities};
    }
    return null;
  }
}

/// Ollama's own API, canned: [models] installed (null: Ollama does not
/// answer, the default), at [version].
OllamaAdmin fakeOllamaAdmin({
  List<OllamaInstalledModel>? models,
  String? version,
}) => FakeOllamaAdmin(models: models, versionAnswer: version);

/// The readers' measured memory, fixed: nothing read from or written to
/// the prefs, and Ollama's loads change nothing.
class FakeReaderVram extends ReaderVram {
  FakeReaderVram(this.fixed);

  final Map<String, ReaderMeasure> fixed;

  @override
  Map<String, ReaderMeasure> build() {
    loaded = Future.value();
    return fixed;
  }

  @override
  void record(List<OllamaInstalledModel>? inventory) {}
}

/// The recipes' measured memory, fixed at first: nothing read from or
/// written to the prefs. A trial's measure stays in memory, the largest.
class FakeRecipeVram extends RecipeVram {
  FakeRecipeVram(this.fixed);

  final Map<String, int> fixed;

  @override
  Map<String, int> build() {
    loaded = Future.value();
    return fixed;
  }

  /// The latest measure stays, as in the app's (ruling R60).
  @override
  void record(String recipeId, int bytes) {
    if (bytes > 0) state = {...state, recipeId: bytes};
  }
}

/// The GPU's processes as [processes] say, read from no `/proc`.
class FakeGpuProcessProbe extends GpuProcessProbe {
  const FakeGpuProcessProbe([this.processes = const []]);

  final List<GpuProcessUsage> processes;

  @override
  Future<List<GpuProcessUsage>> read() async => processes;
}

/// One pull that the test drives: progress and the end come when it says.
class FakeOllamaPull implements OllamaPull {
  final _progress = StreamController<PullProgress>();
  final _outcome = Completer<PullOutcome>();

  /// Whether someone pressed «Annulla».
  bool cancelled = false;

  @override
  Stream<PullProgress> get progress => _progress.stream;

  @override
  Future<PullOutcome> get outcome => _outcome.future;

  @override
  bool get isFinished => _outcome.isCompleted;

  @override
  void cancel() {
    cancelled = true;
    finish(const PullCancelled());
  }

  /// One progress line from Ollama.
  void emit(PullProgress progress) {
    if (!_outcome.isCompleted) _progress.add(progress);
  }

  /// The end of the pull; once.
  void finish(PullOutcome outcome) {
    if (_outcome.isCompleted) return;
    _outcome.complete(outcome);
    unawaited(_progress.close());
  }
}

/// Pulls nothing: every pull is a [FakeOllamaPull], ended at once with
/// [answer], or left to the test when [answer] is null.
class FakeOllamaPullClient extends OllamaPullClient {
  FakeOllamaPullClient({
    this.answer = const PullFailed('nessuna rete nei test'),
  });

  final PullOutcome? answer;

  /// The tags asked, in order.
  final calls = <String>[];
  final pulls = <FakeOllamaPull>[];

  @override
  OllamaPull pull(String model) {
    calls.add(model);
    final pull = FakeOllamaPull();
    pulls.add(pull);
    final end = answer;
    if (end != null) pull.finish(end);
    return pull;
  }
}

/// One fetch a [FakeHfFileDownloader] holds: it ends when the test
/// completes [done].
class HeldFetch {
  HeldFetch(this.file, this.root, this.onProgress, this.cancel);

  final ModelFile file;
  final String root;
  final void Function(int done, int total)? onProgress;
  final HfCancel? cancel;
  final done = Completer<HfFetchResult>();
}

/// Fetches nothing from Hugging Face: every fetch is kept in [fetches] and
/// ends at once with what [answer] says of its file (a [HfFetchResult], or
/// a [HfDownloadFailure] it throws; «downloaded» by default), or waits for
/// the test when [hold] is true.
class FakeHfFileDownloader extends HfFileDownloader {
  FakeHfFileDownloader({
    this.answer,
    this.hold = false,
    this.partials = const {},
  }) : super(open: _noNetwork);

  final Object? Function(ModelFile file)? answer;
  final bool hold;
  final fetches = <HeldFetch>[];

  /// The bytes each file (by SHA-256) has in its `.part`: nothing is read
  /// from the disk.
  final Map<String, int> partials;

  @override
  int partialBytes(ModelFile file) => partials[file.sha256] ?? 0;

  @override
  int bytesToFetch(ModelFile file, {required String root}) =>
      file.bytes - partialBytes(file);

  /// The files whose `.part` «Elimina» asked to remove, by name.
  final deletedParts = <String>[];

  @override
  void deletePart(ModelFile file) => deletedParts.add(file.fileName);

  /// The names of the files asked, in order.
  List<String> get fileNames => [for (final f in fetches) f.file.fileName];

  @override
  Future<HfFetchResult> fetch(
    ModelFile file, {
    required String root,
    void Function(int done, int total)? onProgress,
    HfCancel? cancel,
  }) {
    final held = HeldFetch(file, root, onProgress, cancel);
    fetches.add(held);
    if (hold) return held.done.future;
    final said = answer?.call(file);
    if (said is HfDownloadFailure) return Future.error(said);
    onProgress?.call(file.bytes, file.bytes);
    return Future.value(
      said is HfFetchResult ? said : HfFetchResult.downloaded,
    );
  }
}

Future<HfResponse> _noNetwork(HfRequest request) async =>
    throw StateError('nessuna rete nei test');

/// What ComfyUI 0.44 said of itself on this machine on 2026-11-20: PyTorch
/// for ROCm, the R9700 as cuda:0 «AMD Radeon Graphics» with 9,5 GB free,
/// the iGPU as cuda:1.
const comfyOnThisMachine = ComfySystemStats(
  version: '0.44.0',
  pytorch: '2.10.0+rocm7.2.2',
  devices: [
    ComfyDevice(
      name: 'AMD Radeon Graphics',
      type: 'cuda',
      index: 0,
      vramTotal: 34208743424,
      vramFree: 10200547328,
    ),
    ComfyDevice(
      name: 'AMD Radeon Graphics',
      type: 'cuda',
      index: 1,
      vramTotal: 65068105728,
      vramFree: 65068105728,
    ),
  ],
);

/// What its loaders listed: the files of [thisMachineIndex], each under
/// the node that loads its folder.
const loadersOnThisMachine = ComfyLoaders(
  names: {
    'CheckpointLoaderSimple': {
      '3d/hunyuan_3d_v2.1.safetensors',
      'sd15/v1-5-pruned-emaonly-fp16.safetensors',
      'sdxl/sd_xl_base_1.0.safetensors',
      'triposr/model.ckpt',
    },
    'UnetLoaderGGUF': {
      'flux/flux1-dev-Q6_K.gguf',
      'wan22/HighNoise/Wan2.2-I2V-A14B-HighNoise-Q5_K_M.gguf',
      'wan22/LowNoise/Wan2.2-I2V-A14B-LowNoise-Q5_K_M.gguf',
    },
    'UNETLoader': {'wan22/wan2.2_ti2v_5B_fp16.safetensors'},
    'CLIPLoader': {
      'clip_l.safetensors',
      't5xxl_fp16.safetensors',
      'umt5-xxl-encoder-Q5_K_M.gguf',
      'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
    },
    'DualCLIPLoader': {
      'clip_l.safetensors',
      't5xxl_fp16.safetensors',
      'umt5-xxl-encoder-Q5_K_M.gguf',
      'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
    },
    'VAELoader': {
      'ae.safetensors',
      'wan_2.1_vae.safetensors',
      'wan2.2_vae.safetensors',
    },
    'LoraLoaderModelOnly': {},
  },
);

/// What the loaders list on a ComfyUI whose ComfyUI-GGUF does not load:
/// those of [loadersOnThisMachine] but `UnetLoaderGGUF`, which is no node
/// there (ComfyUI answers {} for it, and the client drops the key).
final loadersWithoutGguf = ComfyLoaders(
  names: {
    for (final e in loadersOnThisMachine.names.entries)
      if (e.key != 'UnetLoaderGGUF') e.key: e.value,
  },
);

/// This machine as the image cards see it: [profile], the GPU as [now],
/// [diskFree] bytes free on every disk, Ollama at [ollamaVersion], the chat
/// engine saying [chatVision] about images (unknown: it said nothing), and
/// Ollama's pulls answered by [pullClient] (by default they fail: no
/// network in the tests). With [software] (`ollamaOn`, say) the software
/// facts are fixed; without, they follow the harness's own Ollama probe.
/// [readerVram] is what this machine measured of each reader (fixed, no
/// prefs); null leaves the real notifier, on the prefs the test mocks.
/// Recipe files come from [hfDownloader]: by default a real downloader
/// whose every request fails, with no network. ComfyUI says [comfyStats]
/// of itself (null: it does not answer) and [comfyLoaders] of its loaders,
/// [comfyExposed] is whether its port listens on every interface,
/// [comfyComposeExists] whether `~/ai/compose/comfy.yml` is there and
/// [comfyComposePublishes] whether it publishes the port on every
/// interface (it binds the loopback on this machine). The
/// models folder holds [folderIndex] (this machine's files by default).
/// With [comfyStatsNow] and [comfyLoadersNow], each read of ComfyUI's stats
/// and loaders asks them instead of [comfyStats] and [comfyLoaders]: a
/// ComfyUI started or stopped from a terminal between two reads.
List<Override> imagesFakes({
  MachineProfile profile = r9700,
  GpuNow? now = nowFree,
  int? diskFree = 1870 * gib,
  String? ollamaVersion,
  EngineVision chatVision = EngineVision.unknown,
  OllamaPullClient? pullClient,
  SoftwareFacts? software,
  Map<String, ReaderMeasure>? readerVram = const {},
  HfFileDownloader? hfDownloader,
  ComfySystemStats? comfyStats,
  ComfyLoaders? comfyLoaders,
  ComfySystemStats? Function()? comfyStatsNow,
  ComfyLoaders? Function()? comfyLoadersNow,
  bool comfyExposed = false,
  bool comfyComposeExists = true,
  bool comfyComposePublishes = false,
  ModelFolderIndex? folderIndex,
  FakeMachineProbe? probe,
}) => [
  machineProbeProvider.overrideWithValue(
    probe ?? FakeMachineProbe(fixedProfile: profile, diskFree: diskFree),
  ),
  machineProfileProvider.overrideWith((ref) async => profile),
  gpuNowProvider.overrideWithValue(now),
  diskFreeProvider.overrideWith((ref, path) async => diskFree),
  ollamaVersionProvider.overrideWith((ref) async => ollamaVersion),
  chatEngineVisionProvider.overrideWith((ref) async => chatVision),
  ollamaPullClientProvider.overrideWithValue(
    pullClient ?? FakeOllamaPullClient(),
  ),
  if (software != null) softwareFactsProvider.overrideWithValue(software),
  if (readerVram != null)
    readerVramProvider.overrideWith(() => FakeReaderVram(readerVram)),
  hfFileDownloaderProvider.overrideWithValue(
    hfDownloader ?? HfFileDownloader(open: _noNetwork),
  ),
  comfyStatsProvider.overrideWith((ref, endpoint) async {
    final now = comfyStatsNow;
    return now == null ? comfyStats : now();
  }),
  comfyLoadersProvider.overrideWith((ref, endpoint) async {
    final now = comfyLoadersNow;
    return now == null ? comfyLoaders : now();
  }),
  comfyExposedProvider.overrideWith((ref, port) async => comfyExposed),
  comfyComposeExistsProvider.overrideWithValue(comfyComposeExists),
  comfyComposePublishesProvider.overrideWith(
    (ref, port) => comfyComposePublishes,
  ),
  modelFolderIndexProvider.overrideWith(
    (ref) async => folderIndex ?? thisMachineIndex,
  ),
];

/// Hugging Face's hub with no network: [pin] answers from [answer] (a
/// pinned file named by its path, by default), and every request is kept in
/// [pinned]. Nothing real is ever asked.
class FakeHfHubClient extends HfHubClient {
  FakeHfHubClient({this.answer})
    : super(
        get: (_, _) async => throw StateError('nessuna rete nei test'),
        post: (_, _, _) async => throw StateError('nessuna rete nei test'),
      );

  final HfPin Function(String repo, String revision, String path)? answer;

  /// What was asked, in order: (repo, revision, path).
  final pinned = <(String, String, String)>[];

  /// Held until the test completes it, when set: a pin that is slow.
  Completer<void>? hold;

  @override
  Future<HfPin> pin(String repo, String revision, String path) async {
    pinned.add((repo, revision, path));
    final wait = hold;
    if (wait != null) await wait.future;
    return answer?.call(repo, revision, path) ??
        HfPinned(
          repo,
          '0' * 40,
          HfFileInfo(path: path, bytes: 100, sha256: 'a' * 64),
        );
  }
}

/// Hugging Bay with no network: [answer] says what the search of a task
/// gives (null: Hugging Bay does not answer, the default), and every task
/// asked is kept in [tasks], in order. Nothing real is ever asked.
class FakeHuggingBayClient extends HuggingBayClient {
  FakeHuggingBayClient({this.answer})
    : super(get: (_, _) async => throw StateError('nessuna rete nei test'));

  /// What a task's search gives; a test may change it between reads.
  List<HbArtifact>? Function(String task)? answer;

  /// The tasks asked, in order.
  final tasks = <String>[];

  @override
  Future<List<HbArtifact>?> search({
    required String task,
    int limit = 20,
  }) async {
    tasks.add(task);
    return answer?.call(task);
  }
}

/// The `comfyui` container, faked: no docker process ever runs. What
/// reached the door is in [calls], in order ('inspect', 'start', 'stop',
/// 'logs', 'repairGguf'). Start, stop and repairGguf answer from [answers]
/// (ok, with nothing to say, when none is set), or wait in [holds] until the
/// test completes them. Inspect answers the next of [lookups] while there
/// are some, then [lookup]; with [inspectHold] set it waits for the test: a
/// Docker that answers slowly. `docker logs` prints [log], or, with
/// [logHold] set, waits for the test too.
class FakeComfyContainerControl extends ComfyContainerControl {
  FakeComfyContainerControl({
    this.lookup = const ContainerLookup(ContainerVerdict.missing),
    this.log = '',
  }) : super(runner: const _NoProcess(), home: '/home/tester', exists: _none);

  static bool _none(String path) => false;

  ContainerLookup lookup;
  final lookups = <ContainerLookup>[];
  Completer<ContainerLookup>? inspectHold;

  /// What `docker logs` prints.
  String log;

  /// A `docker logs` that answers when the test completes it.
  Completer<String>? logHold;

  final calls = <String>[];
  final answers = <String, ({bool ok, String message})>{};
  final holds = <String, Completer<({bool ok, String message})>>{};

  Future<({bool ok, String message})> _door(String verb) {
    calls.add(verb);
    final hold = holds[verb];
    if (hold != null) return hold.future;
    return Future.value(answers[verb] ?? (ok: true, message: ''));
  }

  @override
  Future<ContainerLookup> inspect() {
    calls.add('inspect');
    final hold = inspectHold;
    if (hold != null) return hold.future;
    return Future.value(lookups.isNotEmpty ? lookups.removeAt(0) : lookup);
  }

  @override
  Future<({bool ok, String message})> start() => _door('start');

  @override
  Future<({bool ok, String message})> stop() => _door('stop');

  @override
  Future<({bool ok, String message})> repairGguf() => _door('repairGguf');

  @override
  Future<String> logs() {
    calls.add('logs');
    return logHold?.future ?? Future.value(log);
  }
}

/// Our `comfyui` container as `docker inspect` reads it on this machine:
/// born from ~/ai/compose/comfy.yml, publishing 8188 on the loopback;
/// [running], or exited with [exitCode]; [restarting] by its restart
/// policy after it exited with [exitCode] (Docker says it runs then), and
/// restarted [restartCount] times; started last at [startedAt].
ContainerLookup ourComfyContainer({
  bool running = true,
  int exitCode = 0,
  bool restarting = false,
  int? restartCount,
  DateTime? startedAt,
}) => ContainerLookup(
  ContainerVerdict.ours,
  info: ComfyContainerInfo(
    running: running || restarting,
    status: restarting
        ? 'restarting'
        : running
        ? 'running'
        : 'exited',
    restarting: restarting,
    restartCount: restartCount,
    exitCode: running && !restarting ? null : exitCode,
    startedAt: startedAt,
    service: 'comfyui',
    configFiles: const ['/home/tester/ai/compose/comfy.yml'],
    image: 'rocm/pytorch:rocm7.2.2_ubuntu24.04_py3.12_pytorch_release_2.10.0',
    command: const ['bash', '/opt/scripts/comfyui_entrypoint.sh'],
    publishedPorts: const [8188],
  ),
);

Future<ComfyHttpReply> _refusedGet(Uri url, Duration timeout) =>
    Future.error(StateError('nessun ComfyUI nei test'));

Future<ComfyHttpReply> _refusedPost(Uri url, String body, Duration timeout) =>
    Future.error(StateError('nessun ComfyUI nei test'));

Future<List<int>?> _refusedBytes(Uri url, Duration timeout, int maxBytes) =>
    Future.error(StateError('nessun ComfyUI nei test'));

Stream<String> _noSocket(Uri url) => const Stream.empty();

/// ComfyUI at [endpoint] on fake transports: [get], [post], [getBytes] and
/// [socket] answer what the test says, and each one it leaves out is a port
/// nobody listens on. No network, ever.
ComfyUiClient fakeComfyClient(
  String endpoint, {
  ComfyGet? get,
  ComfyPost? post,
  ComfyBytes? getBytes,
  ComfySocket? socket,
}) => ComfyUiClient(
  endpoint,
  get: get ?? _refusedGet,
  post: post ?? _refusedPost,
  getBytes: getBytes ?? _refusedBytes,
  socket: socket ?? _noSocket,
);

/// The image engine's cache, in memory: nothing is read from the disk or
/// written to it. [files] holds the texts by their path in the cache; a
/// test may fill it first.
class MemoryImageEngineCache implements ImageEngineCache {
  MemoryImageEngineCache([Map<String, String>? files]) : files = files ?? {};

  final Map<String, String> files;

  @override
  String get root => '/nonexistent-image-engine-cache';

  @override
  Future<String?> read(String rel) async => files[rel];

  @override
  Future<void> write(String rel, String text) async => files[rel] = text;

  @override
  Future<void> removeVersion(String version) async =>
      files.removeWhere((rel, _) => rel.startsWith('templates/$version/'));

  @override
  Future<List<String>> versions() async => [
    ...{
      for (final rel in files.keys)
        if (rel.startsWith('templates/') && rel.split('/').length > 2)
          rel.split('/')[1],
    },
  ]..sort();
}

/// How ~/ai sets ComfyUI up on this machine (2026-11-23): the images in
/// ~/ai/outputs, an update from the Internet at every start, and two packs
/// in custom_nodes.
const comfySetupOnThisMachine = ComfySetup(
  updatesOnStart: true,
  outputsPath: '/home/tester/ai/outputs',
  customNodeFolders: ['ComfyUI-GGUF', 'ComfyUI-Manager'],
);

/// The image engine's doors (spec 2026-11-23-image-engine-deck), faked: the
/// `comfyui` container is [docker] (by default one Docker says is missing,
/// and no process ever runs), ComfyUI at any address is [comfy] (by default
/// it never answers, and no socket opens), the probe says [live] once (by
/// default it asked nothing) — or each look [liveStream] gives, for a test
/// that flips it —, the controller's waits are short (200 ms,
/// asking every 5 ms), and the cache is [cache] (by default an empty one in
/// memory; a test that wants the disk hands in one on a temp folder of its
/// own, never ~/.brainiac), and every «Apri …» is recorded in [opened]
/// (launched by nobody). Hugging Face is [hub] and Hugging Bay [bay] (by
/// default neither answers, and nothing leaves the test). ~/ai is [setup]
/// (by default nothing there: [comfySetupOnThisMachine] is this machine's),
/// and the GPU's processes are [gpuProcesses] (none by default): nothing of
/// the machine is read. With [deck], what the image engine deck's small
/// cards read is given as it is: ComfyUI's templates and nodes, and the
/// suggestions ([ImageDeckReads]); without, the real providers run on the
/// fakes above (a test of theirs, or one that overrides them itself). What
/// the trials measured of each recipe is [recipeVram] (fixed, no prefs;
/// null leaves the real notifier, on the prefs the test mocks). A trial
/// looks at ComfyUI and samples the GPU every 5 ms ([trialTiming]), so a
/// widget test never waits on the app's 1 s timers; its caps stay the
/// app's 5 and 15 minutes, as they are read on the wall clock and a widget
/// test's frames take real time. Spread once beside [imagesFakes]. Every
/// later provider of the image engine that touches Docker, the network,
/// ComfyUI, the disk or the prefs is overridden here too.
List<Override> imageFakes({
  HfHubClient? hub,
  HuggingBayClient? bay,
  ComfyLive live = const ComfyLive(),
  Stream<ComfyLive>? liveStream,
  FakeComfyContainerControl? docker,
  ComfyUiClient Function(String endpoint) comfy = fakeComfyClient,
  ImageEngineCache? cache,
  List<Uri>? opened,
  ComfySetup setup = const ComfySetup(),
  List<GpuProcessUsage> gpuProcesses = const [],
  ImageDeckReads? deck,
  Map<String, int>? recipeVram = const {},
  ({Duration image, Duration video, Duration poll, Duration sample})
  trialTiming = const (
    image: Duration(minutes: 5),
    video: Duration(minutes: 15),
    poll: Duration(milliseconds: 5),
    sample: Duration(milliseconds: 5),
  ),
}) => [
  hfHubClientProvider.overrideWithValue(hub ?? FakeHfHubClient()),
  huggingBayClientProvider.overrideWithValue(bay ?? FakeHuggingBayClient()),
  comfyContainerControlProvider.overrideWithValue(
    docker ?? FakeComfyContainerControl(),
  ),
  comfyClientProvider.overrideWithValue(comfy),
  comfyLiveProvider.overrideWith((ref) => liveStream ?? Stream.value(live)),
  imageEngineTimingProvider.overrideWithValue((
    start: const Duration(milliseconds: 200),
    stop: const Duration(milliseconds: 200),
    poll: const Duration(milliseconds: 5),
  )),
  imageEngineCacheProvider.overrideWithValue(cache ?? MemoryImageEngineCache()),
  imageEngineLauncherProvider.overrideWithValue((uri) async {
    opened?.add(uri);
    return true;
  }),
  comfySetupProvider.overrideWith((ref) async => setup),
  gpuProcessesProvider.overrideWith((ref) async => gpuProcesses),
  // A trial reads the processes fresh at each sample.
  gpuProcessProbeProvider.overrideWithValue(FakeGpuProcessProbe(gpuProcesses)),
  if (recipeVram != null)
    recipeVramProvider.overrideWith(() => FakeRecipeVram(recipeVram)),
  imageTrialTimingProvider.overrideWithValue(trialTiming),
  if (deck != null) ...[
    comfyTemplatesProvider.overrideWith((ref) async => deck.templates),
    comfyNodeFactsProvider.overrideWith((ref) async => deck.nodes),
    imageSuggestionsProvider.overrideWith((ref) async => deck.suggestions),
  ],
];

/// What the image engine deck's small cards read, given as it is: ComfyUI's
/// templates ([templates]; null: none read yet), its nodes ([nodes]; null:
/// not known) and the suggestions. Their real builds parse on another
/// isolate, which `pump` never waits for, or ask Hugging Face and Hugging
/// Bay, which a test never does.
class ImageDeckReads {
  const ImageDeckReads({
    this.templates,
    this.nodes,
    this.suggestions = noSuggestions,
  });

  final TemplatesSnapshot? templates;
  final NodeFacts? nodes;
  final SuggestionsSnapshot suggestions;
}

/// Suggestions with nothing in them, as before any source answered.
const noSuggestions = SuggestionsSnapshot(
  ranked: [],
  lookOnly: [],
  sources: [],
);

/// The deck's «now»: 10:40 of the day the sources last answered, at 10:32.
final deckNow = DateTime(2026, 11, 24, 10, 40);

/// ComfyUI's workflows as the deck's small card «Funzioni» counts them: 12
/// of 219 ready, by function «Da testo a immagine 4 / 31», «Modificare
/// immagini 3 / 40», «Video da testo 3 / 20» and «Altro 2 / 128». A ready
/// one has its workflow read and declares no file; the others are not read
/// yet ([TemplateReadiness.unread]). [fromCache]: given by the cache, while
/// ComfyUI is off.
TemplatesSnapshot deckTemplates({bool fromCache = false}) {
  const kinds = [
    ('t2i', 'Image', 'Text to Image', 4, 31),
    ('edit', 'Image', 'Image Edit', 3, 40),
    ('t2v', 'Video', 'Text to Video', 3, 20),
    ('llm', 'LLM', 'Text Generation', 2, 128),
  ];
  ComfyTemplate template(String name, String category, String tag, bool read) {
    final t = ComfyTemplate(
      name: name,
      title: name,
      category: category,
      tags: [tag],
      openSource: true,
    );
    return read ? t.copyWithWorkflow(files: const [], nodeTypes: const {}) : t;
  }

  return TemplatesSnapshot(
    version: '0.11.114',
    readAt: DateTime(2026, 11, 23, 18, 5),
    fromCache: fromCache,
    skipped: 0,
    templates: [
      for (final (id, category, tag, ready, total) in kinds)
        for (var i = 0; i < total; i++)
          template('${id}_$i', category, tag, i < ready),
    ],
  );
}

/// Every node the app's trial graphs use, as ComfyUI 0.46.0 says of them
/// (`object_info_trial.json`, which has ComfyUI-GGUF's `UnetLoaderGGUF`).
final _trialNodeNames = parseObjectInfo(
  File('test/fixtures/image_engine/object_info_trial.json').readAsStringSync(),
)!.nodes;

/// ComfyUI's nodes as the deck reads them: every node a trial graph uses
/// (review ORD-8: without CLIPTextEncode «Prova» said «Questo ComfyUI non
/// ha il nodo CLIPTextEncode» in the ordinary «Acceso»), ComfyUI-GGUF's
/// loader among them only when [gguf] (without it, with the pack's folder
/// on the disk, ComfyUI-GGUF «non si carica»; its loader lists nothing:
/// [loadersWithoutGguf]).
NodeFacts deckNodes({bool gguf = true}) => NodeFacts(
  nodes: {
    for (final node in _trialNodeNames)
      if (gguf || node != 'UnetLoaderGGUF') node,
  },
  apiNodes: const {},
  customPacks: {'ComfyUI-Manager', if (gguf) 'ComfyUI-GGUF'},
);

/// The models folder of the deck's small card «Modelli»: 25 files of 4 GB,
/// 100 GB in all; the three heaviest types are «Modelli completi» (40 GB),
/// «Modelli di diffusione» (32 GB) and «Encoder del testo» (16 GB), then
/// the VAE (12 GB).
final deckIndex = ModelFolderIndex(
  rootExists: true,
  files: [
    for (final (folder, n) in const [
      ('checkpoints', 10),
      ('diffusion_models', 8),
      ('text_encoders', 4),
      ('vae', 3),
    ])
      for (var i = 0; i < n; i++)
        IndexedFile(
          folder: folder,
          relPath: '${folder}_$i.safetensors',
          bytes: 4 * gib,
        ),
  ],
);

/// One suggestion of [deckSuggestions]: a workflow of ComfyUI's, by [id].
(ImageSuggestion, FitVerdict) _deckSuggestion(
  String id, {
  required String title,
  required String maker,
  required ImageFunction function,
  required int bytes,
  required FitVerdict fit,
}) => (
  ImageSuggestion(
    id: 'comfy:$id',
    kind: SuggestionKind.pipeline,
    function: function,
    title: title,
    maker: maker,
    sources: const {SuggestionSource.comfy, SuggestionSource.huggingFace},
    downloadBytes: bytes,
    peakVramBytes: fit.needBytes,
    licence: licenceOf('apache-2.0'),
  ),
  fit,
);

/// The suggestions of the deck's small card «Consigliati»: three that suit
/// this machine (two that fit now, the smaller download first, then one
/// that is slow now) and one that does not. Hugging Face, unsloth and
/// Hugging Bay answered at 10:32 of [deckNow]'s day.
SuggestionsSnapshot deckSuggestions() {
  final at = DateTime(2026, 11, 24, 10, 32);
  return SuggestionsSnapshot(
    ranked: [
      _deckSuggestion(
        'image_z_image_turbo',
        title: 'Z-Image-Turbo: Text to Image',
        maker: 'Z-Image-Turbo',
        function: ImageFunction.textToImage,
        bytes: 20830591386,
        fit: const FitVerdict(
          fit: Fit.fitsNow,
          label: 'Ci sta adesso',
          needBytes: 14255783524,
        ),
      ),
      _deckSuggestion(
        'image_flux2_klein_4b',
        title: 'Flux.2 Klein 4B: Text to Image',
        maker: 'Flux.2 Klein',
        function: ImageFunction.textToImage,
        bytes: 8087317004,
        fit: const FitVerdict(
          fit: Fit.fitsNow,
          label: 'Ci sta adesso',
          needBytes: 9663676416,
        ),
      ),
      _deckSuggestion(
        'video_wan2_2_5B_ti2v',
        title: 'Wan 2.2 5B: Text to Video',
        maker: 'Wan2.2',
        function: ImageFunction.textToVideo,
        bytes: 16 * gib,
        fit: const FitVerdict(
          fit: Fit.slowNow,
          label: 'Adesso lento: in parte sulla CPU',
          needBytes: 30064771072,
        ),
      ),
      _deckSuggestion(
        'image_qwen_image_2512',
        title: 'Qwen-Image 2512: Text to Image',
        maker: 'Qwen-Image',
        function: ImageFunction.textToImage,
        bytes: 40 * gib,
        fit: const FitVerdict(
          fit: Fit.tooBig,
          label: 'Non ci sta',
          reason: 'Serve più memoria della GPU',
          needBytes: 45097156608,
        ),
      ),
    ],
    lookOnly: const [],
    sources: [
      SourceStatus(source: SuggestionSource.catalog, readAt: at),
      SourceStatus(source: SuggestionSource.comfy, readAt: at),
      SourceStatus(source: SuggestionSource.huggingFace, readAt: at),
      SourceStatus(source: SuggestionSource.unsloth, readAt: at),
      SourceStatus(source: SuggestionSource.huggingBay, readAt: at),
    ],
  );
}

/// Everything the deck's small cards read, as [deckTemplates],
/// [deckNodes] and [deckSuggestions] give it.
ImageDeckReads deckReads({bool gguf = true, bool fromCache = false}) =>
    ImageDeckReads(
      templates: deckTemplates(fromCache: fromCache),
      nodes: deckNodes(gguf: gguf),
      suggestions: deckSuggestions(),
    );
