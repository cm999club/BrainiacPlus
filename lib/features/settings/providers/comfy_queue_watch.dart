import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/comfyui_client.dart';
import '../../../core/services/gpu_lease.dart';
import '../../../core/services/gpu_lease_provider.dart';
import '../models/extended_settings.dart';
import 'extended_settings_provider.dart';
import 'generation_handover.dart';
import 'image_engine_providers.dart' show comfyClientProvider;

/// ComfyUI's queue as the card's owner needs it: is there work, whoever
/// sent it.
class ComfyQueue {
  ComfyQueue({
    required ComfyUiClient? Function() client,
    this.poll = const Duration(seconds: 1),
    this.silentLooks = 10,
  }) : _client = client;

  /// Null while ComfyUI is not the image engine: nothing is asked.
  final ComfyUiClient? Function() _client;
  final Duration poll;

  /// How many looks in a row may go unanswered after a job was seen: a
  /// ComfyUI loading a model stalls for a moment, one that is gone does not
  /// come back.
  final int silentLooks;

  /// The jobs running and waiting; null when nobody answers.
  Future<int?> jobs() async {
    try {
      final q = await _client()?.queue();
      return q == null ? null : q.running + q.pending;
    } catch (_) {
      return null;
    }
  }

  /// Completes when no job is left, once ComfyUI let go of their models; at
  /// once when none was there. Gives up when [handOn] is true.
  Future<void> drained({required bool Function() handOn}) async {
    var saw = false;
    var silent = 0;
    while (!handOn()) {
      final n = await jobs();
      if (n == null) {
        if (!saw || ++silent >= silentLooks) return;
      } else if (n == 0) {
        if (saw) await _letGo();
        return;
      } else {
        saw = true;
        silent = 0;
      }
      await Future<void>.delayed(poll);
    }
  }

  /// Asks ComfyUI to unload, and waits until it did: it answers before.
  Future<void> _letGo() async {
    final client = _client();
    if (client == null) return;
    try {
      if (!await client.free()) return;
      for (var i = 0; i < silentLooks; i++) {
        final held = (await client.systemStats())?.torchHeldBytes;
        if (held == null || held < 256 * 1024 * 1024) return;
        await Future<void>.delayed(poll);
      }
    } catch (_) {
      // The text model loads beside what is left.
    }
  }
}

/// Watches for jobs the app did not send, from ComfyUI's own page: a video
/// started there while the text model filled the card froze the whole PC
/// (2026-12-21). When one runs, the text model leaves the card as for a
/// generation of the app, and comes back when the queue is empty.
///
/// Two looks in a row must see a job: one that is over in a second is not
/// worth unloading a model.
class ComfyQueueWatcher {
  ComfyQueueWatcher({
    required this.queue,
    required this.lease,
    required this.handover,
    this.linger = const Duration(seconds: 20),
  });

  final ComfyQueue queue;
  final GpuLease lease;
  final GenerationHandover handover;

  /// How long the card is kept after the last job when nobody waits for the
  /// text model: the person at ComfyUI's page often sends another.
  final Duration linger;

  bool _seen = false;
  bool _looking = false;
  bool _closed = false;
  Timer? _timer;

  void start() {
    _timer ??= Timer.periodic(queue.poll, (_) => unawaited(look()));
  }

  void close() {
    _closed = true;
    _timer?.cancel();
  }

  /// One look. While a generation has the card there is nothing to do: its
  /// own end waits for the queue ([HandoverDoors.drained]).
  Future<void> look() async {
    if (_looking || _closed) return;
    _looking = true;
    try {
      if (lease.busy) {
        _seen = false;
        return;
      }
      final working = (await queue.jobs() ?? 0) > 0;
      if (!working || !_seen || lease.busy || _closed) {
        _seen = working;
        return;
      }
      _seen = false;
      var begun = false;
      await handover.run<void>(
        alreadyRunning: true,
        cancelled: _gone(() => begun),
        body: () {
          begun = true;
          return _untilQuiet();
        },
      );
    } on HandoverRefused {
      // An engine the app cannot stop: nothing more to do from here.
      await Future<void>.delayed(linger);
    } finally {
      _looking = false;
    }
  }

  /// Completes when the jobs ended while the text model was still finishing
  /// its reply: nothing needs the card any more, so it stays. A ComfyUI that
  /// died of the full card counts too (2026-12-22). Stops looking once
  /// [begun].
  Future<void> _gone(bool Function() begun) async {
    var silent = 0;
    while (!begun() && !_closed) {
      final n = await queue.jobs();
      if (n == 0 || (n == null && ++silent >= queue.silentLooks)) return;
      if (n != null) silent = 0;
      await Future<void>.delayed(queue.poll);
    }
  }

  Future<void> _untilQuiet() async {
    // Nothing left the card: nothing to give back, nobody to hold up.
    if (!lease.textPaused) return;
    final quiet = Stopwatch()..start();
    var silent = 0;
    while (!_closed && lease.waiting == 0) {
      final n = await queue.jobs();
      if (n != null && n > 0) {
        quiet.reset();
        silent = 0;
      } else if (n == null && ++silent < queue.silentLooks) {
        quiet.reset();
      } else if (lease.textWaiting > 0 || quiet.elapsed >= linger) {
        break;
      }
      await Future<void>.delayed(queue.poll);
    }
    // Room for the text model; with none to put back, ComfyUI keeps its own
    // models ready for the next job.
    if (lease.waiting == 0 && (handover.holdsText || lease.textWaiting > 0)) {
      await queue._letGo();
    }
  }
}

final comfyQueueProvider = Provider<ComfyQueue>((ref) {
  final client = ref.watch(comfyClientProvider);
  return ComfyQueue(
    client: () {
      final s = ref.read(extendedSettingsProvider);
      return s.imageBackend == ExtendedAppSettings.imageBackendComfyui
          ? client(s.imageEndpoint)
          : null;
    },
  );
});

/// Keeps the watch on while ComfyUI is the image engine, and gives back the
/// text model an earlier run of the app left paused. Watched by the
/// dashboard.
final comfyQueueWatchProvider = Provider<void>((ref) {
  final handover = ref.watch(generationHandoverProvider.notifier);
  unawaited(handover.resumeLeftover());
  final comfy = ref.watch(
    extendedSettingsProvider.select(
      (s) => s.imageBackend == ExtendedAppSettings.imageBackendComfyui,
    ),
  );
  if (!comfy) return;
  final watcher = ComfyQueueWatcher(
    queue: ref.watch(comfyQueueProvider),
    lease: ref.watch(gpuLeaseProvider),
    handover: handover,
  )..start();
  ref.onDispose(watcher.close);
});
