import 'dart:async';
import 'dart:isolate';

/// I lavori del browser fuori dall'isolate dell'interfaccia (spec
/// 2026-11-23 lettura in isolate): un isolate per lavoro, col tetto sul
/// tempo di lavoro. Ogni regola sul testo di una pagina era un'occasione di
/// tenere ferma l'app (DOS-LABEL-NEST, DOS-SCRUB-QUADRATIC, CONSOLE-FLOOD,
/// R16-DOS-BIG-SNAPSHOT…); qui una pagina può solo far metterci di più allo
/// strumento, e oltre il tetto il lavoro si uccide.

/// Il tetto del tempo di lavoro di un lavoro del browser. Una lettura normale
/// sta sotto il secondo (P95 nella §13 della spec madre); 10 s separano una
/// pagina pesante da una fatta per bloccare, e restano meno del tempo che
/// la persona aspetta prima di pensare che l'app sia ferma. L'attesa del
/// motore durante una domanda non conta: un motore lento non è una pagina
/// troppo pesante.
const kBrowserJobCap = Duration(seconds: 10);

/// Una domanda del lavoro all'isolate dell'interfaccia (per esempio i
/// verdetti dei campi segreti, che chiedono il motore). Una alla volta.
typedef BrowserJobAsk = Future<Object?> Function(Object? question);

/// Il corpo di un lavoro: una funzione top-level o statica, perché va
/// all'isolate. Gira in Dart puro: niente `dart:ui`.
typedef BrowserJobBody<I, R> = Future<R> Function(I input, BrowserJobAsk ask);

/// Com'è finito un lavoro.
sealed class BrowserJobEnd<R> {
  const BrowserJobEnd();
}

/// Finito, col suo valore e il tempo di lavoro (senza le attese).
final class BrowserJobDone<R> extends BrowserJobEnd<R> {
  final R value;
  final Duration work;
  const BrowserJobDone(this.value, this.work);
}

/// Ucciso al tetto ([kBrowserJobCap]).
final class BrowserJobOverCap<R> extends BrowserJobEnd<R> {
  const BrowserJobOverCap();
}

/// Un'eccezione nel corpo, un isolate morto, un messaggio che non si capisce:
/// vale come troppo pesante, mai come una lettura senza copertura (spec
/// §11.4).
final class BrowserJobFailed<R> extends BrowserJobEnd<R> {
  const BrowserJobFailed();
}

/// Annullato da chi l'ha avviato: per esempio da una lettura più nuova
/// (spec §11.3).
final class BrowserJobCancelled<R> extends BrowserJobEnd<R> {
  const BrowserJobCancelled();
}

/// Un lavoro avviato. Lo costruisce un [BrowserJobs]: [end] dice com'è
/// finito, e [cancel] lo ferma.
class BrowserJobRun<R> {
  BrowserJobRun(this.end, this._cancel);

  final Future<BrowserJobEnd<R>> end;
  final void Function() _cancel;

  /// Ferma il lavoro: [end] dà [BrowserJobCancelled], se non era già finito.
  void cancel() => _cancel();
}

/// Chi fa girare i lavori del browser.
abstract interface class BrowserJobs {
  /// Avvia [body] su [input]. [answer] risponde alle domande del lavoro,
  /// sull'isolate di chi chiama; senza [answer] una domanda fa fallire il
  /// lavoro.
  BrowserJobRun<R> start<I, R>(
    BrowserJobBody<I, R> body,
    I input, {
    Future<Object?> Function(Object? question)? answer,
  });
}

/// Un isolate per lavoro (spec §6, strada A).
class IsolateBrowserJobs implements BrowserJobs {
  const IsolateBrowserJobs({this.cap = kBrowserJobCap});

  final Duration cap;

  @override
  BrowserJobRun<R> start<I, R>(
    BrowserJobBody<I, R> body,
    I input, {
    Future<Object?> Function(Object? question)? answer,
  }) {
    final done = Completer<BrowserJobEnd<R>>();
    final port = RawReceivePort();
    final work = Stopwatch();
    Isolate? isolate;
    SendPort? toJob;
    Timer? timer;

    void finish(BrowserJobEnd<R> end) {
      if (done.isCompleted) return;
      timer?.cancel();
      work.stop();
      port.close();
      if (end is! BrowserJobDone<R>) {
        isolate?.kill(priority: Isolate.immediate);
      }
      done.complete(end);
    }

    // Il tetto è sul tempo di lavoro: il timer copre solo quello che resta.
    void arm() {
      timer?.cancel();
      final left = cap - work.elapsed;
      timer = Timer(
        left.isNegative ? Duration.zero : left,
        () => finish(BrowserJobOverCap<R>()),
      );
    }

    port.handler = (Object? message) {
      if (done.isCompleted) return;
      switch (message) {
        case _Hello(:final answers):
          toJob = answers;
        case _Ask(:final question):
          final reply = answer;
          final to = toJob;
          if (reply == null || to == null) {
            finish(BrowserJobFailed<R>());
            return;
          }
          timer?.cancel();
          work.stop();
          unawaited(() async {
            Object? a;
            try {
              a = await reply(question);
            } catch (_) {
              a = null;
            }
            if (done.isCompleted) return;
            work.start();
            arm();
            to.send(a);
          }());
        case _Done(:final value):
          if (value is R) {
            finish(BrowserJobDone<R>(value, work.elapsed));
          } else {
            finish(BrowserJobFailed<R>());
          }
        default:
          // _Fault, un errore (`onError`), l'uscita senza risultato
          // (`onExit`, null) o un messaggio che non si capisce.
          finish(BrowserJobFailed<R>());
      }
    };

    work.start();
    arm();
    Isolate.spawn<_Start>(
      _jobMain,
      _startOf(body, input, port.sendPort),
      onExit: port.sendPort,
      onError: port.sendPort,
      errorsAreFatal: true,
      debugName: 'browser-job',
    ).then((spawned) {
      isolate = spawned;
      if (done.isCompleted) spawned.kill(priority: Isolate.immediate);
    }, onError: (Object _) => finish(BrowserJobFailed<R>()));
    return BrowserJobRun<R>(
      done.future,
      () => finish(BrowserJobCancelled<R>()),
    );
  }
}

/// Lo stesso lavoro in linea, sull'isolate di chi chiama, senza tetto: per
/// i test, che così provano le stesse regole nei due modi (spec §8).
class InlineBrowserJobs implements BrowserJobs {
  const InlineBrowserJobs();

  @override
  BrowserJobRun<R> start<I, R>(
    BrowserJobBody<I, R> body,
    I input, {
    Future<Object?> Function(Object? question)? answer,
  }) {
    final done = Completer<BrowserJobEnd<R>>();
    final work = Stopwatch()..start();
    Future<Object?> ask(Object? question) async {
      final reply = answer;
      if (reply == null) throw StateError('nessuno risponde');
      work.stop();
      try {
        return await reply(question);
      } catch (_) {
        return null;
      } finally {
        work.start();
      }
    }

    () async {
      try {
        final value = await body(input, ask);
        if (!done.isCompleted) {
          done.complete(BrowserJobDone<R>(value, work.elapsed));
        }
      } catch (_) {
        if (!done.isCompleted) done.complete(BrowserJobFailed<R>());
      }
    }();
    return BrowserJobRun<R>(done.future, () {
      if (!done.isCompleted) done.complete(BrowserJobCancelled<R>());
    });
  }
}

// ── il protocollo con l'isolate ─────────────────────────────────────────────

final class _Start {
  const _Start(this.run, this.out);

  final Future<Object?> Function(BrowserJobAsk ask) run;
  final SendPort out;
}

/// Il messaggio d'avvio, in una funzione a parte: la chiusura deve portarsi
/// dietro solo il corpo e l'ingresso, non le porte e i timer di chi avvia
/// (che non passano a un altro isolate).
_Start _startOf<I, R>(BrowserJobBody<I, R> body, I input, SendPort out) =>
    _Start((ask) => body(input, ask), out);

final class _Hello {
  const _Hello(this.answers);
  final SendPort answers;
}

final class _Ask {
  const _Ask(this.question);
  final Object? question;
}

final class _Done {
  const _Done(this.value);
  final Object? value;
}

final class _Fault {
  const _Fault();
}

Future<void> _jobMain(_Start start) async {
  final answers = ReceivePort();
  final replies = StreamIterator<Object?>(answers);
  start.out.send(_Hello(answers.sendPort));
  Future<Object?> ask(Object? question) async {
    start.out.send(_Ask(question));
    if (!await replies.moveNext()) throw StateError('nessuna risposta');
    return replies.current;
  }

  Object message;
  try {
    message = _Done(await start.run(ask));
  } catch (_) {
    message = const _Fault();
  }
  Isolate.exit(start.out, message);
}
