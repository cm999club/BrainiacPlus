import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Manda l'offerta al computer dentro la sessione già aperta e ne riporta
/// la risposta. Lancia se la sessione non c'è.
typedef DirectSignal = Future<String> Function(String offer);

/// Crea il collegamento WebRTC. Iniettabile: i test non hanno libwebrtc.
typedef PeerFactory =
    Future<RTCPeerConnection> Function(Map<String, dynamic> configuration);

/// La strada diretta fra telefono e computer (tappa 3), lato telefono.
///
/// L'offerta viaggia dentro la sessione dati, già autenticata da token e
/// impronta; il computer risponde con `brainiac-gateway p2p`. Poi ogni
/// connessione al ponte locale (`127.0.0.1:<porta>`) diventa un canale
/// dati, che il computer porta alla sua porta dei telefoni: dentro ci sono
/// gli stessi byte TLS, quindi il pinning resta com'è.
///
/// Se la strada non si apre (nessuna sessione, NAT che non la lascia
/// passare), per un minuto non si riprova: il telefono resta sul punto
/// d'incontro, senza un'offerta a ogni tentativo.
class PhoneDirectLink {
  PhoneDirectLink({
    required this.signal,
    PeerFactory? createPeer,
    this.stun = const ['stun:stun.cloudflare.com:3478'],
    this.gatherTimeout = const Duration(seconds: 5),
    this.connectTimeout = const Duration(seconds: 10),
    this.cooldown = const Duration(minutes: 1),
    DateTime Function()? now,
  }) : _createPeer = createPeer ?? createPeerConnection,
       _now = now ?? DateTime.now;

  final DirectSignal signal;
  final List<String> stun;
  final Duration gatherTimeout;
  final Duration connectTimeout;
  final Duration cooldown;
  final PeerFactory _createPeer;
  final DateTime Function() _now;

  RTCPeerConnection? _peer;
  ServerSocket? _server;
  Future<int?>? _opening;
  DateTime? _failedAt;
  var _nextChannel = 0;

  /// Perché l'ultima volta non si è aperta, per i log e i test.
  Object? lastFailure;

  /// La porta del ponte locale, aperta se serve; null se la strada diretta
  /// adesso non c'è.
  Future<int?> localPort() {
    if (_server case final server? when _peer != null) {
      return Future.value(server.port);
    }
    if (_failedAt case final at? when _now().difference(at) < cooldown) {
      return Future.value(null);
    }
    return _opening ??= _open().whenComplete(() {
      _opening = null;
    });
  }

  Future<int?> _open() async {
    RTCPeerConnection? peer;
    try {
      peer = await _createPeer({
        'iceServers': [
          {'urls': stun},
        ],
      });
      final connected = Completer<void>();
      // Può fallire prima che qualcuno lo aspetti (il computer sta ancora
      // rispondendo, o il tentativo è già finito): l'errore lo legge l'await
      // più sotto, e se non ci si arriva non deve girare per l'app.
      connected.future.ignore();
      peer.onConnectionState = (state) {
        switch (state) {
          case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
            if (!connected.isCompleted) connected.complete();
          case RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
              RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
              RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
            if (!connected.isCompleted) {
              connected.completeError(StateError('$state'));
            } else {
              unawaited(_drop());
            }
          default:
        }
      };
      final gathered = Completer<void>();
      peer.onIceGatheringState = (state) {
        if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
            !gathered.isCompleted) {
          gathered.complete();
        }
      };
      // Senza un canale l'offerta non porta la parte dei dati. Il computer
      // non lo porta da nessuna parte: il nome «boot» lo dice.
      await peer.createDataChannel('boot', RTCDataChannelInit());
      final offer = await peer.createOffer();
      await peer.setLocalDescription(offer);
      // Niente trickle: un giro solo dentro la sessione. Scaduto il tempo,
      // si manda quello che c'è.
      await gathered.future.timeout(gatherTimeout, onTimeout: () {});
      final local = await peer.getLocalDescription();
      final sdp = local?.sdp;
      if (sdp == null) throw StateError('nessuna offerta');
      final answer = await signal(sdp);
      await peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
      await connected.future.timeout(connectTimeout);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _peer = peer;
      _server = server;
      _failedAt = null;
      server.listen(_onLocal);
      return server.port;
    } on Object catch (e) {
      lastFailure = e;
      _failedAt = _now();
      await peer?.close();
      return null;
    }
  }

  Future<void> _onLocal(Socket socket) async {
    final peer = _peer;
    if (peer == null) {
      socket.destroy();
      return;
    }
    try {
      final channel = await peer.createDataChannel(
        'c${_nextChannel++}',
        RTCDataChannelInit()..ordered = true,
      );
      await pipeDirectChannel(socket, channel);
    } on Object {
      socket.destroy();
    }
  }

  Future<void> _drop() async {
    final peer = _peer;
    final server = _server;
    _peer = null;
    _server = null;
    await server?.close();
    await peer?.close();
  }

  /// Chiude la strada diretta (telefono scollegato, app in chiusura).
  Future<void> close() async {
    _failedAt = null;
    await _drop();
  }
}

/// Byte per messaggio: 16 KiB, quello che ogni pila SCTP legge.
const directChunk = 16 * 1024;

/// Oltre questo, il socket locale aspetta che il canale si svuoti.
const directHighWater = 1024 * 1024;

/// Porta i byte di [socket] in [channel] e indietro, con la contropressione:
/// il socket si ferma quando il canale ha troppo in coda. Finisce quando
/// uno dei due si chiude, e chiude l'altro.
Future<void> pipeDirectChannel(Socket socket, RTCDataChannel channel) async {
  final open = Completer<void>();
  final closed = Completer<void>();
  void finish() {
    if (!closed.isCompleted) closed.complete();
  }

  channel.onDataChannelState = (state) {
    if (state == RTCDataChannelState.RTCDataChannelOpen) {
      if (!open.isCompleted) open.complete();
    } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
      if (!open.isCompleted) open.completeError(StateError('chiuso'));
      finish();
    }
  };
  if (channel.state == RTCDataChannelState.RTCDataChannelOpen &&
      !open.isCompleted) {
    open.complete();
  }
  await open.future.timeout(const Duration(seconds: 10));

  channel.onMessage = (message) {
    if (message.isBinary) socket.add(message.binary);
  };
  channel.bufferedAmountLowThreshold = directHighWater ~/ 4;
  StreamSubscription<Uint8List>? sub;
  channel.onBufferedAmountLow = (_) {
    if (sub?.isPaused ?? false) sub?.resume();
  };
  sub = socket.listen(
    (data) {
      for (var off = 0; off < data.length; off += directChunk) {
        final end = off + directChunk < data.length
            ? off + directChunk
            : data.length;
        unawaited(
          channel
              .send(
                RTCDataChannelMessage.fromBinary(
                  Uint8List.sublistView(data, off, end),
                ),
              )
              .catchError((Object _) => finish()),
        );
      }
      if ((channel.bufferedAmount ?? 0) > directHighWater) sub?.pause();
    },
    onDone: finish,
    onError: (Object _) => finish(),
    cancelOnError: true,
  );
  await closed.future;
  await sub.cancel();
  socket.destroy();
  await channel.close();
}
