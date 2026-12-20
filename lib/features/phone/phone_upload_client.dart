import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/services/audio_handshake.dart';
import '../../core/services/device_link/device_link_protocol.dart'
    show uploadHello;
import '../../core/services/device_link/link_identity.dart';
import '../../core/services/device_link/linked_device.dart';
import '../../core/services/device_link/relay/relay_address.dart';
import 'phone_session_client.dart' show PhoneApiException;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Dove e con quale chiave mandare un file: l'indirizzo della sessione
/// aperta e il collegamento ricordato.
typedef PhoneUploadTarget = ({
  String host,
  int port,
  String deviceId,
  String token,
  String fingerprint,
});

/// Chi interrompe un invio dall'esterno (il pulsante «Ferma»).
class PhoneUploadCancel {
  var _cancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  void _onCancel(void Function() listener) => _listeners.add(listener);
}

/// Manda un file al computer su un socket suo (handshake `upload`), con la
/// stessa impronta del QR della sessione dati. Il computer dice da dove
/// riprendere (un invio interrotto dello stesso file non riparte da zero),
/// poi il file parte a pezzi binari; il computer conferma i byte scritti su
/// disco e il telefono non ne tiene in volo più di [window].
class PhoneUploadClient {
  PhoneUploadClient({
    this.chunkBytes = 256 * 1024,
    this.window = 8 * 1024 * 1024,
    this.connectTimeout = const Duration(seconds: 10),
    this.stallTimeout = const Duration(seconds: 60),
    this.httpClientFactory = HttpClient.new,
    AppLocalizations Function()? l10n,
  }) : _l10n = l10n;

  /// Le parole dei motivi: la lingua dell'app, italiano senza.
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  /// Un pezzo: ben sotto il frame più grande che il computer legge (1 MiB).
  final int chunkBytes;

  /// Byte mandati e non ancora confermati, al massimo.
  final int window;
  final Duration connectTimeout;

  /// Quanto si aspetta una conferma (o la fine) prima di dire che la rete è
  /// ferma: il parziale resta sul computer, e il prossimo tentativo riprende.
  final Duration stallTimeout;

  /// Come in [PhoneSessionClient]: il factory DEVE passare `context`, è lui
  /// che fa arrivare il certificato al controllo dell'impronta.
  @visibleForTesting
  final HttpClient Function({SecurityContext? context}) httpClientFactory;

  /// Manda [size] byte letti da [read] (che parte dal byte che gli si dà)
  /// al progetto [project] col nome [name]. Torna il percorso del file nel
  /// progetto (`inbox/video.mp4`); lancia [PhoneApiException] con il codice
  /// del computer, o `offline` / `timeout` / `cancelled`.
  Future<String> send({
    required PhoneUploadTarget target,
    required String project,
    required String name,
    required int size,
    required Stream<List<int>> Function(int offset) read,
    void Function(int confirmed)? onProgress,
    PhoneUploadCancel? cancel,
  }) async {
    final resolved = await resolveLinkAddress(target.host, target.port);
    if (resolved == null) throw PhoneApiException('offline', _t.pscUnreachable);
    final host = resolved.host.contains(':')
        ? '[${resolved.host}]'
        : resolved.host;
    final client =
        httpClientFactory(context: SecurityContext(withTrustedRoots: false))
          ..badCertificateCallback = (cert, _, _) =>
              deviceTokensMatch(certFingerprint(cert.der), target.fingerprint);
    WebSocket socket;
    try {
      socket = await WebSocket.connect(
        'wss://$host:${resolved.port}',
        customClient: client,
      ).timeout(connectTimeout);
    } catch (_) {
      client.close(force: true);
      throw PhoneApiException('offline', _t.pscUnreachable);
    }
    client.close();
    socket.pingInterval = const Duration(seconds: 5);

    final session = _UploadSession(socket, onProgress, _t);
    cancel?._onCancel(session.cancel);
    try {
      socket.add(
        jsonEncode(
          uploadHello(
            deviceId: target.deviceId,
            token: target.token,
            project: project,
            name: name,
            size: size,
          ),
        ),
      );
      final offset = await session.ready.timeout(
        connectTimeout,
        onTimeout: () => throw PhoneApiException('timeout', _t.pucNoAnswer),
      );
      if (cancel?.isCancelled ?? false) throw _cancelled;
      // Quello che il computer ha già vale come confermato: la finestra
      // conta da qui.
      session.acked = offset;
      onProgress?.call(offset);
      var sent = offset;
      if (sent < size) {
        await for (final piece in _pieces(read(offset), chunkBytes)) {
          if (session.failure != null) throw session.failure!;
          while (sent - session.acked >= window) {
            await session.waitAck(stallTimeout);
          }
          final take = piece.length > size - sent ? size - sent : piece.length;
          if (take <= 0) break;
          socket.add(take == piece.length ? piece : piece.sublist(0, take));
          sent += take;
        }
        if (sent < size) {
          throw PhoneApiException('readError', _t.pucShorter);
        }
      }
      return await session.done.timeout(
        stallTimeout + Duration(seconds: size ~/ (1 << 30) * 30),
        onTimeout: () => throw PhoneApiException('timeout', _t.pucNoEnd),
      );
    } finally {
      unawaited(socket.close().catchError((Object _) {}));
    }
  }
}

const _cancelled = PhoneApiException('cancelled', 'Invio fermato.');

/// I byte di [source] a pezzi di al più [max].
Stream<List<int>> _pieces(Stream<List<int>> source, int max) async* {
  await for (final data in source) {
    if (data.length <= max) {
      yield data;
      continue;
    }
    for (var i = 0; i < data.length; i += max) {
      yield data.sublist(i, i + max > data.length ? data.length : i + max);
    }
  }
}

/// Quello che il computer risponde su un socket di invio.
class _UploadSession {
  _UploadSession(this.socket, this.onProgress, this._t) {
    _sub = socket.listen(
      _onMessage,
      onDone: () => _fail(PhoneApiException('offline', _t.pucDropped)),
      onError: (_) => _fail(PhoneApiException('offline', _t.pucDropped)),
      cancelOnError: true,
    );
    // Un rifiuto che arriva mentre nessuno aspetta ancora la fine non è un
    // errore perso: lo legge chi aspetta dopo.
    _ready.future.ignore();
    _done.future.ignore();
  }

  final WebSocket socket;
  final AppLocalizations _t;
  final void Function(int confirmed)? onProgress;
  late final StreamSubscription<dynamic> _sub;

  final _ready = Completer<int>();
  final _done = Completer<String>();
  Completer<void>? _ackWaiter;
  int acked = 0;
  PhoneApiException? failure;

  Future<int> get ready => _ready.future;
  Future<String> get done => _done.future;

  void cancel() {
    _fail(_cancelled);
    unawaited(socket.close().catchError((Object _) {}));
  }

  Future<void> waitAck(Duration timeout) {
    if (failure != null) return Future.error(failure!);
    final waiter = _ackWaiter ??= Completer<void>();
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        final stalled = PhoneApiException('timeout', _t.pucStalled);
        _fail(stalled);
        throw stalled;
      },
    );
  }

  void _onMessage(Object? message) {
    if (message is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(message);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final ack = decoded['ack'];
    if (ack is int) {
      acked = ack;
      onProgress?.call(ack);
      final waiter = _ackWaiter;
      _ackWaiter = null;
      waiter?.complete();
      return;
    }
    if (decoded['ok'] == true) {
      if (decoded['done'] == true) {
        final path = decoded['path'];
        if (!_done.isCompleted) {
          _done.complete(path is String ? path : '');
        }
        unawaited(_sub.cancel());
        return;
      }
      final offset = decoded['offset'];
      if (!_ready.isCompleted) _ready.complete(offset is int ? offset : 0);
      return;
    }
    // Un rifiuto: dell'handshake (`refusal`) o dell'invio (`error`).
    final refusal = HandshakeRefusal.byName(decoded['refusal']?.toString());
    final code = decoded['error']?.toString() ?? refusal?.name ?? 'refused';
    var reason =
        decoded['reason']?.toString() ?? refusal?.message ?? _t.pucRefused;
    if (refusal == HandshakeRefusal.malformed) {
      reason = _t.pucOld;
    }
    _fail(PhoneApiException(code, reason));
  }

  void _fail(PhoneApiException e) {
    failure ??= e;
    final f = failure!;
    if (!_ready.isCompleted) _ready.completeError(f);
    if (!_done.isCompleted) _done.completeError(f);
    final waiter = _ackWaiter;
    _ackWaiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.completeError(f);
  }
}
