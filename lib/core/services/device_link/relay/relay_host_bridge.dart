import 'dart:async';
import 'dart:io';

import 'relay_connect.dart';
import 'relay_pipe.dart';
import 'relay_protocol.dart';

/// Come sta il ponte del PC verso il punto d'incontro.
enum RelayHostState {
  /// Spento: nessun relay configurato o la porta dei telefoni è chiusa.
  off,

  /// Si sta collegando (o ricollegando dopo un errore).
  connecting,

  /// Collegato: i telefoni fuori casa arrivano.
  online,

  /// Il relay dice che la stanza è di un altro computer (403): niente
  /// tentativi finché la stanza non cambia.
  refused,
}

typedef RelayWebSocketConnect =
    Future<WebSocket> Function(Uri url, Map<String, String> headers);

typedef LocalDial = Future<Socket> Function(int port);

Future<WebSocket> _defaultConnect(Uri url, Map<String, String> headers) =>
    connectRelayWebSocket(url, headers: headers);

Future<Socket> _defaultDial(int port) =>
    Socket.connect(InternetAddress.loopbackIPv4, port);

/// Il ponte del PC: tiene il controllo verso la stanza e, a ogni telefono
/// che arriva, apre un flusso «accept» e una connessione a
/// `127.0.0.1:<porta>` del server dei telefoni, e copia i byte.
///
/// Il server vede una connessione locale qualunque: TLS, handshake, token e
/// limiti restano tutti suoi. Il ponte non legge niente di quello che passa.
class RelayHostBridge {
  RelayHostBridge({
    required this.endpoint,
    required this.hostKey,
    required this.localPort,
    RelayWebSocketConnect? connect,
    LocalDial? dial,
    this.backoff = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 16),
      Duration(seconds: 30),
      Duration(seconds: 60),
    ],
    this.pingInterval = const Duration(seconds: 25),
  }) : _connect = connect ?? _defaultConnect,
       _dial = dial ?? _defaultDial;

  final RelayEndpoint endpoint;
  final String hostKey;

  /// La porta locale del server dei telefoni adesso, o null se è chiusa.
  final int? Function() localPort;

  final RelayWebSocketConnect _connect;
  final LocalDial _dial;
  final List<Duration> backoff;
  final Duration pingInterval;

  var _state = RelayHostState.off;
  RelayHostState get state => _state;
  final _states = StreamController<RelayHostState>.broadcast();
  Stream<RelayHostState> get states => _states.stream;

  /// L'ultimo errore, per chi lo mostra: null quando è collegato.
  String? lastError;

  bool _running = false;
  WebSocket? _control;
  Timer? _retry;
  var _failures = 0;
  final Set<Future<void>> _streams = {};

  int get openStreams => _streams.length;

  Map<String, String> get _headers => {relayHostKeyHeader: hostKey};

  void _set(RelayHostState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  /// Comincia (o continua) a tenere il controllo collegato.
  void start() {
    if (_running) return;
    _running = true;
    _open();
  }

  /// Chiude il controllo e i flussi aperti.
  Future<void> stop() async {
    _running = false;
    _retry?.cancel();
    _retry = null;
    final control = _control;
    _control = null;
    await control?.close(WebSocketStatus.normalClosure);
    _set(RelayHostState.off);
  }

  Future<void> dispose() async {
    await stop();
    await _states.close();
  }

  Future<void> _open() async {
    if (!_running || _control != null) return;
    _set(RelayHostState.connecting);
    final WebSocket control;
    try {
      control = await _connect(endpoint.host, _headers);
    } catch (e) {
      lastError = '$e';
      if (_isRefusal(e)) {
        _running = false;
        _set(RelayHostState.refused);
        return;
      }
      _scheduleRetry();
      return;
    }
    if (!_running) {
      unawaited(control.close(WebSocketStatus.normalClosure));
      return;
    }
    _control = control;
    _failures = 0;
    lastError = null;
    control.pingInterval = pingInterval;
    _set(RelayHostState.online);
    control.listen(
      (message) {
        final stream = incomingStreamOf(message);
        if (stream != null) _accept(stream);
      },
      onDone: () => _lost(control),
      onError: (Object _) => _lost(control),
      cancelOnError: true,
    );
  }

  void _lost(WebSocket control) {
    if (!identical(_control, control)) return;
    _control = null;
    if (!_running) return;
    lastError = 'controllo chiuso (${control.closeCode})';
    // Sostituito da un'altra istanza della stessa app: si riprova piano.
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_running) return;
    _set(RelayHostState.connecting);
    final wait = backoff[_failures.clamp(0, backoff.length - 1)];
    _failures++;
    _retry?.cancel();
    _retry = Timer(wait, () {
      _retry = null;
      _open();
    });
  }

  void _accept(String stream) {
    final port = localPort();
    if (port == null || _streams.length >= relayMaxStreams) return;
    late final Future<void> run;
    run = _pipe(stream, port).whenComplete(() => _streams.remove(run));
    _streams.add(run);
  }

  Future<void> _pipe(String stream, int port) async {
    Socket? local;
    WebSocket? remote;
    try {
      local = await _dial(port);
      try {
        remote = await _connect(endpoint.accept(stream), _headers);
      } on RelayHttpStatus catch (e) {
        if (e.statusCode != 404) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        remote = await _connect(endpoint.accept(stream), _headers);
      }
    } catch (_) {
      local?.destroy();
      await remote?.close();
      return;
    }
    if (!_running) {
      local.destroy();
      await remote.close();
      return;
    }
    await pipeRelay(local, remote);
  }

  /// Un rifiuto definitivo: la stanza è di un'altra chiave.
  static bool _isRefusal(Object e) =>
      e is RelayHttpStatus && (e.statusCode == 401 || e.statusCode == 403);
}
