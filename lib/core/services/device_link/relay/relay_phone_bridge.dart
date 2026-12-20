import 'dart:async';
import 'dart:io';

import 'relay_connect.dart';
import 'relay_pipe.dart';
import 'relay_protocol.dart';

typedef RelayPhoneConnect = Future<WebSocket> Function(Uri url);

Future<WebSocket> _defaultConnect(Uri url) => connectRelayWebSocket(url);

/// Il ponte del telefono: una porta su `127.0.0.1` che il client di sempre
/// prova per ultima; ogni connessione diventa un flusso verso la stanza del
/// PC sul punto d'incontro.
///
/// Il client ci parla in TLS con l'impronta del QR come a ogni altro
/// indirizzo: il pinning guarda il certificato, non il nome. Il ponte copia
/// byte cifrati e basta.
class RelayPhoneBridge {
  RelayPhoneBridge(this.endpoint, {RelayPhoneConnect? connect})
    : _connect = connect ?? _defaultConnect;

  final RelayEndpoint endpoint;
  final RelayPhoneConnect _connect;

  ServerSocket? _server;
  Future<int>? _starting;

  /// Perché l'ultimo flusso non si è aperto. Null dopo un flusso riuscito.
  Object? lastFailure;

  /// Vero se l'ultimo tentativo ha trovato la stanza senza PC: l'app sul
  /// computer è chiusa, o non raggiunge il punto d'incontro.
  bool get hostOffline =>
      lastFailure is RelayHttpStatus &&
      (lastFailure! as RelayHttpStatus).statusCode == 503;

  /// La porta locale, aperta la prima volta che serve.
  Future<int> start() {
    final server = _server;
    if (server != null) return Future.value(server.port);
    return _starting ??= _bind();
  }

  Future<int> _bind() async {
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen(_onLocal, onError: (Object _) {});
      return server.port;
    } finally {
      _starting = null;
    }
  }

  Future<void> _onLocal(Socket local) async {
    final WebSocket remote;
    try {
      remote = await _connect(endpoint.connect);
    } catch (e) {
      lastFailure = e;
      local.destroy();
      return;
    }
    lastFailure = null;
    await pipeRelay(local, remote);
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close();
  }
}
