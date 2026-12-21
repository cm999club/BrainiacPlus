import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/package_service.dart' show PackageActionResult;
import '../../../core/services/engine_live.dart';
import '../../../core/services/engine_processes.dart';
import '../../../core/services/gpu_lease_provider.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service_control.dart';
import '../../../core/services/qwen_model.dart';
import '../widgets/ai/model_params/model_params_text.dart' show engineShortName;
import 'ds4_models_provider.dart';
import 'ds4_providers.dart';
import 'engines_live_provider.dart';
import 'ollama_inventory_provider.dart';
import 'ollama_service_providers.dart';

/// What the controller asks of Ollama's system service.
enum _OllamaVerb { start, stop, restart }

/// What the controller is doing to an engine, in the words of its button.
enum EngineActivity {
  starting('Avvio…'),
  stopping('Arresto…'),
  restarting('Riavvio…');

  const EngineActivity(this.label);

  final String label;

  /// [label] in the language of [t].
  String labelIn(AppLocalizations t) => switch (this) {
    EngineActivity.starting => t.esStartingPill,
    EngineActivity.stopping => t.esStoppingPill,
    EngineActivity.restarting => t.esRestartingPill,
  };
}

/// How a start, a stop or a restart ended. [cancelled]: the person closed
/// the password dialog (Ollama), an answer and not a failure.
class EngineOutcome {
  const EngineOutcome({
    required this.ok,
    required this.message,
    this.cancelled = false,
  });

  final bool ok;
  final String message;
  final bool cancelled;
}

/// Per engine: what the controller is doing now, and how its last action
/// ended.
class EngineControlState {
  const EngineControlState({this.activity = const {}, this.last = const {}});

  final Map<LocalAiBackend, EngineActivity> activity;
  final Map<LocalAiBackend, EngineOutcome> last;

  EngineActivity? activityOf(LocalAiBackend e) => activity[e];

  EngineOutcome? lastOf(LocalAiBackend e) => last[e];
}

/// The one path for every start, stop and restart of an engine (spec
/// 2026-11-21-engine-deck, §7): the big card, the small cards' urgent
/// action, the model menus, the reserve, the GPU notes, the GPU page and the
/// welcome all come here.
///
/// It wraps the stateless doors — [EngineControl] for ds4ctl, qwenctl,
/// Rizzo and Ollama's unloads, [OllamaServiceControl] for
/// Ollama's system service through the password dialog — and adds per
/// engine:
///
/// - one action at a time: a second `ds4ctl stop` closes DS4 without
///   saving its KV cache, so while an action runs every other action on
///   that engine is refused before any door;
/// - DS4 and Qwen kept apart on the GPU by their processes too, not only by
///   their ports: a DS4 loading or saving its cache has its port closed;
/// - a stop that holds its lock while the server process lives, and a
///   restart that waits for the old server to go (process gone, port
///   silent, at most [settleTimeout]) before starting the new model.
class EngineController extends StateNotifier<EngineControlState> {
  EngineController({
    required EngineControl control,
    required OllamaServiceControl ollama,
    required EngineProcesses processes,
    required EngineProbe probe,
    VoidCallback? onEnginesChanged,
    Duration settleTimeout = const Duration(seconds: 60),
    Duration settlePoll = const Duration(milliseconds: 500),
    AppLocalizations Function()? l10n,
    bool Function()? textPaused,
  }) : _control = control,
       _textPaused = textPaused,
       _l10n = l10n,
       _ollama = ollama,
       _processes = processes,
       _probe = probe,
       _onEnginesChanged = onEnginesChanged,
       _settleTimeout = settleTimeout,
       _settlePoll = settlePoll,
       super(const EngineControlState());

  final EngineControl _control;
  final OllamaServiceControl _ollama;
  final EngineProcesses _processes;
  final EngineProbe _probe;
  final VoidCallback? _onEnginesChanged;
  final Duration _settleTimeout;
  final Duration _settlePoll;
  final AppLocalizations Function()? _l10n;

  /// Whether a generation has the text model paused now.
  final bool Function()? _textPaused;

  /// The words in the language chosen now: read at every message, so a
  /// change of language needs no new controller.
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  /// Whether [engine] can be started and stopped from here: DS4 and Qwen
  /// when their script is there, Ollama always (the page checks its unit),
  /// Personalizzato never.
  bool canControl(LocalAiBackend engine) => switch (engine) {
    LocalAiBackend.ds4 ||
    LocalAiBackend.llamacpp => _control.canControl(engine),
    LocalAiBackend.ollama => true,
    LocalAiBackend.custom => false,
  };

  /// [resuming]: the generation that paused the text model gives it back,
  /// with the [qwenModel] it had loaded. Anyone else's start of a big model
  /// is refused while a generation has the card: loading beside it is the
  /// very crash the pause avoids, and the model comes back by itself.
  Future<EngineOutcome> start(
    LocalAiBackend engine, {
    QwenModel? qwenModel,
    bool resuming = false,
  }) {
    if (engine == LocalAiBackend.custom) return Future.value(_notOurs);
    if (!resuming && _heldByGeneration(engine)) {
      return Future.value(
        EngineOutcome(ok: false, message: _t.handoverEnginePaused),
      );
    }
    return _act(engine, EngineActivity.starting, () async {
      if (engine == LocalAiBackend.ollama) {
        return _ollamaService(_OllamaVerb.start);
      }
      final refused = await _laneRefusal(engine);
      if (refused != null) return (outcome: refused, door: false);
      return (
        outcome: _fromScript(
          await _control.start(engine, qwenModel: qwenModel),
        ),
        door: true,
      );
    });
  }

  bool _heldByGeneration(LocalAiBackend engine) =>
      engine != LocalAiBackend.ollama && (_textPaused?.call() ?? false);

  Future<EngineOutcome> stop(LocalAiBackend engine) {
    if (engine == LocalAiBackend.custom) return Future.value(_notOurs);
    return _act(engine, EngineActivity.stopping, () async {
      if (engine == LocalAiBackend.ollama) {
        return _ollamaService(_OllamaVerb.stop);
      }
      if (!_control.canControl(engine)) return _scriptMissing(engine);
      return (outcome: await _stopServer(engine), door: true);
    });
  }

  Future<EngineOutcome> restart(LocalAiBackend engine) {
    if (engine == LocalAiBackend.custom) return Future.value(_notOurs);
    if (_heldByGeneration(engine)) {
      return Future.value(
        EngineOutcome(ok: false, message: _t.handoverEnginePaused),
      );
    }
    return _act(engine, EngineActivity.restarting, () async {
      if (engine == LocalAiBackend.ollama) {
        return _ollamaService(_OllamaVerb.restart);
      }
      if (!_control.canControl(engine)) return _scriptMissing(engine);
      final refused = await _laneRefusal(engine);
      if (refused != null) return (outcome: refused, door: false);
      return (outcome: await _restartServer(engine), door: true);
    });
  }

  /// Does what a GPU note says frees the GPU. Stopping DS4 or Qwen is a
  /// [stop] of that engine, with its lock; stopping Rizzo and unloading an
  /// Ollama model go straight to the door: no engine of the deck is
  /// started or stopped, so no activity and no outcome are kept.
  Future<EngineOutcome> free(GpuBlock block) async {
    switch (block.action) {
      case GpuFreeAction.stopQwen:
        return stop(LocalAiBackend.llamacpp);
      case GpuFreeAction.stopDs4:
        return stop(LocalAiBackend.ds4);
      case GpuFreeAction.freeComfy:
        return EngineOutcome(ok: false, message: _t.ecxComfyVram);
      case GpuFreeAction.stopRizzo:
      case GpuFreeAction.unloadOllama:
        final EngineOutcome outcome;
        try {
          outcome = _fromScript(await _control.free(block));
        } catch (e) {
          return EngineOutcome(ok: false, message: '${block.actionLabel}: $e');
        }
        if (mounted) _onEnginesChanged?.call();
        return outcome;
    }
  }

  EngineOutcome get _notOurs =>
      EngineOutcome(ok: false, message: _t.ecxNotOurs);

  /// A stop or a restart of DS4 or Qwen without its script: the door says
  /// why at once, and nothing was sent. Without this, a stop of a DS4
  /// started from a terminal waited a minute for a process no stop had
  /// reached, then blamed its cache. The GPU page and the GPU notes offer
  /// «Ferma» from the port alone: they come here too.
  Future<({EngineOutcome outcome, bool door})> _scriptMissing(
    LocalAiBackend engine,
  ) async => (outcome: _fromScript(await _control.stop(engine)), door: false);

  /// Runs [body] as [engine]'s one action: refused while another runs, the
  /// activity set before the first await (two calls in one frame cannot
  /// both pass), its outcome kept as the engine's last. The engines are
  /// read again once a door was reached.
  Future<EngineOutcome> _act(
    LocalAiBackend engine,
    EngineActivity activity,
    Future<({EngineOutcome outcome, bool door})> Function() body,
  ) async {
    if (!mounted) {
      // Only when the app shuts down: the provider is not autoDispose.
      return EngineOutcome(ok: false, message: _t.ecxInactive);
    }
    final busy = state.activityOf(engine);
    if (busy != null) {
      // Returned, not kept: the running action's outcome lands in `last`.
      return EngineOutcome(
        ok: false,
        message: _t.ecxBusy(engineShortName(engine, _t), busy.labelIn(_t)),
      );
    }
    state = EngineControlState(
      activity: {...state.activity, engine: activity},
      last: state.last,
    );
    EngineOutcome outcome;
    var door = true;
    try {
      final r = await body();
      outcome = r.outcome;
      door = r.door;
    } catch (e) {
      outcome = EngineOutcome(
        ok: false,
        message: '${engineShortName(engine, _t)}: $e',
      );
    }
    if (mounted) {
      state = EngineControlState(
        activity: {...state.activity}..remove(engine),
        last: {...state.last, engine: outcome},
      );
      if (door) _onEnginesChanged?.call();
    }
    return outcome;
  }

  /// Why [engine] may not start now: the other of DS4 and Qwen holds the
  /// GPU, as a live process or while the controller starts, stops or
  /// restarts it — its port may be closed meanwhile. Null when it may.
  ///
  /// What it says depends on what the other is doing, because «fermalo»
  /// is wrong advice for an engine already stopping: the app refuses a
  /// second stop, but one from a terminal is DS4's second signal, and DS4
  /// then exits without saving its cache.
  ///
  /// - The controller acts on it: wait for it (then stop it, after a start
  ///   or a restart).
  /// - Alive with its port closed: leaving or loading its model; wait.
  /// - Alive and answering: stop it first.
  Future<EngineOutcome?> _laneRefusal(LocalAiBackend engine) async {
    final other = switch (engine) {
      LocalAiBackend.ds4 => LocalAiBackend.llamacpp,
      LocalAiBackend.llamacpp => LocalAiBackend.ds4,
      _ => null,
    };
    if (other == null) return null;
    final t = _t;
    final lead = t.ecxLaneLead(
      engineShortName(engine, t),
      engineShortName(other, t),
    );
    final ds4 = other == LocalAiBackend.ds4;
    EngineOutcome refusal(String why) =>
        EngineOutcome(ok: false, message: '$lead $why');
    final busy = mounted ? state.activityOf(other) : null;
    switch (busy) {
      case EngineActivity.starting:
        return refusal(t.ecxOtherStarting);
      case EngineActivity.stopping:
        return refusal(ds4 ? t.ecxOtherStoppingDs4 : t.ecxOtherStopping);
      case EngineActivity.restarting:
        return refusal(ds4 ? t.ecxOtherRestartingDs4 : t.ecxOtherRestarting);
      case null:
    }
    if (!await _alive(other)) return null;
    if (!await _probe.answers(_baseUrlOf(other))) {
      return refusal(ds4 ? t.ecxOtherLeavingDs4 : t.ecxOtherLeaving);
    }
    return refusal(t.ecxOtherHolds);
  }

  /// Ollama's system service, through the password dialog, checked against
  /// its port before and after: the unit can be loaded while another Ollama
  /// (a container, an `ollama serve`) holds 127.0.0.1:11434.
  ///
  /// - Ferma and Riavvia only while the service runs: with it stopped and
  ///   the port answering, the Ollama there is not the service — a stop
  ///   would say «fermato» over it, a restart would fight it for the port,
  ///   systemd starting it again every few seconds. Refused before the
  ///   password dialog. A stop of a service already stopped asks nothing.
  /// - Said done only when the port agrees within [_settleTimeout] (silent
  ///   after a stop, answering after a start or a restart): systemctl's
  ///   exit 0 says only that systemd took the job. Otherwise the outcome
  ///   says what the port and the unit say.
  Future<({EngineOutcome outcome, bool door})> _ollamaService(
    _OllamaVerb verb,
  ) async {
    const base = LocalAiPresets.ollamaBaseUrl;
    if (verb != _OllamaVerb.start) {
      final before = await _ollama.serviceState();
      if (before != null && OllamaServiceControl.isDown(before.active)) {
        if (await _probe.answers(base)) {
          return (
            outcome: const EngineOutcome(
              ok: false,
              message: OllamaServiceControl.notTheServiceNote,
            ),
            door: false,
          );
        }
        if (verb == _OllamaVerb.stop) {
          return (
            outcome: EngineOutcome(
              ok: true,
              message: _t.ecxOllamaAlreadyStopped,
            ),
            door: true,
          );
        }
      }
    }
    final r = await switch (verb) {
      _OllamaVerb.start => _ollama.start(),
      _OllamaVerb.stop => _ollama.stop(),
      _OllamaVerb.restart => _ollama.restart(),
    };
    if (!r.ok) return (outcome: _fromService(r), door: true);
    final wantUp = verb != _OllamaVerb.stop;
    if (await _settle(() async => await _probe.answers(base) == wantUp)) {
      return (outcome: _fromService(r), door: true);
    }
    if (!wantUp) {
      return (
        outcome: EngineOutcome(ok: false, message: _t.ecxOtherOllama),
        door: true,
      );
    }
    final unit = await _ollama.serviceState();
    return (
      outcome: EngineOutcome(
        ok: false,
        message: _t.ecxOllamaNoAnswer(
          unit == null
              ? ''
              : _t.ecxUnitState(
                  unit.active,
                  unit.result.isEmpty ? '—' : unit.result,
                ),
        ),
      ),
      door: true,
    );
  }

  /// Where DS4 or Qwen answers.
  static String _baseUrlOf(LocalAiBackend engine) =>
      engine == LocalAiBackend.ds4
      ? LocalAiPresets.ds4BaseUrl
      : LocalAiPresets.llamacppBaseUrl;

  Future<bool> _alive(LocalAiBackend engine) async =>
      (await _processes.alive()).contains(engine);

  /// The script's stop, then — whatever it said — a wait while the server
  /// process lives: `ds4ctl stop` gives up after 60 s while DS4 still
  /// writes its KV cache, and `qwenctl stop` says «fermato» while
  /// llama-server lives. The lock stays for the whole wait, so a second
  /// stop cannot reach the script.
  Future<EngineOutcome> _stopServer(LocalAiBackend engine) async {
    final said = await _control.stop(engine);
    var outlived = false;
    final gone = await _settle(() async {
      final alive = await _alive(engine);
      if (alive) outlived = true;
      return !alive;
    });
    if (!gone) {
      return EngineOutcome(
        ok: false,
        message: engine == LocalAiBackend.ds4
            ? _t.ecxDs4Saving
            : _t.ecxQwenSlow,
      );
    }
    if (outlived) {
      return EngineOutcome(
        ok: true,
        message: _t.ecxStopped(engineShortName(engine, _t)),
      );
    }
    return _fromScript(said);
  }

  /// Stop, wait until the process is gone and the port silent (the new
  /// model must not start while the old one holds the VRAM), check the GPU
  /// lane again, start. The model is read at the start, as [EngineControl]
  /// does.
  Future<EngineOutcome> _restartServer(LocalAiBackend engine) async {
    final said = await _control.stop(engine);
    if (!said.ok && !await _alive(engine)) return _fromScript(said);
    final base = _baseUrlOf(engine);
    var alive = true;
    final settled = await _settle(() async {
      alive = await _alive(engine);
      return !alive && !await _probe.answers(base);
    });
    if (!settled) {
      return EngineOutcome(
        ok: false,
        // A DS4 still alive is writing its KV cache, as after a stop: the
        // same warning, or a terminal stop would lose it.
        message: engine == LocalAiBackend.ds4 && alive
            ? _t.ecxDs4NoRestart
            : _t.ecxNoRestart(engineShortName(engine, _t)),
      );
    }
    final refused = await _laneRefusal(engine);
    if (refused != null) return refused;
    return _fromScript(await _control.start(engine));
  }

  /// Asks [settled] now and then every [_settlePoll], for at most
  /// [_settleTimeout]: by the clock, and by the number of asks, so a test's
  /// fake clock ends it too.
  Future<bool> _settle(Future<bool> Function() settled) async {
    final watch = Stopwatch()..start();
    final maxPolls = _settlePoll > Duration.zero
        ? (_settleTimeout.inMicroseconds / _settlePoll.inMicroseconds).ceil()
        : 0;
    for (var polls = 0; ; polls++) {
      if (await settled()) return true;
      if (polls >= maxPolls || watch.elapsed >= _settleTimeout) return false;
      await Future<void>.delayed(_settlePoll);
    }
  }

  static EngineOutcome _fromScript(({bool ok, String message}) r) =>
      EngineOutcome(ok: r.ok, message: r.message);

  static EngineOutcome _fromService(PackageActionResult r) =>
      EngineOutcome(ok: r.ok, message: r.message, cancelled: r.cancelled);
}

/// How long a restart waits for the old server, and how often it looks.
/// Tests make it short.
final engineSettleTimingProvider =
    Provider<({Duration timeout, Duration poll})>(
      (ref) => (
        timeout: const Duration(seconds: 60),
        poll: const Duration(milliseconds: 500),
      ),
    );

/// The app's one engine controller. Not autoDispose: a restart started
/// from the Motore page goes on when the page closes, and its lock must
/// still refuse a second stop from the GPU page meanwhile.
final engineControllerProvider =
    StateNotifierProvider<EngineController, EngineControlState>((ref) {
      final timing = ref.watch(engineSettleTimingProvider);
      return EngineController(
        control: ref.watch(engineControlProvider),
        ollama: ref.watch(ollamaServiceControlProvider),
        processes: ref.watch(engineProcessesProvider),
        probe: ref.watch(engineProbeProvider),
        settleTimeout: timing.timeout,
        settlePoll: timing.poll,
        l10n: () => ref.read(appL10nProvider),
        textPaused: () => ref.read(gpuLeaseProvider).textPaused,
        // Read the engines again at once: without the inventory, «Modelli
        // di Ollama» and Ollama's menu would wait up to 10 s for their own
        // round after «Avvia Ollama». Only what someone reads: one nobody
        // reads has nothing to read again, and in a debug build
        // `invalidate` would build it first (Riverpod checks its
        // dependencies by reading it).
        onEnginesChanged: () {
          for (final read in <ProviderBase<Object?>>[
            enginesLiveProvider,
            backendLiveStatusProvider,
            qwenLoadedModelProvider,
            ds4LoadedModelProvider,
            ollamaInventoryProvider,
          ]) {
            if (ref.exists(read)) ref.invalidate(read);
          }
        },
      );
    });
