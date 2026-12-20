import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../audio_handshake.dart';
import 'device_link_protocol.dart';
import 'link_upload.dart';
import 'linked_device.dart';

/// RFC 6455: la costante che entra nel `Sec-WebSocket-Accept`.
const _webSocketGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/// Un rifiuto di dominio a una richiesta di sessione: [code] è il nome che
/// il telefono legge (`busy`, `badProject`…), [reason] la frase per la
/// persona.
class SessionRequestError implements Exception {
  final String code;
  final String reason;

  const SessionRequestError(this.code, this.reason);

  @override
  String toString() => 'SessionRequestError($code: $reason)';
}

/// Una sessione dati appena accettata: di quale dispositivo è, e come
/// scrivere un evento a lei sola. Mentre il telefono era via gli eventi non
/// gli sono arrivati ([DeviceLinkServer.broadcast] non accoda): chi li spinge
/// gli manda da qui lo stato di adesso, senza disturbare gli altri telefoni.
class LinkSessionOpened {
  const LinkSessionOpened(this.deviceId, this._send);

  final String deviceId;
  final void Function(String event, Map<String, Object?> data) _send;

  /// Un evento a questa sessione. Chiusa nel frattempo, non fa niente.
  void send(String event, Map<String, Object?> data) => _send(event, data);
}

/// La porta dei telefoni: appaiamento e trasmissione passano tutti da qui.
///
/// Prima la porta apparteneva all'orecchio (`NetworkAudioSource`) ed
/// esisteva solo mentre l'orecchio ascoltava dal telefono: appaiare a
/// orecchio spento dava «non raggiungibile» e il motivo vero restava sul
/// computer. Ora il server vive finché c'è un consenso — un invito sullo
/// schermo o un dispositivo che può collegarsi, mai una riga legacy
/// ([LinkableDevices]) — e l'orecchio vi si attacca ([acceptingAudio]).
/// Restano le regole di prima:
///
/// - gli indirizzi su cui ascoltare sono un argomento obbligatorio, mai
///   `anyIPv4`;
/// - senza consenso [open] rifiuta di aprire;
/// - un flusso alla volta;
/// - [close] chiude davvero i socket.
///
/// Accanto al flusso audio ci sono le **sessioni dati**: socket autenticati
/// col token del dispositivo che portano richieste/risposte JSON
/// ([onRequest]) ed eventi spinti dal desktop ([broadcast]). Non toccano
/// il flusso audio, e finiscono con lo scollegamento ([dropDevice]).
class DeviceLinkServer {
  final List<InternetAddress> bindAddresses;
  final int port;
  final Duration keepAlive;

  /// Letti a ogni connessione, mai catturati: scollegare un dispositivo o
  /// annullare un invito vale dalla connessione successiva.
  final List<LinkedDevice> Function() devices;
  final PairingInvite? Function() invite;

  /// Salva il dispositivo appena appaiato (nuovo o rinnovato) e consuma
  /// l'invito. Il server risponde al telefono solo dopo che è salvato: un
  /// token consegnato e non ricordato sarebbe un telefono che crede di
  /// essere collegato.
  final Future<void> Function(LinkedDevice device) onPaired;

  /// Un dispositivo ha cominciato a trasmettere adesso.
  final void Function(String deviceId, DateTime at)? onSeen;

  /// Risponde a una richiesta di una sessione dati. Un [SessionRequestError]
  /// è un rifiuto di dominio e arriva al telefono col suo codice; ogni altra
  /// eccezione diventa `internal`. Senza, ogni richiesta è `unknownMethod`.
  final Future<Map<String, Object?>> Function(
    String deviceId,
    String method,
    Map<String, Object?> params,
  )?
  onRequest;

  /// Apre il posto di un file mandato da un telefono (handshake `upload`).
  /// Senza, ogni invio è rifiutato come `unknownMethod`.
  final LinkUploadOpener? onUpload;

  /// Il nome di questo computer, detto al telefono che si collega.
  final String desktopName;

  /// Il certificato con cui parlare TLS (`wss://`). In produzione c'è
  /// sempre: senza, il provider non apre la porta. Null solo nei test che
  /// provano il protocollo in chiaro.
  final SecurityContext? security;

  /// In produzione il certificato si carica (o si crea) solo quando la
  /// porta deve davvero aprirsi: guardare l'elenco dei telefoni non deve
  /// far girare openssl. Null dal loader = niente porta, mai in chiaro.
  final Future<SecurityContext?> Function()? loadSecurity;
  final DateTime Function() clock;

  DeviceLinkServer({
    required this.bindAddresses,
    required this.devices,
    required this.invite,
    required this.onPaired,
    this.onSeen,
    this.onRequest,
    this.onUpload,
    String? desktopName,
    this.security,
    this.loadSecurity,
    this.port = 9465,
    this.keepAlive = const Duration(seconds: 5),
    this.handshakeTimeout = const Duration(seconds: 5),
    this.preAuthBudget = 64 * 1024,
    this.maxPendingSockets = 16,
    this.maxPendingPerAddress = 4,
    this.maxFrameBytes = 1024 * 1024,
    this.clock = DateTime.now,
  }) : desktopName = desktopName ?? Platform.localHostname;

  /// Quanto aspetta il primo messaggio un socket appena aperto. Senza, uno
  /// sconosciuto che apre socket e tace li terrebbe vivi per sempre.
  final Duration handshakeTimeout;

  /// Quanti byte può mandare un socket prima di presentarsi con una
  /// credenziale valida. Il primo messaggio (appaiamento, sessione o
  /// flusso) sta in poche centinaia di byte.
  final int preAuthBudget;

  /// Quanti socket possono aspettare insieme di presentarsi.
  final int maxPendingSockets;

  /// Quanti di quelli possono venire dallo stesso indirizzo: un host solo
  /// non riempie i posti dei telefoni.
  final int maxPendingPerAddress;

  /// Il frame più grande che il desktop legge da un telefono: la risposta
  /// a `phone.read` (100 000 caratteri) sta in ~600 KB di JSON.
  final int maxFrameBytes;

  /// Quanto resta un socket che il server non vuole più (rifiutato,
  /// scollegato, sostituito, finito il suo WebSocket) prima di essere
  /// distrutto: il motivo e il saluto fanno in tempo ad arrivare a chi legge.
  /// Non di più: dart:io aspetta la risposta alla chiusura cinque secondi, e
  /// chiude il socket solo dopo averci scritto tutto, cioè mai, se dall'altra
  /// parte nessuno legge.
  static const _closeGrace = Duration(seconds: 1);

  /// La testata di una richiesta di upgrade sta in qualche centinaio di
  /// byte: oltre questo non è un telefono.
  static const _maxHeadBytes = 8 * 1024;

  final List<RawServerSocket> _servers = [];

  /// Ogni WebSocket aperto, accettato o no, con la sua connessione. Chiudere
  /// i listener non chiude le connessioni già accettate: senza questo
  /// elenco un server chiuso (o ricostruito perché la rete è cambiata)
  /// continuava a rispondere e a ricevere audio verso il nulla.
  final Map<WebSocket, _Conn> _sockets = {};

  /// Ogni connessione dall'accept finché il suo socket non è distrutto, anche
  /// quelle che non sono ancora un WebSocket (a metà del TLS o della
  /// richiesta) e quelle che si stanno chiudendo, in ordine d'arrivo.
  final Set<_Conn> _conns = {};

  /// Le sessioni dati aperte, col dispositivo di ciascuna.
  final Map<WebSocket, String> _sessions = {};

  /// Gli invii di file aperti: un socket per file.
  final Map<WebSocket, _Upload> _uploads = {};

  /// Per dispositivo, la chiusura del suo ultimo invio finito male: il
  /// prossimo invio dello stesso telefono (quasi sempre lo stesso file che
  /// riprende) apre il parziale solo dopo che l'ultima scrittura è finita,
  /// o due socket scriverebbero in fondo allo stesso file.
  final Map<String, Future<void>> _uploadClosing = {};

  /// Quanti byte di un invio possono aspettare il disco: oltre, il telefono
  /// non rispetta la finestra e il socket si chiude invece di riempire la
  /// memoria.
  static const maxUploadBacklog = 32 * 1024 * 1024;

  /// Richieste del desktop al telefono in attesa di risposta: per socket
  /// (cade la sessione, falliscono) e per id (le risposte tornano
  /// invertite). Lo spazio degli id è del desktop: quelli del telefono
  /// viaggiano con un `method`, le risposte no.
  final Map<WebSocket, Map<int, Completer<Map<String, Object?>>>> _asked = {};
  var _nextAskId = 0;
  var _disposed = false;

  /// Cresce a ogni close(): un open() che stava aspettando il certificato
  /// e trova la generazione cambiata non apre più — la chiusura chiesta nel
  /// frattempo vince.
  var _generation = 0;
  WebSocket? _client;
  String? _clientDeviceId;
  String _label = 'telefono';
  bool _acceptingAudio = false;

  /// Inviti già spesi in questa vita del server: due telefoni che
  /// inquadrano lo stesso QR nello stesso istante non passano entrambi,
  /// anche se il salvataggio del primo non è ancora finito.
  final Set<String> _spentInvites = {};

  final _frames = StreamController<List<int>>.broadcast();
  final _clients = StreamController<String?>.broadcast();
  final _paired = StreamController<LinkedDevice>.broadcast();
  final _sessionChanges = StreamController<void>.broadcast();
  final _sessionOpened = StreamController<LinkSessionOpened>.broadcast();

  bool get isOpen => _servers.isNotEmpty;

  /// L'audio in arrivo dal dispositivo che trasmette.
  Stream<List<int>> get frames => _frames.stream;

  /// Il nome del dispositivo quando comincia a trasmettere, null quando
  /// smette.
  Stream<String?> get clientChanges => _clients.stream;

  /// Ogni dispositivo appena appaiato: il foglio «Collega un telefono» passa
  /// al «Collegato» quando arriva.
  Stream<LinkedDevice> get paired => _paired.stream;

  /// Quante sessioni dati sono aperte adesso.
  int get sessionCount => _sessions.length;

  /// Quante connessioni il server tiene adesso: dall'accept finché il loro
  /// socket non è distrutto, in attesa, aperte o in chiusura. Dopo [close],
  /// zero.
  int get connectionCount => _conns.length;

  /// Una sessione dati si è aperta o chiusa: chi mostra «online» rilegge
  /// [sessionDeviceIds].
  Stream<void> get sessionChanges => _sessionChanges.stream;

  /// Ogni sessione dati accettata, dopo il suo `{"ok":true}`. Anche quella
  /// che prende il posto della più vecchia dello stesso telefono: il numero
  /// delle sessioni non cresce, ma il telefono è appena tornato.
  Stream<LinkSessionOpened> get sessionOpened => _sessionOpened.stream;

  void _removeSession(WebSocket socket) {
    _failAsked(socket);
    if (_sessions.remove(socket) != null && !_sessionChanges.isClosed) {
      _sessionChanges.add(null);
    }
  }

  /// I dispositivi che hanno almeno una sessione dati aperta.
  Set<String> get sessionDeviceIds => _sessions.values.toSet();

  bool get isStreaming => _client != null;
  String? get streamingDeviceId => _clientDeviceId;
  String get label => _label;

  int? get boundPort => _servers.isEmpty ? null : _servers.first.port;

  List<String> get boundAddresses => [
    for (final s in _servers) s.address.address,
  ];

  /// Gli indirizzi su cui la porta non si è aperta, col motivo: prima un
  /// bind perso restava muto, e quell'interfaccia sorda fino al riavvio.
  /// Il prossimo [open] li riprova.
  Map<String, String> get unboundAddresses => Map.unmodifiable(_unbound);
  final Map<String, String> _unbound = {};

  /// La porta si è aperta, chiusa, o ha perso o ritrovato un indirizzo:
  /// chi mostra [unboundAddresses] li rilegge.
  Stream<void> get portChanges => _portChanges.stream;
  final _portChanges = StreamController<void>.broadcast();

  void _portChanged() {
    if (!_portChanges.isClosed) _portChanges.add(null);
  }

  /// Le porte fisse che un server di questo processo sta ancora liberando.
  ///
  /// Quando gli indirizzi cambiano il provider smaltisce il server vecchio
  /// senza aspettarlo e apre subito il nuovo sulla stessa 9465. Chiudere un
  /// listener è un comando al thread di IO, la risposta torna col giro
  /// dell'event loop, mentre un bind passa solo da microtask: il server
  /// nuovo trovava ancora preso l'indirizzo che il vecchio stava chiudendo,
  /// e lo perdeva fino al riavvio. Così [open] aspetta che sia libero.
  static final Map<int, Future<void>> _releasing = {};

  /// Le attese fra un bind rifiutato perché l'indirizzo è preso e il
  /// successivo: poco più di mezzo secondo in tutto.
  static const _bindRetries = [
    Duration(milliseconds: 50),
    Duration(milliseconds: 150),
    Duration(milliseconds: 400),
  ];

  /// Tiene [port] «in chiusura» per gli altri server del processo finché
  /// [closing] non finisce. Con la porta 0 ognuno ne ha una sua.
  Future<void> _holdPort(Future<void> closing) {
    if (port == 0) return closing;
    final before = _releasing[port];
    final held = before == null
        ? closing
        : Future.wait([before, closing]).then<void>((_) {});
    _releasing[port] = held;
    unawaited(
      held.then((_) {
        if (identical(_releasing[port], held)) _releasing.remove(port);
      }),
    );
    return held;
  }

  /// L'apertura in corso, di questa generazione: due open() insieme si
  /// contenderebbero gli stessi indirizzi, e il secondo li direbbe presi.
  Future<bool>? _opening;
  var _openingGeneration = -1;

  /// Vero mentre l'orecchio ascolta dai telefoni. Falso: i flussi vengono
  /// rifiutati con `notListening`, e quello in corso si chiude — un
  /// telefono che parla a un orecchio spento deve saperlo.
  bool get acceptingAudio => _acceptingAudio;
  set acceptingAudio(bool value) {
    if (_acceptingAudio == value) return;
    _acceptingAudio = value;
    if (!value) _dropClient(WebSocketStatus.goingAway);
  }

  /// Apre la porta su ogni indirizzo che non ascolta ancora. Vero se almeno
  /// uno ascolta: un indirizzo che non binda non spegne gli altri, ma resta
  /// in [unboundAddresses] e il prossimo open() lo riprova (prima si
  /// fermava a «c'è già un server» e quell'interfaccia restava sorda).
  Future<bool> open() {
    final current = _opening;
    if (current != null && _openingGeneration == _generation) return current;
    _openingGeneration = _generation;
    late final Future<bool> started;
    started = _open().whenComplete(() {
      if (identical(_opening, started)) _opening = null;
    });
    return _opening = started;
  }

  Future<bool> _open() async {
    if (_disposed) return false;
    if (devices().linkable.isEmpty && invite() == null) {
      // Il ricevitore non esiste finché non esiste il consenso, e una riga
      // legacy non lo è: non si collega più.
      return false;
    }
    final generation = _generation;
    bool stale() => _disposed || generation != _generation;
    // Il server di prima sulla stessa porta la sta ancora liberando.
    final releasing = port == 0 ? null : _releasing[port];
    if (releasing != null) await releasing;
    if (stale()) return false;
    final bound = {for (final s in _servers) s.address.address};
    final missing = <String, InternetAddress>{
      for (final address in bindAddresses)
        if (!bound.contains(address.address)) address.address: address,
    };
    if (missing.isEmpty) return _servers.isNotEmpty;
    var context = security;
    if (context == null && loadSecurity != null) {
      context = await loadSecurity!();
      if (context == null || stale()) return false;
    }
    // Con porta 0 il sistema ne sceglie una: le interfacce successive usano
    // la stessa, o il telefono ne vedrebbe solo una.
    var chosenPort = _servers.isEmpty ? port : _servers.first.port;
    var changed = false;
    for (final address in missing.values) {
      final RawServerSocket server;
      try {
        server = await _bind(address, chosenPort, stale);
      } catch (e) {
        if (stale()) return false;
        // Questa interfaccia no; si prova la prossima, e si ricorda perché.
        changed |= _unbound[address.address] != '$e';
        _unbound[address.address] = '$e';
        continue;
      }
      if (stale()) {
        unawaited(server.close().then<void>((_) {}, onError: (Object _) {}));
        return false;
      }
      chosenPort = server.port;
      _servers.add(server);
      final tls = context;
      server.listen(
        (raw) => _accept(raw, tls),
        onError: (Object _) {},
        cancelOnError: false,
      );
      _unbound.remove(address.address);
      changed = true;
    }
    if (changed) _portChanged();
    return _servers.isNotEmpty;
  }

  /// Un bind, riprovato qualche volta se l'indirizzo risulta preso: lo può
  /// tenere ancora per un istante il server che si sta chiudendo.
  Future<RawServerSocket> _bind(
    InternetAddress address,
    int port,
    bool Function() stale,
  ) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await RawServerSocket.bind(address, port);
      } on SocketException {
        if (attempt >= _bindRetries.length || stale()) rethrow;
        await Future<void>.delayed(_bindRetries[attempt]);
      }
    }
  }

  /// Ogni connessione dall'accept in poi: prima del TLS, della richiesta e
  /// del primo messaggio. Un tempo solo per tutto ([handshakeTimeout]) e un
  /// posto in attesa ([_makeRoom]).
  ///
  /// Prima la porta era un `HttpServer.bindSecure`, e dart:io fa il TLS di
  /// ogni connessione accettata senza tempo massimo e senza tenerne l'elenco:
  /// una connessione che non mandava niente, o un ClientHello e poi più
  /// niente, restava aperta (~60 KiB l'una) anche dopo dispose(). Il
  /// `RawSocket` accettato invece resta in mano, e chiuderlo ferma anche un
  /// handshake a metà.
  void _accept(RawSocket raw, SecurityContext? context) {
    final _Ends ends;
    try {
      ends = (
        address: raw.address,
        port: raw.port,
        remoteAddress: raw.remoteAddress,
        remotePort: raw.remotePort,
      );
    } catch (_) {
      // Già chiusa dall'altra parte.
      _closeRaw(raw);
      return;
    }
    if (_disposed || _servers.isEmpty) {
      _closeRaw(raw);
      return;
    }
    try {
      // Come faceva HttpServer: gli eventi piccoli verso il telefono non
      // aspettano l'algoritmo di Nagle.
      raw.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {
      // Non essenziale.
    }
    final conn = _Conn(ends, raw, onCut: (c) => _conns.remove(c));
    _makeRoom(conn.peer);
    _conns.add(conn);
    // Chi tace viene tagliato, non salutato: un socket chiuso con garbo
    // resta in lettura altri cinque secondi, aspettando la risposta.
    conn.cutAfter(handshakeTimeout);
    if (context == null) {
      unawaited(_upgrade(conn, raw));
      return;
    }
    final Future<RawSecureSocket> handshake;
    try {
      handshake = RawSecureSocket.secureServer(raw, context);
    } catch (_) {
      conn.cut();
      return;
    }
    // Tagliata durante l'handshake, la Future non finisce mai: niente
    // `await` che resti appeso, e il posto si libera col taglio.
    unawaited(
      handshake.then(
        (secure) {
          if (conn.isCut) {
            _closeRaw(secure);
            return;
          }
          unawaited(_upgrade(conn, secure));
        },
        // Handshake fallito: dart:io ha già chiuso il socket.
        onError: (Object _) => conn.cut(),
      ),
    );
  }

  void _closeRaw(RawSocket raw) {
    unawaited(raw.close().then<void>((_) {}, onError: (Object _) {}));
  }

  /// La richiesta di upgrade, letta a mano, e la risposta: 400 a tutto ciò
  /// che non è un WebSocket, 101 al resto. Non `HttpServer` più
  /// `WebSocketTransformer.upgrade`, per quello che non permettono: il
  /// socket vero in mano dall'accept, niente `permessage-deflate` (un frame
  /// compresso da 64 KB diventava un messaggio da 64 MB), un tetto al frame,
  /// e i byte prima della credenziale contati dal primo, testata compresa.
  /// Un header storto non lancia più niente: prima l'errore finiva nel
  /// banner rosso dell'app a ogni richiesta di uno sconosciuto.
  Future<void> _upgrade(_Conn conn, RawSocket raw) async {
    final link = _LinkSocket(
      raw,
      conn.ends,
      budget: preAuthBudget,
      onGone: conn.cut,
    );
    conn.attach(link);
    if (conn.isCut) return;
    final head = await link.readHead(_maxHeadBytes);
    if (conn.isCut) return;
    if (head == null) {
      conn.cut();
      return;
    }
    final key = _webSocketKey(head);
    if (key == null) {
      _answerBadRequest(conn, link);
      return;
    }
    link.add(
      latin1.encode(
        'HTTP/1.1 101 Switching Protocols\r\n'
        'connection: Upgrade\r\n'
        'upgrade: websocket\r\n'
        'sec-websocket-accept: '
        '${base64.encode(sha1.convert(latin1.encode('$key$_webSocketGuid')).bytes)}'
        '\r\n\r\n',
      ),
    );
    final socket = WebSocket.fromUpgradedSocket(
      link,
      serverSide: true,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: maxFrameBytes,
    );
    _sockets[socket] = conn;

    socket.listen(
      (message) {
        if (!conn.spoke) {
          // Accettato o rifiutato, da qui non aspetta più un posto.
          conn
            ..spoke = true
            ..keep();
          unawaited(_handleFirst(socket, message));
          return;
        }
        // Solo i frame binari portano audio, e solo dopo un flusso
        // accettato (cioè dal socket che è il client). Testo dopo
        // l'handshake non ha significato in questo protocollo, e
        // indovinarne uno sarebbe una porta d'ingresso.
        if (message is List<int> && identical(_client, socket)) {
          _frames.add(message);
        } else if (message is String && _sessions.containsKey(socket)) {
          unawaited(_handleRequest(socket, message));
        } else if (message is List<int>) {
          final upload = _uploads[socket];
          if (upload != null) _uploadChunk(socket, upload, message);
        }
      },
      onDone: () => _socketGone(socket),
      onError: (_) => _socketGone(socket),
      cancelOnError: true,
    );
  }

  /// Fa posto a chi arriva da [peer], invece di respingerlo: prima chi
  /// arrivava coi posti pieni aveva 503, e un host qualunque, senza nessuna
  /// credenziale, teneva fuori ogni telefono riaprendo i suoi socket muti.
  ///
  /// Un indirizzo non tiene più di [maxPendingPerAddress] posti: il suo
  /// socket più vecchio lascia il posto al nuovo. Pieni tutti, esce il più
  /// vecchio dell'indirizzo che ne tiene di più: un telefono vero si
  /// presenta un giro di rete dopo il 101, chi tace da più tempo no.
  ///
  /// I posti li tiene anche chi si sta chiudendo ([_Conn.holdsSlot]), e un
  /// appaiamento il cui salvataggio fallisce, che mentre si salvava non ne
  /// teneva, torna a tenerne uno mentre si chiude: si esce finché non si sta
  /// di nuovo nei limiti, non uno solo.
  void _makeRoom(String peer) {
    final holding = [
      for (final c in _conns)
        if (c.holdsSlot) c,
    ];
    final mine = [
      for (final c in holding)
        if (c.peer == peer) c,
    ];
    while (mine.isNotEmpty && mine.length >= maxPendingPerAddress) {
      final oldest = mine.removeAt(0);
      holding.remove(oldest);
      oldest.cut();
    }
    while (holding.isNotEmpty && holding.length >= maxPendingSockets) {
      final held = <String, int>{};
      for (final c in holding) {
        held[c.peer] = (held[c.peer] ?? 0) + 1;
      }
      final most = held.values.reduce((a, b) => a > b ? a : b);
      final oldest = holding.firstWhere((c) => held[c.peer] == most);
      holding.remove(oldest);
      oldest.cut();
    }
  }

  /// Un rifiuto: il motivo parte prima della chiusura, perché un telefono
  /// rifiutato deve poter dire perché a chi lo tiene in mano. Chi non
  /// risponde alla chiusura viene distrutto dopo [_closeGrace].
  void _refuse(WebSocket socket, Map<String, Object?> reply, int code) {
    try {
      socket.add(jsonEncode(reply));
    } catch (_) {
      // Già caduto: lo gestisce _socketGone.
    }
    unawaited(_hangUp(socket, code));
  }

  /// La risposta a una richiesta che non è un upgrade WebSocket (o lo è
  /// storto): 400, poi la connessione si chiude. Chi non chiude dalla sua
  /// parte viene distrutto come un rifiutato, e fino ad allora tiene il suo
  /// posto.
  void _answerBadRequest(_Conn conn, _LinkSocket link) {
    final body = utf8.encode('Questo endpoint accetta solo WebSocket.');
    link
      ..add(
        latin1.encode(
          'HTTP/1.1 400 Bad Request\r\n'
          'content-type: text/plain; charset=utf-8\r\n'
          'content-length: ${body.length}\r\n'
          'connection: close\r\n'
          '\r\n',
        ),
      )
      ..add(body);
    unawaited(link.close().then<void>((_) {}, onError: (Object _) {}));
    conn
      ..spoke = true
      ..closing(_closeGrace);
  }

  /// Il WebSocket è finito: il telefono ha chiuso, è caduto o non ha
  /// risposto ai ping. Il socket sotto no, non per forza: dart:io lo chiude
  /// solo dopo averci scritto tutto, e chi non legge non glielo lascia mai
  /// finire. Prima qui il socket usciva dal tempo e dai posti in attesa e
  /// restava aperto per sempre, anche dopo dispose(). Ora si distrugge dopo
  /// [_closeGrace] (prima, se si chiude da sé o se il tempo dell'handshake
  /// scade prima), e fino ad allora tiene il suo posto.
  void _socketGone(WebSocket socket) {
    _sockets.remove(socket)?.closing(_closeGrace);
    _removeSession(socket);
    _clientGone(socket);
    _uploadGone(socket);
  }

  /// Il primo messaggio di un socket, che da qui non aspetta più un posto.
  /// Qualunque cosa vada storta mentre gli si risponde (un callback che
  /// lancia, un socket chiuso a metà appaiamento) finisce come un payload
  /// illeggibile: rifiutato e chiuso. Prima l'errore restava senza padrone,
  /// e il socket, già fuori dal tempo e dai posti in attesa, aperto per
  /// sempre.
  Future<void> _handleFirst(WebSocket socket, Object? message) async {
    try {
      await _answerFirst(socket, message);
    } catch (_) {
      _failFirst(socket);
    }
  }

  /// Un primo messaggio la cui risposta si è rotta: esce da ciò che era già
  /// diventato (una sessione, il flusso), poi è rifiutato come illeggibile.
  void _failFirst(WebSocket socket) {
    _removeSession(socket);
    _clientGone(socket);
    _uploadGone(socket);
    _refuse(
      socket,
      HandshakeRefusal.malformed.reply,
      WebSocketStatus.policyViolation,
    );
  }

  Future<void> _answerFirst(WebSocket socket, Object? message) async {
    Object? payload;
    try {
      payload = jsonDecode(message is String ? message : '');
    } catch (_) {
      payload = null;
    }

    final pending = invite();
    final decision = decideLink(
      payload: payload,
      devices: devices(),
      invite: pending == null || _spentInvites.contains(pending.code)
          ? null
          : pending,
      now: clock(),
      streamingDeviceId: _clientDeviceId,
      listening: _acceptingAudio,
      sessionsOfDevice: _sessions.isEmpty ? 0 : _sessionsOfPayload(payload),
      sessionsTotal: _sessions.length,
      uploadsOfDevice: _uploads.isEmpty ? 0 : _uploadsOfPayload(payload),
      uploadsTotal: _uploads.length,
    );

    switch (decision) {
      case LinkRefused(:final refusal):
        _refuse(socket, refusal.reply, WebSocketStatus.policyViolation);
      case PairAccepted():
        await _pair(socket, decision, pending!);
      case UploadAccepted():
        await _acceptUpload(socket, decision);
      case SessionAccepted(:final device, :final replacesOldest):
        if (_disposed || _servers.isEmpty) {
          _refuse(
            socket,
            HandshakeRefusal.notPaired.reply,
            WebSocketStatus.goingAway,
          );
          return;
        }
        if (replacesOldest) _dropOldestSession(device.id);
        _sockets[socket]?.release();
        _sessions[socket] = device.id;
        if (!_sessionChanges.isClosed) _sessionChanges.add(null);
        socket.pingInterval = keepAlive;
        socket.add(jsonEncode(streamAcceptedReply));
        onSeen?.call(device.id, clock());
        // Dopo l'«ok»: il primo messaggio che il telefono legge è la
        // risposta all'handshake, poi quello che gli si scrive.
        if (!_sessionOpened.isClosed) {
          _sessionOpened.add(
            LinkSessionOpened(
              device.id,
              (event, data) => _sendToSession(socket, event, data),
            ),
          );
        }
      case StreamAccepted(:final device, :final label, :final replacesStream):
        // Il server può essere stato chiuso mentre il primo messaggio era
        // in viaggio: niente «ok» da una porta che non c'è più.
        if (_disposed || _servers.isEmpty || !_acceptingAudio) {
          _refuse(
            socket,
            HandshakeRefusal.notListening.reply,
            WebSocketStatus.goingAway,
          );
          return;
        }
        // Lo stesso dispositivo che torna prende il posto del suo socket di
        // prima, senza passare da «nessuno trasmette»: l'indicatore e
        // l'orecchio lo vedrebbero smettere e ricominciare.
        final stale = replacesStream && _clientDeviceId == device.id
            ? _client
            : null;
        try {
          _sockets[socket]?.release();
          _client = socket;
          _clientDeviceId = device.id;
          socket.pingInterval = keepAlive;
          _label = label;
          socket.add(jsonEncode(streamAcceptedReply));
          if (!_clients.isClosed) _clients.add(_label);
          onSeen?.call(device.id, clock());
        } finally {
          // Il socket di prima ha già lasciato il posto: anche se questo si
          // rompe a metà, non torna a essere il flusso.
          if (stale != null) {
            unawaited(_hangUp(stale, WebSocketStatus.goingAway));
          }
        }
    }
  }

  /// Un invio accettato dal protocollo: si apre il posto del file (chi lo
  /// apre può ancora dire di no: progetto sconosciuto, disco pieno), poi
  /// l'«ok» col punto da cui riprendere. Da lì il socket porta solo byte.
  Future<void> _acceptUpload(WebSocket socket, UploadAccepted decision) async {
    final opener = onUpload;
    if (_disposed || _servers.isEmpty) {
      _refuse(
        socket,
        HandshakeRefusal.notPaired.reply,
        WebSocketStatus.goingAway,
      );
      return;
    }
    if (opener == null) {
      _refuse(
        socket,
        uploadErrorFrame(
          'unknownMethod',
          'Questo computer non riceve ancora file: aggiorna BrainiacPlus.',
        ),
        WebSocketStatus.policyViolation,
      );
      return;
    }
    if (decision.replacesOldest) _dropOldestUpload(decision.device.id);
    // Il posto si tiene subito: due invii dello stesso telefono che
    // arrivano insieme non aprono entrambi il loro file.
    final upload = _Upload(decision.device.id, decision.size);
    _uploads[socket] = upload;
    _sockets[socket]?.release();
    final LinkUploadSink sink;
    try {
      await _uploadClosing[decision.device.id];
      if (!identical(_uploads[socket], upload)) return;
      sink = await opener(
        decision.device.id,
        decision.project,
        decision.name,
        decision.size,
      );
    } on SessionRequestError catch (e) {
      _uploads.remove(socket);
      _refuse(
        socket,
        uploadErrorFrame(e.code, e.reason),
        WebSocketStatus.normalClosure,
      );
      return;
    } catch (_) {
      _uploads.remove(socket);
      _refuse(
        socket,
        uploadErrorFrame(
          'internal',
          'Il computer non ha potuto aprire il file.',
        ),
        WebSocketStatus.internalServerError,
      );
      return;
    }
    // Caduto (o sostituito) mentre il file si apriva.
    if (!identical(_uploads[socket], upload) || _disposed) {
      unawaited(sink.abandon().catchError((Object _) {}));
      return;
    }
    upload
      ..sink = sink
      ..received = sink.offset;
    socket.pingInterval = keepAlive;
    socket.add(jsonEncode(uploadReadyReply(sink.offset)));
    onSeen?.call(decision.device.id, clock());
    if (upload.received >= upload.size) _finishUpload(socket, upload);
  }

  /// Un pezzo del file: in fila sul disco, e quando è scritto l'«ack» col
  /// totale. Un pezzo oltre la misura annunciata, o un telefono che non
  /// aspetta gli «ack», chiudono l'invio.
  void _uploadChunk(WebSocket socket, _Upload upload, List<int> bytes) {
    final sink = upload.sink;
    if (sink == null || upload.ending) return;
    upload.queued += bytes.length;
    if (upload.received + upload.queued > upload.size) {
      _failUpload(
        socket,
        upload,
        'tooBig',
        'Il telefono ha mandato più byte di quelli annunciati.',
      );
      return;
    }
    if (upload.queued > maxUploadBacklog) {
      _failUpload(
        socket,
        upload,
        'tooFast',
        'Il telefono manda più in fretta di quanto il computer scriva.',
      );
      return;
    }
    upload.chain = upload.chain.then((_) async {
      if (upload.ending) return;
      try {
        await sink.write(bytes);
      } on SessionRequestError catch (e) {
        _failUpload(socket, upload, e.code, e.reason);
        return;
      } catch (_) {
        _failUpload(
          socket,
          upload,
          'diskError',
          'Il computer non è riuscito a scrivere il file (disco pieno?).',
        );
        return;
      }
      upload
        ..queued -= bytes.length
        ..received += bytes.length;
      if (!identical(_uploads[socket], upload)) return;
      try {
        socket.add(jsonEncode(uploadAckFrame(upload.received)));
      } catch (_) {
        // Un socket morente lo gestisce già _socketGone.
      }
      if (upload.received == upload.size) _finishUpload(socket, upload);
    });
  }

  void _finishUpload(WebSocket socket, _Upload upload) {
    upload.ending = true;
    upload.chain = upload.chain.then((_) async {
      final Map<String, Object?> reply;
      try {
        final path = await upload.sink!.finish();
        upload.finished = true;
        reply = uploadDoneFrame(path, upload.size);
      } on SessionRequestError catch (e) {
        upload.finished = true;
        _uploads.remove(socket);
        _refuse(
          socket,
          uploadErrorFrame(e.code, e.reason),
          WebSocketStatus.normalClosure,
        );
        return;
      } catch (_) {
        upload.finished = true;
        _uploads.remove(socket);
        _refuse(
          socket,
          uploadErrorFrame(
            'diskError',
            'Il file è arrivato, ma il computer non è riuscito a metterlo '
                'nel progetto.',
          ),
          WebSocketStatus.normalClosure,
        );
        return;
      }
      _uploads.remove(socket);
      _refuse(socket, reply, WebSocketStatus.normalClosure);
    });
  }

  void _failUpload(
    WebSocket socket,
    _Upload upload,
    String code,
    String reason,
  ) {
    if (upload.ending) return;
    upload.ending = true;
    _uploads.remove(socket);
    _closeUpload(upload);
    _refuse(
      socket,
      uploadErrorFrame(code, reason),
      WebSocketStatus.policyViolation,
    );
  }

  /// Il socket di un invio è finito: se il file non era finito il parziale
  /// resta, per riprendere.
  void _uploadGone(WebSocket socket) {
    final upload = _uploads.remove(socket);
    if (upload == null || upload.ending) return;
    upload.ending = true;
    _closeUpload(upload);
  }

  void _closeUpload(_Upload upload) {
    final id = upload.deviceId;
    final before = _uploadClosing[id] ?? Future<void>.value();
    late final Future<void> closing;
    closing = before.then((_) => _abandon(upload)).whenComplete(() {
      if (identical(_uploadClosing[id], closing)) _uploadClosing.remove(id);
    });
    _uploadClosing[id] = closing;
  }

  Future<void> _abandon(_Upload upload) async {
    try {
      await upload.chain;
      if (!upload.finished) await upload.sink?.abandon();
    } catch (_) {
      // Il parziale resta com'è: un errore qui non è di nessuno.
    }
  }

  /// L'invio aperto di [deviceId] lascia il posto a uno nuovo dello stesso
  /// dispositivo: quasi sempre è mezzo aperto dopo un salto di rete.
  void _dropOldestUpload(String deviceId) {
    for (final entry in _uploads.entries) {
      if (entry.value.deviceId != deviceId) continue;
      final socket = entry.key;
      _uploadGone(socket);
      unawaited(_hangUp(socket, WebSocketStatus.goingAway));
      return;
    }
  }

  int _uploadsOfPayload(Object? payload) {
    final id = payload is Map ? payload['deviceId'] : null;
    if (id is! String) return 0;
    return _uploads.values.where((u) => u.deviceId == id).length;
  }

  /// La sessione più vecchia di [deviceId] lascia il posto a una nuova
  /// dello stesso dispositivo: quasi sempre è una mezza aperta dopo un salto
  /// di rete, che il PC tiene finché il ping non scade.
  void _dropOldestSession(String deviceId) {
    for (final entry in _sessions.entries) {
      if (entry.value != deviceId) continue;
      final oldest = entry.key;
      _removeSession(oldest);
      unawaited(_hangUp(oldest, WebSocketStatus.goingAway));
      return;
    }
  }

  /// Il server chiude [socket], prima o dopo la credenziale: il saluto
  /// parte, e passato [_closeGrace] il socket sotto si distrugge, che il
  /// saluto sia finito o no. Chi legge lo riceve; chi non legge non tiene più
  /// aperto il socket, né chi aspetta questa chiusura.
  Future<void> _hangUp(WebSocket socket, int code) {
    _sockets[socket]?.closing(_closeGrace);
    return _closeQuietly(socket, code);
  }

  /// Chiude senza aspettare: un socket mezzo aperto può non rispondere mai,
  /// e un suo errore non è un errore di chi chiude.
  Future<void> _closeQuietly(WebSocket socket, int code) =>
      socket.close(code).then<void>((_) {}, onError: (Object _) {});

  /// Le sessioni già aperte dal dispositivo che si presenta nel payload.
  /// L'id si legge come in [decideLink]: solo una stringa, mai un valore
  /// fatto stringa (`toString()` su una lista annidata finisce lo stack).
  int _sessionsOfPayload(Object? payload) {
    final id = payload is Map ? payload['deviceId'] : null;
    if (id is! String) return 0;
    return _sessions.values.where((d) => d == id).length;
  }

  /// Un messaggio di testo su una sessione: una richiesta del telefono, o la
  /// risposta a una del desktop. Niente di quello che il telefono manda esce
  /// di qui come errore: senza padrone finirebbe nel banner rosso dell'app.
  Future<void> _handleRequest(WebSocket socket, String message) async {
    try {
      await _readSessionMessage(socket, message);
    } catch (_) {
      // Un messaggio che non si sa leggere vale come non arrivato.
    }
  }

  Future<void> _readSessionMessage(WebSocket socket, String message) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(message);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final id = decoded['id'];
    final method = decoded['method'];
    // Senza `method` è la risposta a una richiesta del desktop.
    if (method == null && id is int && decoded['ok'] is bool) {
      _answered(socket, id, decoded);
      return;
    }
    if (id is! int || method is! String) return;
    final deviceId = _sessions[socket];
    if (deviceId == null) return;
    final raw = decoded['params'];
    final params = raw is Map
        ? Map<String, Object?>.from(raw)
        : <String, Object?>{};

    Map<String, Object?> reply;
    try {
      final handler = onRequest;
      if (handler == null) {
        throw const SessionRequestError(
          'unknownMethod',
          'Questo desktop non risponde a richieste.',
        );
      }
      reply = sessionResultFrame(id, await handler(deviceId, method, params));
    } on SessionRequestError catch (e) {
      reply = sessionErrorFrame(id, e.code, e.reason);
    } catch (_) {
      reply = sessionErrorFrame(id, 'internal');
    }
    // Scollegato mentre la richiesta lavorava: nessuna risposta dopo.
    if (!_sessions.containsKey(socket)) return;
    try {
      socket.add(jsonEncode(reply));
    } catch (_) {
      // Un socket morente lo gestisce già _socketGone.
    }
  }

  void _answered(WebSocket socket, int id, Map decoded) {
    final waiting = _asked[socket]?.remove(id);
    if (waiting == null || waiting.isCompleted) return;
    if (decoded['ok'] == true) {
      final result = decoded['result'];
      waiting.complete(
        result is Map ? Map<String, Object?>.from(result) : <String, Object?>{},
      );
    } else {
      // Prima qui `toString()` sul codice: un telefono collegato che
      // rispondeva con una lista annidata finiva lo stack, l'errore usciva
      // dal socket e la richiesta aspettava il suo timeout.
      waiting.completeError(
        SessionRequestError(
          _str(decoded, 'error') ?? 'internal',
          _str(decoded, 'reason') ?? 'Il telefono non ha potuto.',
        ),
      );
    }
  }

  /// Una richiesta dal desktop al telefono [deviceId] sulla sua sessione
  /// dati. Risponde col risultato o lancia [SessionRequestError]: `offline`
  /// se il dispositivo non ha una sessione, `timeout` se non risponde, o il
  /// codice che il telefono ha dato.
  Future<Map<String, Object?>> request(
    String deviceId,
    String method,
    Map<String, Object?> params, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    WebSocket? target;
    for (final e in _sessions.entries) {
      if (e.value == deviceId) target = e.key;
    }
    if (target == null) {
      throw const SessionRequestError(
        'offline',
        'Il telefono non è raggiungibile: apri BrainiacPlus sul telefono.',
      );
    }
    final id = ++_nextAskId;
    final waiting = Completer<Map<String, Object?>>();
    (_asked[target] ??= {})[id] = waiting;
    try {
      target.add(jsonEncode(sessionCallFrame(id, method, params)));
    } catch (_) {
      _asked[target]?.remove(id);
      throw const SessionRequestError(
        'offline',
        'Il telefono non è raggiungibile: apri BrainiacPlus sul telefono.',
      );
    }
    return waiting.future.timeout(
      timeout,
      onTimeout: () {
        _asked[target]?.remove(id);
        throw const SessionRequestError(
          'timeout',
          'Il telefono non ha risposto in tempo.',
        );
      },
    );
  }

  void _failAsked(WebSocket socket) {
    final waiting = _asked.remove(socket);
    if (waiting == null) return;
    for (final c in waiting.values) {
      if (!c.isCompleted) {
        c.completeError(
          const SessionRequestError(
            'offline',
            'La sessione col telefono è caduta.',
          ),
        );
      }
    }
  }

  /// Un evento a tutte le sessioni dati aperte. No-op senza nessuna:
  /// gli eventi non si accodano per un telefono che non c'è.
  void broadcast(String event, Map<String, Object?> data) {
    if (_sessions.isEmpty) return;
    final encoded = jsonEncode(sessionEventFrame(event, data));
    for (final socket in List.of(_sessions.keys)) {
      try {
        socket.add(encoded);
      } catch (_) {
        // Un socket morente lo gestisce già _socketGone.
      }
    }
  }

  /// Un evento a una sessione sola, se è ancora aperta.
  void _sendToSession(
    WebSocket socket,
    String event,
    Map<String, Object?> data,
  ) {
    if (!_sessions.containsKey(socket)) return;
    try {
      socket.add(jsonEncode(sessionEventFrame(event, data)));
    } catch (_) {
      // Un socket morente lo gestisce già _socketGone.
    }
  }

  /// Un appaiamento a metà non lascia dietro di sé più di quanto deve:
  ///
  /// - un errore prima del salvataggio (qui sotto, fino a [onPaired]) non
  ///   tocca niente: nessun dispositivo, e l'invito resta buono;
  /// - un salvataggio fallito non dà il token; l'invito resta speso, perché
  ///   il salvataggio può essersi fermato a metà (e le impostazioni lo
  ///   segnano speso prima di salvare);
  /// - dopo il salvataggio il dispositivo resta, anche se il token non
  ///   parte (la porta chiusa nel frattempo): non si può disfare, ed è lo
  ///   stesso stato di un `paired` perso in volo, che il desktop non può mai
  ///   escludere. La persona lo vede nell'elenco e lo scollega.
  ///
  /// Un errore qui arriva a [_handleFirst], che rifiuta e chiude.
  Future<void> _pair(
    WebSocket socket,
    PairAccepted decision,
    PairingInvite used,
  ) async {
    final now = clock();
    LinkedDevice? previous;
    for (final d in devices()) {
      if (d.id == decision.reuseDeviceId) previous = d;
    }
    final device = LinkedDevice(
      id: previous?.id ?? generateDeviceId(),
      name: decision.name,
      platform: decision.platform,
      token: generateDeviceToken(),
      pairedAt: previous?.pairedAt ?? now,
      lastSeenAt: now,
    );
    // Speso da qui, prima del primo `await`: due telefoni che inquadrano lo
    // stesso QR nello stesso istante non passano entrambi.
    _spentInvites.add(used.code);
    try {
      await onPaired(device);
    } catch (_) {
      // Non salvato = non collegato: niente token a chi non ricorderemo.
      _refuse(
        socket,
        HandshakeRefusal.malformed.reply,
        WebSocketStatus.internalServerError,
      );
      return;
    }
    // Salvato: si è presentato con una credenziale valida, e mentre si
    // chiude non torna fra i posti in attesa. Prima ci tornava, e ne era il
    // più vecchio: uno sconosciuto arrivato coi posti pieni lo faceva uscire
    // prima che il TLS scrivesse il token, e il dispositivo restava salvato
    // senza che il telefono ne sapesse il token. Il tempo di grazia della
    // chiusura vale lo stesso, e un invito si spende una volta sola: al più
    // un socket così per invito.
    _sockets[socket]?.release();
    // Riappaiare lo stesso dispositivo sostituisce il suo token: ciò che
    // era aperto col vecchio smette di valere adesso, non alla prossima
    // connessione. La parte sincrona di dropDevice toglie sessioni e
    // flusso dagli elenchi e manda la chiusura prima della risposta qui
    // sotto; non si aspetta l'addio di un telefono vecchio che magari non
    // risponde più. Il socket dell'appaiamento non è fra questi: non è mai
    // una sessione.
    if (previous != null) unawaited(dropDevice(previous.id));
    if (!_paired.isClosed) _paired.add(device);
    // Chiusa la porta durante il salvataggio, il socket non scrive più e
    // questa riga lancia: ci pensa [_handleFirst].
    socket.add(
      jsonEncode(
        pairedReply(
          deviceId: device.id,
          token: device.token,
          desktop: desktopName,
        ),
      ),
    );
    unawaited(_hangUp(socket, WebSocketStatus.normalClosure));
  }

  void _clientGone(WebSocket socket) {
    if (!identical(_client, socket)) return;
    _client = null;
    _clientDeviceId = null;
    if (!_clients.isClosed) _clients.add(null);
  }

  /// Toglie il client senza aspettare: chi chiama decide quando chiuderlo.
  WebSocket? _detachClient() {
    final client = _client;
    if (client == null) return null;
    _client = null;
    _clientDeviceId = null;
    if (!_clients.isClosed) _clients.add(null);
    return client;
  }

  /// Toglie il client e lo chiude come ogni socket che il server non vuole
  /// più.
  void _dropClient(int code) {
    final client = _detachClient();
    if (client != null) unawaited(_hangUp(client, code));
  }

  /// Scollegare un dispositivo che sta trasmettendo lo zittisce subito,
  /// non alla prossima connessione.
  ///
  /// Tutto ciò che conta succede prima del primo `await`: flusso e
  /// sessioni escono dagli elenchi e la chiusura parte, così chi la chiama
  /// senza aspettarla ([_pair]) sa che da lì nessuna richiesta, evento o
  /// audio passa più dai socket vecchi.
  Future<void> dropDevice(String id) async {
    final client = _clientDeviceId == id ? _detachClient() : null;
    final mine = [
      for (final e in _sessions.entries)
        if (e.value == id) e.key,
    ];
    final uploads = [
      for (final e in _uploads.entries)
        if (e.value.deviceId == id) e.key,
    ];
    // Prima dall'elenco, poi la chiusura: da qui nessun evento le raggiunge.
    for (final socket in mine) {
      _removeSession(socket);
    }
    for (final socket in uploads) {
      _uploadGone(socket);
    }
    // Il saluto, e dopo [_closeGrace] il socket distrutto comunque: un
    // telefono che non legge non tiene aperto né il socket né chi aspetta
    // qui. Un socket che muore mentre si chiude non è un errore di chi
    // chiama: _pair non aspetta questa chiusura, e un errore perso qui
    // sarebbe un'eccezione non gestita.
    await Future.wait([
      for (final socket in [?client, ...mine, ...uploads])
        _hangUp(socket, WebSocketStatus.policyViolation),
    ]);
  }

  /// La metà di ritorno della conversazione (stato del Core, sentito,
  /// risposta), solo al dispositivo che trasmette. No-op senza nessuno:
  /// gli eventi non si accodano per un telefono che non c'è.
  void sendEvent(Map<String, Object?> event) {
    final client = _client;
    if (client == null) return;
    try {
      client.add(jsonEncode(event));
    } catch (_) {
      // Un socket morente lo gestisce già _clientGone.
    }
  }

  /// Chiude la porta e distrugge subito ogni socket, prima e dopo la
  /// credenziale. I controller restano aperti: lo stesso server può
  /// riaprire, e chi ascolta (impostazioni, foglio) continua a sentire.
  Future<void> close() async {
    _generation++;
    // Prima i listener, tutti insieme e prima di ogni `await`: è ciò che un
    // server nuovo sulla stessa porta aspetta per bindare. Prima si
    // chiudevano uno alla volta, dopo il flusso audio.
    final servers = List.of(_servers);
    _servers.clear();
    final hadUnbound = _unbound.isNotEmpty;
    _unbound.clear();
    final released = _holdPort(
      Future.wait([
        for (final server in servers)
          server.close().then<void>((_) {}, onError: (Object _) {}),
      ]),
    );
    if (servers.isNotEmpty || hadUnbound) _portChanged();
    if (_sessions.isNotEmpty) {
      for (final socket in List.of(_sessions.keys)) {
        _failAsked(socket);
      }
      _sessions.clear();
      if (!_sessionChanges.isClosed) _sessionChanges.add(null);
    }
    _detachClient();
    for (final socket in List.of(_uploads.keys)) {
      _uploadGone(socket);
    }
    // Nessun WebSocket scrive più: un appaiamento che finisce di salvare
    // adesso trova il socket chiuso, e il token non parte da una porta che
    // non c'è più.
    final upgraded = List.of(_sockets.keys);
    _sockets.clear();
    for (final socket in upgraded) {
      unawaited(_closeQuietly(socket, WebSocketStatus.goingAway));
    }
    // Poi ogni socket si distrugge, adesso: a metà del TLS o della
    // richiesta, in attesa, aperto o in chiusura, prima o dopo la
    // credenziale. Un saluto da aspettare lo terrebbe aperto quanto vuole
    // chi non legge: prima uno così, già uscito dall'elenco, restava aperto
    // anche dopo dispose(). E nessuno conta più fra i posti in attesa di un
    // server riaperto.
    for (final conn in List.of(_conns)) {
      conn.cut();
    }
    _conns.clear();
    await released;
  }

  /// Fine definitiva (provider smaltito).
  Future<void> dispose() async {
    _disposed = true;
    _acceptingAudio = false;
    await close();
    await _frames.close();
    await _clients.close();
    await _paired.close();
    await _sessionChanges.close();
    await _sessionOpened.close();
    await _portChanges.close();
  }
}

/// Un invio di file in corso su un socket.
class _Upload {
  _Upload(this.deviceId, this.size);

  final String deviceId;
  final int size;
  LinkUploadSink? sink;

  /// Byte scritti su disco (compresi quelli che c'erano già).
  int received = 0;

  /// Byte arrivati e non ancora scritti.
  int queued = 0;

  /// Le scritture in fila, una dopo l'altra.
  Future<void> chain = Future.value();

  /// Finito, fallito o caduto: niente più scritture.
  bool ending = false;

  /// Il file è passato (o ha provato a passare) al suo posto: il parziale
  /// non c'è più da abbandonare.
  bool finished = false;
}

/// Le due estremità di una connessione, lette all'accept: dopo la chiusura
/// i getter di `RawSocket` lanciano, e un WebSocket legge l'indirizzo di chi
/// si collega quando nasce.
typedef _Ends = ({
  InternetAddress address,
  int port,
  InternetAddress remoteAddress,
  int remotePort,
});

/// Una connessione dei telefoni dall'accept finché il suo socket non è
/// distrutto: da dove arriva e a che punto è. Finché non si presenta occupa
/// uno dei posti in attesa, e lo tiene anche mentre si chiude.
class _Conn {
  _Conn(this.ends, this._raw, {required void Function(_Conn) onCut})
    : _onCut = onCut;

  /// L'orologio dei tagli in programma, monotono e uno per tutti.
  static final _clock = Stopwatch()..start();

  final _Ends ends;

  /// Il socket accettato, sotto il TLS quando c'è: chiuderlo ferma anche un
  /// handshake a metà, che dart:io non permette di fermare in altro modo, e
  /// chiude il descrittore anche quando il socket TLS ha ancora da scrivere
  /// (il suo `close()` allora aspetta).
  final RawSocket _raw;
  final void Function(_Conn) _onCut;

  _LinkSocket? _link;
  Timer? _timer;

  /// Quando scade il taglio in programma, su [_clock].
  Duration? _due;
  var _cut = false;
  var _closing = false;

  /// Ha mandato il primo messaggio (o una richiesta che non era un
  /// upgrade): da qui non aspetta più di presentarsi.
  var spoke = false;

  /// L'indirizzo di chi si collega: anche per lui si contano i posti.
  String get peer => ends.remoteAddress.address;

  bool get isCut => _cut;

  /// Occupa uno dei posti in attesa: finché non si presenta, e poi, se il
  /// server non lo vuole più, finché il suo socket non è distrutto. Un socket
  /// in chiusura conta: prima usciva dai posti appena finito il WebSocket, e
  /// chi non leggeva ne apriva quanti voleva. Non conta chi si è presentato
  /// con una credenziale valida, compreso un appaiamento salvato che si
  /// chiude dopo il suo token, né un appaiamento che si sta salvando.
  bool get holdsSlot =>
      !_cut && !(_link?.released ?? false) && (!spoke || _closing);

  /// Il socket su cui si legge la richiesta, a TLS finito. Se nel frattempo
  /// ha lasciato il posto, si chiude subito.
  void attach(_LinkSocket link) {
    _link = link;
    if (_cut) link.destroy();
  }

  /// Si è presentato con una credenziale valida.
  void release() => _link?.release();

  /// Distrugge subito il socket, a qualunque punto sia: niente frame di
  /// chiusura né attesa della risposta.
  void cut() {
    if (_cut) return;
    _cut = true;
    _timer?.cancel();
    _timer = null;
    _link?.destroy();
    unawaited(_raw.close().then<void>((_) {}, onError: (Object _) {}));
    _onCut(this);
  }

  /// Taglia fra [after], o prima, se un taglio era già in programma prima.
  void cutAfter(Duration after) {
    if (_cut) return;
    final due = _clock.elapsed + after;
    final current = _due;
    if (_timer != null && current != null && current <= due) return;
    _timer?.cancel();
    _due = due;
    _timer = Timer(after, cut);
  }

  /// Il server non lo vuole più: chi lo chiude con garbo ha [grace], poi il
  /// socket si distrugge comunque. dart:io chiude il socket di un WebSocket
  /// solo dopo averci scritto tutto, e chi non legge non glielo lascia mai
  /// finire.
  void closing(Duration grace) {
    if (_cut) return;
    _closing = true;
    cutAfter(grace);
  }

  /// Si è presentato: il tempo dell'handshake non vale più. Un taglio per la
  /// chiusura resta.
  void keep() {
    if (_closing) return;
    _timer?.cancel();
    _timer = null;
    _due = null;
  }
}

/// Un campo di testo di un messaggio del telefono, o null: solo una stringa
/// vera, come li legge [decideLink]. A un valore non si chiede mai di farsi
/// stringa: `toString()` su una lista annidata finisce lo stack.
String? _str(Map message, String key) {
  final value = message[key];
  return value is String ? value : null;
}

/// La chiave di una richiesta di upgrade WebSocket ben fatta, o null. Le
/// regole di `WebSocketTransformer.isUpgradeRequest` (GET, `Connection` con
/// `upgrade`, `Upgrade: websocket`, versione 13, una chiave), più quelle che
/// `HttpHeaders.value` imponeva: un solo `Upgrade`, una sola versione e una
/// sola chiave. [head] finisce con la riga vuota.
String? _webSocketKey(Uint8List head) {
  final lines = latin1.decode(head).split('\r\n');
  final request = lines.first.split(' ');
  if (request.length != 3 || request[0] != 'GET' || request[2] != 'HTTP/1.1') {
    return null;
  }
  final headers = <String, List<String>>{};
  for (final line in lines.skip(1)) {
    if (line.isEmpty) continue;
    final colon = line.indexOf(':');
    // Niente righe continuate né nomi con spazi: non vengono da un telefono.
    if (colon <= 0 || line.startsWith(' ') || line.startsWith('\t')) {
      return null;
    }
    final name = line.substring(0, colon).toLowerCase();
    if (name.contains(' ') || name.contains('\t')) return null;
    (headers[name] ??= []).add(line.substring(colon + 1).trim());
  }
  final connection = [
    for (final value in headers['connection'] ?? const <String>[])
      for (final token in value.split(',')) token.trim().toLowerCase(),
  ];
  final upgrade = headers['upgrade'] ?? const <String>[];
  final version = headers['sec-websocket-version'] ?? const <String>[];
  final key = headers['sec-websocket-key'] ?? const <String>[];
  if (!connection.contains('upgrade') ||
      upgrade.length != 1 ||
      upgrade.single.toLowerCase() != 'websocket' ||
      version.length != 1 ||
      version.single != '13' ||
      key.length != 1 ||
      key.single.isEmpty) {
    return null;
  }
  return key.single;
}

/// Un `Socket` sopra il `RawSocket` accettato, in chiaro o già TLS.
///
/// dart:io non costruisce un `Socket` da un `RawSocket`, e quello che esce
/// da `SecureSocket.secureServer` non si chiude più finché l'handshake non
/// finisce: per questo la porta accetta socket grezzi e li avvolge qui. Per
/// il resto si comporta come il `Socket` di dart:io, più due cose:
/// - finché non si presenta con una credenziale valida, tutto quello che il
///   socket manda, testata HTTP compresa, sta in [budget] byte, o si taglia
///   prima che i byte arrivino al parser: dart:io controlla il tetto un
///   frame alla volta e terrebbe in memoria, fino al FIN, un messaggio
///   spezzato in mille frame piccoli;
/// - legge da sé la testata della richiesta ([readHead]); quello che arriva
///   dopo resta a chi ascolterà;
/// - quando finisce ([destroy], il socket sotto chiuso o in errore) lo dice
///   a chi lo tiene, che chiude anche il socket sotto il TLS e libera il
///   posto.
class _LinkSocket extends Stream<Uint8List> implements Socket {
  _LinkSocket(
    this._raw,
    this._ends, {
    required this.budget,
    required void Function() onGone,
  }) : _onGone = onGone {
    _input = StreamController<Uint8List>(
      sync: true,
      onListen: _syncReading,
      onPause: _syncReading,
      onResume: _syncReading,
      onCancel: _onCancel,
    );
    _writer = _Writer(this);
    _sink = IOSink(_writer);
    _raw
      ..readEventsEnabled = false
      ..writeEventsEnabled = false;
    _events = _raw.listen(
      _onEvent,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: true,
    );
  }

  final RawSocket _raw;
  final _Ends _ends;
  final int budget;
  final void Function() _onGone;
  late final StreamController<Uint8List> _input;
  late final _Writer _writer;
  late final IOSink _sink;
  late final StreamSubscription<RawSocketEvent> _events;

  var _received = 0;
  var _released = false;
  var _dead = false;
  var _inputDone = false;

  /// La testata che si sta leggendo, finché non è completa.
  Completer<Uint8List?>? _head;
  final _headBytes = BytesBuilder();
  var _headLimit = 0;

  /// Si è presentato con una credenziale valida.
  bool get released => _released;

  /// Da qui vale solo il tetto per frame del WebSocket.
  void release() => _released = true;

  /// La testata della richiesta HTTP, riga vuota compresa. Null se la
  /// connessione si chiude prima o se la testata supera [limit] byte.
  Future<Uint8List?> readHead(int limit) {
    final head = _head = Completer<Uint8List?>();
    _headLimit = limit;
    if (_dead || _inputDone) {
      _endHead(null);
    } else {
      _setReading(true);
    }
    return head.future;
  }

  void _onEvent(RawSocketEvent event) {
    switch (event) {
      case RawSocketEvent.read:
        _read();
      case RawSocketEvent.write:
        try {
          _writer.write();
        } catch (e, s) {
          _onError(e, s);
          destroy();
        }
      case RawSocketEvent.readClosed:
        _endHead(null);
        _closeInput();
      case RawSocketEvent.closed:
        break;
    }
  }

  void _read() {
    if (_dead) return;
    final Uint8List? data;
    try {
      data = _raw.read();
    } catch (e, s) {
      _onError(e, s);
      return;
    }
    if (data == null || data.isEmpty) return;
    if (!_released) {
      _received += data.length;
      if (_received > budget) {
        destroy();
        return;
      }
    }
    if (_head != null) {
      _readHead(data);
    } else if (!_inputDone) {
      _input.add(data);
    }
  }

  void _readHead(Uint8List data) {
    final from = _headBytes.length < 3 ? 0 : _headBytes.length - 3;
    _headBytes.add(data);
    final all = _headBytes.toBytes();
    int? end;
    for (var i = from; i + 3 < all.length; i++) {
      if (all[i] == 13 && all[i + 1] == 10 && all[i + 2] == 13) {
        if (all[i + 3] == 10) {
          end = i + 4;
          break;
        }
      }
    }
    if (end == null) {
      if (all.length > _headLimit) _endHead(null);
      return;
    }
    if (end > _headLimit) {
      _endHead(null);
      return;
    }
    // Quello che è arrivato insieme alla testata è di chi ascolterà: resta
    // nel flusso, prima di tutto il resto. Una copia, non una vista: il
    // parser dei frame di dart:io legge dal buffer sotto la lista e ignora
    // dove la vista comincia.
    if (end < all.length) _input.add(all.sublist(end));
    _endHead(Uint8List.sublistView(all, 0, end));
  }

  void _endHead(Uint8List? head) {
    final pending = _head;
    if (pending == null) return;
    _head = null;
    _headBytes.clear();
    // Fino a chi ascolta non si legge altro.
    _setReading(false);
    pending.complete(head);
  }

  void _setReading(bool on) {
    if (_dead) return;
    try {
      _raw.readEventsEnabled = on;
    } catch (_) {
      // Già chiuso: lo dice l'evento che arriva.
    }
  }

  void _syncReading() {
    if (_head == null) _setReading(_input.hasListener && !_input.isPaused);
  }

  void _onCancel() {
    _inputDone = true;
    if (_dead) return;
    // Come il Socket di dart:io: chi smette di leggere chiude quel lato, e
    // con l'altro già chiuso il socket se ne va.
    try {
      _raw.shutdown(SocketDirection.receive);
    } catch (_) {
      // Già chiuso.
    }
  }

  void _closeInput() {
    if (_inputDone) return;
    _inputDone = true;
    _input.close();
  }

  /// Il socket sotto è chiuso, dalla sua parte o a saluto finito: da qui è
  /// distrutto, e il posto si libera subito, senza aspettare il tempo della
  /// chiusura.
  void _onDone() {
    _endHead(null);
    _closeInput();
    _writer.done();
    destroy();
  }

  void _onError(Object error, StackTrace stackTrace) {
    _endHead(null);
    if (!_inputDone) {
      _inputDone = true;
      if (_input.hasListener) _input.addError(error, stackTrace);
      _input.close();
    }
    _writer.done(error, stackTrace);
    destroy();
  }

  /// Il lato di scrittura è finito (`close()`): come il Socket di dart:io.
  void _closeOutput() {
    if (_dead) return;
    try {
      _raw.shutdown(SocketDirection.send);
      _raw.writeEventsEnabled = false;
    } catch (_) {
      // Già chiuso.
    }
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _input.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Encoding get encoding => _sink.encoding;

  @override
  set encoding(Encoding value) => _sink.encoding = value;

  @override
  void write(Object? object) => _sink.write(object);

  @override
  void writeln([Object? object = '']) => _sink.writeln(object);

  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);

  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnsupportedError('Cannot send errors on sockets');

  @override
  Future addStream(Stream<List<int>> stream) => _sink.addStream(stream);

  @override
  Future flush() => _sink.flush();

  @override
  Future close() => _sink.close();

  @override
  Future get done => _sink.done;

  /// Chiude subito, senza frame di chiusura né attesa della risposta. Il
  /// `close()` di un socket TLS che ha ancora da scrivere non chiude il
  /// socket sotto: lo chiude chi lo tiene ([_onGone]).
  @override
  void destroy() {
    if (_dead) return;
    _dead = true;
    _writer.stop();
    _endHead(null);
    unawaited(_events.cancel());
    unawaited(_raw.close().then<void>((_) {}, onError: (Object _) {}));
    _closeInput();
    _writer.done();
    _onGone();
  }

  @override
  int get port => _ends.port;

  @override
  int get remotePort => _ends.remotePort;

  @override
  InternetAddress get address => _ends.address;

  @override
  InternetAddress get remoteAddress => _ends.remoteAddress;

  @override
  bool setOption(SocketOption option, bool enabled) {
    if (_dead) throw const SocketException.closed();
    return _raw.setOption(option, enabled);
  }

  @override
  Uint8List getRawOption(RawSocketOption option) {
    if (_dead) throw const SocketException.closed();
    return _raw.getRawOption(option);
  }

  @override
  void setRawOption(RawSocketOption option) {
    if (_dead) throw const SocketException.closed();
    _raw.setRawOption(option);
  }
}

/// Il lato di scrittura di [_LinkSocket], come quello del Socket di dart:io:
/// un flusso alla volta, in pausa finché il sistema non prende il resto.
class _Writer implements StreamConsumer<List<int>> {
  _Writer(this._link);

  final _LinkSocket _link;
  StreamSubscription<List<int>>? _subscription;
  Completer<void>? _streamDone;
  List<int>? _buffer;
  var _offset = 0;
  var _paused = false;

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    final completer = _streamDone = Completer<void>();
    if (_link._dead) {
      done();
      return completer.future;
    }
    _subscription = stream.listen(
      (data) {
        _buffer = data;
        _offset = 0;
        try {
          write();
        } catch (e, s) {
          _buffer = null;
          _link.destroy();
          done(e, s);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _link.destroy();
        done(error, stackTrace);
      },
      // Un flusso in pausa non dà la fine: arriva solo a scritture finite.
      onDone: done,
      cancelOnError: true,
    );
    return completer.future;
  }

  @override
  Future<void> close() {
    _link._closeOutput();
    return Future<void>.value();
  }

  void write() {
    final subscription = _subscription;
    final buffer = _buffer;
    if (subscription == null || buffer == null || _link._dead) return;
    if (_offset < buffer.length) {
      _offset += _link._raw.write(buffer, _offset, buffer.length - _offset);
    }
    if (_offset < buffer.length) {
      if (!_paused) {
        _paused = true;
        subscription.pause();
      }
      _link._raw.writeEventsEnabled = true;
    } else {
      _buffer = null;
      if (_paused) {
        _paused = false;
        subscription.resume();
      }
    }
  }

  void done([Object? error, StackTrace? stackTrace]) {
    final completer = _streamDone;
    if (completer == null) return;
    _streamDone = null;
    if (error != null) {
      completer.completeError(error, stackTrace);
    } else {
      completer.complete();
    }
  }

  void stop() {
    final subscription = _subscription;
    if (subscription == null) return;
    unawaited(subscription.cancel());
    _subscription = null;
    _paused = false;
    _buffer = null;
  }
}
