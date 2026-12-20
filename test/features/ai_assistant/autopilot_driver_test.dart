import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_copy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_driver.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements Timer {
  final void Function() fire;
  var cancelled = false;
  _FakeTimer(this.fire);
  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled;
  @override
  int get tick => 0;
}

const _r = SuspendedRun(conversation: [AgentTurn('system', 's')], request: 0);

AgentStep _wrote(String p) => AgentStep(
  assistantText: '',
  results: [
    ToolResult(
      call: AgentToolCall(tool: ToolType.writeFile, path: p, content: 'x'),
      ok: true,
      output: 'Wrote $p',
    ),
  ],
);

AgentStep _read(String p) => AgentStep(
  assistantText: '',
  results: [
    ToolResult(
      call: AgentToolCall(tool: ToolType.readFile, path: p),
      ok: true,
      output: 'Contents of $p',
    ),
  ],
);

AgentRunResult _seg(
  SegmentEndReason end, {
  List<AgentStep>? steps,
  SuspendedRun? resume,
  TransportKind? kind,
  int? http,
}) => AgentRunResult(
  steps: steps ?? [_wrote('lib/a.dart')],
  completed: end == SegmentEndReason.done,
  iterations: steps?.length ?? 1,
  endReason: end,
  transportKind: kind,
  httpStatus: http,
  resume:
      resume ??
      (end == SegmentEndReason.done || end == SegmentEndReason.cancelled
          ? null
          : _r),
);

class _Harness {
  DateTime now = DateTime.utc(2026, 10, 10, 9);
  final calls = <({SuspendedRun? resume, String? note, int? maxSteps})>[];
  final waits = <Duration>[];
  final lines = <String>[];
  final events = <AutopilotEvent>[];
  final probes = <bool>[];
  final segments = <AgentRunResult Function()>[];
  _FakeTimer? deadline;
  Future<bool> Function(Duration, CancellationSignal)? onWait;

  AutopilotDriver driver({
    AutopilotLimits limits = const AutopilotLimits(),
    bool planMode = false,
    int maxSegmentSteps = 12,
  }) => AutopilotDriver(
    runSegment: ({resume, note, maxSteps}) async {
      calls.add((resume: resume, note: note, maxSteps: maxSteps));
      now = now.add(const Duration(minutes: 5));
      return segments.removeAt(0)();
    },
    probe: () async => probes.isEmpty ? true : probes.removeAt(0),
    delay: (d, signal) async {
      waits.add(d);
      now = now.add(d);
      return onWait == null ? true : onWait!(d, signal);
    },
    clock: () => now,
    timer: (d, fire) => deadline = _FakeTimer(fire),
    limits: limits,
    planMode: planMode,
    attended: true,
    maxSegmentSteps: maxSegmentSteps,
    onEvent: (event) {
      lines.add(event.line);
      events.add(event);
    },
  );
}

void main() {
  test('stops at the step limit twice, then done: three segments, two '
      'notes, one task', () async {
    final h = _Harness()
      ..segments.addAll([
        () => _seg(SegmentEndReason.stepLimit),
        () => _seg(SegmentEndReason.stepLimit, steps: [_wrote('lib/b.dart')]),
        () => _seg(SegmentEndReason.done),
      ]);

    final out = await h.driver().drive(signal: CancellationSignal());

    expect(h.calls, hasLength(3));
    expect(h.calls[0].note, isNull);
    expect(h.calls[1].note, isNotNull);
    expect(h.calls[2].note, isNotNull);
    expect(h.calls[1].resume, same(_r));
    expect(out.move, isA<FinishMove>());
    expect(out.result.completed, isTrue);
    expect(out.result.steps, hasLength(3));
    expect(out.ledger.segments, 3);
    expect(out.ledger.autoResumes, 2);
    expect(h.lines.where((l) => l.startsWith('🔁')), hasLength(2));
    expect(h.deadline!.cancelled, isTrue, reason: 'no timer left behind');
  });

  test('an initial note (the person\'s answer) goes with the first segment '
      'only; after it, the autopilot\'s own', () async {
    final h = _Harness()
      ..segments.addAll([
        () => _seg(SegmentEndReason.stepLimit),
        () => _seg(SegmentEndReason.done),
      ]);

    await h.driver().drive(
      signal: CancellationSignal(),
      resume: _r,
      initialNote: 'Risposta della persona: usa Box2D',
    );

    expect(h.calls, hasLength(2));
    expect(h.calls[0].note, 'Risposta della persona: usa Box2D');
    expect(h.calls[0].resume, same(_r));
    expect(h.calls[1].note, isNotNull);
    expect(h.calls[1].note, isNot(contains('Risposta della persona')));
  });

  test('Ferma while waiting for the engine: nothing more runs, nothing to '
      'resume', () async {
    final signal = CancellationSignal();
    final h = _Harness()
      ..segments.add(
        () => _seg(
          SegmentEndReason.transport,
          kind: TransportKind.notReady,
          http: 404,
        ),
      )
      ..onWait = (d, s) async {
        signal.cancel();
        return false;
      };

    final out = await h.driver().drive(signal: signal);

    expect(h.calls, hasLength(1));
    expect(out.cancelled, isTrue);
    expect(out.result.resume, isNull);
    expect(h.lines.single, startsWith('⏳'));
  });

  test(
    'a 404, then the engine answers: the very same call goes out again',
    () async {
      const failedAt = SuspendedRun(
        conversation: [AgentTurn('system', 's'), AgentTurn('user', 'task')],
        request: 1,
        endReason: SegmentEndReason.transport,
      );
      final h = _Harness()
        ..segments.addAll([
          () => _seg(
            SegmentEndReason.transport,
            kind: TransportKind.notReady,
            http: 404,
            resume: failedAt,
            steps: const [],
          ),
          () => _seg(SegmentEndReason.done),
        ])
        ..probes.addAll([true, true]);

      final out = await h.driver().drive(signal: CancellationSignal());

      expect(h.waits, [const Duration(seconds: 15)]);
      expect(h.calls[1].resume, same(failedAt));
      expect(h.calls[1].note, isNull, reason: 'nothing is added to it');
      expect(out.move, isA<FinishMove>());
      expect(h.lines.last, startsWith('▶️ Il motore risponde di nuovo'));
    },
  );

  test('a step whose reasoning ate the tokens is retried at once, and the '
      'retry is never told as the engine answering again', () async {
    const failedAt = SuspendedRun(
      conversation: [AgentTurn('system', 's'), AgentTurn('user', 'task')],
      request: 1,
      endReason: SegmentEndReason.transport,
      reasoningOff: true,
    );
    final h = _Harness()
      ..segments.addAll([
        () => _seg(
          SegmentEndReason.transport,
          kind: TransportKind.reasoningExhausted,
          resume: failedAt,
          steps: const [],
        ),
        () => _seg(SegmentEndReason.done),
      ]);

    final out = await h.driver().drive(signal: CancellationSignal());

    expect(h.waits, [Duration.zero], reason: 'nothing to wait for');
    expect(h.calls[1].resume, same(failedAt));
    expect(out.move, isA<FinishMove>());
    expect(h.lines.first, startsWith('🧠'));
    expect(
      h.lines.where((l) => l.contains('Il motore risponde di nuovo')),
      isEmpty,
      reason: 'the engine never went away: ${h.lines}',
    );
    expect(h.lines.where((l) => l.contains('motore')), isEmpty);
  });

  test('the engine fails right after a corrective note: the retry sends the '
      'call that failed, without the note a second time', () async {
    const afterNote = SuspendedRun(
      conversation: [
        AgentTurn('system', 's'),
        AgentTurn('user', 'task\n\nthe note, already in the transcript'),
      ],
      request: 1,
      endReason: SegmentEndReason.transport,
    );
    final h = _Harness()
      ..segments.addAll([
        () => _seg(SegmentEndReason.stepLimit),
        () => _seg(
          SegmentEndReason.transport,
          kind: TransportKind.notReady,
          http: 503,
          resume: afterNote,
          steps: const [],
        ),
        () => _seg(SegmentEndReason.done),
      ]);

    await h.driver().drive(signal: CancellationSignal());

    expect(h.calls, hasLength(3));
    expect(h.calls[1].note, isNotNull, reason: 'the corrective note');
    expect(h.calls[2].resume, same(afterNote));
    expect(
      h.calls[2].note,
      isNull,
      reason: 'the runner would append it again to the re-issued call',
    );
  });

  test('still down after the wait: it keeps waiting inside the window, '
      'without running anything', () async {
    final h = _Harness()
      ..segments.addAll([
        () => _seg(
          SegmentEndReason.transport,
          kind: TransportKind.backendDown,
          steps: const [],
        ),
        () => _seg(SegmentEndReason.done),
      ])
      ..probes.addAll([true, false, false, true]);

    await h.driver().drive(signal: CancellationSignal());

    expect(h.waits.map((d) => d.inSeconds), [15, 30, 60]);
    expect(h.calls, hasLength(2));
  });

  group('a probe that fails is the engine not answering, whatever the last '
      'segment said', () {
    final unreachable = lineWaiting(
      transportCause(TransportKind.backendDown),
      const AutopilotLimits().waitWindow,
    );

    test('the engine goes down right after a reasoning stop: it waits for '
        'the engine, it is no second reasoning stop', () async {
      const failedAt = SuspendedRun(
        conversation: [AgentTurn('system', 's'), AgentTurn('user', 'task')],
        request: 1,
        endReason: SegmentEndReason.transport,
        reasoningOff: true,
      );
      final h = _Harness()
        ..segments.addAll([
          () => _seg(
            SegmentEndReason.transport,
            kind: TransportKind.reasoningExhausted,
            resume: failedAt,
            steps: const [],
          ),
          () => _seg(SegmentEndReason.done),
        ])
        ..probes.addAll([true, false, true]);

      final out = await h.driver().drive(signal: CancellationSignal());

      expect(out.move, isA<FinishMove>(), reason: '${h.lines}');
      expect(h.waits, [Duration.zero, const Duration(seconds: 15)]);
      expect(h.lines[0], startsWith('🧠'));
      expect(h.lines[1], unreachable);
      expect(h.lines.last, startsWith('▶️ Il motore risponde di nuovo'));
      expect(h.lines.where((l) => l.contains(factReasoningExhausted)), isEmpty);
      expect(h.calls, hasLength(2));
      expect(h.calls[1].resume, same(failedAt));
    });

    for (final kind in [TransportKind.malformed, TransportKind.timeout]) {
      test('after a ${kind.name} the failed probe waits again, it does not '
          'count the ${kind.name} twice', () async {
        final h = _Harness()
          ..segments.addAll([
            () => _seg(SegmentEndReason.transport, kind: kind, steps: const []),
            () => _seg(SegmentEndReason.done),
          ])
          ..probes.addAll([true, false, true]);

        final out = await h.driver().drive(signal: CancellationSignal());

        expect(out.move, isA<FinishMove>(), reason: '${h.lines}');
        expect(h.waits, hasLength(2));
        expect(h.lines[1], unreachable);
        expect(h.calls, hasLength(2));
      });
    }

    test('a model still loading stays loading: the 503 is kept', () async {
      final h = _Harness()
        ..segments.addAll([
          () => _seg(
            SegmentEndReason.transport,
            kind: TransportKind.notReady,
            http: 503,
            steps: const [],
          ),
          () => _seg(SegmentEndReason.done),
        ])
        ..probes.addAll([true, false, true]);

      await h.driver().drive(signal: CancellationSignal());

      final loading = lineWaiting(
        transportCause(TransportKind.notReady, httpStatus: 503),
        const AutopilotLimits().waitWindow,
      );
      expect(h.waits.map((d) => d.inSeconds), [15, 30]);
      expect(h.lines.take(2), [loading, loading]);
    });

    for (final kind in [
      TransportKind.reasoningExhausted,
      TransportKind.timeout,
      TransportKind.malformed,
    ]) {
      test('after a ${kind.name} the engine stays down for the whole window: '
          'the result says what the ask says, not the ${kind.name}', () async {
        final h = _Harness()
          ..segments.add(
            () => _seg(SegmentEndReason.transport, kind: kind, steps: const []),
          )
          // The probe before the task answers, every later one fails.
          ..probes.addAll([true, ...List.filled(20, false)]);

        final out = await h.driver().drive(signal: CancellationSignal());

        expect(out.move, isA<AskMove>(), reason: '${h.lines}');
        expect((out.move as AskMove).kind, AskKind.backend);
        expect(out.result.endReason, SegmentEndReason.transport);
        expect(out.result.transportKind, TransportKind.backendDown);
        expect(out.result.httpStatus, isNull);
        expect(
          out.result.transportStopText,
          startsWith('Il motore AI non ha risposto (non raggiungibile)'),
        );
        expect(h.calls, hasLength(1));
      });
    }
  });

  test('the deadline fires mid-call: a ceiling pause, resumable', () async {
    final h = _Harness();
    final signal = CancellationSignal();
    h.segments.add(() {
      // Ninety minutes of work later the deadline fires.
      h.now = h.now.add(const Duration(minutes: 90));
      h.deadline!.fire();
      return _seg(SegmentEndReason.ceiling);
    });

    final out = await h.driver().drive(signal: signal);

    expect(signal.isExpired, isTrue);
    expect(signal.isCancelled, isFalse);
    expect((out.move as AskMove).kind, AskKind.ceiling);
    expect(out.result.resume, isNotNull);
  });

  group('the result says whether the last verify was green', () {
    AgentStep verified(bool ok) => AgentStep(
      assistantText: '',
      results: [
        ToolResult(
          call: const AgentToolCall(tool: ToolType.verify),
          ok: ok,
          output: ok ? 'ANALYZE: passed\nTEST: passed' : 'ANALYZE: FAILED',
        ),
      ],
    );

    test('a ceiling after a green verify, with only reading since', () async {
      final h = _Harness()
        ..segments.addAll([
          () => _seg(
            SegmentEndReason.stepLimit,
            steps: [_wrote('lib/a.dart'), verified(true)],
          ),
          () => _seg(SegmentEndReason.stepLimit, steps: [_read('lib/a.dart')]),
        ]);

      final out = await h
          .driver(limits: const AutopilotLimits(maxSegments: 2))
          .drive(signal: CancellationSignal());

      expect((out.move as AskMove).kind, AskKind.ceiling);
      expect(out.result.verifiedGreen, isTrue);
      expect(out.ledger.verifiedGreen, isTrue);
      expect(out.result.askText, contains('L\'ultima verifica era verde'));
    });

    test('a ceiling after a red verify, or none, is not green', () async {
      final h = _Harness()
        ..segments.addAll([
          () => _seg(
            SegmentEndReason.stepLimit,
            steps: [_wrote('lib/a.dart'), verified(false)],
          ),
          () => _seg(SegmentEndReason.stepLimit, steps: [_read('lib/a.dart')]),
        ]);

      final out = await h
          .driver(limits: const AutopilotLimits(maxSegments: 2))
          .drive(signal: CancellationSignal());

      expect((out.move as AskMove).kind, AskKind.ceiling);
      expect(out.result.verifiedGreen, isFalse);
      expect(out.result.askText, isNot(contains('verifica era verde')));
    });
  });

  test('switched off: exactly one segment, as before', () async {
    final h = _Harness()
      ..segments.addAll([
        () => _seg(SegmentEndReason.stepLimit),
        () => _seg(SegmentEndReason.done),
      ]);

    final out = await h
        .driver(limits: const AutopilotLimits(enabled: false))
        .drive(signal: CancellationSignal());

    expect(h.calls, hasLength(1));
    expect(out.move, isA<FinishMove>());
    expect(out.result.endReason, SegmentEndReason.stepLimit);
    expect(h.deadline, isNull, reason: 'no deadline when it is off');
  });

  test('plan mode at its step limit: no second segment', () async {
    final h = _Harness()
      ..segments.addAll([
        () => _seg(SegmentEndReason.stepLimit),
        () => _seg(SegmentEndReason.done),
      ]);

    final out = await h
        .driver(planMode: true)
        .drive(signal: CancellationSignal());

    expect(h.calls, hasLength(1));
    expect((out.move as AskMove).kind, AskKind.planLimit);
  });

  test('after a segment without progress the next one is on a leash', () async {
    final h = _Harness()
      ..segments.addAll([
        () => _seg(SegmentEndReason.stepLimit, steps: [_read('lib/a.dart')]),
        () => _seg(SegmentEndReason.stepLimit, steps: [_read('lib/a.dart')]),
        () => _seg(SegmentEndReason.done),
      ]);

    await h.driver().drive(signal: CancellationSignal());

    expect(h.calls[1].maxSteps, isNull, reason: 'reading at first is fine');
    expect(h.calls[2].maxSteps, 6);
  });

  test('the engine is down before the first call: it waits, then starts '
      'the task fresh', () async {
    final h = _Harness()
      ..probes.addAll([false, true])
      ..segments.add(() => _seg(SegmentEndReason.done));

    final out = await h.driver().drive(signal: CancellationSignal());

    expect(h.waits, [const Duration(seconds: 15)]);
    expect(h.calls.single.resume, isNull);
    expect(out.move, isA<FinishMove>());
  });

  test('switched off, the engine down: nothing runs, as before', () async {
    final h = _Harness()..probes.add(false);

    final out = await h
        .driver(limits: const AutopilotLimits(enabled: false))
        .drive(signal: CancellationSignal());

    expect(out.engineDown, isTrue);
    expect(h.calls, isEmpty);
  });

  test('the deadline counts active time: waiting for the chat pushes it '
      'back', () async {
    var waited = Duration.zero;
    final signal = CancellationSignal();
    final h = _Harness();
    final driver = AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) async {
        // Ninety wall minutes, thirty of them spent waiting for the chat.
        h.now = h.now.add(const Duration(minutes: 90));
        waited = const Duration(minutes: 30);
        h.deadline!.fire();
        expect(signal.isExpired, isFalse, reason: 'only 60 active minutes');
        return _seg(SegmentEndReason.done);
      },
      probe: () async => true,
      limits: const AutopilotLimits(),
      planMode: false,
      attended: false,
      clock: () => h.now,
      timer: (d, fire) => h.deadline = _FakeTimer(fire),
      excluded: () => waited,
    );

    final out = await driver.drive(signal: signal);

    expect(out.move, isA<FinishMove>());
  });

  test('a resume handed in is where the first segment starts', () async {
    final h = _Harness()..segments.add(() => _seg(SegmentEndReason.done));
    await h.driver().drive(signal: CancellationSignal(), resume: _r);
    expect(h.calls.single.resume, same(_r));
  });

  test('a continued ledger keeps counting: two segments spent of three, one '
      'more asks at the ceiling', () async {
    final h = _Harness()..segments.add(() => _seg(SegmentEndReason.stepLimit));

    final out = await h
        .driver(limits: const AutopilotLimits(maxSegments: 3))
        .drive(
          signal: CancellationSignal(),
          resume: _r,
          continuing: AutopilotLedger(
            startedAt: h.now,
            segments: 2,
            autoResumes: 1,
          ),
        );

    expect(h.calls, hasLength(1));
    expect(out.move, isA<AskMove>());
    expect((out.move as AskMove).kind, AskKind.ceiling);
    expect(out.ledger.segments, 3);
    expect(out.ledger.autoResumes, 1, reason: 'an ask is no auto resume');
    expect(out.result.resume, isNotNull, reason: 'it can be taken up again');
  });

  test('the engine down before a continued task already at the ceiling: the '
      'result says the engine was unreachable', () async {
    final h = _Harness()..probes.add(false);

    final out = await h
        .driver(limits: const AutopilotLimits(maxSegments: 3))
        .drive(
          signal: CancellationSignal(),
          resume: _r,
          continuing: AutopilotLedger(startedAt: h.now, segments: 3),
        );

    expect(h.calls, isEmpty);
    expect((out.move as AskMove).kind, AskKind.ceiling);
    expect(out.result.endReason, SegmentEndReason.transport);
    expect(out.result.transportKind, TransportKind.backendDown);
    expect(
      out.result.transportStopText,
      'Il motore AI non ha risposto (non raggiungibile).',
    );
  });

  test('a resumed round where the engine never came back gives back the '
      'very run it was handed, with nothing done: the queue reads that as '
      '«no segment ran» and puts the question back', () async {
    final h = _Harness()..probes.addAll(List.filled(40, false));
    const handed = SuspendedRun(
      conversation: [AgentTurn('system', 's'), AgentTurn('user', 'domande')],
      request: 0,
      endReason: SegmentEndReason.asked,
    );

    final out = await h.driver().drive(
      signal: CancellationSignal(),
      resume: handed,
      initialNote: 'Risposta della persona: Box2D',
    );

    expect(h.calls, isEmpty);
    expect(out.move, isA<AskMove>());
    expect(out.result.resume, same(handed));
    expect(out.result.steps, isEmpty);
    expect(out.result.iterations, 0);
    expect(out.result.pendingAsk, isNull);
    expect(out.result.completed, isFalse);
  });

  test('a continued ledger arms only the time it has left', () async {
    final h = _Harness()..segments.add(() => _seg(SegmentEndReason.done));
    Duration? armed;
    final driver = AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) async => h.segments.removeAt(0)(),
      probe: () async => true,
      limits: const AutopilotLimits(maxMinutes: 90),
      planMode: false,
      attended: false,
      clock: () => h.now,
      timer: (d, fire) {
        armed ??= d;
        return h.deadline = _FakeTimer(fire);
      },
    );

    await driver.drive(
      signal: CancellationSignal(),
      continuing: AutopilotLedger(
        startedAt: h.now.subtract(const Duration(minutes: 80)),
      ),
    );

    expect(armed, const Duration(minutes: 10));
  });

  group('a segment that stopped to ask (O2 follow, task 4)', () {
    const request = InteractionRequest(
      id: 'ask-1-1',
      kind: InteractionKind.question,
      title: 'DB?',
      questions: [
        InteractionQuestion(
          header: 'DB',
          question: 'DB?',
          options: [
            InteractionOption(label: 'Postgres'),
            InteractionOption(label: 'SQLite'),
          ],
        ),
      ],
    );

    test('out at once as a question, with the runner\'s line and the '
        'questions, even at the segment ceiling', () async {
      final h = _Harness()
        ..segments.add(
          () => const AgentRunResult(
            steps: [],
            completed: false,
            iterations: 1,
            endReason: SegmentEndReason.asked,
            resume: _r,
            askText: '⏸ Mi fermo a chiederti: DB?',
            pendingAsk: request,
          ),
        );

      final out = await h
          .driver(limits: const AutopilotLimits(maxSegments: 1))
          .drive(signal: CancellationSignal());

      expect(h.calls, hasLength(1), reason: 'never another segment');
      expect((out.move as AskMove).kind, AskKind.question);
      expect(out.result.endReason, SegmentEndReason.asked);
      expect(out.result.askText, '⏸ Mi fermo a chiederti: DB?');
      expect(out.result.pendingAsk, same(request));
      expect(out.result.stopCode, StopCode.question);
      expect(out.result.resume, same(_r));
    });

    test('another ask keeps no questions of a segment before', () async {
      final h = _Harness()
        ..segments.add(
          () => const AgentRunResult(
            steps: [],
            completed: false,
            iterations: 1,
            endReason: SegmentEndReason.done,
            pendingAsk: request,
          ),
        );

      final out = await h.driver().drive(signal: CancellationSignal());

      expect(out.result.pendingAsk, isNull);
    });
  });

  group('the meter of the round (O2 follow, task 2)', () {
    test('a drive of two segments: the meter at the end says two segments '
        'of the ceiling, the last segment\'s steps, and no tokens when the '
        'engine reported none', () async {
      final h = _Harness()
        ..segments.addAll([
          () => _seg(SegmentEndReason.stepLimit),
          () => _seg(
            SegmentEndReason.done,
            steps: [_wrote('lib/b.dart'), _wrote('lib/c.dart')],
          ),
        ]);
      const limits = AutopilotLimits(maxSegments: 5, maxMinutes: 60);

      final out = await h
          .driver(limits: limits, maxSegmentSteps: 10)
          .drive(signal: CancellationSignal());

      final m = out.result.meter!;
      expect(m.segments, 2);
      expect(m.maxSegments, limits.maxSegments);
      expect(m.maxMinutes, limits.maxMinutes);
      expect(m.maxGeneratedTokens, limits.maxGeneratedTokens);
      expect(m.generatedTokens, isNull, reason: 'never 0 for «unknown»');
      expect(m.activeSeconds, 600, reason: 'two segments of 5 min each');
      expect(m.segmentSteps, 2, reason: 'the last segment\'s steps');
      expect(m.maxSegmentSteps, 10);
      expect(m.at, h.now);
    });

    test('the ceiling of a segment on a leash is the leash', () async {
      final h = _Harness()
        ..segments.addAll([
          () => _seg(SegmentEndReason.stepLimit, steps: [_read('lib/a.dart')]),
          () => _seg(SegmentEndReason.stepLimit, steps: [_read('lib/a.dart')]),
          () => _seg(SegmentEndReason.done),
        ]);

      final out = await h.driver().drive(signal: CancellationSignal());

      expect(h.calls[2].maxSteps, 6);
      expect(out.result.meter!.maxSegmentSteps, 6);
      expect(
        h.events.last.maxSegmentSteps,
        6,
        reason:
            'the event says the '
            'ceiling of the segment it announces',
      );
      expect(h.events.first.maxSegmentSteps, 12);
    });

    test('tokens the engine reported are counted', () async {
      final h = _Harness()
        ..segments.add(
          () => AgentRunResult(
            steps: [_wrote('lib/a.dart')],
            completed: true,
            iterations: 1,
            completionTokens: 4200,
            endReason: SegmentEndReason.done,
          ),
        );

      final out = await h.driver().drive(signal: CancellationSignal());

      expect(out.result.meter!.generatedTokens, 4200);
    });

    test('meterOf: the ledger and the limits, active time in seconds, never '
        'below zero', () {
      final start = DateTime.utc(2026, 11, 13, 9);
      final ledger = AutopilotLedger(
        startedAt: start,
        excluded: const Duration(seconds: 30),
        segments: 3,
      );
      const limits = AutopilotLimits(maxSegments: 8, maxMinutes: 90);
      final m = meterOf(
        ledger,
        limits,
        now: start.add(const Duration(minutes: 2)),
        segmentSteps: 4,
        maxSegmentSteps: 12,
      );
      expect(m.segments, 3);
      expect(m.maxSegments, 8);
      expect(m.activeSeconds, 90);
      expect(m.maxMinutes, 90);
      expect(m.generatedTokens, isNull);
      expect(m.maxGeneratedTokens, 300000);
      expect(m.segmentSteps, 4);
      expect(m.maxSegmentSteps, 12);
      expect(m.at, start.add(const Duration(minutes: 2)));

      final back = meterOf(
        ledger,
        limits,
        now: start.subtract(const Duration(minutes: 5)),
        segmentSteps: 0,
        maxSegmentSteps: 12,
      );
      expect(back.activeSeconds, 0, reason: 'a clock that went back');
    });

    test('meterOf in a round: the segment announced counts, as in the '
        'activity line above it', () {
      final start = DateTime.utc(2026, 11, 13, 9);
      final ledger = AutopilotLedger(startedAt: start, segments: 7);
      const limits = AutopilotLimits(maxSegments: 8);
      final now = start.add(const Duration(minutes: 12));
      final m = meterOf(
        ledger,
        limits,
        now: now,
        segmentSteps: 0,
        maxSegmentSteps: 12,
        inProgress: true,
      );
      expect(m.segments, 8);
      expect(
        autopilotActivityLine(ledger, limits, now: now),
        startsWith('Autopilota · segmento ${m.segments} di 8'),
      );
    });
  });
}
