/// Canale JSON-RPC 2.0 verso il gateway Go, lato cuore Dart (Dart puro).
///
/// Il gateway è un processo figlio: il cuore legge il suo stdout (`input`) e
/// scrive sul suo stdin (`output`), un oggetto JSON per riga, UTF-8, con
/// richieste in entrambe le direzioni. Il formato sul filo è quello di
/// `gateway/internal/core/rpc.go`; le fixture in `gateway/contract/` sono il
/// contratto. Design: `docs/superpowers/specs/2026-11-22-go-gateway-design.md`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

/// Versione del contratto interno.
const kGatewayProtocol = 1;

/// Tetto di una riga (16 MiB), contato in byte prima della decodifica.
const kGatewayMaxMessageBytes = 16 << 20;

const _codeDomain = -32000;
const _codeMethodMissing = -32601;
const _codeParse = -32700;
const _codeInvalid = -32600;

const _messageInternal = 'Errore interno di BrainiacPlus.';
const _messageTooLarge = 'Messaggio troppo grande per il canale interno.';

/// Errore di dominio sul canale. Sul filo è
/// `{"code":-32000,"message":message,"data":{"code":code}}`: [message] è una
/// frase per la persona, [code] è il codice stabile per il programma.
class GatewayRpcError implements Exception {
  const GatewayRpcError({required this.code, required this.message});

  final String code;
  final String message;

  @override
  String toString() => 'GatewayRpcError($code): $message';
}

typedef GatewayHandler = Future<Object?> Function(Map<String, Object?> params);

/// Il lato del cuore del canale JSON-RPC.
///
/// - Un gestore che lancia [GatewayRpcError] risponde -32000 con il suo codice
///   e il suo messaggio; qualunque altra eccezione risponde -32000 con codice
///   `internal` e una frase fissa: il testo grezzo non va mai sul filo.
/// - I gestori partono nell'ordine di arrivo; un metodo sconosciuto risponde
///   -32601 con `data.code` = `unknownMethod`.
/// - Un errore remoto su una nostra [call] diventa [GatewayRpcError].
/// - A input chiuso [done] si completa e ogni [call] in sospeso (e ogni
///   successiva) fallisce con uno [StateError] `gateway closed`: non è un
///   [GatewayRpcError] perché dal filo non è arrivato nulla.
/// - Una riga in ingresso oltre [kGatewayMaxMessageBytes] è scartata senza
///   rompere il flusso; un messaggio in uscita oltre il tetto lancia
///   [GatewayRpcError] (`tooLarge`) prima di scrivere.
class GatewayRpcChannel {
  GatewayRpcChannel(Stream<List<int>> input, StreamSink<List<int>> output)
    : _output = output {
    _sub = input.listen(
      _onBytes,
      onError: (Object _, StackTrace _) {},
      onDone: _onInputDone,
      cancelOnError: false,
    );
  }

  final StreamSink<List<int>> _output;
  late final StreamSubscription<List<int>> _sub;
  final _handlers = <String, GatewayHandler>{};
  final _pending = <int, Completer<Object?>>{};
  final _done = Completer<void>();
  int _nextId = 0;
  bool _closed = false;

  // Byte della riga in corso; [_skipping] vale mentre si scarta una riga
  // troppo lunga fino al suo newline.
  final _line = BytesBuilder(copy: false);
  bool _skipping = false;

  /// Si completa quando l'input è finito (o dopo [close]).
  Future<void> get done => _done.future;

  /// Registra il gestore di [method]; a un metodo senza gestore si risponde
  /// -32601.
  void handle(String method, GatewayHandler handler) =>
      _handlers[method] = handler;

  /// Chiama [method] sul gateway e aspetta il risultato.
  Future<Object?> call(String method, [Object? params]) {
    if (_closed) return Future.error(StateError('gateway closed'));
    final id = ++_nextId;
    final List<int> bytes;
    try {
      bytes = _encode(_request(id, method, params));
    } on GatewayRpcError catch (e, st) {
      return Future.error(e, st);
    }
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _write(bytes);
    return completer.future;
  }

  /// Invia una notifica (senza id, senza risposta).
  void notify(String method, [Object? params]) {
    if (_closed) throw StateError('gateway closed');
    _write(_encode(_request(null, method, params)));
  }

  /// Smette di leggere, fa fallire le chiamate in sospeso e chiude l'uscita.
  Future<void> close() async {
    await _sub.cancel();
    _finish();
    try {
      await _output.close();
    } on Object {
      // L'uscita può essere già chiusa (processo morto): non c'è altro da fare.
    }
  }

  // ---- ingresso ----------------------------------------------------------

  void _onBytes(List<int> chunk) {
    var start = 0;
    while (start < chunk.length) {
      final nl = chunk.indexOf(0x0A, start);
      final end = nl < 0 ? chunk.length : nl;
      if (!_skipping) {
        if (_line.length + (end - start) > kGatewayMaxMessageBytes) {
          _skipping = true;
          _line.clear();
        } else {
          _line.add(chunk.sublist(start, end));
        }
      }
      if (nl < 0) return;
      if (_skipping) {
        _skipping = false;
      } else {
        _dispatchLine(_line.takeBytes());
      }
      start = nl + 1;
    }
  }

  void _onInputDone() {
    // Un'ultima riga senza newline è ancora un messaggio.
    if (!_skipping && _line.length > 0) _dispatchLine(_line.takeBytes());
    _finish();
  }

  void _finish() {
    _closed = true;
    final pend = _pending.values.toList();
    _pending.clear();
    for (final c in pend) {
      c.completeError(StateError('gateway closed'));
    }
    if (!_done.isCompleted) _done.complete();
  }

  void _dispatchLine(List<int> bytes) {
    if (bytes.isNotEmpty && bytes.last == 0x0D) {
      bytes = bytes.sublist(0, bytes.length - 1);
    }
    if (bytes.every((b) => b == 0x20 || b == 0x09)) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      _sendError(null, _codeParse, 'parse error', null);
      return;
    }
    if (decoded is! Map<String, Object?>) {
      _sendError(null, _codeInvalid, 'invalid request', null);
      return;
    }
    final method = decoded['method'];
    final id = decoded['id'];
    if (method is String && method.isNotEmpty) {
      _serve(method, id, decoded['params'], hasId: decoded.containsKey('id'));
    } else if (id != null) {
      _deliver(id, decoded);
    } else {
      _sendError(null, _codeInvalid, 'invalid request', null);
    }
  }

  void _deliver(Object id, Map<String, Object?> m) {
    final completer = id is int ? _pending.remove(id) : null;
    if (completer == null) return;
    final err = m['error'];
    if (err is Map) {
      final data = err['data'];
      completer.completeError(
        GatewayRpcError(
          code: data is Map && data['code'] is String
              ? data['code']! as String
              : '',
          message: err['message'] is String ? err['message']! as String : '',
        ),
      );
    } else {
      completer.complete(m['result']);
    }
  }

  Future<void> _serve(
    String method,
    Object? id,
    Object? rawParams, {
    required bool hasId,
  }) async {
    final handler = _handlers[method];
    if (handler == null) {
      if (hasId) {
        _sendError(id, _codeMethodMissing, 'unknown method', 'unknownMethod');
      }
      return;
    }
    final params = rawParams is Map<String, Object?>
        ? rawParams
        : const <String, Object?>{};
    try {
      final result = await handler(params);
      if (!hasId) return;
      try {
        _write(_encode({'jsonrpc': '2.0', 'id': id, 'result': result ?? {}}));
      } on GatewayRpcError {
        _sendError(id, _codeDomain, _messageTooLarge, 'tooLarge');
      }
    } on GatewayRpcError catch (e) {
      if (hasId) _sendError(id, _codeDomain, e.message, e.code);
    } on Object {
      if (hasId) _sendError(id, _codeDomain, _messageInternal, 'internal');
    }
  }

  // ---- uscita ------------------------------------------------------------

  Map<String, Object?> _request(int? id, String method, Object? params) => {
    'jsonrpc': '2.0',
    'id': ?id,
    'method': method,
    'params': ?params,
  };

  List<int> _encode(Object message) {
    final bytes = utf8.encode(jsonEncode(message));
    if (bytes.length > kGatewayMaxMessageBytes) {
      throw const GatewayRpcError(code: 'tooLarge', message: _messageTooLarge);
    }
    return bytes;
  }

  void _write(List<int> bytes) {
    if (_closed) return;
    try {
      // Un buffer pieno: una lista che cresce farebbe ricopiare a dart:io il
      // resto a ogni scrittura parziale sulla pipe (secondi su 12 MiB).
      final line = Uint8List(bytes.length + 1)
        ..setRange(0, bytes.length, bytes)
        ..[bytes.length] = 0x0A;
      _output.add(line);
    } on Object {
      // Uscita chiusa: il processo è morto, lo dirà la fine dell'input.
    }
  }

  void _sendError(Object? id, int code, String message, String? domain) {
    _write(
      utf8.encode(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'error': {
            'code': code,
            'message': message,
            if (domain != null) 'data': {'code': domain},
          },
        }),
      ),
    );
  }
}
