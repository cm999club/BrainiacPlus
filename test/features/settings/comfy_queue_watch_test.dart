import 'dart:convert';

import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/gpu_lease.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/providers/comfy_queue_watch.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:flutter_test/flutter_test.dart';

/// A PC with Qwen up and ComfyUI's page beside the app.
class _Pc {
  int? jobs = 0;
  final calls = <String>[];
  bool qwen = true;

  ComfyUiClient client() => ComfyUiClient(
    'http://127.0.0.1:8188',
    get: (url, _) async {
      if (jobs == null) throw StateError('down');
      return ComfyHttpReply(
        200,
        jsonEncode({
          'queue_running': [if (jobs! > 0) <Object?>[]],
          'queue_pending': [for (var i = 1; i < jobs!; i++) <Object?>[]],
        }),
      );
    },
    post: (url, body, _) async {
      calls.add(url.path);
      return const ComfyHttpReply(200, '');
    },
  );
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; !ok(); i++) {
    if (i > 2000) fail('never');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  late _Pc pc;
  late GpuLease lease;
  late GenerationHandover handover;
  late ComfyQueue queue;
  late ComfyQueueWatcher watcher;
  setUp(() {
    pc = _Pc();
    lease = GpuLease();
    queue = ComfyQueue(
      client: pc.client,
      poll: const Duration(milliseconds: 1),
      silentLooks: 3,
    );
    handover = GenerationHandover(
      lease: lease,
      settleTimeout: Duration.zero,
      doors: HandoverDoors(
        live: () async => EngineLive(up: {LocalAiBackend.llamacpp: pc.qwen}),
        heldQwen: () async => null,
        canControl: (_) => true,
        stop: (_) async {
          pc.calls.add('stop');
          pc.qwen = false;
          return const EngineOutcome(ok: true, message: '');
        },
        start: (_, _) async {
          pc.calls.add('start');
          pc.qwen = true;
          return const EngineOutcome(ok: true, message: '');
        },
        unload: (_) async => true,
        load: (_) async => true,
        vram: () async => null,
        readMarker: () async => null,
        writeMarker: (_) async {},
        drained: (handOn) => queue.drained(handOn: handOn),
      ),
    );
    watcher = ComfyQueueWatcher(
      queue: queue,
      lease: lease,
      handover: handover,
      linger: const Duration(milliseconds: 20),
    );
    addTearDown(() {
      watcher.close();
      handover.dispose();
    });
  });

  test('a job of the page takes the text model off the card, and the empty '
      'queue puts it back', () async {
    pc.jobs = 1;
    watcher.start();
    await _until(() => pc.calls.contains('stop'));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(pc.calls, ['stop'], reason: 'the job still runs');
    pc.jobs = 0;
    await _until(() => pc.calls.contains('start'));
    expect(pc.calls, ['stop', '/free', 'start']);
  });

  for (final (name, left) in [('ended', 0), ('died with ComfyUI', null)]) {
    test('a job that $name while the reply went on: the text model '
        'stays', () async {
      final reply = (await lease.textCall('http://127.0.0.1:8081'))!;
      pc.jobs = 1;
      await watcher.look();
      final held = watcher.look();
      await _until(() => lease.textPaused);
      pc.jobs = left;
      await held;
      await handover.settled;
      expect(lease.textPaused, isFalse);
      reply.end();
      expect(pc.calls, isEmpty);
    });
  }

  test('a single look is not enough', () async {
    pc.jobs = 1;
    await watcher.look();
    pc.jobs = 0;
    await watcher.look();
    pc.jobs = 1;
    await watcher.look();
    expect(pc.calls, isEmpty);
  });

  test('no text model to put back: ComfyUI keeps its own', () async {
    pc
      ..qwen = false
      ..jobs = 1;
    await watcher.look();
    final held = watcher.look();
    await _until(() => lease.textPaused);
    pc.jobs = 0;
    await held;
    await handover.settled;
    expect(pc.calls, isEmpty);
    expect(lease.textPaused, isFalse);
  });

  test('the app\'s own generation is not a job of the page', () async {
    final turn = (await lease.takeTurn())!;
    pc.jobs = 1;
    await watcher.look();
    await watcher.look();
    expect(pc.calls, isEmpty);
    turn.end();
  });

  group('drained', () {
    Future<void> drained({bool Function()? handOn}) =>
        queue.drained(handOn: handOn ?? () => false);

    test('nothing there, or nobody answers: at once', () async {
      await drained();
      pc.jobs = null;
      await drained();
      expect(pc.calls, isEmpty);
    });

    test('ComfyUI gone while it worked: not for ever', () async {
      pc.jobs = 1;
      final done = drained();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      pc.jobs = null;
      await done;
    });

    test('gives up for the next generation', () async {
      pc.jobs = 1;
      var next = false;
      final done = drained(handOn: () => next);
      next = true;
      await done;
      expect(pc.calls, isEmpty);
    });
  });
}
