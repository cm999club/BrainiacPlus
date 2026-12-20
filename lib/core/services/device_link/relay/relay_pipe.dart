import 'dart:async';
import 'dart:io';

/// Copia byte fra un socket TCP locale e un WebSocket del relay, nei due
/// sensi, finché uno dei due si chiude; poi chiude l'altro.
///
/// Solo frame binari: un frame di testo dal relay non ha significato su un
/// flusso e lo chiude. Completa quando entrambi sono chiusi.
Future<void> pipeRelay(Socket local, WebSocket remote) {
  final done = Completer<void>();
  var closed = false;
  StreamSubscription<List<int>>? fromLocal;
  StreamSubscription<dynamic>? fromRemote;

  void finish() {
    if (closed) return;
    closed = true;
    unawaited(fromLocal?.cancel());
    unawaited(fromRemote?.cancel());
    unawaited(remote.close().catchError((Object _) {}));
    local.destroy();
    if (!done.isCompleted) done.complete();
  }

  fromLocal = local.listen(
    (bytes) {
      if (closed) return;
      try {
        remote.add(bytes);
      } catch (_) {
        finish();
      }
    },
    onDone: finish,
    onError: (Object _) => finish(),
    cancelOnError: true,
  );
  fromRemote = remote.listen(
    (message) {
      if (closed) return;
      if (message is! List<int>) {
        finish();
        return;
      }
      try {
        local.add(message);
      } catch (_) {
        finish();
      }
    },
    onDone: finish,
    onError: (Object _) => finish(),
    cancelOnError: true,
  );
  return done.future;
}
