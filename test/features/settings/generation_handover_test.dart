import 'dart:async';

import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/gpu_lease.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:flutter_test/flutter_test.dart';

const _gib = 1024 * 1024 * 1024;

/// A machine with one card of 32 GB, as the doors see it.
class _Machine {
  final calls = <String>[];
  final up = <LocalAiBackend>{};
  final ollama = <String, int>{};
  QwenModel? qwen = QwenModel.abliterated;
  bool scripts = true;
  bool vramReadable = true;
  bool stops = true;
  int failedStarts = 0;
  PausedText? marker;
  Future<void> Function(bool Function() handOn)? drained;
  int? usedNow;

  int get used =>
      usedNow ??
      2 * _gib +
          (up.contains(LocalAiBackend.llamacpp) ? 24 * _gib : 0) +
          (up.contains(LocalAiBackend.ds4) ? 28 * _gib : 0) +
          (up.contains(LocalAiBackend.custom) ? 24 * _gib : 0) +
          ollama.values.fold(0, (a, b) => a + b);

  HandoverDoors get doors => HandoverDoors(
    live: () async => EngineLive(
      up: {for (final e in up) e: true},
      ollamaLoaded: [
        for (final MapEntry(:key, :value) in ollama.entries)
          OllamaLoadedModel(key, value),
      ],
    ),
    heldQwen: () async => qwen,
    canControl: (e) => scripts && e != LocalAiBackend.custom,
    stop: (e) async {
      calls.add('stop ${e.name}');
      if (!stops) return const EngineOutcome(ok: false, message: 'no');
      up.remove(e);
      return const EngineOutcome(ok: true, message: '');
    },
    start: (e, model) async {
      calls.add('start ${e.name} ${model?.name}');
      if (failedStarts > 0) {
        failedStarts--;
        return const EngineOutcome(ok: false, message: 'memoria piena');
      }
      up.add(e);
      return const EngineOutcome(ok: true, message: '');
    },
    unload: (m) async {
      calls.add('unload $m');
      ollama.remove(m);
      return true;
    },
    load: (m) async {
      calls.add('load $m');
      ollama[m] = 8 * _gib;
      return true;
    },
    vram: () async => vramReadable ? (used: used, total: 32 * _gib) : null,
    readMarker: () async => marker,
    writeMarker: (p) async => marker = p,
    drained: (handOn) async => drained?.call(handOn),
  );
}

void main() {
  late _Machine pc;
  late GpuLease lease;
  late GenerationHandover handover;
  setUp(() {
    pc = _Machine();
    lease = GpuLease();
    handover = GenerationHandover(
      lease: lease,
      doors: pc.doors,
      settleTimeout: const Duration(milliseconds: 20),
      settlePoll: const Duration(milliseconds: 1),
    );
    addTearDown(handover.dispose);
  });

  Future<String?> generate(int? gb, {Future<void>? cancelled}) => handover.run(
    needBytes: gb == null ? null : gb * _gib,
    cancelled: cancelled,
    body: () async {
      pc.calls.add('generate');
      expect(pc.used, lessThan(32 * _gib));
      return 'ok';
    },
  );

  test('Qwen leaves the card, the video runs, the same Qwen is back', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    expect(await generate(16), 'ok');
    await handover.settled;
    expect(pc.calls, [
      'stop llamacpp',
      'generate',
      'start llamacpp abliterated',
    ]);
    expect(lease.textPaused, isFalse);
    expect(pc.marker, isNull);
    expect(handover.state.phase, HandoverPhase.idle);
  });

  test('Ollama gives its models back on every system', () async {
    pc
      ..scripts = false
      ..vramReadable = false
      ..ollama['qwen3:32b'] = 20 * _gib;
    expect(await generate(16), 'ok');
    await handover.settled;
    expect(pc.calls, ['unload qwen3:32b', 'generate', 'load qwen3:32b']);
  });

  test('an open workbench keeps the text model out and refuses a video, '
      'then gives the card back', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    final closed = Completer<void>();
    final inside = Completer<void>();
    final open = handover.run<void>(
      workbench: true,
      body: () async {
        inside.complete();
        await closed.future;
      },
    );
    await inside.future;
    expect(handover.state.phase, HandoverPhase.paused);
    expect(handover.state.workbench, isTrue);
    expect(lease.textPaused, isTrue);
    await expectLater(generate(16), throwsA(isA<HandoverRefused>()));
    expect(pc.calls, ['stop llamacpp']);

    closed.complete();
    await open;
    await handover.settled;
    expect(pc.calls.last, 'start llamacpp abliterated');
    expect(handover.state.workbench, isFalse);
    expect(await generate(16), 'ok');
  });

  test('what fits beside the text model pauses nothing', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    await generate(4);
    await handover.settled;
    expect(pc.calls, ['generate']);
  });

  test('a job of unknown size counts as too big to share', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    await generate(null);
    await handover.settled;
    expect(pc.calls.first, 'stop llamacpp');
  });

  test('the reply under way ends before the model stops', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    final reply = (await lease.textCall('http://127.0.0.1:8081'))!;
    final run = generate(16);
    await pumpEventQueue();
    expect(pc.calls, isEmpty);
    reply.end();
    await run;
    expect(pc.calls.first, 'stop llamacpp');
    await handover.settled;
  });

  test('a call asked meanwhile waits until the model is back', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    final body = Completer<void>();
    final run = handover.run(body: () => body.future, needBytes: 16 * _gib);
    await pumpEventQueue();
    var upWhenServed = false;
    final call = lease.textCall('http://127.0.0.1:8081').then((c) {
      upWhenServed = pc.up.contains(LocalAiBackend.llamacpp);
      c!.end();
    });
    body.complete();
    await run;
    await call;
    expect(upWhenServed, isTrue);
  });

  test('a generation that fails still gives the model back', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    await expectLater(
      handover.run<void>(
        needBytes: 16 * _gib,
        body: () => throw StateError('OOM'),
      ),
      throwsStateError,
    );
    await handover.settled;
    expect(pc.up, contains(LocalAiBackend.llamacpp));
  });

  test('two in a row: one pause, one return', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    final a = generate(16);
    final b = generate(20);
    await Future.wait([a, b]);
    await handover.settled;
    expect(pc.calls, [
      'stop llamacpp',
      'generate',
      'generate',
      'start llamacpp abliterated',
    ]);
  });

  test('stopped in line, it never touches the card', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    final body = Completer<void>();
    final first = handover.run(body: () => body.future, needBytes: 16 * _gib);
    final stop = Completer<void>();
    final second = generate(16, cancelled: stop.future);
    stop.complete();
    expect(await second, isNull);
    body.complete();
    await first;
    await handover.settled;
    expect(pc.calls, ['stop llamacpp', 'start llamacpp abliterated']);
  });

  test('a model that will not stop: no generation on a full card', () async {
    pc
      ..up.add(LocalAiBackend.llamacpp)
      ..stops = false;
    await expectLater(generate(16), throwsA(isA<HandoverRefused>()));
    await handover.settled;
    expect(pc.calls, ['stop llamacpp'], reason: 'still up: not restarted');
    expect(lease.textPaused, isFalse);
  });

  test('an engine the app cannot stop: said, not run over', () async {
    pc.up.add(LocalAiBackend.custom);
    await expectLater(generate(16), throwsA(isA<HandoverRefused>()));
    await handover.settled;
    expect(pc.calls, isEmpty);
    expect(await generate(4), 'ok');
  });

  test('a start that fails is tried again, then said', () async {
    pc
      ..up.add(LocalAiBackend.llamacpp)
      ..failedStarts = 1;
    await generate(16);
    await handover.settled;
    expect(handover.state.problem, isNull);
    expect(pc.up, contains(LocalAiBackend.llamacpp));
    pc.failedStarts = 2;
    await generate(16);
    await handover.settled;
    expect(handover.state.problem, contains('memoria piena'));
    expect(lease.textPaused, isFalse, reason: 'the reserve may answer');
  });

  test('an app closed midway puts the model back at its next start', () async {
    pc.marker = const PausedText(
      server: LocalAiBackend.llamacpp,
      qwen: QwenModel.turbo,
    );
    final idle = Completer<void>();
    pc.drained = (_) => idle.future;
    final back = handover.resumeLeftover();
    await pumpEventQueue();
    expect(pc.calls, isEmpty, reason: 'ComfyUI still works');
    expect(lease.textPaused, isTrue);
    idle.complete();
    await back;
    expect(pc.calls, ['start llamacpp turbo']);
    expect(pc.marker, isNull);
    pc.drained = (_) async => fail('nothing left');
    await handover.resumeLeftover();
  });

  test('the model waits for a job queued behind the generation', () async {
    pc.up.add(LocalAiBackend.llamacpp);
    final others = Completer<void>();
    pc.drained = (_) => others.future;
    await generate(16);
    await pumpEventQueue();
    expect(pc.calls, ['stop llamacpp', 'generate']);
    others.complete();
    await handover.settled;
    expect(pc.calls.last, 'start llamacpp abliterated');
  });

  group('a job already running', () {
    Future<void> beside() =>
        handover.run<void>(alreadyRunning: true, body: () async {});

    test('with room left, the reply under way ends first', () async {
      pc.up.add(LocalAiBackend.llamacpp);
      final reply = (await lease.textCall('http://127.0.0.1:8081'))!;
      final run = beside();
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(pc.calls, isEmpty);
      reply.end();
      await run;
      expect(pc.calls.first, 'stop llamacpp');
      await handover.settled;
    });

    test('on a full card the model stops at once', () async {
      pc
        ..up.add(LocalAiBackend.llamacpp)
        ..usedNow = 32 * _gib - 1;
      await lease.textCall('http://127.0.0.1:8081');
      await beside();
      expect(pc.calls.first, 'stop llamacpp');
      await handover.settled;
    });
  });

  test('the marker survives its JSON, and refuses another', () {
    const p = PausedText(
      server: LocalAiBackend.llamacpp,
      qwen: QwenModel.abliterated,
      ollama: ['a'],
    );
    final back = PausedText.fromJson(p.toJson())!;
    expect(
      (back.server, back.qwen, back.ollama.single),
      (LocalAiBackend.llamacpp, QwenModel.abliterated, 'a'),
    );
    expect(PausedText.fromJson({'server': 'rm'}), isNull);
    expect(PausedText.fromJson('x'), isNull);
  });
}
