import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Avvia `brainiac-gateway p2p`. Iniettabile: i test danno un processo finto.
typedef P2pStarter = Future<Process> Function(String exe, List<String> args);

/// Il lato PC della strada diretta (tappa 3): passa l'offerta WebRTC di un
/// telefono a `brainiac-gateway p2p` e restituisce la risposta.
///
/// Il processo parte alla prima offerta e resta finché c'è l'app; se muore,
/// la prossima offerta lo riavvia. Ogni telefono ha un collegamento solo:
/// un'offerta nuova chiude quello di prima. I canali arrivano alla porta dei
/// telefoni sul loopback con gli stessi byte TLS: qui non passa traffico.
class P2pHost {
  P2pHost({
    required this.binary,
    required this.port,
    P2pStarter? start,
    this.answerTimeout = const Duration(seconds: 10),
  }) : _start = start ?? ((exe, args) => Process.start(exe, args));

  final String binary;
  final int Function() port;
  final Duration answerTimeout;
  final P2pStarter _start;

  Process? _process;
  Future<Process>? _starting;
  final _waiting = <String, Completer<String>>{};

  /// Lo stato dei collegamenti, per chi vuole mostrarlo: (id, stato).
  final _states = StreamController<(String, String)>.broadcast();
  Stream<(String, String)> get states => _states.stream;

  Future<Process> _ensure() {
    if (_process case final p?) return Future.value(p);
    return _starting ??= _launch().whenComplete(() {
      _starting = null;
    });
  }

  Future<Process> _launch() async {
    final process = await _start(binary, ['p2p', '--port', '${port()}']);
    _process = process;
    // stderr si butta: le righe utili arrivano su stdout come errori.
    unawaited(process.stderr.drain<void>());
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: () => _onExit(process));
    return process;
  }

  void _onExit(Process process) {
    if (!identical(_process, process)) return;
    _process = null;
    for (final waiting in _waiting.values) {
      if (!waiting.isCompleted) {
        waiting.completeError(const P2pException('il processo si è chiuso'));
      }
    }
    _waiting.clear();
  }

  void _onLine(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, Object?>) return;
    final id = decoded['id'];
    if (id is! String) return;
    switch (decoded['t']) {
      case 'answer':
        final sdp = decoded['sdp'];
        if (sdp is String) _waiting.remove(id)?.complete(sdp);
      case 'error':
        final error = decoded['error'];
        _waiting
            .remove(id)
            ?.completeError(P2pException(error is String ? error : 'errore'));
      case 'state':
        final state = decoded['state'];
        // Una riga può arrivare ancora dopo [dispose].
        if (state is String && !_states.isClosed) _states.add((id, state));
    }
  }

  void _send(Process process, Map<String, Object?> message) {
    process.stdin.writeln(jsonEncode(message));
  }

  /// La risposta completa all'offerta del telefono [id].
  Future<String> answer(String id, String offer) async {
    final process = await _ensure();
    // Un collegamento per telefono: quello di prima si chiude.
    _waiting.remove(id)?.completeError(const P2pException('sostituita'));
    _send(process, {'t': 'close', 'id': id});
    final waiting = Completer<String>();
    _waiting[id] = waiting;
    _send(process, {'t': 'offer', 'id': id, 'sdp': offer});
    return waiting.future.timeout(
      answerTimeout,
      onTimeout: () {
        if (identical(_waiting[id], waiting)) _waiting.remove(id);
        throw const P2pException('nessuna risposta in tempo');
      },
    );
  }

  /// Chiude il collegamento diretto del telefono [id] (scollegato).
  void close(String id) {
    if (_process case final p?) _send(p, {'t': 'close', 'id': id});
  }

  /// Chiude stdin: il processo chiude tutto ed esce.
  Future<void> dispose() async {
    final process = _process;
    _process = null;
    await _states.close();
    if (process == null) return;
    await process.stdin.close();
    final code = await process.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    if (code == -1) return;
  }
}

class P2pException implements Exception {
  const P2pException(this.message);
  final String message;
  @override
  String toString() => 'P2pException: $message';
}
