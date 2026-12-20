import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/image_engine/comfy_state.dart';
import '../../../core/image_engine/io/comfy_container.dart';
import '../../../core/services/comfyui_client.dart';
import '../../dashboard/controllers/machine_probes_provider.dart';
import 'extended_settings_provider.dart';
import 'image_engine_providers.dart';
import 'image_models_providers.dart';
import 'machine_providers.dart';

/// How an action on ComfyUI ended, in the words the card shows.
class ImageEngineOutcome {
  const ImageEngineOutcome({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// What the controller is doing to ComfyUI, since when, and how its last
/// action ended.
class ImageEngineState {
  const ImageEngineState({this.activity, this.since, this.last});

  /// The action running now; null when none runs.
  final ComfyActivity? activity;

  /// When [activity] began: the card counts a start's minutes from it. Null
  /// with no activity.
  final DateTime? since;

  /// How the last action ended; null before the first.
  final ImageEngineOutcome? last;
}

/// The one path for every start, stop, restart, «Libera la VRAM» and
/// ComfyUI-GGUF repair (spec 2026-11-23-image-engine-deck, §8.2): the big
/// card, the GPU notes and the GGUF note all come here.
///
/// It wraps the stateless door ([ComfyContainerControl]) and ComfyUI's port,
/// and adds:
///
/// - one action at a time: while one runs every other is refused before any
///   door, so a second `docker stop` never reaches Docker;
/// - waits that check, never `docker restart`: a start waits until
///   `/system_stats` answers (at most `startTimeout`; a container that
///   exits meanwhile ends it with its code), a stop until the container no
///   longer runs and the port is silent (at most `stopTimeout`), and a
///   restart is a stop, its wait, then a start;
/// - Ferma and Riavvia refused while a «Prova» runs.
class ImageEngineController extends StateNotifier<ImageEngineState> {
  ImageEngineController({
    required ComfyContainerControl docker,
    required Future<bool> Function() answers,
    required Future<bool> Function() freeVram,
    required bool Function() trialRunning,
    void Function()? onChanged,
    Duration startTimeout = const Duration(minutes: 10),
    Duration stopTimeout = const Duration(seconds: 60),
    Duration poll = const Duration(seconds: 2),
    AppLocalizations Function()? l10n,
  }) : _docker = docker,
       _l10n = l10n,
       _answers = answers,
       _freeVram = freeVram,
       _trialRunning = trialRunning,
       _onChanged = onChanged,
       _startTimeout = startTimeout,
       _stopTimeout = stopTimeout,
       _poll = poll,
       super(const ImageEngineState());

  final ComfyContainerControl _docker;
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;
  final Future<bool> Function() _answers;
  final Future<bool> Function() _freeVram;
  final bool Function() _trialRunning;
  final void Function()? _onChanged;
  final Duration _startTimeout;
  final Duration _stopTimeout;
  final Duration _poll;

  ImageEngineOutcome get _on => ImageEngineOutcome(ok: true, message: _t.iecOn);
  ImageEngineOutcome get _restarted =>
      ImageEngineOutcome(ok: true, message: _t.iecRestarted);
  ImageEngineOutcome get _stopped =>
      ImageEngineOutcome(ok: true, message: _t.iecStopped);
  ImageEngineOutcome get _startCap =>
      ImageEngineOutcome(ok: false, message: _t.iecStartCap);
  ImageEngineOutcome get _stopCap =>
      ImageEngineOutcome(ok: false, message: _t.iecStopCap);
  ImageEngineOutcome get _restartCap =>
      ImageEngineOutcome(ok: false, message: _t.iecRestartCap);
  ImageEngineOutcome get _trial =>
      ImageEngineOutcome(ok: false, message: _t.iecTrial);
  ImageEngineOutcome get _freed =>
      ImageEngineOutcome(ok: true, message: _t.iecFreed);
  ImageEngineOutcome get _notFreed =>
      ImageEngineOutcome(ok: false, message: _t.iecNotFreed);
  ImageEngineOutcome get _repaired =>
      ImageEngineOutcome(ok: true, message: _t.iecRepaired);

  /// Only when the app shuts down: the provider is not autoDispose.
  ImageEngineOutcome get _gone =>
      ImageEngineOutcome(ok: false, message: _t.iecGone);

  /// `docker start`, then a wait until ComfyUI answers.
  Future<ImageEngineOutcome> start() => _act(
    ComfyActivity.starting,
    () async => (outcome: await _startAndWait(onUp: _on), door: true),
  );

  /// `docker stop --time 30`, then a wait until the container no longer
  /// runs and the port is silent. Refused while a trial runs.
  Future<ImageEngineOutcome> stop() => _act(ComfyActivity.stopping, () async {
    if (_trialRunning()) return (outcome: _trial, door: false);
    final said = await _docker.stop();
    if (!said.ok) {
      return (outcome: _refused(said, _t.iecDockerNoStop), door: true);
    }
    return (outcome: await _awaitDown(onCap: _stopCap), door: true);
  });

  /// A stop, its wait, then a start: never `docker restart`, so each wait
  /// is checked, and no start comes while the old ComfyUI holds the port.
  /// Refused while a trial runs.
  Future<ImageEngineOutcome> restart() =>
      _act(ComfyActivity.restarting, () async {
        if (_trialRunning()) return (outcome: _trial, door: false);
        final said = await _docker.stop();
        if (!said.ok) {
          return (outcome: _refused(said, _t.iecDockerNoStop), door: true);
        }
        final down = await _awaitDown(onCap: _restartCap);
        if (!down.ok) return (outcome: down, door: true);
        return (outcome: await _startAndWait(onUp: _restarted), door: true);
      });

  /// `POST /free`: ComfyUI unloads its models between two jobs.
  Future<ImageEngineOutcome> freeVram() => _act(
    ComfyActivity.freeing,
    () async => (outcome: await _freeVram() ? _freed : _notFreed, door: true),
  );

  /// ComfyUI-GGUF's requirements into the container's venv (spec §8.5): the
  /// door's one fixed pip. They load at the next start.
  Future<ImageEngineOutcome> repairGguf() =>
      _act(ComfyActivity.repairing, () async {
        final said = await _docker.repairGguf();
        return (
          outcome: said.ok
              ? _repaired
              : _refused((
                  ok: false,
                  message: _lastLines(said.message),
                ), _t.iecDockerNoRepair),
          door: true,
        );
      });

  /// Runs [body] as ComfyUI's one action: refused while another runs, the
  /// activity and its start time set before the first await (two calls in
  /// one frame cannot both pass), its outcome kept as the last. ComfyUI is
  /// read again once a door was reached.
  Future<ImageEngineOutcome> _act(
    ComfyActivity activity,
    Future<({ImageEngineOutcome outcome, bool door})> Function() body,
  ) async {
    if (!mounted) return _gone;
    final busy = state.activity;
    if (busy != null) {
      // Returned, not kept: the running action's outcome lands in `last`.
      return ImageEngineOutcome(ok: false, message: _t.iecBusy(busy.label));
    }
    state = ImageEngineState(
      activity: activity,
      since: DateTime.now(),
      last: state.last,
    );
    ImageEngineOutcome outcome;
    var door = true;
    try {
      final r = await body();
      outcome = r.outcome;
      door = r.door;
    } catch (e) {
      outcome = ImageEngineOutcome(ok: false, message: 'ComfyUI: $e');
    }
    if (mounted) {
      state = ImageEngineState(last: outcome);
      if (door) _onChanged?.call();
    }
    return outcome;
  }

  /// `docker start`, then [onUp] once ComfyUI answers. Docker is asked only
  /// while the port is silent: a container that no longer runs ends the
  /// wait with its exit code (spec §8.2). So does one its restart policy
  /// restarts (`restart: unless-stopped` on this machine): moby says it
  /// runs while it restarts, with the code it exited with, and its
  /// restarts grow from one look to the next.
  Future<ImageEngineOutcome> _startAndWait({
    required ImageEngineOutcome onUp,
  }) async {
    final said = await _docker.start();
    if (!said.ok) return _refused(said, _t.iecDockerNoStart);
    int? restarts;
    return _settle(_startTimeout, onCap: _startCap, () async {
      if (await _answers()) return onUp;
      final info = (await _docker.inspect()).info;
      if (info == null) return null;
      if (!info.running || info.restarting) return _exited(info.exitCode);
      final count = info.restartCount;
      if (count != null) {
        // Restarted between two looks: the code it exited with is gone.
        final before = restarts;
        if (before != null && count > before) return _exited(null);
        restarts = count;
      }
      return null;
    });
  }

  /// After a `docker stop`: [_stopped] once the container no longer runs
  /// and the port is silent, [onCap] if not within the stop's wait.
  Future<ImageEngineOutcome> _awaitDown({required ImageEngineOutcome onCap}) =>
      _settle(_stopTimeout, onCap: onCap, () async {
        if ((await _docker.inspect()).info?.running ?? false) return null;
        return await _answers() ? null : _stopped;
      });

  /// Asks [poll] now and then every [_poll] until it gives an outcome, for
  /// at most [timeout]: by the clock, and by the number of asks, so a
  /// test's fake clock ends it too. [onCap] when the time is up; once the
  /// controller is gone, nothing more is asked.
  Future<ImageEngineOutcome> _settle(
    Duration timeout,
    Future<ImageEngineOutcome?> Function() poll, {
    required ImageEngineOutcome onCap,
  }) async {
    final watch = Stopwatch()..start();
    final maxPolls = _poll > Duration.zero
        ? (timeout.inMicroseconds / _poll.inMicroseconds).ceil()
        : 0;
    for (var polls = 0; ; polls++) {
      if (!mounted) return _gone;
      final outcome = await poll();
      if (outcome != null) return outcome;
      if (polls >= maxPolls || watch.elapsed >= timeout) return onCap;
      await Future<void>.delayed(_poll);
    }
  }

  ImageEngineOutcome _exited(int? code) => ImageEngineOutcome(
    ok: false,
    message: code == null ? _t.iecExited : _t.iecExitedCode('$code'),
  );

  /// The last [_pipLines] lines of what pip printed (it can print hundreds),
  /// each cut to [_pipWidth] characters.
  static String _lastLines(String text) {
    final lines = text
        .split('\n')
        .map((l) => l.trimRight())
        .where((l) => l.isNotEmpty)
        .toList();
    final tail = lines.length > _pipLines
        ? lines.sublist(lines.length - _pipLines)
        : lines;
    return [
      for (final l in tail)
        l.length > _pipWidth ? '${l.substring(0, _pipWidth - 1)}…' : l,
    ].join('\n');
  }

  static const _pipLines = 6;
  static const _pipWidth = 160;

  /// What the door said when it refused or failed: its own words (why the
  /// container is not ours, Docker's error, pip's), or [fallback] when it
  /// said nothing.
  static ImageEngineOutcome _refused(
    ({bool ok, String message}) said,
    String fallback,
  ) {
    final words = said.message.trim();
    return ImageEngineOutcome(
      ok: false,
      message: words.isEmpty ? fallback : words,
    );
  }
}

/// How long a start and a stop wait for ComfyUI, and how often they look.
/// Tests make them short.
final imageEngineTimingProvider =
    Provider<({Duration start, Duration stop, Duration poll})>(
      (ref) => (
        start: const Duration(minutes: 10),
        stop: const Duration(seconds: 60),
        poll: const Duration(seconds: 2),
      ),
    );

/// The app's one image engine controller. Not autoDispose: a start goes on
/// when the Motore page closes, and its lock must still refuse a stop from
/// a GPU note meanwhile.
///
/// The address and the trial are read at each call, never watched: a new
/// address must not rebuild the controller and drop the lock of an action
/// that runs.
final imageEngineControllerProvider =
    StateNotifierProvider<ImageEngineController, ImageEngineState>((ref) {
      final timing = ref.watch(imageEngineTimingProvider);
      final client = ref.watch(comfyClientProvider);
      ComfyUiClient comfy() =>
          client(ref.read(extendedSettingsProvider).imageEndpoint);
      return ImageEngineController(
        l10n: () => ref.read(appL10nProvider),
        docker: ref.watch(comfyContainerControlProvider),
        answers: () => comfy().isUp(),
        freeVram: () => comfy().free(),
        trialRunning: () => ref.read(imageTrialRunningProvider)(),
        startTimeout: timing.start,
        stopTimeout: timing.stop,
        poll: timing.poll,
        // Read ComfyUI, its loaders and the GPU again at once. Only what
        // someone reads: one nobody reads has nothing to read again, and in
        // a debug build `invalidate` would build it first. The GPU of this
        // moment is computed from two polled readings: they are read again
        // too, or it would compute the same GPU. The loaders read through
        // ComfyUI's stats (as «Controlla di nuovo» does, both go): a stats
        // still saying «no answer» would hide the loaders of a ComfyUI just
        // started. Both are families, invalidated whole: that reaches only
        // the addresses someone reads, and builds none.
        onChanged: () {
          for (final read in <ProviderBase<Object?>>[
            comfyLiveProvider,
            gpuNowProvider,
            gpuVramNowProvider,
            gpuProcessesProvider,
          ]) {
            if (ref.exists(read)) ref.invalidate(read);
          }
          ref.invalidate(comfyStatsProvider);
          ref.invalidate(comfyLoadersProvider);
        },
      );
    });
