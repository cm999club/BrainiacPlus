import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The meter's clock is the test binding's fake clock, so `tester.pump`
/// moves both the frame timer and every timestamp the pieces carry.
InferenceActivity _meter(WidgetTester tester) =>
    InferenceActivity(now: () => tester.binding.clock.now());

Map<String, Object?> _piece(int n) => {
  'choices': [
    {
      'index': 0,
      'delta': {'content': 'abcd'},
    },
  ],
  'timings': {'predicted_n': n},
};

InferenceCall _begin(InferenceActivity a) =>
    a.begin(url: 'http://127.0.0.1:8081', model: 'qwen3.8-27b');

void main() {
  testWidgets('1 000 pezzi in 2 s con un ascoltatore → ≤ 9 notifiche', (
    tester,
  ) async {
    final a = _meter(tester);
    var notified = 0;
    void listener() => notified++;
    a.addListener(listener);
    final call = _begin(a);
    expect(notified, 1);
    expect(a.frameRunning, isTrue);
    for (var n = 1; n <= 1000; n++) {
      call.onEvent(_piece(n));
      await tester.pump(const Duration(milliseconds: 2));
    }
    expect(notified, lessThanOrEqualTo(9));
    expect(notified, greaterThanOrEqualTo(8));
    expect(a.value.current!.outputTokens, 1000);
    expect(a.value.current!.tokensPerSecond, closeTo(500, 10));
    call.end(CallEnd.ok);
    a.removeListener(listener);
    expect(a.frameRunning, isFalse);
  });

  testWidgets('begin su un misuratore quieto pubblica subito, il secondo '
      'begin aspetta il tick', (tester) async {
    final a = _meter(tester);
    var notified = 0;
    void listener() => notified++;
    a.addListener(listener);
    expect(notified, 0);
    final first = _begin(a);
    expect(notified, 1);
    expect(a.value.open.length, 1);
    final second = _begin(a);
    expect(notified, 1);
    expect(a.value.open.length, 1); // published view, until the tick
    await tester.pump(const Duration(milliseconds: 250));
    expect(notified, 2);
    expect(a.value.open.length, 2);
    first.end(CallEnd.ok);
    second.end(CallEnd.ok);
    await tester.pump(const Duration(milliseconds: 250));
    expect(a.value.open, isEmpty);
    expect(a.frameRunning, isFalse);
    a.removeListener(listener);
  });

  testWidgets('senza pezzi pubblica a 1 Hz: tempo e silenzio si muovono', (
    tester,
  ) async {
    final a = _meter(tester);
    var notified = 0;
    void listener() => notified++;
    a.addListener(listener);
    final call = _begin(a);
    expect(notified, 1);
    await tester.pump(const Duration(milliseconds: 750));
    expect(notified, 1);
    await tester.pump(const Duration(milliseconds: 250));
    expect(notified, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(notified, 3);
    expect(
      a.value.current!.elapsed(tester.binding.clock.now()),
      const Duration(seconds: 2),
    );
    call.end(CallEnd.ok);
    a.removeListener(listener);
  });

  testWidgets('nessun timer senza ascoltatori', (tester) async {
    final a = _meter(tester);
    final call = _begin(a);
    expect(a.frameRunning, isFalse);
    for (var n = 1; n <= 10; n++) {
      call.onEvent(_piece(n));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(a.frameRunning, isFalse);
    // Fresh on read, no publication needed.
    expect(a.value.current!.outputTokens, 10);
    call.end(CallEnd.ok);
    expect(a.value.open, isEmpty);
    expect(a.frameRunning, isFalse);
  });

  testWidgets('togliere l\'ultimo ascoltatore ferma il timer', (tester) async {
    final a = _meter(tester);
    var notified = 0;
    void listener() => notified++;
    a.addListener(listener);
    final call = _begin(a);
    expect(a.frameRunning, isTrue);
    a.removeListener(listener);
    expect(a.frameRunning, isFalse);
    for (var n = 1; n <= 10; n++) {
      call.onEvent(_piece(n));
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(notified, 1);
    // A listener that comes back restarts it, in its own zone.
    a.addListener(listener);
    expect(a.frameRunning, isTrue);
    await tester.pump(const Duration(milliseconds: 250));
    expect(notified, 2);
    call.end(CallEnd.ok);
    await tester.pump(const Duration(milliseconds: 250));
    expect(a.frameRunning, isFalse);
    a.removeListener(listener);
  });

  testWidgets('il timer si spegne da solo quando l\'ultima chiamata chiude', (
    tester,
  ) async {
    final a = _meter(tester);
    var notified = 0;
    void listener() => notified++;
    a.addListener(listener);
    final call = _begin(a);
    await tester.pump(const Duration(milliseconds: 300));
    call.end(CallEnd.ok);
    // More than a frame since the last publication: the end goes out now.
    expect(notified, 2);
    expect(a.value.open, isEmpty);
    await tester.pump(const Duration(milliseconds: 250));
    expect(a.frameRunning, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(notified, 2);
    a.removeListener(listener);
  });

  testWidgets('nessun timer pendente a albero smontato', (tester) async {
    final a = _meter(tester);
    await tester.pumpWidget(
      ValueListenableBuilder<InferenceActivitySnapshot>(
        valueListenable: a,
        builder: (_, s, _) =>
            Text(s.busy ? 'busy' : 'idle', textDirection: TextDirection.ltr),
      ),
    );
    expect(find.text('idle'), findsOneWidget);
    final call = _begin(a);
    await tester.pump();
    expect(find.text('busy'), findsOneWidget);
    expect(a.frameRunning, isTrue);
    for (var n = 1; n <= 4; n++) {
      call.onEvent(_piece(n));
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pumpWidget(const SizedBox());
    expect(a.frameRunning, isFalse);
    await tester.pump(const Duration(seconds: 1));
    call.end(CallEnd.ok);
    // The test binding fails the test if a timer is still pending here.
  });

  // Under the fake clock only: the done of a bound stream used to be
  // handed back through the inner subscription's cancel future, which for
  // a finished `async*` is the SDK's shared null future — born in the
  // root zone, so its continuation ran outside the fake clock and the
  // consumer's `await for` never ended before the test did.
  testWidgets('bind: la fine di un async* arriva sotto l\'orologio finto', (
    tester,
  ) async {
    final scope = InferenceScope(ScopeKind.chat);
    Stream<int> gen() async* {
      yield 1;
      yield 2;
    }

    final got = <int>[];
    var ended = false;
    final consumer = () async {
      await for (final v in scope.bind(gen())) {
        got.add(v);
      }
      ended = true;
    }();
    await tester.pump();
    expect(got, [1, 2]);
    expect(ended, isTrue, reason: 'the done never reached the consumer');
    await consumer;
  });

  testWidgets(
    'bind: al break il finally gira nell\'ambito, prima di chi legge',
    (tester) async {
      final scope = InferenceScope(ScopeKind.chat);
      final order = <String>[];
      Stream<int> gen() async* {
        try {
          yield 1;
          yield 2;
        } finally {
          order.add('finally:${identical(InferenceScope.current, scope)}');
        }
      }

      var ended = false;
      final consumer = () async {
        await for (final _ in scope.bind(gen())) {
          break;
        }
        order.add('after');
        ended = true;
      }();
      await tester.pump();
      expect(ended, isTrue);
      expect(order, ['finally:true', 'after']);
      await consumer;
    },
  );
}
