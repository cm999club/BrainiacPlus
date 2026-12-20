import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/services/audio_handshake.dart';
import '../../core/services/device_link/device_link_protocol.dart'
    show sessionCallFrame, sessionErrorFrame, sessionHello, sessionResultFrame;
import '../../core/services/device_link/link_identity.dart';
import '../../core/services/device_link/linked_device.dart';
import '../../core/services/device_link/local_name.dart';
import '../../core/services/device_link/relay/relay_address.dart';
import '../../core/services/device_pairing.dart' show isTailnetAddress;
import 'phone_audio_sender.dart';
import '../settings/settings_paths.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Un rifiuto del computer (o della rete) a una chiamata. [code] è il
/// vocabolario che il desktop usa (`busy`, `badProject`…) più due del
/// telefono: `offline` (nessuna sessione aperta) e `timeout` (il computer
/// non ha risposto in tempo).
class PhoneApiException implements Exception {
  final String code;
  final String reason;

  const PhoneApiException(this.code, this.reason);

  @override
  String toString() => 'PhoneApiException($code: $reason)';
}

typedef PhoneEvent = ({String event, Map<String, Object?> data});

/// La strada di un indirizzo del collegamento, per dire alla persona che
/// cosa il telefono sta provando: la Wi-Fi di casa, il nome `.local`, la
/// tailnet, la strada diretta o il punto d'incontro.
enum LinkRoute { home, localName, tailnet, direct, relay }

LinkRoute linkRouteOf(String host, int port) {
  if (isRelayMarker(host, port)) return LinkRoute.relay;
  if (isDirectMarker(host, port)) return LinkRoute.direct;
  if (isLocalName(host)) return LinkRoute.localName;
  if (isTailnetAddress(host)) return LinkRoute.tailnet;
  return LinkRoute.home;
}

/// A che punto è il collegamento, oltre a «su» o «giù»: quale strada sta
/// provando adesso ([route]), oppure quando riprova da solo ([retryAt]).
/// Tutti e due null: non sta provando e non riproverà (collegato, chiuso, o
/// un no che chiede un QR).
class LinkProgress {
  final LinkRoute? route;
  final DateTime? retryAt;

  /// Le strade del giro, nell'ordine in cui le prova.
  final List<LinkRoute> routes;

  const LinkProgress.trying(LinkRoute this.route, this.routes) : retryAt = null;
  const LinkProgress.waiting(DateTime this.retryAt, this.routes) : route = null;
  const LinkProgress.idle() : route = null, retryAt = null, routes = const [];

  bool get trying => route != null;
}

/// La sessione dati del telefono verso il suo computer: richieste e
/// risposte JSON ed eventi spinti, sullo stesso `:9465` TLS dell'audio ma
/// su un socket suo, autenticato col token del dispositivo.
///
/// Come l'audio, parla solo col computer di cui ha l'impronta: senza
/// impronta non si collega, con un'impronta diversa il TLS si rompe prima
/// che il token parta. Cade e torna da sola (1, 2, 4… fino a 30 s) finché
/// non la si chiude, tranne quando il computer ha scollegato questo
/// telefono o ha mostrato un certificato diverso: lì riprovare non serve,
/// serve un QR.
class PhoneSessionClient {
  /// Il computer c'è (risponde con un rifiuto TCP) ma la porta è chiusa:
  /// BrainiacPlus non gira.
  static const refusedReason =
      'Il computer è acceso, ma BrainiacPlus è chiuso: aprilo sul computer.';

  /// Porta chiusa per tutto un minuto di giri: o il telefono è stato
  /// scollegato, o BrainiacPlus è chiuso da un pezzo. Il client non le
  /// distingue: il motivo dice entrambe le cose, e cosa fare per ognuna.
  static const unlinkedReason =
      'Il computer non risponde a questo telefono: o BrainiacPlus è chiuso, o '
      'il telefono è stato scollegato. Se è scollegato, inquadra di nuovo il '
      'QR; se BrainiacPlus è chiuso, aprilo sul computer.';

  /// Quanti giri di porta chiusa di fila prima di smettere da soli: con il
  /// backoff di default sono circa un minuto, così un computer che si
  /// riaccende piano non resta fuori.
  static const maxRefusedRounds = 7;

  /// La connessione sicura non si è fatta, senza che l'impronta sia cambiata.
  static const tlsReason =
      'La connessione sicura col computer non è riuscita: riprova. Se continua, '
      'inquadra di nuovo il QR.';

  PhoneSessionClient({
    this.callTimeout = const Duration(seconds: 10),
    this.connectTimeout = const Duration(seconds: 5),
    this.backoff = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 16),
      Duration(seconds: 30),
    ],
    this.httpClientFactory = HttpClient.new,
    AppLocalizations Function()? l10n,
  }) : _l10n = l10n;

  /// Le parole dei motivi: la lingua dell'app, italiano senza.
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  /// Costruisce l'[HttpClient] di ogni tentativo; i test lo sostituiscono
  /// per contare le chiusure. Il factory DEVE passare `context` al client:
  /// è il contesto senza radici fidate che fa arrivare ogni certificato a
  /// `badCertificateCallback`; ignorarlo salta il pinning dell'impronta.
  @visibleForTesting
  final HttpClient Function({SecurityContext? context}) httpClientFactory;

  /// Quanto aspetta una risposta prima di dire `timeout`.
  final Duration callTimeout;

  /// Quanto aspetta un indirizzo silenzioso (connessione e handshake).
  final Duration connectTimeout;

  /// Le attese fra un tentativo e l'altro; l'ultima si ripete.
  final List<Duration> backoff;

  final _events = StreamController<PhoneEvent>.broadcast();
  final _connected = StreamController<bool>.broadcast();
  final _reasons = StreamController<String?>.broadcast();
  final _progress = StreamController<LinkProgress>.broadcast();
  final _pending = <int, Completer<Map<String, Object?>>>{};

  WebSocket? _socket;
  var _nextId = 0;
  var _isConnected = false;
  var _closed = false;
  var _attemptSerial = 0;
  Timer? _retry;
  var _retries = 0;
  // Giri di fila con la porta chiusa su tutti gli indirizzi.
  var _refusedRounds = 0;

  ({
    String host,
    int port,
    List<({String host, int port})> alternates,
    String deviceId,
    String token,
    String? fingerprint,
  })?
  _target;

  /// Perché non è collegato, detto per una persona; null se lo è o non ha
  /// ancora provato.
  String? refusalReason;
  HandshakeRefusal? refusal;

  /// L'ultimo tentativo ha trovato un certificato diverso da quello del QR.
  bool pinMismatch = false;

  bool get isConnected => _isConnected;

  /// L'indirizzo del computer su cui la sessione è aperta adesso, null se
  /// non lo è: gli invii di file aprono il loro socket lì, senza rifare il
  /// giro degli indirizzi.
  ({String host, int port})? get connectedAddress =>
      _isConnected ? _address : null;
  ({String host, int port})? _address;

  /// Risponde alle richieste che il desktop fa al telefono (`phone.*`).
  /// Un [PhoneApiException] è un rifiuto con il suo codice; ogni altra
  /// eccezione diventa `internal`, senza dettagli. Senza gestore ogni
  /// richiesta è `unknownMethod`.
  Future<Map<String, Object?>> Function(
    String method,
    Map<String, Object?> params,
  )?
  requestHandler;

  /// Gli eventi spinti dal computer (`chat.delta`, `focus.changed`…).
  Stream<PhoneEvent> get events => _events.stream;

  /// Vero quando la sessione si apre, falso quando cade.
  Stream<bool> get connected => _connected.stream;

  /// Il motivo di ogni giro di tentativi (anche quelli automatici), così chi
  /// mostra lo stato lo vede senza aspettare un tocco.
  Stream<String?> get reasons => _reasons.stream;

  /// Ogni strada che prova e ogni attesa prima del giro seguente, anche dei
  /// giri automatici: chi mostra lo stato vede che il telefono lavora.
  Stream<LinkProgress> get progress => _progress.stream;

  /// La strada della sessione aperta, null se non lo è.
  LinkRoute? get connectedRoute {
    final a = connectedAddress;
    return a == null ? null : linkRouteOf(a.host, a.port);
  }

  void _report(LinkProgress p) {
    if (!_progress.isClosed) _progress.add(p);
  }

  /// Apre la sessione. Prova [host]:[port] e poi gli [alternates] in ordine
  /// (tailnet e rete di casa dello stesso computer); il primo che risponde
  /// resta. Falso con un motivo in [refusalReason]; se il motivo non è
  /// definitivo, continua a riprovare da sola.
  Future<bool> connect({
    required String host,
    required int port,
    List<({String host, int port})> alternates = const [],
    required String deviceId,
    required String token,
    required String? fingerprint,
  }) async {
    if (_closed) return false;
    _retry?.cancel();
    _retries = 0;
    _refusedRounds = 0;
    _target = (
      host: host,
      port: port,
      alternates: alternates,
      deviceId: deviceId,
      token: token,
      fingerprint: fingerprint,
    );
    await _dropSocket();
    return _attempt();
  }

  /// Una richiesta al computer. Risponde con il risultato o lancia
  /// [PhoneApiException]: `offline` se la sessione non c'è, `timeout` se il
  /// computer non risponde, altrimenti il codice che ha dato.
  ///
  /// [timeout] sostituisce [callTimeout] per le richieste che sul computer
  /// lavorano a lungo (`project.create`).
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> params = const {},
    Duration? timeout,
  ]) async {
    final socket = _socket;
    if (!_isConnected || socket == null) {
      throw PhoneApiException('offline', _t.pscUnreachable);
    }
    final id = ++_nextId;
    final answer = Completer<Map<String, Object?>>();
    _pending[id] = answer;
    try {
      socket.add(jsonEncode(sessionCallFrame(id, method, params)));
    } catch (_) {
      _pending.remove(id);
      throw PhoneApiException('offline', _t.pscUnreachable);
    }
    return answer.future.timeout(
      timeout ?? callTimeout,
      onTimeout: () {
        _pending.remove(id);
        throw PhoneApiException('timeout', _t.pscTimeout);
      },
    );
  }

  /// Lascia la sessione col computer senza chiudere il client: niente più
  /// tentativi, il socket chiuso. Si riapre con [connect].
  Future<void> disconnect() async {
    if (_closed) return;
    _retry?.cancel();
    _retries = 0;
    _refusedRounds = 0;
    _attemptSerial++;
    _report(const LinkProgress.idle());
    await _dropSocket();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _attemptSerial++;
    await _dropSocket();
    await _events.close();
    await _connected.close();
    await _reasons.close();
    await _progress.close();
  }

  // ---------------------------------------------------------------------

  /// Un giro di indirizzi. Vero se la sessione è aperta.
  Future<bool> _attempt() async {
    final target = _target;
    if (target == null || _closed) return false;
    final serial = ++_attemptSerial;
    refusal = null;
    refusalReason = null;
    pinMismatch = false;

    final fingerprint = target.fingerprint;
    if (fingerprint == null) {
      // Come l'audio: un collegamento senza impronta non porta il token a
      // un certificato qualsiasi.
      refusalReason = _t.pasRelink(kSettingsLinkPhone);
      _report(const LinkProgress.idle());
      return false;
    }

    final addresses = [
      (host: target.host, port: target.port),
      for (final a in target.alternates)
        if (a.host != target.host || a.port != target.port) a,
    ];
    var terminal = false;
    String? unreachable;
    var refusedHere = 0;
    var tlsHere = false;
    var refusedAll = false;
    final routes = [for (final a in addresses) linkRouteOf(a.host, a.port)];
    for (final address in addresses) {
      if (_closed || serial != _attemptSerial) return false;
      _report(
        LinkProgress.trying(linkRouteOf(address.host, address.port), routes),
      );
      final outcome = await _tryOne(
        address,
        target.deviceId,
        target.token,
        fingerprint,
        serial,
      );
      if (outcome == _Outcome.opened) {
        _retries = 0;
        _refusedRounds = 0;
        _report(const LinkProgress.idle());
        return true;
      }
      if (_closed || serial != _attemptSerial) return false;
      if (outcome == _Outcome.answeredNo) {
        // Il computer ha risposto di no: gli altri indirizzi portano allo
        // stesso computer e alla stessa risposta.
        terminal = refusal == HandshakeRefusal.unknownDevice;
        break;
      }
      if (outcome == _Outcome.wrongComputer) {
        terminal = true;
        break;
      }
      switch (outcome) {
        case _Outcome.refused:
          refusedHere++;
        case _Outcome.tlsFailed:
          tlsHere = true;
        default:
          // Provato anche il punto d'incontro: il motivo è il suo, che vale
          // in casa e fuori. «Stessa Wi-Fi» di un indirizzo di casa, detto
          // a chi è fuori coi dati, mandava a cercare il guasto sbagliato.
          if (isRelayMarker(address.host, address.port)) {
            unreachable = unreachableReason(address.host, address.port, _t);
          } else {
            unreachable ??= unreachableReason(address.host, address.port, _t);
          }
      }
    }
    // Il motivo più preciso che ha vinto: porta chiusa su tutti gli indirizzi,
    // poi TLS, poi rete (Wi-Fi, punto d'incontro).
    refusedAll = refusedHere == addresses.length;
    _refusedRounds = refusedAll ? _refusedRounds + 1 : 0;
    if (refusedAll && _refusedRounds >= maxRefusedRounds) terminal = true;
    final reason = refusedAll
        ? (terminal ? _t.pscUnlinked : _t.pscRefused)
        : tlsHere
        ? _t.pscTls
        : unreachable;
    refusalReason ??= reason;
    if (!_reasons.isClosed) _reasons.add(refusalReason);
    if (terminal) {
      _report(const LinkProgress.idle());
    } else {
      _scheduleRetry(routes);
    }
    return false;
  }

  Future<_Outcome> _tryOne(
    ({String host, int port}) address,
    String deviceId,
    String token,
    String fingerprint,
    int serial,
  ) async {
    final resolved = await resolveLinkAddress(address.host, address.port);
    if (resolved == null) return _Outcome.unreachable;
    final host = resolved.host.contains(':')
        ? '[${resolved.host}]'
        : resolved.host;
    var mismatch = false;
    final client =
        httpClientFactory(context: SecurityContext(withTrustedRoots: false))
          ..badCertificateCallback = (cert, _, _) {
            final ok = deviceTokensMatch(
              certFingerprint(cert.der),
              fingerprint,
            );
            if (!ok) mismatch = true;
            return ok;
          };
    // Il client si chiude a ogni uscita. Dopo l'upgrade il socket è
    // staccato dal pool (`HttpClientResponse.detachSocket` lo toglie), quindi
    // chiuderlo non taglia il WebSocket aperto.
    var force = false;
    try {
      WebSocket socket;
      try {
        socket = await WebSocket.connect(
          'wss://$host:${resolved.port}',
          customClient: client,
        ).timeout(connectTimeout);
      } catch (e) {
        // Un tentativo fallito può avere ancora una connessione a metà.
        force = true;
        if (mismatch) {
          pinMismatch = true;
          refusalReason = _t.pasWrongPc;
          return _Outcome.wrongComputer;
        }
        return _classifyConnectError(e);
      }
      if (_closed || serial != _attemptSerial) {
        unawaited(socket.close());
        return _Outcome.unreachable;
      }
      socket.pingInterval = const Duration(seconds: 5);

      // Il primo messaggio risponde all'handshake; poi è la sessione.
      final hello = Completer<Map<String, Object?>?>();
      late final StreamSubscription<dynamic> sub;
      sub = socket.listen(
        (message) {
          if (!hello.isCompleted) {
            hello.complete(_decode(message));
            return;
          }
          _onMessage(message);
        },
        onDone: () {
          if (!hello.isCompleted) hello.complete(null);
          _onSocketDone(socket);
        },
        onError: (_) {
          if (!hello.isCompleted) hello.complete(null);
          // Con `cancelOnError` dopo un errore non arriva nessun `onDone`: una
          // rete che cade (Wi-Fi → dati) lasciava il client «collegato» per
          // sempre. Cade lo stesso, e si riconnette.
          _onSocketDone(socket);
        },
        cancelOnError: true,
      );
      socket.add(jsonEncode(sessionHello(deviceId: deviceId, token: token)));
      final reply = await hello.future.timeout(
        connectTimeout,
        onTimeout: () => null,
      );
      if (_closed || serial != _attemptSerial) {
        await sub.cancel();
        unawaited(socket.close());
        return _Outcome.unreachable;
      }
      if (reply == null) {
        await sub.cancel();
        unawaited(socket.close());
        return _Outcome.unreachable;
      }
      if (reply['ok'] != true) {
        refusal = HandshakeRefusal.byName(reply['refusal']?.toString());
        refusalReason = reply['reason']?.toString() ?? refusal?.message;
        // Un desktop di prima non conosce `session` e risponde «handshake non
        // leggibile»: detto così sembra un guasto, ed è solo una versione.
        if (refusal == HandshakeRefusal.malformed) {
          refusalReason = _t.pscOldChat;
        }
        await sub.cancel();
        unawaited(socket.close());
        return _Outcome.answeredNo;
      }
      _socket = socket;
      _address = address;
      _setConnected(true);
      return _Outcome.opened;
    } finally {
      client.close(force: force);
    }
  }

  Map<String, Object?>? _decode(Object? message) {
    if (message is! String) return null;
    try {
      final decoded = jsonDecode(message);
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  void _onMessage(Object? message) {
    final map = _decode(message);
    if (map == null) return;
    final id = map['id'];
    // Con un `method` è il desktop che chiede qualcosa al telefono.
    if (id is int && map['method'] is String) {
      unawaited(_answerDesktop(id, map['method'] as String, map['params']));
      return;
    }
    if (id is int) {
      final waiting = _pending.remove(id);
      if (waiting == null || waiting.isCompleted) return;
      if (map['ok'] == true) {
        final result = map['result'];
        waiting.complete(
          result is Map ? Map<String, Object?>.from(result) : const {},
        );
      } else {
        waiting.completeError(
          PhoneApiException(
            map['error']?.toString() ?? 'internal',
            map['reason']?.toString() ?? _t.pscCouldNot,
          ),
        );
      }
      return;
    }
    final event = map['event'];
    if (event is String && !_events.isClosed) {
      final data = map['data'];
      _events.add((
        event: event,
        data: data is Map ? Map<String, Object?>.from(data) : const {},
      ));
    }
  }

  Future<void> _answerDesktop(int id, String method, Object? raw) async {
    final socket = _socket;
    if (socket == null) return;
    final params = raw is Map
        ? Map<String, Object?>.from(raw)
        : <String, Object?>{};
    Map<String, Object?> reply;
    try {
      final handler = requestHandler;
      if (handler == null) {
        throw const PhoneApiException(
          'unknownMethod',
          'Il telefono non risponde a richieste.',
        );
      }
      reply = sessionResultFrame(id, await handler(method, params));
    } on PhoneApiException catch (e) {
      reply = sessionErrorFrame(id, e.code, e.reason);
    } catch (_) {
      reply = sessionErrorFrame(id, 'internal');
    }
    // Caduta nel frattempo: nessuna risposta da mandare.
    if (!identical(_socket, socket)) return;
    try {
      socket.add(jsonEncode(reply));
    } catch (_) {}
  }

  void _onSocketDone(WebSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _failPending();
    _setConnected(false);
    if (!_closed) _scheduleRetry();
  }

  void _failPending() {
    final waiting = List.of(_pending.values);
    _pending.clear();
    for (final c in waiting) {
      if (!c.isCompleted) {
        c.completeError(PhoneApiException('offline', _t.pscDropped));
      }
    }
  }

  Future<void> _dropSocket() async {
    final socket = _socket;
    _socket = null;
    _failPending();
    _setConnected(false);
    if (socket != null) {
      try {
        await socket.close();
      } catch (_) {}
    }
  }

  void _setConnected(bool value) {
    if (_isConnected == value) return;
    _isConnected = value;
    if (!_connected.isClosed) _connected.add(value);
  }

  void _scheduleRetry([List<LinkRoute> routes = const []]) {
    if (_closed) return;
    _retry?.cancel();
    final wait =
        backoff[_retries < backoff.length ? _retries : backoff.length - 1];
    _retries++;
    _report(LinkProgress.waiting(DateTime.now().add(wait), routes));
    _retry = Timer(wait, () {
      if (!_closed && !_isConnected) unawaited(_attempt());
    });
  }
}

enum _Outcome {
  opened,
  unreachable,
  refused,
  tlsFailed,
  answeredNo,
  wrongComputer,
}

/// Il tipo d'errore di un tentativo di connessione, detto dal sistema:
/// rifiuto (porta chiusa), TLS (la connessione sicura non si fa), o il resto
/// (tempo scaduto, rete irraggiungibile).
_Outcome _classifyConnectError(Object e) {
  if (e is HandshakeException) return _Outcome.tlsFailed;
  if (e is SocketException) {
    final code = e.osError?.errorCode;
    // 111 Linux e Android, 61 macOS, 10061 Windows: connessione rifiutata.
    if (code == 111 || code == 61 || code == 10061) return _Outcome.refused;
    if (e.message.toLowerCase().contains('refused')) return _Outcome.refused;
  }
  return _Outcome.unreachable;
}
