import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/model_catalog/figures.dart' show gib;
import '../../../core/model_catalog/machine_profile.dart' show GpuMaker;
import '../../../core/services/engine_live.dart';
import '../../../core/services/gpu_lease.dart';
import '../../../core/services/gpu_lease_provider.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/qwen_model.dart';
import '../widgets/ai/model_params/model_params_text.dart' show engineShortName;
import 'comfy_queue_watch.dart';
import 'engine_controller.dart';
import 'engines_live_provider.dart';
import 'extended_settings_provider.dart';
import 'machine_providers.dart';
import 'ollama_inventory_provider.dart';

/// The text model a generation took off the card, and must put back.
class PausedText {
  const PausedText({this.server, this.qwen, this.ollama = const []});

  /// DS4 or Qwen, stopped.
  final LocalAiBackend? server;

  /// The GGUF Qwen had loaded: the one that comes back, whatever the menu
  /// says meanwhile. Null when Qwen did not say.
  final QwenModel? qwen;

  /// The models taken out of Ollama.
  final List<String> ollama;

  bool get isEmpty => server == null && ollama.isEmpty;

  Map<String, Object?> toJson() => {
    'server': server?.name,
    'qwen': qwen?.name,
    'ollama': ollama,
  };

  /// Null for anything that is not a marker this app wrote.
  static PausedText? fromJson(Object? json) {
    if (json is! Map) return null;
    final server = json['server'];
    final qwen = json['qwen'];
    final ollama = json['ollama'];
    final paused = PausedText(
      server: switch (server) {
        'ds4' => LocalAiBackend.ds4,
        'llamacpp' => LocalAiBackend.llamacpp,
        _ => null,
      },
      qwen: QwenModel.values.where((m) => m.name == qwen).firstOrNull,
      ollama: [
        if (ollama is List)
          for (final m in ollama)
            if (m is String && m.isNotEmpty) m,
      ],
    );
    return paused.isEmpty ? null : paused;
  }
}

/// What a generation waits for before it starts.
enum HandoverStep {
  /// Another generation has the card.
  waitingTurn,

  /// The text model finishes its reply, then pauses.
  makingRoom,
}

/// Why the generation did not start: the text model would not leave the
/// card, and both do not fit. Starting anyway is what froze the PC.
class HandoverRefused implements Exception {
  const HandoverRefused(this.message);
  final String message;

  @override
  String toString() => message;
}

enum HandoverPhase { idle, pausing, paused, resuming }

class HandoverState {
  const HandoverState({
    this.phase = HandoverPhase.idle,
    this.problem,
    this.workbench = false,
  });

  final HandoverPhase phase;

  /// The card is with a program the person keeps open (Lophius), not with a
  /// generation: it ends when they close it, not by itself.
  final bool workbench;

  /// The text model did not come back: its engine and why. Kept until the
  /// next generation.
  final String? problem;
}

/// The doors of [GenerationHandover]: the engines, the card and the marker.
class HandoverDoors {
  const HandoverDoors({
    required this.live,
    required this.heldQwen,
    required this.canControl,
    required this.stop,
    required this.start,
    required this.unload,
    required this.load,
    required this.vram,
    required this.readMarker,
    required this.writeMarker,
    this.drained,
  });

  final Future<EngineLive> Function() live;
  final Future<QwenModel?> Function() heldQwen;
  final bool Function(LocalAiBackend engine) canControl;
  final Future<EngineOutcome> Function(LocalAiBackend engine) stop;
  final Future<EngineOutcome> Function(LocalAiBackend engine, QwenModel? model)
  start;
  final Future<bool> Function(String model) unload;
  final Future<bool> Function(String model) load;

  /// The card's memory now; null where this system does not say (macOS, an
  /// AMD card on Windows).
  final Future<({int used, int total})?> Function() vram;
  final Future<PausedText?> Function() readMarker;

  /// Null clears it.
  final Future<void> Function(PausedText? paused) writeMarker;

  /// Completes when the image engine has no job left, whoever sent it, and
  /// let go of what those jobs loaded. It gives up when [handOn] says
  /// another generation of the app wants the card.
  final Future<void> Function(bool Function() handOn)? drained;
}

/// Gives the card to one generation at a time, and the text model back
/// afterwards (spec 2026-12-21-generation-priority).
///
/// For each generation, in the order they asked:
///
/// 1. its turn on the [GpuLease];
/// 2. if the text model and the generation do not fit together, the text
///    calls are held, the reply under way ends, and the text model leaves
///    the card: DS4 and Qwen are stopped by their scripts (Linux), Ollama's
///    models are unloaded through its API (every system);
/// 3. the generation runs;
/// 4. however it ended, what was paused comes back, the same GGUF, and the
///    calls that waited go on. The caller gets its result at once: the
///    model comes back behind it. With another generation in line the pause
///    passes on to it.
///
/// What was paused is also written down: an app that closes midway puts it
/// back at its next start ([resumeLeftover]).
class GenerationHandover extends StateNotifier<HandoverState> {
  GenerationHandover({
    required GpuLease lease,
    required HandoverDoors doors,
    AppLocalizations Function()? l10n,
    Duration settleTimeout = const Duration(seconds: 10),
    Duration settlePoll = const Duration(milliseconds: 500),
  }) : _lease = lease,
       _doors = doors,
       _l10n = l10n,
       _settleTimeout = settleTimeout,
       _settlePoll = settlePoll,
       super(const HandoverState());

  final GpuLease _lease;
  final HandoverDoors _doors;
  final AppLocalizations Function()? _l10n;
  final Duration _settleTimeout;
  final Duration _settlePoll;

  /// What is off the card now.
  PausedText? _paused;

  /// The card's free memory right after the pause: what must be free again
  /// before the text model loads.
  int? _freeAfterPause;

  /// Left free beside the two, for the desktop and the peaks.
  static const marginBytes = 1 * gib;

  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  /// A text model is off the card, and will come back.
  bool get holdsText => _paused != null;

  /// The turn is Lophius's: open for as long as the person looks at it.
  bool _workbench = false;

  /// Completes when the last generation gave everything back.
  Future<void> settled = Future.value();

  /// Runs [body] with the card. Null when [cancelled] came before it began.
  /// Throws [HandoverRefused] when the text model cannot leave the card.
  ///
  /// [needBytes] is what the generation takes at its peak; null (a job from
  /// ComfyUI's own page) counts as «does not fit beside».
  ///
  /// [alreadyRunning]: the generation did not wait to be let in. The reply
  /// under way still ends, unless the card fills up first: then the text
  /// model stops at once, because a full card froze the whole PC.
  ///
  /// [workbench]: a program the person opens and closes, for minutes or for
  /// hours. A generation that asks meanwhile is refused with the reason: in
  /// line, it would wait for nobody knows how long.
  Future<T?> run<T>({
    required Future<T> Function() body,
    int? needBytes,
    Future<void>? cancelled,
    void Function(HandoverStep step)? onStep,
    bool alreadyRunning = false,
    bool workbench = false,
  }) async {
    if (_workbench) throw HandoverRefused(_t.handoverWorkbenchOpen);
    if (_lease.busy) onStep?.call(HandoverStep.waitingTurn);
    final turn = await _lease.takeTurn(cancelled: cancelled);
    if (turn == null) return null;
    _workbench = workbench;
    try {
      onStep?.call(HandoverStep.makingRoom);
      final room = await _makeRoom(
        turn,
        needBytes,
        cancelled,
        alreadyRunning: alreadyRunning,
      );
      if (!room) return null;
      return await body();
    } finally {
      _workbench = false;
      settled = _giveBack(turn);
    }
  }

  /// Puts back what a closed app left paused, once the image engine has no
  /// job left. Nothing when nothing was.
  Future<void> resumeLeftover() async {
    final left = await _doors.readMarker();
    if (left == null || _paused != null) return;
    final turn = await _lease.takeTurn();
    if (turn == null) return;
    // A generation that ran meanwhile has put its own back.
    if (await _doors.readMarker() == null) {
      turn.end();
      return;
    }
    _paused = left;
    turn.pauseText();
    _set(HandoverPhase.paused);
    settled = _giveBack(turn);
    await settled;
  }

  Future<bool> _makeRoom(
    GpuTurn turn,
    int? need,
    Future<void>? cancelled, {
    required bool alreadyRunning,
  }) async {
    // Passed on by the generation before.
    if (_lease.textPaused && _paused != null) return true;
    final before = await _doors.live();
    if (_holds(before) && await _fitsBeside(need)) return true;

    _set(HandoverPhase.pausing);
    // First the door, then the reply under way: no new one slips in.
    turn.pauseText();
    final full = Completer<void>();
    final watch = alreadyRunning
        ? Timer.periodic(_settlePoll, (_) async {
            final free = await _free();
            if (free != null && free < marginBytes && !full.isCompleted) {
              full.complete();
            }
          })
        : null;
    final idle = await turn.textIdle(
      cancelled: Future.any([?cancelled, full.future]),
    );
    watch?.cancel();
    if (!idle && !full.isCompleted) return false;
    final live = await _doors.live();
    final servers = [
      for (final e in const [LocalAiBackend.ds4, LocalAiBackend.llamacpp])
        if (live.isUp(e)) e,
    ];
    final ours = servers.where(_doors.canControl).firstOrNull;
    final ollama = [
      for (final m in live.ollamaLoaded)
        if (m.vramBytes > 0) m.name,
    ];
    final paused = PausedText(
      server: ours,
      qwen: ours == LocalAiBackend.llamacpp ? await _doors.heldQwen() : null,
      ollama: ollama,
    );
    if (!paused.isEmpty) {
      // Written before anything stops: a crash midway is put back too.
      _paused = paused;
      await _doors.writeMarker(paused);
      if (ours != null) {
        final stopped = await _doors.stop(ours);
        if (!stopped.ok) {
          throw HandoverRefused(
            _t.handoverCannotPause(engineShortName(ours, _t), stopped.message),
          );
        }
      }
      for (final model in ollama) {
        if (!await _doors.unload(model)) {
          throw HandoverRefused(_t.handoverCannotPause('Ollama', model));
        }
      }
      if (need != null) {
        await _settle(
          () async => await _free() == null || await _roomFor(need),
        );
      }
    }
    // An engine the app cannot stop: only beside it, if it fits.
    final foreign = [
      for (final e in [...servers, LocalAiBackend.custom])
        if (e != ours && live.isUp(e)) e,
    ].firstOrNull;
    if (foreign != null && need != null && !await _roomFor(need)) {
      final known = await _free() != null;
      if (known || foreign != LocalAiBackend.custom) {
        throw HandoverRefused(_t.handoverNotOurs(engineShortName(foreign, _t)));
      }
    }
    // Beside a running job the free memory says nothing of the pause.
    _freeAfterPause = alreadyRunning ? null : await _free();
    _set(HandoverPhase.paused);
    return true;
  }

  /// A text engine has a model on the card, as far as the app sees.
  static bool _holds(EngineLive live) =>
      live.isUp(LocalAiBackend.ds4) ||
      live.isUp(LocalAiBackend.llamacpp) ||
      live.isUp(LocalAiBackend.custom) ||
      live.ollamaLoaded.any((m) => m.vramBytes > 0);

  Future<bool> _fitsBeside(int? need) async =>
      need != null && await _roomFor(need);

  /// The card has [need] and the margin free. False when either is unknown.
  Future<bool> _roomFor(int? need) async {
    final free = await _free();
    return free != null && need != null && free >= need + marginBytes;
  }

  Future<int?> _free() async {
    try {
      final v = await _doors.vram();
      return v == null ? null : v.total - v.used;
    } catch (_) {
      return null;
    }
  }

  Future<void> _giveBack(GpuTurn turn) async {
    String? problem;
    try {
      final paused = _paused;
      // A job of ComfyUI's own page may have queued behind this one.
      if (paused != null) await _doors.drained?.call(() => _lease.waiting > 0);
      if (paused != null && _lease.waiting > 0) {
        // Straight to the next generation: the finally below hands it on.
        return;
      }
      if (paused != null) {
        _set(HandoverPhase.resuming);
        // ComfyUI answers /free before it has let go.
        final want = _freeAfterPause;
        if (want != null) {
          await _settle(() async {
            final free = await _free();
            return free == null || free >= want - marginBytes;
          });
        }
        problem = await _restore(paused);
        _paused = null;
        await _doors.writeMarker(null);
      }
      _freeAfterPause = null;
    } catch (e) {
      problem = '$e';
      _paused = null;
    } finally {
      turn.end(keepPause: _paused != null);
      // The generation that took the turn says its own phase.
      if (!_lease.busy && mounted) state = HandoverState(problem: problem);
    }
  }

  /// Turns [paused] back on; why not, or null.
  Future<String?> _restore(PausedText paused) async {
    String? problem;
    final server = paused.server;
    if (server != null && !(await _doors.live()).isUp(server)) {
      var back = await _doors.start(server, paused.qwen);
      if (!back.ok) {
        // Once more: the memory may have been a moment late.
        await Future<void>.delayed(_settlePoll);
        back = await _doors.start(server, paused.qwen);
      }
      if (!back.ok) {
        problem = _t.handoverNotResumed(
          engineShortName(server, _t),
          back.message,
        );
      }
    }
    for (final model in paused.ollama) {
      if (!await _doors.load(model)) {
        problem ??= _t.handoverNotResumed('Ollama', model);
      }
    }
    return problem;
  }

  /// Asks [done] every poll, for at most the timeout.
  Future<void> _settle(Future<bool> Function() done) async {
    final polls = _settlePoll > Duration.zero
        ? _settleTimeout.inMicroseconds ~/ _settlePoll.inMicroseconds
        : 0;
    for (var i = 0; ; i++) {
      if (await done() || i >= polls) return;
      await Future<void>.delayed(_settlePoll);
    }
  }

  void _set(HandoverPhase phase) {
    if (mounted) state = HandoverState(phase: phase, workbench: _workbench);
  }
}

/// SharedPreferences key of what a generation took off the card.
const kPausedTextPrefsKey = 'gpu_paused_text_v1';

/// How long the card is waited for, and how often it is asked. Tests make
/// it short.
final handoverTimingProvider = Provider<({Duration timeout, Duration poll})>(
  (ref) => (
    timeout: const Duration(seconds: 10),
    poll: const Duration(milliseconds: 500),
  ),
);

/// The app's one handover. Not autoDispose: the text model must come back
/// whatever page closed.
final generationHandoverProvider =
    StateNotifierProvider<GenerationHandover, HandoverState>((ref) {
      final timing = ref.watch(handoverTimingProvider);
      return GenerationHandover(
        lease: ref.watch(gpuLeaseProvider),
        l10n: () => ref.read(appL10nProvider),
        settleTimeout: timing.timeout,
        settlePoll: timing.poll,
        doors: HandoverDoors(
          live: () {
            final s = ref.read(extendedSettingsProvider);
            final custom =
                LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.custom
                ? s.ollamaEndpoint
                : null;
            // An address off this machine does not use this card.
            return ref
                .read(engineProbeProvider)
                .read(
                  customUrl: custom != null && GpuLease.isLocal(custom)
                      ? custom
                      : null,
                );
          },
          heldQwen: () async => QwenModel.fromModelPath(
            (await ref.read(engineProbeProvider).readQwenProps())?.modelPath,
          ),
          canControl: (e) =>
              ref.read(engineControllerProvider.notifier).canControl(e),
          stop: (e) => ref.read(engineControllerProvider.notifier).stop(e),
          start: (e, model) => ref
              .read(engineControllerProvider.notifier)
              .start(e, qwenModel: model, resuming: true),
          unload: (m) => ref.read(ollamaAdminProvider).unload(m),
          load: (m) => ref.read(ollamaAdminProvider).load(m),
          drained: (handOn) =>
              ref.read(comfyQueueProvider).drained(handOn: handOn),
          vram: () async {
            final profile = await ref.read(machineProfileProvider.future);
            return ref
                .read(machineProbeProvider)
                .gpuVram(profile.gpu?.maker ?? GpuMaker.none);
          },
          readMarker: () async {
            try {
              final prefs = await SharedPreferences.getInstance();
              final raw = prefs.getString(kPausedTextPrefsKey);
              return raw == null ? null : PausedText.fromJson(jsonDecode(raw));
            } catch (_) {
              return null;
            }
          },
          writeMarker: (paused) async {
            try {
              final prefs = await SharedPreferences.getInstance();
              if (paused == null) {
                await prefs.remove(kPausedTextPrefsKey);
              } else {
                await prefs.setString(
                  kPausedTextPrefsKey,
                  jsonEncode(paused.toJson()),
                );
              }
            } catch (_) {
              // Without the marker the pause still ends in this session.
            }
          },
        ),
      );
    });
