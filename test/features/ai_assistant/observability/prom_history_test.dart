import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prom_history.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prom_history_line.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prometheus_client.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../dashboard/run_overlay_fixtures.dart';

// F4 spec §7.3–§7.4, commit 33: with the memory at its cap (200 runs),
// Agent Runs says what Prometheus counted in 15 days, always «almeno»:
// one read when the line appears, another every 60 s while it shows, every
// 5 minutes after 3 errors in a row, never two requests at once, none in
// the background, and nothing once it is gone.

final _at = DateTime.utc(2026, 10, 12, 9);

List<PromSample> _outcomes() => const [
  PromSample({'outcome': 'completed'}, 180.4),
  PromSample({'outcome': 'stopped'}, 30.0036),
  PromSample({'outcome': 'failed'}, 3.0036),
];

List<PromSample> _verdicts() => const [
  PromSample({'verdict': 'passed'}, 150),
  PromSample({'verdict': 'failed'}, 12.2),
  PromSample({'verdict': 'blocked'}, 3),
  PromSample({'verdict': 'none'}, 40),
];

/// Prometheus as the test wants it: every call recorded, answered by
/// [answer], at most [inFlight] at once seen in [maxInFlight].
class _Prom {
  final calls = <String>[];
  int inFlight = 0;
  int maxInFlight = 0;
  bool up = true;

  /// An injected query that throws instead of answering (the client never
  /// does).
  bool throws = false;
  Completer<void>? hold;

  int get reads => calls.where((q) => q == promRunsByOutcome).length;

  Future<PromResult<List<PromSample>>> call(String promql) async {
    calls.add(promql);
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      final wait = hold;
      if (wait != null) await wait.future;
      if (throws) throw StateError('a query that throws');
      if (!up) return const PromDown(PromFailure.unreachable);
      return PromOk(
        promql == promRunsByOutcome ? _outcomes() : _verdicts(),
        at: _at,
      );
    } finally {
      inFlight--;
    }
  }
}

/// [runs] runs in the memory.
KnowledgeGraph _memory(int runs) {
  final g = KnowledgeGraph();
  for (var i = 0; i < runs; i++) {
    g.upsertNode(
      GraphNode(
        id: 'task:$i',
        type: NodeType.task,
        label: 'compito $i',
        props: {
          'startedAt': DateTime.utc(
            2026,
            10,
            1,
          ).add(Duration(minutes: i)).toIso8601String(),
          'outcome': 'completed',
          'durationMs': '1000',
        },
      ),
    );
  }
  return g;
}

/// The line alone, as Agent Runs shows it.
Widget _line(_Prom prom, {bool show = true}) => ProviderScope(
  overrides: [promQueryProvider.overrideWithValue(prom.call)],
  child: MaterialApp(
    home: Scaffold(
      body: show ? const PromHistoryLine(memoryRuns: 200) : const SizedBox(),
    ),
  ),
);

Widget _runs(_Prom prom, int runs) => ProviderScope(
  overrides: [
    promQueryProvider.overrideWithValue(prom.call),
    knowledgeGraphProvider.overrideWith((ref) => HeldMemory(_memory(runs))),
  ],
  child: const MaterialApp(home: AgentRunsScreen()),
);

final _lineFinder = find.byKey(const ValueKey('agentRuns.promHistory'));
final _refresh = find.byKey(const ValueKey('agentRuns.promHistory.refresh'));

void main() {
  group('runHistoryFrom', () {
    test('runs add up over the outcomes, the failed and the blocked are '
        'the verdicts\'; every number is a whole one', () {
      final h = runHistoryFrom(_outcomes(), _verdicts(), at: _at);
      expect((h.runs, h.failed, h.blocked), (213, 12, 3));
      expect(h.at, _at);
      final one = runHistoryFrom(
        const [
          PromSample({'outcome': 'stopped'}, 3.0036),
        ],
        const [],
        at: _at,
      );
      expect((one.runs, one.failed, one.blocked), (3, 0, 0));
    });

    // TQ3: `increase()` extrapolates either way: the nearest whole number,
    // never the floor.
    test('rounded to the nearest whole number, below as above', () {
      RunHistory of(double runs, double failed) => runHistoryFrom(
        [
          PromSample(const {'outcome': 'completed'}, runs),
        ],
        [
          PromSample(const {'verdict': 'failed'}, failed),
        ],
        at: _at,
      );
      expect((of(2.9964, 0.9964).runs, of(2.9964, 0.9964).failed), (3, 1));
      expect((of(2.4, 1.4).runs, of(2.4, 1.4).failed), (2, 1));
      expect(of(2.5, 0).runs, 3);
    });
  });

  group('the line (§7.4), always «almeno»', () {
    final now = _at.add(const Duration(minutes: 5));
    final h = runHistoryFrom(_outcomes(), _verdicts(), at: _at);

    test('loading', () {
      expect(
        promHistoryText(const PromHistoryState.loading(), memoryRuns: 200),
        'Storico (Prometheus…)',
      );
    });

    test('live: 15 days, at least so many runs, the failed and the '
        'blocked', () {
      expect(
        promHistoryText(PromHistoryState.live(h), memoryRuns: 200, now: now),
        'Storico (Prometheus ●, 15 giorni): almeno 213 esecuzioni · '
        '12 fallite · 3 bloccate',
      );
      final few = runHistoryFrom(
        const [
          PromSample({'outcome': 'stopped'}, 1.0036),
        ],
        const [
          PromSample({'verdict': 'failed'}, 1),
        ],
        at: _at,
      );
      expect(
        promHistoryText(PromHistoryState.live(few), memoryRuns: 200, now: now),
        'Storico (Prometheus ●, 15 giorni): almeno 1 esecuzione · 1 fallita',
      );
    });

    // TQ3: no «0 fallite», no «0 bloccate».
    test('live with nothing failed or blocked: only the runs', () {
      final clean = runHistoryFrom(
        const [
          PromSample({'outcome': 'completed'}, 214),
        ],
        const [
          PromSample({'verdict': 'passed'}, 214),
          PromSample({'verdict': 'failed'}, 0),
          PromSample({'verdict': 'blocked'}, 0.2),
        ],
        at: _at,
      );
      final line = promHistoryText(
        PromHistoryState.live(clean),
        memoryRuns: 200,
        now: now,
      );
      expect(line, 'Storico (Prometheus ●, 15 giorni): almeno 214 esecuzioni');
      expect(line, isNot(contains('fallit')));
      expect(line, isNot(contains('bloccat')));
    });

    test('down without an answer: the memory\'s runs are what there is', () {
      expect(
        promHistoryText(
          const PromHistoryState.down(PromFailure.unreachable),
          memoryRuns: 200,
          now: now,
        ),
        'Storico (Prometheus ○ non risponde): mostro le ultime 200 esecuzioni '
        'della memoria',
      );
    });

    test('down after an answer: how old it is', () {
      expect(
        promHistoryText(
          PromHistoryState.down(PromFailure.timeout, history: h),
          memoryRuns: 200,
          now: now,
        ),
        'Storico di 5 min fa (Prometheus ○): almeno 213 esecuzioni · '
        '12 fallite · 3 bloccate',
      );
    });
  });

  group('the cadence', () {
    testWidgets('one read when it shows, another after 60 s', (tester) async {
      final prom = _Prom();
      await tester.pumpWidget(_line(prom));
      await tester.pump();
      expect(prom.reads, 1);
      expect(prom.calls, [promRunsByOutcome, promRunsByVerdict]);
      await tester.pump(const Duration(seconds: 59));
      expect(prom.reads, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(prom.reads, 2);
      expect(find.textContaining('almeno 213 esecuzioni'), findsOne);
    });

    testWidgets('after 3 errors in a row, every 5 minutes; an answer brings '
        'back the 60 s', (tester) async {
      final prom = _Prom()..up = false;
      await tester.pumpWidget(_line(prom));
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      await tester.pump(const Duration(seconds: 60));
      expect(prom.reads, 3);
      // Un errore non fa la seconda domanda.
      expect(prom.calls, everyElement(promRunsByOutcome));
      await tester.pump(const Duration(seconds: 60));
      expect(prom.reads, 3, reason: 'no read 60 s after the third error');
      await tester.pump(const Duration(minutes: 4));
      expect(prom.reads, 4);

      prom.up = true;
      await tester.pump(const Duration(minutes: 5));
      expect(prom.reads, 5);
      await tester.pump(const Duration(seconds: 60));
      expect(prom.reads, 6);
    });

    // TQ3: the client never throws, an injected query might; the line
    // must not stay on «Prometheus…» with no timer armed.
    testWidgets('a query that throws reads as down, and the clock reads '
        'again', (tester) async {
      final prom = _Prom()..throws = true;
      await tester.pumpWidget(_line(prom));
      await tester.pump();
      expect(prom.reads, 1);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PromHistoryLine)),
      );
      final state = container.read(promHistoryProvider);
      expect(state.phase, PromHistoryPhase.down);
      expect(state.failure, PromFailure.unreachable);
      expect(find.textContaining('non risponde'), findsOne);
      await tester.pump(const Duration(seconds: 60));
      expect(prom.reads, 2);

      prom.throws = false;
      await tester.pump(const Duration(seconds: 60));
      expect(prom.reads, 3);
      expect(find.textContaining('almeno 213 esecuzioni'), findsOne);
    });

    testWidgets('never two requests at once: ↻ and the clock wait for the '
        'one in flight', (tester) async {
      final prom = _Prom()..hold = Completer<void>();
      await tester.pumpWidget(_line(prom));
      await tester.pump();
      expect(prom.calls, hasLength(1));
      // In volo: né ↻ né il minuto ne fanno partire un'altra.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PromHistoryLine)),
      );
      container.read(promHistoryProvider.notifier).refresh();
      await tester.pump(const Duration(seconds: 61));
      expect(prom.calls, hasLength(1));
      prom.hold!.complete();
      prom.hold = null;
      await tester.pump();
      expect(prom.calls, [promRunsByOutcome, promRunsByVerdict]);
      expect(prom.maxInFlight, 1);
    });

    testWidgets('gone: no timer left and the answer in flight is '
        'ignored', (tester) async {
      final prom = _Prom()..hold = Completer<void>();
      await tester.pumpWidget(_line(prom));
      await tester.pump();
      await tester.pumpWidget(_line(prom, show: false));
      await tester.pump();
      prom.hold!.complete();
      prom.hold = null;
      await tester.pump();
      await tester.pump(const Duration(minutes: 10));
      expect(prom.calls, [promRunsByOutcome]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no read while the app is in the background; one as it '
        'comes back', (tester) async {
      final prom = _Prom();
      await tester.pumpWidget(_line(prom));
      await tester.pump();
      expect(prom.reads, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(minutes: 3));
      expect(prom.reads, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(prom.reads, 2);
      await tester.pump(const Duration(seconds: 60));
      expect(prom.reads, 3);
    });
  });

  group('in Agent Runs', () {
    for (final size in const [Size(800, 600), Size(1366, 768)]) {
      testWidgets('at ${size.width.toInt()}: no line and no read with 199 '
          'runs in the memory; with 200, the line, and ↻ reads again', (
        tester,
      ) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final prom = _Prom();
        await tester.pumpWidget(_runs(prom, 199));
        await tester.pump();
        expect(_lineFinder, findsNothing);
        await tester.pump(const Duration(minutes: 2));
        expect(prom.calls, isEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_runs(prom, 200));
        await tester.pump();
        await tester.pump();
        expect(_lineFinder, findsOne);
        expect(prom.reads, 1);
        expect(find.textContaining('almeno 213 esecuzioni'), findsOne);

        await tester.tap(_refresh);
        await tester.pump();
        expect(prom.reads, 2);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('down without an answer: «Riprova» reads again', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(800, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prom = _Prom()..up = false;
      await tester.pumpWidget(_runs(prom, 200));
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('mostro le ultime 200 esecuzioni della memoria'),
        findsOne,
      );
      prom.up = true;
      await tester.tap(find.text('Riprova'));
      await tester.pump();
      expect(prom.reads, 2);
      expect(find.textContaining('almeno 213'), findsOne);
      expect(tester.takeException(), isNull);
    });
  });
}
