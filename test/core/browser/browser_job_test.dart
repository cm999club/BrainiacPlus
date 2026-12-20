import 'dart:async';
import 'dart:isolate';

import 'package:brainiac_plus/core/browser/browser_job.dart';
import 'package:flutter_test/flutter_test.dart';

// Spec 2026-11-23 lettura in isolate (§7, §11): i lavori del browser girano
// in un isolate a parte, col tetto sul tempo di lavoro. I corpi sono
// funzioni top-level: vanno all'isolate.

Future<int> _double(int n, BrowserJobAsk ask) async => n * 2;

Future<int> _asks(int n, BrowserJobAsk ask) async {
  final a = await ask(n);
  return (a as int) + 1;
}

Future<int> _throws(int n, BrowserJobAsk ask) async => throw StateError('no');

Future<int> _spins(int n, BrowserJobAsk ask) async {
  var x = n;
  while (x >= 0) {
    x = (x * 31 + 7) & 0xFFFF;
  }
  return x;
}

Future<bool> _backtracks(int n, BrowserJobAsk ask) async =>
    RegExp(r'^(a+)+$').hasMatch('${'a' * 40}b');

/// [ms] millisecondi di lavoro di questo isolate.
void _busy(int ms) {
  final sw = Stopwatch()..start();
  while (sw.elapsedMilliseconds < ms) {}
}

/// 400 ms di lavoro, una domanda, altri [n] ms di lavoro.
Future<int> _workAskWork(int n, BrowserJobAsk ask) async {
  _busy(400);
  final a = await ask(n);
  _busy(n);
  return a as int;
}

/// Un messaggio ogni 5 ms su [out], senza fine.
Future<int> _ticks(SendPort out, BrowserJobAsk ask) async {
  var i = 0;
  while (i >= 0) {
    _busy(5);
    out.send(i++);
  }
  return i;
}

Future<int> _killsItself(int n, BrowserJobAsk ask) async {
  Isolate.current.kill(priority: Isolate.immediate);
  await Completer<void>().future;
  return n;
}

void main() {
  for (final (name, jobs) in [
    ('isolate', const IsolateBrowserJobs() as BrowserJobs),
    ('in linea', const InlineBrowserJobs()),
  ]) {
    group(name, () {
      test('un corpo che risponde: finito, col suo valore', () async {
        final end = await jobs.start(_double, 21).end;
        expect(end, isA<BrowserJobDone<int>>().having((e) => e.value, 'v', 42));
      });

      test('una domanda e la sua risposta', () async {
        final end = await jobs
            .start(_asks, 5, answer: (q) async => (q as int) * 10)
            .end;
        expect(end, isA<BrowserJobDone<int>>().having((e) => e.value, 'v', 51));
      });

      test('un corpo che lancia: fallito', () async {
        expect(await jobs.start(_throws, 1).end, isA<BrowserJobFailed<int>>());
      });

      test('una domanda senza nessuno che risponde: fallito', () async {
        expect(await jobs.start(_asks, 1).end, isA<BrowserJobFailed<int>>());
      });
    });
  }

  group('il tetto (spec §7.4, §11.1)', () {
    const capped = IsolateBrowserJobs(cap: Duration(milliseconds: 300));

    test('un ciclo stretto si uccide al tetto', () async {
      final sw = Stopwatch()..start();
      final end = await capped.start(_spins, 7).end;
      expect(end, isA<BrowserJobOverCap<int>>());
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('una RegExp che torna indietro si uccide al tetto', () async {
      final sw = Stopwatch()..start();
      final end = await capped.start(_backtracks, 0).end;
      expect(end, isA<BrowserJobOverCap<bool>>());
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    // DEV B+, §11.1: uccidere davvero. Dopo il tetto il lavoro non gira
    // più: niente CPU, niente messaggi.
    test('un lavoro ucciso al tetto smette davvero di girare', () async {
      final ticks = ReceivePort();
      var count = 0;
      ticks.listen((_) => count++);
      final end = await capped.start(_ticks, ticks.sendPort).end;
      expect(end, isA<BrowserJobOverCap<int>>());
      expect(count, greaterThan(0));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final atKill = count;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(count, atKill);
      ticks.close();
    });

    // L'attesa del motore non è lavoro della pagina: un motore lento non
    // deve far dire «troppo pesante».
    test('l\'attesa di una risposta non conta', () async {
      final end =
          await const IsolateBrowserJobs(cap: Duration(milliseconds: 1000))
              .start(
                _workAskWork,
                300,
                answer: (q) async {
                  await Future<void>.delayed(
                    const Duration(milliseconds: 1500),
                  );
                  return 9;
                },
              )
              .end;
      expect(end, isA<BrowserJobDone<int>>().having((e) => e.value, 'v', 9));
    });

    test('il lavoro prima e dopo una domanda si somma', () async {
      final end = await const IsolateBrowserJobs(
        cap: Duration(milliseconds: 1000),
      ).start(_workAskWork, 900, answer: (q) async => 9).end;
      expect(end, isA<BrowserJobOverCap<int>>());
    });

    test('un lavoro finito dice quanto ha lavorato', () async {
      final end = await const IsolateBrowserJobs()
          .start(
            _workAskWork,
            100,
            answer: (q) async {
              await Future<void>.delayed(const Duration(milliseconds: 800));
              return 1;
            },
          )
          .end;
      final work = (end as BrowserJobDone<int>).work;
      expect(work, greaterThanOrEqualTo(const Duration(milliseconds: 500)));
      expect(work, lessThan(const Duration(milliseconds: 1300)));
    });
  });

  group('annullo e morte', () {
    test('annullato durante una domanda; la risposta tardi si perde', () async {
      final asked = Completer<void>();
      final release = Completer<Object?>();
      final run = const IsolateBrowserJobs().start(
        _asks,
        1,
        answer: (q) {
          asked.complete();
          return release.future;
        },
      );
      await asked.future;
      run.cancel();
      expect(await run.end, isA<BrowserJobCancelled<int>>());
      release.complete(3);
      await pumpEventQueue();
      final next = await const IsolateBrowserJobs().start(_double, 4).end;
      expect(next, isA<BrowserJobDone<int>>().having((e) => e.value, 'v', 8));
    });

    test('annullato in linea: finisce subito come annullato', () async {
      final release = Completer<Object?>();
      final run = const InlineBrowserJobs().start(
        _asks,
        1,
        answer: (q) => release.future,
      );
      run.cancel();
      expect(await run.end, isA<BrowserJobCancelled<int>>());
      release.complete(3);
    });

    test('un isolate che muore senza risultato: fallito', () async {
      final end = await const IsolateBrowserJobs().start(_killsItself, 1).end;
      expect(end, isA<BrowserJobFailed<int>>());
    });
  });
}
