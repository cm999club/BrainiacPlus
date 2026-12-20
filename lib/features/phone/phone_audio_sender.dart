import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/services/audio_handshake.dart';
import '../../core/services/audio_source.dart';
import '../../core/services/device_link/link_identity.dart';
import '../../core/services/device_link/linked_device.dart';
import '../../core/services/device_link/relay/relay_address.dart';
import '../../core/services/device_pairing.dart';
import '../settings/settings_paths.dart';
import 'android_mic_source.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Why the microphone did not open, said so a person knows what to do.
///
/// «Non riesco ad aprire il microfono» was the same sentence for a refused
/// permission — where the only way out is the system settings, because
/// after «non chiedere più» no dialog ever appears again — and for a
/// microphone held by a call. Those need opposite actions.
String micOpenFailureReason(AudioSource source, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final failure = source is AndroidMicSource ? source.lastFailure : null;
  return switch (failure) {
    MicOpenFailure.permissionDenied => t.pasMicDenied,
    MicOpenFailure.deviceRefused => t.pasMicBusy,
    null => t.pasMicCant,
  };
}

/// How long the phone's TTS takes to read [text], generously: Android's
/// Italian voice runs at roughly 14 characters a second. Over-estimating
/// costs a second of deafness; under-estimating lets the Core hear its own
/// reply and answer it.
Duration estimatePhoneSpeech(String text) {
  final ms = 800 + text.trim().length * 75;
  return Duration(milliseconds: ms.clamp(0, 90000));
}

/// Deafness kept after the phone's last spoken word, for the room's echo.
const speechEchoTail = Duration(milliseconds: 400);

/// What a successful pairing gives the phone: its id and its own token,
/// to present on every stream from now on.
class PairResult {
  final String deviceId;
  final String token;

  /// L'impronta del computer da fissare: quella del QR, o quella vista
  /// appaiando a mano. Null solo con una connessione finta nei test.
  final String? fingerprint;

  /// The desktop's name, to say «collegato a workstation».
  final String desktop;

  const PairResult({
    required this.deviceId,
    required this.token,
    required this.desktop,
    this.fingerprint,
  });
}

/// «Non raggiungibile», con la causa quasi sempre giusta. Il QR porta ogni
/// indirizzo del computer, quello di casa per primo: per un 100.x il
/// telefono è fuori casa senza Tailscale (in casa gli basta la Wi-Fi), per
/// un indirizzo di casa l'app è chiusa sul computer o la Wi-Fi è un'altra.
String unreachableReason(String host, int port, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  if (isRelayMarker(host, port) || isDirectMarker(host, port)) {
    return t.pasUnreachRelay;
  }
  return isTailnetAddress(host)
      ? t.pasUnreachTail('$host:$port')
      : t.pasUnreachHome('$host:$port');
}

/// What the phone is doing right now.
enum SendingState {
  idle,
  connecting,

  /// Connected and the desktop accepted the handshake.
  streaming,

  /// The desktop said no, or the connection failed.
  refused,
}

/// Sends the phone's microphone to a paired desktop.
///
/// Deliberately dumb: it captures and forwards. Voice detection, wake word,
/// transcription and the answer all live on the desktop, where the GPU is.
/// A phone that tried to do any of that would drain its battery to duplicate
/// something already written and tested.
class PhoneAudioSender {
  final AudioSource source;

  /// Injected so the connection can be faked in a test; the real one is
  /// [_pinnedConnect]: `wss://` trusting only the certificate whose
  /// fingerprint came in the QR.
  final Future<WebSocket> Function(String url, String? fingerprint)? _connect;

  /// How long a silent host gets before it counts as unreachable.
  final Duration connectTimeout;

  PhoneAudioSender({
    required this.source,
    Future<WebSocket> Function(String url, String? fingerprint)? connect,
    this.connectTimeout = const Duration(seconds: 5),
    DateTime Function()? now,
    AppLocalizations Function()? l10n,
  }) : _connect = connect,
       _l10n = l10n,
       _now = now ?? DateTime.now;

  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  /// Le parole dei motivi di questo invio (la lingua dell'app, italiano
  /// senza): chi confronta un motivo usa queste.
  AppLocalizations get words => _t;

  /// Il motivo del collegamento perso, nelle parole di [words].
  String get lostLinkText => _t.pasLostLink;

  /// Vero quando l'ultimo tentativo ha trovato un certificato diverso da
  /// quello del QR: qualcuno in mezzo, o un altro computer allo stesso
  /// indirizzo. Il token non è partito: il TLS si rompe prima.
  bool pinMismatch = false;

  static const wrongComputerReason =
      'Il computer risponde con un certificato diverso da quello del QR: non '
      'è il computer che hai collegato. Ricollega il telefono inquadrando il '
      'QR.';

  /// Detto quando non c'è un'impronta con cui riconoscere il computer:
  /// un telefono collegato prima della cifratura (token o codice v1 senza
  /// impronta). Mandarli a un certificato qualsiasi li consegnerebbe a chi
  /// si mette in mezzo sulla Wi-Fi.
  static const relinkReason =
      'Il collegamento è diventato cifrato: ricollega il telefono '
      'inquadrando il QR del computer ($kSettingsLinkPhone).';

  /// Sempre `wss://`: il desktop parla solo TLS. Ogni tentativo ha il suo
  /// [attempt]: un tentativo abbandonato che finisce dopo non scrive
  /// sull'impronta di un altro.
  Future<WebSocket> _open(
    String host,
    int port,
    String? fingerprint,
    _TlsAttempt attempt, {
    bool firstUse = false,
  }) async {
    // Il segnaposto del punto d'incontro diventa il ponte locale, un nome
    // `.local` il suo indirizzo di adesso.
    final resolved = await resolveLinkAddress(host, port);
    if (resolved == null) {
      throw SocketException('$host non risponde');
    }
    final address = resolved.host.contains(':')
        ? '[${resolved.host}]'
        : resolved.host;
    final url = 'wss://$address:${resolved.port}';
    final injected = _connect;
    if (injected != null) return injected(url, fingerprint);
    return _pinnedConnect(url, fingerprint, attempt, firstUse: firstUse);
  }

  /// Nessuna CA: il certificato del computer è autofirmato e si riconosce
  /// solo dall'impronta (anche il nome, un IP, non conta). Senza impronta
  /// si accetta e si ricorda SOLO appaiando a mano ([firstUse]): fiducia al
  /// primo uso, poi fissata come quella del QR. Mai per un flusso.
  Future<WebSocket> _pinnedConnect(
    String url,
    String? fingerprint,
    _TlsAttempt attempt, {
    required bool firstUse,
  }) {
    if (fingerprint == null && !firstUse) {
      return Future.error(StateError('nessuna impronta da verificare'));
    }
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      // Chiamato per ogni certificato della catena che non si verifica:
      // una corrispondenza su uno non basta se un altro viene rifiutato,
      // ed è TLS a decidere — qui si risponde solo per quello mostrato.
      ..badCertificateCallback = (cert, _, _) {
        final seen = certFingerprint(cert.der);
        attempt.seen = seen;
        if (fingerprint == null) return true;
        final ok = deviceTokensMatch(seen, fingerprint);
        if (!ok) attempt.mismatch = true;
        return ok;
      };
    return WebSocket.connect(url, customClient: client);
  }

  WebSocket? _socket;
  StreamSubscription<List<int>>? _frames;
  StreamSubscription? _replies;

  SendingState _state = SendingState.idle;
  SendingState get state => _state;

  final _states = StreamController<SendingState>.broadcast();
  Stream<SendingState> get states => _states.stream;

  final _events = StreamController<Map<String, dynamic>>.broadcast();

  /// La metà di ritorno della conversazione: dopo l'handshake il desktop
  /// manda eventi JSON — cosa ha sentito, cosa risponde, in che stato è.
  /// Overridable così i test dello schermo possono spingere eventi senza
  /// una rete vera.
  Stream<Map<String, dynamic>> get events => _events.stream;

  /// Why the desktop refused, in its own words. Shown as-is: the desktop
  /// knows what is wrong and has already phrased it for a person.
  String? refusalReason;

  /// The same refusal, by name, for the code: `unknownDevice` means the
  /// phone's token is dead and must be forgotten. Null for a desktop of
  /// before v2, which sent only the reason.
  HandshakeRefusal? refusal;

  /// True when the last [start] reached the desktop and it answered — a
  /// wrong code, a busy slot. Trying the computer's other addresses then
  /// would only replace the desktop's real reason with «non raggiungibile».
  bool desktopAnswered = false;

  /// Chiude con un motivo solo un giro di indirizzi dello stesso computer
  /// in cui nessuno ha risposto, come l'iPhone. Ogni tentativo riscrive il
  /// motivo, e così restava quello dell'ultimo indirizzo. Un certificato
  /// diverso visto su uno qualsiasi è la causa vera e vince su «non
  /// raggiungibile»: riprovare non la cura, serve un QR. Altrimenti resta
  /// [unansweredReason], quello che il giro ha scelto: di un indirizzo
  /// raggiunto ma muto, se ce n'è uno; altrimenti del primo indirizzo di
  /// casa provato, o del primo se erano tutti nella tailnet. L'ultimo, col
  /// QR che porta la casa per prima, sarebbe la tailnet anche per chi è in
  /// casa.
  void settleUnanswered({
    required String? unansweredReason,
    required bool sawWrongComputer,
  }) {
    pinMismatch = sawWrongComputer;
    refusalReason = sawWrongComputer
        ? _t.pasWrongPc
        : unansweredReason ?? refusalReason;
  }

  /// Trades the QR's one-time [invite] for this phone's own token.
  ///
  /// A socket of its own, closed by the desktop after the answer: the
  /// stream is a separate [start] with the token. Null on any failure, with
  /// [refusalReason] (and [refusal] when the desktop named it) set; null
  /// with no reason when [cancel] gave it up before the request left. After
  /// that the desktop's yes still comes back, with no state or reason: the
  /// desktop has already saved the new key, and the caller decides whether
  /// to keep it.
  Future<PairResult?> pair({
    required String host,
    required int port,
    required String invite,
    required String deviceName,
    String? fingerprint,
    String platform = 'android',
    String? deviceId,
  }) async {
    refusalReason = null;
    refusal = null;
    desktopAnswered = false;
    pinMismatch = false;
    _set(SendingState.connecting);
    final attempt = _TlsAttempt();
    // Abbandonabile come [start] finché la richiesta non parte: «Annulla»
    // non aspetta un indirizzo appeso.
    final cancelled = _cancelSignal = Completer<void>();
    final pending = _open(
      host,
      port,
      fingerprint,
      attempt,
      firstUse: fingerprint == null,
    ).timeout(connectTimeout);
    final WebSocket socket;
    try {
      final opened = await Future.any<WebSocket?>([
        pending,
        cancelled.future.then((_) => null),
      ]);
      if (opened == null) {
        // Se il socket arriva dopo, si chiude da solo.
        unawaited(pending.then((late) => late.close(), onError: (_) {}));
        return null;
      }
      socket = opened;
    } catch (_) {
      if (cancelled.isCompleted) return null;
      pinMismatch = attempt.mismatch;
      refusalReason = pinMismatch
          ? _t.pasWrongPc
          : unreachableReason(host, port, _t);
      _set(SendingState.refused);
      return null;
    }
    try {
      socket.add(
        jsonEncode({
          'v': 2,
          'type': 'pair',
          'invite': normalizePairingCode(invite),
          'device': deviceName,
          'platform': platform,
          'deviceId': ?deviceId,
        }),
      );
      // Partita la richiesta, il desktop può aver già sostituito la chiave
      // di questo telefono (appaiarsi di nuovo allo stesso computer la
      // cambia): buttare la risposta lasciava il telefono con una chiave
      // morta. «Annulla» la lascia arrivare, entro i soliti 5 s; stato e
      // motivo restano quelli dell'«Annulla».
      final first = await socket.first.timeout(const Duration(seconds: 5));
      final reply = jsonDecode(first.toString());
      final paired = _pairedFrom(reply, fingerprint ?? attempt.seen);
      if (cancelled.isCompleted) return paired;
      desktopAnswered = true;
      if (paired != null) {
        _set(SendingState.idle);
        return paired;
      }
      _readRefusal(reply);
    } catch (_) {
      if (cancelled.isCompleted) return null;
      refusalReason ??= _t.pasNoPairing;
    } finally {
      unawaited(socket.close().catchError((_) {}));
    }
    _set(SendingState.refused);
    return null;
  }

  /// Il sì del desktop a un appaiamento, o null per qualunque altra cosa.
  PairResult? _pairedFrom(Object? reply, String? fingerprint) {
    if (reply is! Map ||
        reply['ok'] != true ||
        reply['type'] != 'paired' ||
        (reply['token']?.toString() ?? '').isEmpty) {
      return null;
    }
    return PairResult(
      deviceId: reply['deviceId'].toString(),
      token: reply['token'].toString(),
      desktop: reply['desktop']?.toString() ?? 'computer',
      fingerprint: fingerprint,
    );
  }

  void _readRefusal(Object? reply) {
    if (reply is! Map) return;
    refusalReason = reply['reason']?.toString();
    refusal = HandshakeRefusal.byName(reply['refusal']?.toString());
  }

  /// Connects, presents this phone's token ([deviceId] and [token] from
  /// [pair]), and starts forwarding audio. Without a token, or without the
  /// fingerprint of the computer, nothing is sent: the phone must pair again.
  ///
  /// Returns false on any refusal, with [refusalReason] set — never an
  /// exception the screen has to interpret.
  Future<bool> start({
    required String host,
    required int port,
    String? deviceId,
    String? token,
    String? fingerprint,
    required String deviceName,
  }) async {
    try {
      return await _startUnguarded(
        host: host,
        port: port,
        deviceId: deviceId,
        token: token,
        fingerprint: fingerprint,
        deviceName: deviceName,
      );
    } catch (_) {
      // Il microfono o la rete hanno lanciato (per esempio il servizio in primo
      // piano non è permesso con l'app in background): è un rifiuto con un
      // motivo, e lo schermo non resta in attesa.
      try {
        await _close();
      } catch (_) {}
      desktopAnswered = false;
      refusalReason = _t.pasStartFailed;
      _set(SendingState.refused);
      return false;
    }
  }

  /// Il motivo quando il microfono non si apre per un errore, non per un no.
  static const startFailedReason =
      'Il microfono non si è potuto aprire adesso. Tienilo in primo piano e '
      'riprova.';

  Future<bool> _startUnguarded({
    required String host,
    required int port,
    String? deviceId,
    String? token,
    String? fingerprint,
    required String deviceName,
  }) async {
    if (_state == SendingState.streaming) return true;
    _set(SendingState.connecting);
    refusalReason = null;
    refusal = null;
    desktopAnswered = false;
    pinMismatch = false;
    // Un flusso parte solo verso un computer riconosciuto, con un token: senza
    // impronta (collegato prima della cifratura) o senza token non parte nulla.
    if ((fingerprint == null && _connect == null) ||
        deviceId == null ||
        token == null) {
      refusalReason = _t.pasRelink(kSettingsLinkPhone);
      desktopAnswered = true;
      _set(SendingState.refused);
      return false;
    }
    final attempt = _TlsAttempt();
    final cancelled = _cancelSignal = Completer<void>();

    try {
      // Senza timeout, un indirizzo che non risponde (firewall, IP sbagliato,
      // desktop spento) lascia la connessione TCP appesa per minuti e la
      // schermata su «Mi collego…» — visto succedere al primo collaudo reale.
      final pending = _open(
        host,
        port,
        fingerprint,
        attempt,
      ).timeout(connectTimeout);
      final socket = await Future.any<WebSocket?>([
        pending,
        cancelled.future.then((_) => null),
      ]);
      if (socket == null) {
        // Annullato mentre il TCP era appeso: se il socket arriva dopo, si
        // chiude da solo invece di restare aperto verso il desktop.
        unawaited(pending.then((late) => late.close(), onError: (_) {}));
        return false;
      }
      _socket = socket;
      // Anche il telefono deve accorgersi di un desktop sparito senza
      // chiudere (riavvio, rete cambiata): senza ping resterebbe su
      // «Sto trasmettendo» verso il nulla.
      _socket!.pingInterval = const Duration(seconds: 5);
    } catch (e) {
      if (cancelled.isCompleted) return false;
      // Con il cosa e il cosa-fare. Con la v2 la porta è aperta finché il
      // telefono è collegato, anche a orecchio spento (allora il desktop
      // risponde `notListening`): irraggiungibile vuol dire app chiusa o
      // rete diversa.
      pinMismatch = attempt.mismatch;
      refusalReason = pinMismatch
          ? _t.pasWrongPc
          : unreachableReason(host, port, _t);
      _set(SendingState.refused);
      return false;
    }

    final accepted = Completer<bool>();
    final live = _socket!;
    _replies = live.listen(
      (message) {
        // Dopo l'handshake i testi sono eventi del Core: heard/reply/state.
        if (accepted.isCompleted) {
          if (message is! String) return;
          try {
            final event = jsonDecode(message);
            if (event is Map<String, dynamic> && !_events.isClosed) {
              _events.add(event);
            }
          } catch (_) {
            // Un evento malformato non è un motivo per chiudere l'audio.
          }
          return;
        }
        try {
          final reply = jsonDecode(message.toString());
          desktopAnswered = true;
          if (reply is Map && reply['ok'] == true) {
            accepted.complete(true);
          } else {
            _readRefusal(reply);
            accepted.complete(false);
          }
        } catch (_) {
          accepted.complete(false);
        }
      },
      onDone: () {
        if (!accepted.isCompleted) accepted.complete(false);
        unawaited(_lost(live));
      },
      onError: (_) {
        if (!accepted.isCompleted) accepted.complete(false);
        unawaited(_lost(live));
      },
    );

    final format = {
      'rate': requiredSampleRate,
      'channels': requiredChannels,
      'format': requiredFormat,
    };
    _socket!.add(
      jsonEncode({
        'v': 2,
        'type': 'stream',
        'deviceId': deviceId,
        'token': token,
        'device': deviceName,
        ...format,
      }),
    );

    // A desktop that never answers is a refusal too: without the timeout the
    // screen would sit on "connecting" for as long as the user is patient.
    final ok = await Future.any([
      accepted.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      ),
      cancelled.future.then((_) => false),
    ]);
    if (cancelled.isCompleted) return false;

    if (!ok) {
      refusalReason ??= _t.pasNoAnswer;
      await stop();
      _set(SendingState.refused);
      return false;
    }

    // The microphone opens only after the desktop has said yes: asking for
    // the permission and then being refused would be a dialog for nothing.
    final micOpen = await source.open();
    if (cancelled.isCompleted) {
      await source.close();
      return false;
    }
    if (!micOpen) {
      refusalReason = micOpenFailureReason(source, _t);
      await stop();
      _set(SendingState.refused);
      return false;
    }

    // Il socket può essere caduto mentre il dialogo del permesso era
    // aperto: senza questo controllo il microfono registrerebbe verso il
    // nulla e lo schermo direbbe «Sto trasmettendo».
    if (_socket == null) {
      await source.close();
      // «Annulla» premuto mentre il microfono si richiudeva: vince la scelta
      // dell'utente. Detto «collegamento perso» dopo, sopra il motivo che
      // cancel() aveva appena tolto, lo schermo riprovava da solo e
      // riapriva il microfono, con nessuno a toccare il telefono.
      if (cancelled.isCompleted) return false;
      refusalReason = _t.pasLostLink;
      _set(SendingState.refused);
      return false;
    }

    _frames = source.frames.listen(
      (frame) {
        // Mentre il telefono legge la risposta, il suo microfono sentirebbe
        // la sua stessa voce e il Core risponderebbe a sé stesso.
        final until = _mutedUntil;
        if (until != null && _now().isBefore(until)) return;
        _socket?.add(frame);
      },
      onDone: _micEnded,
      onError: (_) => _micEnded(),
    );
    _set(SendingState.streaming);
    return true;
  }

  DateTime? _mutedUntil;
  final DateTime Function() _now;

  /// Stops forwarding audio for [duration] (zero lifts it): the phone is
  /// reading the Core's reply out loud through its own speaker.
  void muteFor(Duration duration) {
    _mutedUntil = duration > Duration.zero ? _now().add(duration) : null;
  }

  /// Detto quando il microfono smette da solo a trasmissione avviata.
  static const micLostReason =
      'Il microfono si è interrotto: probabilmente una chiamata o un\'altra '
      'app lo sta usando. Chiudila e riprendi.';

  /// The microphone stream ended without the user pressing Stop. Before,
  /// this was a plain stop — «Trasmissione ferma» with no reason.
  Future<void> _micEnded() async {
    if (_state != SendingState.streaming) return;
    final stops = _stopRequests;
    await _close();
    // «Ferma» premuto mentre si chiudeva: vince la scelta dell'utente.
    if (stops != _stopRequests) return;
    refusalReason = _t.pasMicLost;
    _set(SendingState.refused);
  }

  /// Detto quando il desktop sparisce a trasmissione avviata.
  static const lostLinkReason =
      'Collegamento col desktop perso: è stato chiuso, riavviato, o la rete '
      'è cambiata.';

  /// The socket ended without the user pressing Stop. Before, this went to
  /// «idle» with no reason — indistinguishable from a deliberate stop, so
  /// the screen could neither explain it nor retry.
  Future<void> _lost(WebSocket socket) async {
    // Già staccato: uno stop() voluto (dell'utente, di un rifiuto) lo sta
    // chiudendo, e quella chiusura non è una perdita.
    if (!identical(_socket, socket)) return;
    final wasStreaming = _state == SendingState.streaming;
    final stops = _stopRequests;
    await _close();
    // «Ferma» premuto mentre la perdita chiudeva microfono e socket (due
    // giri sul canale di piattaforma): la scelta dell'utente vince. Detto
    // «collegamento perso» dopo, lo schermo riprovava da solo e riapriva il
    // microfono, con nessuno a toccare il telefono.
    if (wasStreaming && stops == _stopRequests) {
      refusalReason = _t.pasLostLink;
      _set(SendingState.refused);
    }
  }

  Completer<void>? _cancelSignal;

  /// Gives up a [start] still in progress — an address that hangs, a
  /// desktop that does not answer. Without it the screen sat on «Mi
  /// collego…» for up to ten seconds per address with no way out.
  Future<void> cancel() async {
    final signal = _cancelSignal;
    if (signal != null && !signal.isCompleted) signal.complete();
    refusalReason = null;
    _state = SendingState.idle; // not «refused»: the user chose this
    await stop();
    _set(SendingState.idle);
  }

  /// Quante volte è stato chiesto di fermarsi ([stop], anche da [cancel]):
  /// una perdita che si stava chiudendo e finisce dopo non riscrive quella
  /// scelta col suo motivo.
  var _stopRequests = 0;

  Future<void> stop() {
    _stopRequests++;
    return _close();
  }

  /// Chiude microfono e socket. Tutto si stacca prima della prima attesa:
  /// un [_lost] del socket che arriva mentre si chiude lo trova già
  /// staccato, e sa che la chiusura è voluta.
  Future<void> _close() async {
    final frames = _frames;
    final replies = _replies;
    final socket = _socket;
    _frames = null;
    _replies = null;
    _socket = null;
    await frames?.cancel();
    await replies?.cancel();
    await socket?.close();

    await source.close();
    if (_state != SendingState.refused) _set(SendingState.idle);
  }

  void _set(SendingState next) {
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  Future<void> dispose() async {
    await stop();
    await _states.close();
    await _events.close();
  }
}

/// Quel che un tentativo di collegamento ha visto, suo soltanto.
class _TlsAttempt {
  String? seen;
  bool mismatch = false;
}
