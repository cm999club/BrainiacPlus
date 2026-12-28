import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/image_engine/comfy_graphs.dart';
import '../../../core/image_engine/comfy_state.dart' show ComfyActivity;
import '../../../core/image_engine/comfy_templates.dart' show NodeFacts;
import '../../../core/model_catalog/machine_profile.dart'
    show GpuMaker, isComfyUiCommand;
import '../../../core/model_catalog/model_catalog_entry.dart';
import '../../../core/model_catalog/recipe_state.dart';
import '../../../core/services/comfyui_client.dart';
import '../../ai_assistant/services/agentic_runner.dart'
    show AgentRunCancelled, CancellationSignal;
import '../../ai_assistant/services/inference_gate.dart';
import '../../dashboard/controllers/machine_probes_provider.dart'
    show gpuProcessProbeProvider;
import '../../dashboard/machine/gpu_process_probe.dart' show GpuProcessUsage;
import '../../../core/services/gpu_lease_provider.dart';
import 'extended_settings_provider.dart';
import 'generation_handover.dart';
import 'image_engine_controller.dart';
import 'image_engine_providers.dart';
import 'image_models_providers.dart';
import 'machine_providers.dart';

// «Prova» (spec 2026-11-23-image-engine-deck, §14.1-14.2): a graph the app
// writes goes to the local ComfyUI, is followed to its end, and gives back
// a small image or a short video, what it took of the GPU, and where it is
// saved. One trial at a time for the whole app, through the InferenceGate:
// it waits for the chat, holds the gate while it runs (the background tasks
// wait for it), and the chat that starts meanwhile never waits for it.

// ── The words of a trial (spec §14) ─────────────────────────────────────

/// The chat holds the model: the trial waits for it.
const kTrialWaitingChat =
    'La chat sta usando il modello: la prova parte quando ha finito';

/// «ComfyUI ha 1 lavoro prima di questo»: the jobs of others (the browser's)
/// ahead of the trial in ComfyUI's queue.
String trialAheadLine(int jobs, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).trialAhead(jobs);

/// «Passo 3 di 8».
String trialStepLine(int step, int steps, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).trialStepLine(step, steps);

/// On ROCm, MIOpen compiles its kernels the first time a recipe runs (spec
/// §21): the first trial is slower, and says so.
const kTrialFirstTime =
    'La prima volta ComfyUI compila i kernel: può metterci di più';

/// What Orca hears at the end of a trial that went well.
const kTrialImageReady = 'Prova finita: immagine pronta';
const kTrialVideoReady = 'Prova finita: video pronto';

/// `/free` answered at the end of a trial: ComfyUI lets its models go.
const kTrialFreed = 'VRAM liberata';

/// «La prova ha superato 5 minuti: l'ho fermata.»
String trialCapLine(Duration cap, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).trialCapLine(cap.inMinutes);

/// ComfyUI went away while the trial ran (stopped, or restarted from
/// outside): the prompt went with it.
const kTrialComfyGone = 'ComfyUI non risponde più: la prova si è fermata.';

/// The chat started while the trial runs: neither waits, both are slower.
const kTrialChatBusy =
    'La chat usa la GPU insieme alla prova: tutte e due vanno più piano.';

/// A second trial asked while one runs.
const kTrialAlreadyRunning = 'C\'è già una prova in corso.';

/// «KSampler: Allocation on device»: the node that failed and the first
/// line of ComfyUI's exception (spec §14.2), or as much as ComfyUI said of
/// it.
String trialFailureLine(
  String nodeType,
  String message, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  final node = nodeType.trim();
  final text = message.trim();
  final first = text.isEmpty
      ? ''
      : const LineSplitter().convert(text).first.trim();
  if (node.isEmpty) return first.isEmpty ? t.trialComfyError : first;
  return '$node: ${first.isEmpty ? t.trialErrorWord : first}';
}

/// Why a trial does not start while ComfyUI's own controller acts on it.
String _engineBusyLine(ComfyActivity activity, AppLocalizations t) =>
    t.trialEngineBusy(activity.label);

/// Stopped in ComfyUI (from its page, or another client).
const kTrialInterrupted = 'La prova è stata fermata in ComfyUI.';

/// ComfyUI failed with no node and no message.
const kTrialComfyError = 'ComfyUI ha dato un errore.';

// ── What a trial is ──────────────────────────────────────────────────────

enum TrialPhase {
  waitingChat,

  /// Another generation has the card.
  waitingTurn,

  /// The text model leaves the card ([GenerationHandover]).
  makingRoom,
  queued,
  running,
  saving,
  done,
  failed,
  stopped,
}

/// One piece of a real generation (the agent's tool), where a «Prova» has
/// the fixed prompt and size.
class GenerationRequest {
  const GenerationRequest({
    required this.prompt,
    required this.seed,
    required this.spec,
    this.startImage,
    this.startImageName,
    this.sizeOfSource = false,
  });

  final String prompt;
  final int seed;

  /// The recipe's numbers, at the size and length asked.
  final TrialSpec spec;

  /// The picture it starts from (the one to edit, or the first frame of a
  /// video), and its name in ComfyUI's input folder.
  final List<int>? startImage;
  final String? startImageName;

  /// The edited picture keeps the shape of [startImage].
  final bool sizeOfSource;

  /// As `LoadImage` names it once uploaded.
  String? get loadedImage =>
      startImageName == null ? null : 'brainiac/$startImageName';
}

/// A flow of generations: what each piece that ended well made, in order,
/// and how it all ended.
typedef GenerationOutcome = ({List<TrialResult> made, TrialState end});

/// What a trial made, and what it took.
class TrialResult {
  const TrialResult({
    required this.bytes,
    required this.video,
    required this.width,
    required this.height,
    required this.steps,
    required this.elapsed,
    this.measuredVramBytes,
    required this.savedAs,
  });

  /// The image, or the animated WebP of a video, as `/view` gave it.
  final List<int> bytes;
  final bool video;
  final int width;
  final int height;
  final int steps;

  /// From the moment its prompt ran (or was posted, when no event said)
  /// to its end in ComfyUI.
  final Duration elapsed;

  /// What its own prompt took of the GPU ([_measureOf]): ComfyUI's own
  /// growth, or the card's when ComfyUI's process is not readable; null
  /// when it was not read or did not grow, when ComfyUI held models of an
  /// earlier job or did not say what it held, when the trial did not have
  /// the GPU and ComfyUI to itself (the chat, another job in ComfyUI's
  /// queue, another holder that grew), or when only `/history` told its
  /// end.
  final int? measuredVramBytes;

  /// Where it is saved, «~» for the home:
  /// «~/ai/outputs/brainiac/prova_sd15_00001_.png» ([trialSavedAs]).
  final String savedAs;
}

/// The one trial of the app: the last one, or the one running.
class TrialState {
  const TrialState({
    this.recipeId,
    this.phase,
    this.ahead,
    this.step,
    this.maxStep,
    this.startedAt,
    this.chatBusy = false,
    this.result,
    this.error,
    this.firstTime = false,
    this.freed = false,
  });

  /// The recipe tried; null before the first trial.
  final String? recipeId;

  /// Null before the first trial.
  final TrialPhase? phase;

  /// The jobs ahead in ComfyUI's queue, while [TrialPhase.queued]: they
  /// only go down (a job posted later is behind it).
  final int? ahead;
  final int? step;
  final int? maxStep;

  /// When its prompt was posted to ComfyUI: the 5 (or 15) minutes count
  /// from there. Null before, and once it ended.
  final DateTime? startedAt;

  /// While it runs: someone else holds the InferenceGate too (the chat),
  /// and both share the GPU ([kTrialChatBusy]).
  final bool chatBusy;

  /// After [TrialPhase.done].
  final TrialResult? result;

  /// Why it failed or how it was stopped; while a trial runs, only that a
  /// second one was refused ([kTrialAlreadyRunning]).
  final String? error;

  /// While it runs: on ROCm, the first trial of a recipe never measured
  /// ([kTrialFirstTime]).
  final bool firstTime;

  /// Once it ended: `/free` answered ([kTrialFreed]); false when none was
  /// sent, for a prompt that never ran (nothing of its own to free).
  final bool freed;

  /// What the card says of the trial now: the wait for the chat, the jobs
  /// ahead, the step, the end; null when there is nothing to say.
  String? get line => lineIn(italianL10n);

  /// [line] in [t].
  String? lineIn(AppLocalizations t) {
    final jobs = ahead;
    final at = step;
    final of = maxStep;
    return switch (phase) {
      TrialPhase.waitingChat => t.trialWaitingChat,
      TrialPhase.waitingTurn => t.handoverWaitingTurn,
      TrialPhase.makingRoom => t.handoverMakingRoom,
      TrialPhase.queued =>
        jobs != null && jobs > 0 ? trialAheadLine(jobs, t) : null,
      TrialPhase.running =>
        at != null && of != null && of > 0 ? trialStepLine(at, of, t) : null,
      TrialPhase.saving || null => null,
      TrialPhase.done =>
        (result?.video ?? false) ? t.trialVideoReady : t.trialImageReady,
      TrialPhase.failed || TrialPhase.stopped => error,
    };
  }

  /// This state with [note] as its [error].
  TrialState withError(String note) => TrialState(
    recipeId: recipeId,
    phase: phase,
    ahead: ahead,
    step: step,
    maxStep: maxStep,
    startedAt: startedAt,
    chatBusy: chatBusy,
    result: result,
    error: note,
    firstTime: firstTime,
    freed: freed,
  );
}

// ── The plan of a trial (pure) ───────────────────────────────────────────

/// What a trial reads before it starts: the models folder, the names the
/// loaders list (node → names) and the nodes of this ComfyUI. A null is
/// something not read.
typedef TrialFacts = ({
  ModelFolderIndex? index,
  Map<String, Set<String>>? loaderNames,
  NodeFacts? nodes,
});

/// What a trial sends, or why it cannot start.
class TrialPlan {
  const TrialPlan._ready(TrialSpec this.spec, TrialGraph this.graph)
    : refusal = null;

  const TrialPlan._refused(String this.refusal) : spec = null, graph = null;

  final TrialSpec? spec;
  final TrialGraph? graph;

  /// In the words the card shows; null when it can start.
  final String? refusal;
}

/// The trial of [recipe] on this machine (spec §14.3): its spec, and its
/// graph naming each file at the path ComfyUI finds it ([recipeStateOf],
/// ruling R71: its own path, its bare name or another subfolder, where
/// ComfyUI resolves that path to a copy of it), saved under `brainiac/`.
/// Refused, before anything is sent: a recipe with no trial; ComfyUI that
/// does not say its [nodes]; a file not on the disk, or another file of
/// its name where ComfyUI reads first; then [trialRefusal]'s node this
/// ComfyUI lacks or file its loader does not list. With no [index], the
/// graph names the files where the app writes them, and only the loaders
/// judge. With a [request], its numbers and prompt instead of the trial's.
/// Pure; never throws.
TrialPlan trialPlanOf(
  ModelCatalogEntry recipe, {
  required ModelFolderIndex? index,
  required Map<String, Set<String>>? loaderNames,
  required NodeFacts? nodes,
  GenerationRequest? request,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final spec = request?.spec ?? trialSpecs[recipe.id];
  if (spec == null) return TrialPlan._refused(t.trialNoTrial);
  if (nodes == null) return TrialPlan._refused(t.trialComfySilent);
  final listed = <String, String>{};
  if (index != null) {
    final files = recipeStateOf(recipe, index, loaderNames: loaderNames).files;
    for (final f in files) {
      final found = f.found;
      if (found == null) {
        final conflict = f.conflict;
        return TrialPlan._refused(
          f.notRead
              ? t.trialFileNotRead(
                  f.file.fileName,
                  cutFoldersWords(f.notReadIn),
                )
              // Another file where ComfyUI reads first: the trial would
              // load it (C5).
              : conflict != null
              ? t.trialFileConflict(conflict, f.conflictIn ?? f.file.folder)
              : t.trialFileMissing(f.file.fileName),
        );
      }
      listed['${f.file.folder}/${f.file.path}'] = found.relPath;
    }
  }
  final TrialGraph graph;
  try {
    graph = buildTrialGraph(
      recipe,
      spec,
      listed: listed,
      prefix: request == null
          ? trialPrefix(recipe.id)
          : 'brainiac/${recipe.id}',
      seed: request?.seed ?? kTrialSeed,
      prompt: request?.prompt ?? kTrialPrompt,
      startImage: request?.loadedImage,
      sizeOfSource: request?.sizeOfSource ?? false,
      // A file every player opens, where this ComfyUI can write it.
      mp4:
          request != null &&
          nodes.nodes.containsAll(const {'CreateVideo', 'SaveVideo'}),
      tiledDecode: nodes.nodes.contains('VAEDecodeTiled'),
    );
  } on ArgumentError {
    return TrialPlan._refused(t.trialNoTrial);
  }
  final refusal = trialRefusal(
    graph,
    facts: nodes,
    loaderNames: loaderNames ?? const {},
  );
  return refusal == null
      ? TrialPlan._ready(spec, graph)
      : TrialPlan._refused(refusal);
}

/// Where ComfyUI saved [file] on this machine: in [outputsPath] (the host
/// side of its output folder), with «~» for [home]. A file of another type,
/// or no [outputsPath], is named inside ComfyUI's own folder:
/// «output/brainiac/prova_sd15_00001_.png».
String trialSavedAs(
  ComfyOutputFile file, {
  required String? outputsPath,
  required String home,
}) {
  final inside = p.posix.join(file.subfolder, file.filename);
  final root = outputsPath?.trim() ?? '';
  if (root.isEmpty || file.type != 'output') {
    return p.posix.join(file.type, inside);
  }
  final full = p.posix.normalize(p.posix.join(root, inside));
  final h = home.trim();
  if (h.isNotEmpty && p.posix.isWithin(h, full)) {
    return '~/${p.posix.relative(full, from: h)}';
  }
  return full;
}

// ── The controller ───────────────────────────────────────────────────────

/// How a trial ended: done (with ComfyUI's history of it), failed or
/// stopped, in the words of the card.
class _End {
  const _End(this.phase, {this.error, this.history});

  final TrialPhase phase;
  final String? error;
  final Map<String, Object?>? history;
}

const _stoppedHere = _End(TrialPhase.stopped);
const _comfyGone = _End(TrialPhase.failed, error: kTrialComfyGone);

/// How long `/queue` may stay silent, its WebSocket still open, before a
/// trial ends as [kTrialComfyGone]: a ComfyUI whose event loop stalls for
/// a while, or a queue over the client's cap, is not ComfyUI gone. A dead
/// ComfyUI closes the socket at once, and the cap catches a hung one.
const _openSocketSilence = Duration(seconds: 20);

/// How [promptId] ended by its `/history`, as [ComfyUiClient.history] gives
/// it; null while it has not (ComfyUI writes a prompt's history when it
/// ends). An error or an interrupt read from its messages; a history with
/// no status (an older ComfyUI) is an end.
_End? _historyEnd(Map<String, Object?> history, String promptId) {
  final entry = history[promptId];
  if (entry is! Map) return null;
  final status = entry['status'];
  if (status is! Map) return _End(TrialPhase.done, history: history);
  final messages = status['messages'];
  if (messages is List) {
    for (final m in messages) {
      if (m is! List || m.length < 2) continue;
      final data = m[1];
      if (m[0] == 'execution_error' && data is Map) {
        final node = data['node_type'];
        final text = data['exception_message'];
        return _End(
          TrialPhase.failed,
          error: trialFailureLine(
            node is String ? node : '',
            text is String ? text : '',
          ),
        );
      }
      if (m[0] == 'execution_interrupted') {
        return const _End(TrialPhase.stopped, error: kTrialInterrupted);
      }
    }
  }
  if (status['status_str'] == 'error') {
    return _End(TrialPhase.failed, error: kTrialComfyError);
  }
  return _End(TrialPhase.done, history: history);
}

/// ComfyUI's torch holding more than this before a trial holds models of
/// an earlier job (smart memory): an empty ComfyUI holds a few MB (2 MiB
/// on this machine), the smallest recipe's weights some GB.
const _heldModels = 256 * 1024 * 1024;

/// Another holder of the GPU that grew by more than this during a trial
/// loaded something (the desktop moves by tens of MB): its memory would be
/// in the card's total.
const _othersGrew = 256 * 1024 * 1024;

/// What the GPU's processes hold, as far as the app reads them (its own
/// user's): ComfyUI's ([isComfyUiCommand] at its address's port; null when
/// no ComfyUI process is readable) and everyone else's, summed.
typedef TrialProcessVram = ({int? comfy, int others});

/// What its own prompt took of the GPU: the most the samples saw while it
/// ran (from its first event to the end its WebSocket told), less what was
/// held before the prompt was posted.
///
/// - Only when ComfyUI held no model before ([held], its torch's memory,
///   at most [_heldModels]; unknown is no measure), ruling R59: ComfyUI
///   keeps the last job's models loaded, and weights already there would
///   be left out of the measure.
/// - ComfyUI's own process when it is readable ([processesBefore]'s
///   `comfy`), ruling R60: what loads outside it meanwhile (an engine
///   started from the deck, Ollama for another program) is not in it.
/// - Else the card's total, less the card's [cardBefore], only when every
///   other holder the app reads grew by at most [_othersGrew] and the
///   processes were read at every sample.
///
/// None either when the trial did not have the GPU and ComfyUI to itself,
/// the chat beside it or another job in ComfyUI's queue (ahead or behind):
/// their memory would be in the peak. None when only `/history` told its
/// end: up to a poll late, the next job may have begun.
int? _measureOf({
  required int? held,
  required int? cardBefore,
  required TrialProcessVram? processesBefore,
  required _Follow follow,
}) {
  if (held == null || held > _heldModels) return null;
  if (follow.sharedGpu || follow.sharedComfy || !follow.endHeard) return null;
  final int? before;
  final int? peak;
  final comfyBefore = processesBefore?.comfy;
  if (comfyBefore != null) {
    before = comfyBefore;
    peak = follow.comfyPeak;
  } else {
    if (processesBefore == null || follow.processesUnread) return null;
    final others = follow.othersPeak;
    if (others != null && others - processesBefore.others > _othersGrew) {
      return null;
    }
    before = cardBefore;
    peak = follow.peak;
  }
  if (before == null || peak == null) return null;
  final grew = peak - before;
  return grew > 0 ? grew : null;
}

/// What a run shows while it goes.
class _Shown {
  _Shown(this.recipeId, this.phase);

  final String recipeId;
  TrialPhase phase;
  int? ahead;
  int? step;
  int? maxStep;
  DateTime? startedAt;
  bool chatBusy = false;
  bool firstTime = false;
}

/// One run: its stop, and its end.
class _RunControl {
  final signal = CancellationSignal();
  final ended = Completer<void>();

  /// Ends the follow of its prompt, once it was posted.
  void Function()? onStop;

  bool get stopping => signal.isCancelled;

  void stop() {
    if (stopping) return;
    signal.cancel();
    onStop?.call();
  }
}

/// A prompt of the app in ComfyUI, followed to its end: the events of its
/// WebSocket, and a look every poll at the cap, the gate, `/queue` and
/// `/history` (the WebSocket's fallback, and the only witness once the
/// socket is gone). It samples the GPU only while its own prompt runs.
class _Follow {
  _Follow({
    required this.comfy,
    required this.gate,
    required this.holdersAtStart,
    required this.textPaused,
    required this.promptId,
    required this.boot,
    required this.cap,
    required this.submittedAt,
    required this.now,
    required this.gpuUsed,
    required this.processVram,
    required this.byProcess,
    required this.shown,
    required this.onChange,
  });

  final ComfyUiClient comfy;
  final InferenceGate gate;

  /// Who held the gate once the run took it: itself, and the chat that
  /// asked for it.
  final int holdersAtStart;

  /// The text model is off the card: whoever holds the gate, the GPU is
  /// ComfyUI's alone.
  final bool Function() textPaused;
  final String promptId;

  /// ComfyUI's `server_boot_id` when the prompt was posted: a ComfyUI back
  /// on another boot does not have the prompt any more.
  final String? boot;
  final Duration cap;
  final DateTime submittedAt;
  final DateTime Function() now;

  /// The GPU's used bytes now; null when unread. Never throws.
  final Future<int?> Function() gpuUsed;

  /// What the GPU's processes hold now; null when unread. Never throws.
  final Future<TrialProcessVram?> Function() processVram;

  /// ComfyUI's own process is measured ([_measureOf]): the card's total is
  /// not sampled.
  final bool byProcess;
  final _Shown shown;
  final void Function() onChange;

  final _end = Completer<_End>();

  /// When its prompt began to run, by an event of its own.
  DateTime? runningSince;
  DateTime? endedAt;

  /// The WebSocket closed: ComfyUI went, or dropped it.
  bool socketClosed = false;

  /// Someone else held the gate while it ran: the GPU was shared.
  bool sharedGpu = false;

  /// Another job sat in ComfyUI's queue at a look, ahead of it or behind:
  /// what that job loads (and ComfyUI keeps loaded) would be in the peak.
  bool sharedComfy = false;

  /// Its WebSocket said its prompt ended: `execution_success`, or the last
  /// `executing`. The samples stopped there.
  bool endHeard = false;

  /// The most the GPU used in the samples taken while its own prompt ran,
  /// from its first event to its end; null before one.
  int? peak;

  /// The most ComfyUI's own process held in those samples; null before
  /// one, or while it is not readable.
  int? comfyPeak;

  /// The most everyone else held in those samples; null before one.
  int? othersPeak;

  /// A sample found the processes unread: nobody can say who grew.
  bool processesUnread = false;

  /// Its own prompt ran in ComfyUI: an event of its own said so, or its
  /// history is written. Only then is there something of its own to free.
  bool ran = false;

  /// The sample taken when its end was heard.
  Future<void> lastSample = Future.value();

  /// When `/queue` went silent with the socket open, by [now]; null while
  /// it answers.
  DateTime? _silentSince;
  bool _looking = false;
  bool _sampling = false;

  Future<_End> get end => _end.future;
  bool get over => _end.isCompleted;

  /// Its own prompt runs: from its first event to its end, heard or not.
  bool get _measuring => runningSince != null && !endHeard && !over;

  void finish(_End end) {
    if (over) return;
    endedAt = now();
    _end.complete(end);
  }

  /// One sample of the GPU, only while its own prompt runs: what the GPU
  /// held before its first event, or holds after its end, is not its own.
  /// A sample still running when the next is due skips it.
  Future<void> sample() async {
    if (!_measuring || _sampling) return;
    _sampling = true;
    try {
      await _take();
    } finally {
      _sampling = false;
    }
  }

  /// The card's total (unless ComfyUI's own process is measured), then the
  /// processes.
  Future<void> _take() async {
    if (!byProcess) {
      final used = await gpuUsed();
      if (used != null) peak = math.max(peak ?? used, used);
    }
    final processes = await processVram();
    if (processes == null) {
      processesUnread = true;
      return;
    }
    final comfy = processes.comfy;
    if (comfy != null) comfyPeak = math.max(comfyPeak ?? comfy, comfy);
    final others = processes.others;
    othersPeak = math.max(othersPeak ?? others, others);
  }

  /// Its end heard: one last sample at once (the GPU still holds what the
  /// prompt reserved), then none, since ComfyUI's next job may start
  /// loading right away.
  void _endHeard() {
    if (_measuring) lastSample = _take();
    endHeard = true;
    ran = true;
  }

  void onEvent(ComfyEvent event) {
    if (over || event.promptId != promptId) return;
    switch (event) {
      case ComfyProgress(:final value, max: final steps):
        _runs();
        shown
          ..step = value
          ..maxStep = steps;
        onChange();
      case ComfyExecuting(node: _?):
        if (_runs()) onChange();
      // The end: its history says how (ComfyUI writes it a moment after
      // execution_success, before the last `executing`).
      case ComfyExecuting() || ComfyDone():
        _endHeard();
        unawaited(_lookUp());
      // An error or an interrupt of its own execution: it ran.
      case ComfyFailed(:final nodeType, :final message):
        ran = true;
        finish(
          _End(TrialPhase.failed, error: trialFailureLine(nodeType, message)),
        );
      case ComfyInterrupted():
        ran = true;
        finish(const _End(TrialPhase.stopped, error: kTrialInterrupted));
    }
  }

  /// Its prompt runs: true the first time an event of its own says so.
  bool _runs() {
    ran = true;
    if (shown.phase != TrialPhase.queued) return false;
    shown
      ..phase = TrialPhase.running
      ..ahead = null;
    runningSince = now();
    return true;
  }

  /// How its prompt ended, by `/history`; nothing while it has not, or
  /// ComfyUI does not answer. A history written is a prompt that ran.
  Future<void> _lookUp() async {
    final history = await comfy.history(promptId);
    if (over || history == null) return;
    final end = _historyEnd(history, promptId);
    if (end == null) return;
    ran = true;
    finish(end);
  }

  /// One look: the cap, the gate, then ComfyUI. A look still running when
  /// the next is due skips it.
  Future<void> look() async {
    if (over || _looking) return;
    _looking = true;
    try {
      if (now().difference(submittedAt) >= cap) {
        finish(_End(TrialPhase.failed, error: trialCapLine(cap)));
        return;
      }
      // The trial holds the gate itself: anyone more is the chat, which
      // shares the GPU only with its model on it.
      final others = gate.holders > holdersAtStart && !textPaused();
      if (others) sharedGpu = true;
      if (others != shown.chatBusy) {
        shown.chatBusy = others;
        onChange();
      }
      final queue = await comfy.queue();
      if (over) return;
      if (queue == null) {
        // The socket gone with the port: ComfyUI went (review focus 1).
        if (socketClosed) {
          finish(_comfyGone);
          return;
        }
        // A queue the app cannot read (over its cap, or slower than the
        // client waits) while ComfyUI itself answers is no silence (C4):
        // who is ahead is not known, and another job may run beside it, so
        // no measure.
        final stats = await comfy.systemStats();
        if (over) return;
        if (stats != null) {
          _silentSince = null;
          sharedComfy = true;
          if (shown.ahead != null) {
            shown.ahead = null;
            onChange();
          }
          await _lookUp();
          return;
        }
        // With the socket still open, only a silence that lasts ends it.
        final since = _silentSince ??= now();
        if (now().difference(since) >= _openSocketSilence) finish(_comfyGone);
        return;
      }
      _silentSince = null;
      // Another job besides its own prompt, ahead or behind: no measure.
      if (queue.running + queue.pending > 1) sharedComfy = true;
      if (shown.phase == TrialPhase.queued) {
        final jobs = math.max(0, queue.running + queue.pending - 1);
        final ahead = math.min(shown.ahead ?? jobs, jobs);
        if (ahead != shown.ahead) {
          shown.ahead = ahead;
          onChange();
        }
      }
      // ComfyUI back already, on another boot: the prompt went with it.
      if (socketClosed && boot != null) {
        final booted = await comfy.bootId();
        if (over) return;
        if (booted != null && booted != boot) {
          finish(_comfyGone);
          return;
        }
      }
      await _lookUp();
    } finally {
      _looking = false;
    }
  }
}

/// The one path of every «Prova» (spec 2026-11-23-image-engine-deck,
/// §14.2): the big card and the recipe rows come here.
///
/// - One trial at a time: a second is refused before anything is read.
/// - Not while ComfyUI's own controller starts, stops, restarts, frees or
///   repairs it.
/// - The plan first ([trialPlanOf]): nothing is sent that ComfyUI cannot
///   run.
/// - The chat first: with the InferenceGate busy the trial waits
///   ([TrialPhase.waitingChat]), posting nothing; then it holds the gate to
///   its end, so the background tasks wait. The chat that starts meanwhile
///   never waits: the trial goes on, and says both are slower.
/// - Its own UUIDs: a prompt id, and a client id for its own WebSocket.
/// - Followed to its end by the WebSocket, with `/history` as the fallback,
///   and stopped at its cap (5 minutes an image, 15 a video), by [stop],
///   or when ComfyUI goes away: its socket closed and `/queue` silent, back
///   on another boot, or `/queue` silent for 20 s with the socket open.
/// - After any end that is not a success, its own prompt is taken out of
///   ComfyUI's queue and interrupted (a prompt whose post timed out may be
///   queued all the same); after any end of a prompt that ran, `/free`
///   once (one that never ran has nothing of its own to free, and a
///   `/free` would unload the models of the person's jobs); then the gate
///   is left, whatever happened.
/// - The VRAM: the GPU and ComfyUI's own memory before the prompt, then
///   samples only while its own prompt runs, from its first event to its
///   end (ComfyUI's next job may start loading at once); the peak less the
///   before is the measure of a trial that went well, with ComfyUI empty
///   at its start and the GPU and ComfyUI to itself ([_measureOf]).
class ImageTrialController extends StateNotifier<TrialState> {
  ImageTrialController({
    required ComfyUiClient Function() comfy,
    required InferenceGate gate,
    required Future<TrialFacts> Function() facts,
    required ComfyActivity? Function() engineActivity,
    required Future<int?> Function() vramUsed,
    required Future<TrialProcessVram?> Function() processVram,
    required Future<bool> Function() compilesKernels,
    required Future<int?> Function(String recipeId) measured,
    required void Function(String recipeId, int bytes) record,
    required Future<String?> Function() outputsPath,
    required String Function() home,
    DateTime Function()? now,
    Duration imageCap = const Duration(minutes: 5),
    Duration videoCap = const Duration(minutes: 15),
    Duration poll = const Duration(seconds: 1),
    Duration sample = const Duration(seconds: 1),
    AppLocalizations Function()? l10n,
    GenerationHandover? handover,
    bool Function()? textPaused,
  }) : _comfy = comfy,
       _handover = handover,
       _textPaused = textPaused,
       _l10n = l10n,
       _gate = gate,
       _facts = facts,
       _engineActivity = engineActivity,
       _vramUsed = vramUsed,
       _processVram = processVram,
       _compilesKernels = compilesKernels,
       _measured = measured,
       _record = record,
       _outputsPath = outputsPath,
       _home = home,
       _now = now ?? DateTime.now,
       _imageCap = imageCap,
       _videoCap = videoCap,
       _poll = poll,
       _sample = sample,
       super(const TrialState());

  final ComfyUiClient Function() _comfy;

  /// Takes the text model off the card, and puts it back. Null in the
  /// tests of a trial alone.
  final GenerationHandover? _handover;
  final bool Function()? _textPaused;
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;
  final InferenceGate _gate;
  final Future<TrialFacts> Function() _facts;
  final ComfyActivity? Function() _engineActivity;
  final Future<int?> Function() _vramUsed;
  final Future<TrialProcessVram?> Function() _processVram;
  final Future<bool> Function() _compilesKernels;
  final Future<int?> Function(String recipeId) _measured;
  final void Function(String recipeId, int bytes) _record;
  final Future<String?> Function() _outputsPath;
  final String Function() _home;
  final DateTime Function() _now;
  final Duration _imageCap;
  final Duration _videoCap;
  final Duration _poll;
  final Duration _sample;

  static final _random = math.Random.secure();

  /// The run in flight.
  _RunControl? _control;

  /// A second trial refused while this one runs: kept as its [TrialState.error].
  String? _note;

  /// A trial runs now, from the call that started it to its last word:
  /// Ferma and Riavvia wait for it (spec §8.2).
  bool get running => _control != null;

  /// The generations asked, one flow after the other.
  Future<void> _flows = Future.value();

  /// Makes [requests] with [recipe] as one flow: the text model pauses once
  /// for all of them. A flow asked while another runs waits for it.
  ///
  /// [waitForChat] false when the chat itself asked: it holds the gate and
  /// would wait for itself. [signal] stops it, in line too.
  Future<GenerationOutcome> generate(
    ModelCatalogEntry recipe,
    List<GenerationRequest> requests, {
    bool waitForChat = true,
    CancellationSignal? signal,
  }) async {
    final stopped = TrialState(recipeId: recipe.id, phase: TrialPhase.stopped);
    if (waitForChat) {
      // Before the line: a flow of the chat may stand behind this one.
      try {
        await _gate.whenIdle(signal: signal);
      } on AgentRunCancelled {
        return (made: const <TrialResult>[], end: stopped);
      }
    }
    final before = _flows;
    final mine = Completer<void>();
    _flows = mine.future;
    await before;
    final made = <TrialResult>[];
    try {
      if (!mounted || (signal?.isCancelled ?? false)) {
        return (made: made, end: stopped);
      }
      signal?.onCancel(() {
        if (!mine.isCompleted) _control?.stop();
      });
      await _run(recipe, requests, made);
      return (made: made, end: mounted ? state : stopped);
    } finally {
      mine.complete();
    }
  }

  /// Tries [recipe]: the plan, the chat, ComfyUI, the result. Ends with
  /// [TrialPhase.done], [TrialPhase.failed] or [TrialPhase.stopped].
  Future<void> run(ModelCatalogEntry recipe) => _run(recipe, null, null);

  /// A trial, or [generate]'s [requests], each result added to [made].
  Future<void> _run(
    ModelCatalogEntry recipe,
    List<GenerationRequest>? requests,
    List<TrialResult>? made,
  ) async {
    if (!mounted) return;
    if (_control != null) {
      // Kept until the running trial ends: its own words come then.
      _note = kTrialAlreadyRunning;
      _set(state.withError(kTrialAlreadyRunning));
      return;
    }
    final activity = _engineActivity();
    if (activity != null) {
      _set(
        TrialState(
          recipeId: recipe.id,
          phase: TrialPhase.failed,
          error: _engineBusyLine(activity, _t),
        ),
      );
      return;
    }
    final control = _control = _RunControl();
    _note = null;
    TrialState end;
    try {
      end = await _attempt(recipe, control, requests, made);
    } catch (e) {
      end = TrialState(
        recipeId: recipe.id,
        phase: TrialPhase.failed,
        error: _faultLine(e),
      );
    }
    _control = null;
    _note = null;
    _set(end);
    control.ended.complete();
  }

  /// Stops the trial that runs, and returns once it ended: posted, its
  /// prompt is taken out of the queue and interrupted; waiting, it never
  /// posts.
  Future<void> stop() async {
    final control = _control;
    if (control == null) return;
    control.stop();
    await control.ended.future;
  }

  /// Only when the app shuts down: the provider is not autoDispose.
  @override
  void dispose() {
    _control?.stop();
    super.dispose();
  }

  /// The plan, the chat, then ComfyUI with the gate held.
  Future<TrialState> _attempt(
    ModelCatalogEntry recipe,
    _RunControl control,
    List<GenerationRequest>? requests,
    List<TrialResult>? made,
  ) async {
    TrialState over(TrialPhase phase, [String? error]) =>
        TrialState(recipeId: recipe.id, phase: phase, error: error);
    final shown = _Shown(
      recipe.id,
      _gate.busy && requests == null
          ? TrialPhase.waitingChat
          : TrialPhase.queued,
    );
    _show(shown);

    final facts = await _facts();
    if (control.stopping) return over(TrialPhase.stopped);
    // Every piece planned before the text model pauses for them.
    final plans = <(GenerationRequest?, TrialSpec, TrialGraph)>[];
    for (final request in requests ?? const <GenerationRequest?>[null]) {
      final plan = trialPlanOf(
        recipe,
        index: facts.index,
        loaderNames: facts.loaderNames,
        nodes: facts.nodes,
        request: request,
        l10n: _t,
      );
      final spec = plan.spec;
      final graph = plan.graph;
      if (spec == null || graph == null) {
        return over(TrialPhase.failed, plan.refusal);
      }
      plans.add((request, spec, graph));
    }
    shown.firstTime = await _firstTime(recipe.id);
    if (control.stopping) return over(TrialPhase.stopped);

    if (requests == null && _gate.busy) {
      shown.phase = TrialPhase.waitingChat;
      _show(shown);
      try {
        await _gate.whenIdle(signal: control.signal);
      } on AgentRunCancelled {
        return over(TrialPhase.stopped);
      }
      if (control.stopping) return over(TrialPhase.stopped);
    }

    _gate.enter();
    final holders = _gate.holders;
    Future<TrialState> pieces() async {
      var end = over(TrialPhase.stopped);
      for (final (i, (request, spec, graph)) in plans.indexed) {
        if (control.stopping) return over(TrialPhase.stopped);
        shown
          ..phase = TrialPhase.queued
          ..ahead = null
          ..step = null
          ..maxStep = null
          ..chatBusy = false;
        _show(shown);
        final image = request?.startImage;
        if (image != null) {
          final name = await _comfy().uploadImage(
            image,
            request!.startImageName!,
          );
          if (name != request.loadedImage) {
            return over(TrialPhase.failed, _t.genImageNotTaken);
          }
        }
        end = await _onComfy(
          recipe,
          spec,
          graph,
          control,
          shown,
          holders: holders,
          last: i == plans.length - 1,
          trial: request == null,
        );
        final result = end.result;
        if (end.phase != TrialPhase.done || result == null) return end;
        made?.add(result);
      }
      return end;
    }

    try {
      final handover = _handover;
      if (handover == null) return await pieces();
      final stop = Completer<void>();
      control.signal.onCancel(stop.complete);
      return await handover.run(
            needBytes: await _needOf(recipe),
            cancelled: stop.future,
            onStep: (step) {
              shown.phase = switch (step) {
                HandoverStep.waitingTurn => TrialPhase.waitingTurn,
                HandoverStep.makingRoom => TrialPhase.makingRoom,
              };
              _show(shown);
            },
            body: pieces,
          ) ??
          over(TrialPhase.stopped);
    } on HandoverRefused catch (e) {
      return over(TrialPhase.failed, e.message);
    } finally {
      _gate.leave();
    }
  }

  /// What [recipe] takes of the card: measured here, or the catalog's.
  Future<int> _needOf(ModelCatalogEntry recipe) async {
    int? measured;
    try {
      measured = await _measured(recipe.id);
    } catch (_) {
      // The estimate holds.
    }
    // A short trial measures less than a longer video takes.
    return math.max(measured ?? 0, recipe.peakVramBytes);
  }

  /// The prompt posted, followed, read back; then the cleanup and `/free`.
  /// Before the [last] piece of a flow that goes well the models stay
  /// loaded for the next. Only a [trial] is a measure.
  Future<TrialState> _onComfy(
    ModelCatalogEntry recipe,
    TrialSpec spec,
    TrialGraph graph,
    _RunControl control,
    _Shown shown, {
    required int holders,
    required bool last,
    required bool trial,
  }) async {
    final comfy = _comfy();
    final promptId = _uuid();
    final clientId = _uuid();
    final before = await _gpuUsed();
    final processesBefore = await _processesNow();
    // What ComfyUI's torch holds just before the prompt: the models of the
    // last job, kept loaded (ruling R59).
    final held = (await _quietly(comfy.systemStats))?.torchHeldBytes;
    final boot = await comfy.bootId();
    if (control.stopping) {
      return TrialState(recipeId: recipe.id, phase: TrialPhase.stopped);
    }

    final follow = _Follow(
      comfy: comfy,
      gate: _gate,
      holdersAtStart: holders,
      textPaused: () => _textPaused?.call() ?? false,
      promptId: promptId,
      boot: boot,
      cap: graph.video ? _videoCap : _imageCap,
      submittedAt: _now(),
      now: _now,
      gpuUsed: _gpuUsed,
      processVram: _processesNow,
      byProcess: processesBefore?.comfy != null,
      shown: shown,
      onChange: () => _show(shown),
    );
    control.onStop = () => follow.finish(_stoppedHere);

    StreamSubscription<ComfyEvent>? events;
    Timer? looks;
    Timer? samples;
    var reached = false;
    _End end;
    try {
      events = comfy
          .events(clientId)
          .listen(follow.onEvent, onDone: () => follow.socketClosed = true);
      shown.startedAt = follow.submittedAt;
      _show(shown);
      reached = true;
      final sent = await comfy.submitPrompt(
        graph.prompt,
        promptId: promptId,
        clientId: clientId,
      );
      if (!sent.ok) {
        follow.finish(
          _End(TrialPhase.failed, error: sent.error ?? _t.trialNotTaken),
        );
      } else if (!follow.over) {
        looks = Timer.periodic(_poll, (_) => unawaited(follow.look()));
        samples = Timer.periodic(_sample, (_) => unawaited(follow.sample()));
        unawaited(follow.look());
      }
      end = await follow.end;
      if (end.phase == TrialPhase.done) await follow.lastSample;
    } catch (e) {
      end = _End(TrialPhase.failed, error: _faultLine(e));
    } finally {
      looks?.cancel();
      samples?.cancel();
      control.onStop = null;
      if (events != null) unawaited(events.cancel());
    }

    var outcome = end;
    TrialResult? result;
    final measured = _measureOf(
      held: held,
      cardBefore: before,
      processesBefore: processesBefore,
      follow: follow,
    );
    if (end.phase == TrialPhase.done && !control.stopping) {
      shown
        ..phase = TrialPhase.saving
        ..chatBusy = false;
      _show(shown);
      final ended = follow.endedAt ?? _now();
      final saved = await _collect(
        comfy,
        promptId,
        end.history,
        graph: graph,
        spec: spec,
        elapsed: ended.difference(follow.runningSince ?? follow.submittedAt),
        measured: measured,
      );
      if (control.stopping) {
        outcome = _stoppedHere;
      } else if (saved.result == null) {
        outcome = _End(TrialPhase.failed, error: saved.error);
      } else {
        result = saved.result;
      }
    } else if (end.phase == TrialPhase.done) {
      outcome = _stoppedHere;
    }

    var freed = false;
    if (reached) {
      if (outcome.phase != TrialPhase.done) {
        // Its own prompt only: first out of the queue, then interrupted,
        // so one that starts in between is still stopped.
        await _quietly(() => comfy.deleteQueued(promptId));
        await _quietly(() => comfy.interrupt(promptId));
      }
      // Only what its own prompt loaded: one that never ran (refused,
      // stopped or capped in the queue) loaded nothing, and ComfyUI applies
      // a /free between the person's own jobs (review api-5). One that ran
      // with no event of its own reaching the app (its socket said nothing,
      // or the post broke after ComfyUI queued it) is known by its history,
      // asked once here (C3): a prompt ComfyUI ran, interrupted too, has
      // one.
      if ((last || outcome.phase != TrialPhase.done) &&
          (follow.ran || await _ranByHistory(comfy, promptId))) {
        freed = await _quietly(comfy.free) ?? false;
      }
    }
    if (trial && result != null && measured != null && mounted) {
      try {
        _record(recipe.id, measured);
      } catch (_) {
        // A measure not kept is taken again at the next trial.
      }
    }
    return TrialState(
      recipeId: recipe.id,
      phase: outcome.phase,
      result: result,
      error: outcome.error,
      freed: freed,
    );
  }

  /// The file the prompt saved, by its history: the first the history
  /// names in `output`, read through `/view` (at most 64 MB). A preview in
  /// `temp` is no saved file (spec §14.2): ComfyUI does not keep it.
  Future<({TrialResult? result, String? error})> _collect(
    ComfyUiClient comfy,
    String promptId,
    Map<String, Object?>? known, {
    required TrialGraph graph,
    required TrialSpec spec,
    required Duration elapsed,
    required int? measured,
  }) async {
    final history = known ?? await comfy.history(promptId);
    final saved = [
      if (history != null)
        for (final f in ComfyUiClient.parseOutputs(history, promptId))
          if (f.type == 'output') f,
    ];
    if (saved.isEmpty) {
      return (
        result: null,
        error: graph.video ? _t.trialNotSavedVideo : _t.trialNotSavedImage,
      );
    }
    final file = saved.first;
    final bytes = await comfy.view(file);
    if (bytes == null) {
      return (
        result: null,
        error: graph.video ? _t.trialUnreadableVideo : _t.trialUnreadableImage,
      );
    }
    String? outputs;
    var home = '';
    try {
      outputs = await _outputsPath();
      home = _home();
    } catch (_) {
      // Unread: named inside ComfyUI's folder.
    }
    return (
      result: TrialResult(
        bytes: bytes,
        video: graph.video,
        width: spec.width,
        height: spec.height,
        steps: spec.steps,
        elapsed: elapsed,
        measuredVramBytes: measured,
        savedAs: trialSavedAs(file, outputsPath: outputs, home: home),
      ),
      error: null,
    );
  }

  /// On ROCm, a recipe never measured: its kernels compile now.
  Future<bool> _firstTime(String recipeId) async {
    try {
      return await _compilesKernels() && await _measured(recipeId) == null;
    } catch (_) {
      return false;
    }
  }

  /// The GPU's used bytes now; null when unread.
  Future<int?> _gpuUsed() async {
    try {
      return await _vramUsed();
    } catch (_) {
      return null;
    }
  }

  /// What the GPU's processes hold now; null when unread.
  Future<TrialProcessVram?> _processesNow() async {
    try {
      return await _processVram();
    } catch (_) {
      return null;
    }
  }

  void _show(_Shown s) => _set(
    TrialState(
      recipeId: s.recipeId,
      phase: s.phase,
      ahead: s.ahead,
      step: s.step,
      maxStep: s.maxStep,
      startedAt: s.startedAt,
      chatBusy: s.chatBusy,
      error: _note,
      firstTime: s.firstTime,
    ),
  );

  void _set(TrialState next) {
    if (mounted) state = next;
  }

  /// A fault of the app, not ComfyUI's no.
  String _faultLine(Object e) => _t.trialFault('$e');

  /// Whether ComfyUI ran [promptId], by its `/history`: ComfyUI writes it
  /// when a prompt ends, interrupted too, and never for one taken out of
  /// the queue. False when it says nothing, or does not answer.
  static Future<bool> _ranByHistory(
    ComfyUiClient comfy,
    String promptId,
  ) async {
    final history = await _quietly(() => comfy.history(promptId));
    return history != null && history[promptId] is Map;
  }

  /// [call]'s answer; null when it throws (the client never should).
  static Future<T?> _quietly<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (_) {
      return null;
    }
  }

  /// A random UUID (version 4), in the canonical form ComfyUI wants for a
  /// prompt id (`validate_job_id`) and the client accepts.
  static String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final hex = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

// ── The measures ─────────────────────────────────────────────────────────

/// SharedPreferences key of the recipes' measures, beside the readers'
/// (`image_reader_vram_v1`): facts of this machine, not choices.
const kRecipeVramPrefsKey = 'image_recipe_vram_v1';

/// How much of the GPU each recipe really took on this machine (spec
/// §14.2): what a trial measured ([_measureOf]). It takes the place of the
/// estimate: «misurato su questa R9700».
///
/// Per recipe, the latest measure a trial accepted is kept (ruling R60):
/// a figure that came out wrong heals at the next trial, where the largest
/// would have stayed for good. Kept across restarts in SharedPreferences,
/// read and written inside try/catch (a missing prefs plugin leaves it
/// empty). Not autoDispose: a measure taken while the page was open must
/// not be lost with it.
class RecipeVram extends Notifier<Map<String, int>> {
  /// Completes when the saved measures have been read.
  late Future<void> loaded;

  /// Completes when the last [record] has been written. Tests wait on it.
  Future<void> saved = Future.value();

  @override
  Map<String, int> build() {
    loaded = _load();
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kRecipeVramPrefsKey);
      if (raw == null) return;
      final json = jsonDecode(raw);
      if (json is! Map) return;
      final kept = <String, int>{
        for (final MapEntry(:key, :value) in json.entries)
          if (key is String && value is int && value > 0) key: value,
      };
      if (kept.isEmpty) return;
      // A measure taken while this was loading is the newer one.
      state = {...kept, ...state};
    } catch (_) {
      // A corrupt entry is no measure.
    }
  }

  /// One trial's measure of [recipeId]: it takes the place of the one
  /// before. Nothing at or below zero is a measure. Written once the saved
  /// measures are read, so a measure taken meanwhile never writes the
  /// others away.
  void record(String recipeId, int bytes) {
    if (bytes <= 0) return;
    if (state[recipeId] == bytes) return;
    state = {...state, recipeId: bytes};
    saved = loaded.then((_) => _save(state));
  }

  Future<void> _save(Map<String, int> measures) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kRecipeVramPrefsKey, jsonEncode(measures));
    } catch (_) {
      // A measure not saved is taken again at the next trial.
    }
  }
}

final recipeVramProvider = NotifierProvider<RecipeVram, Map<String, int>>(
  RecipeVram.new,
);

// ── The providers ────────────────────────────────────────────────────────

/// How long a trial may last and how often it looks (spec §14.2): 5
/// minutes an image, 15 a video; ComfyUI and the GPU every second. Tests
/// make the looks short.
final imageTrialTimingProvider =
    Provider<
      ({Duration image, Duration video, Duration poll, Duration sample})
    >(
      (ref) => (
        image: const Duration(minutes: 5),
        video: const Duration(minutes: 15),
        poll: const Duration(seconds: 1),
        sample: const Duration(seconds: 1),
      ),
    );

/// The app's one trial controller. Not autoDispose: a trial goes on when
/// the Motore page closes, and Ferma must still wait for it.
///
/// The address, the machine and the measures are read at each trial, never
/// watched: a new address must not rebuild the controller and drop a trial
/// that runs.
final imageTrialProvider =
    StateNotifierProvider<ImageTrialController, TrialState>(
      (ref) => _controller(ref, ref.watch(imageTrialTimingProvider)),
    );

/// How long one piece of a real generation may last: a long video on a
/// slow card takes far more than a trial.
final imageGenerationTimingProvider =
    Provider<
      ({Duration image, Duration video, Duration poll, Duration sample})
    >(
      (ref) => (
        image: const Duration(minutes: 15),
        video: const Duration(minutes: 60),
        poll: const Duration(seconds: 1),
        sample: const Duration(seconds: 1),
      ),
    );

/// The generations the agent asks for: the same path as a «Prova», with a
/// state of its own.
final imageGenerationProvider =
    StateNotifierProvider<ImageTrialController, TrialState>(
      (ref) => _controller(ref, ref.watch(imageGenerationTimingProvider)),
    );

ImageTrialController _controller(
  Ref ref,
  ({Duration image, Duration video, Duration poll, Duration sample}) timing,
) {
  final client = ref.watch(comfyClientProvider);
  String endpoint() => ref.read(extendedSettingsProvider).imageEndpoint;
  Future<GpuMaker> maker() async {
    final profile = await _orNull(ref.read(machineProfileProvider.future));
    return profile?.gpu?.maker ?? GpuMaker.none;
  }

  return ImageTrialController(
    l10n: () => ref.read(appL10nProvider),
    handover: ref.watch(generationHandoverProvider.notifier),
    textPaused: () => ref.read(gpuLeaseProvider).textPaused,
    comfy: () => client(endpoint()),
    gate: ref.watch(inferenceGateProvider),
    facts: () async {
      final at = endpoint();
      final index = _orNull(ref.read(modelFolderIndexProvider.future));
      final loaders = _orNull(ref.read(comfyLoadersProvider(at).future));
      final nodes = _orNull(ref.read(comfyNodeFactsProvider.future));
      return (
        index: await index,
        loaderNames: (await loaders)?.names,
        nodes: await nodes,
      );
    },
    engineActivity: () => ref.read(imageEngineControllerProvider).activity,
    vramUsed: () async {
      final probe = ref.read(machineProbeProvider);
      return (await probe.gpuVram(await maker()))?.used;
    },
    // Read fresh at each sample: the polled list lags by seconds.
    processVram: () async => trialProcessVramOf(
      await ref.read(gpuProcessProbeProvider).read(),
      port: ComfyUiClient.portOf(endpoint()),
    ),
    compilesKernels: () async => await maker() == GpuMaker.amd,
    measured: (recipeId) async {
      await ref.read(recipeVramProvider.notifier).loaded;
      return ref.read(recipeVramProvider)[recipeId];
    },
    record: (recipeId, bytes) =>
        ref.read(recipeVramProvider.notifier).record(recipeId, bytes),
    outputsPath: () async =>
        (await ref.read(comfySetupProvider.future)).outputsPath,
    home: () => ref.read(imageModelsFolderProvider).home,
    imageCap: timing.image,
    videoCap: timing.video,
    poll: timing.poll,
    sample: timing.sample,
  );
}

/// What [processes] hold of the GPU for a trial's measure: ComfyUI's own
/// ([isComfyUiCommand] at [port]; null when none of them is ComfyUI) and
/// everyone else's, summed over every card.
TrialProcessVram trialProcessVramOf(
  List<GpuProcessUsage> processes, {
  required int? port,
}) {
  int? comfy;
  var others = 0;
  for (final p in processes) {
    if (isComfyUiCommand(p.command, port: port)) {
      comfy = (comfy ?? 0) + p.vramBytes;
    } else {
      others += p.vramBytes;
    }
  }
  return (comfy: comfy, others: others);
}

/// [future]'s value; null when it fails.
Future<T?> _orNull<T>(Future<T> future) async {
  try {
    return await future;
  } catch (_) {
    return null;
  }
}
