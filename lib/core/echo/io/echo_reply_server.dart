import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// The port the Echos fetch the spoken answers from: one number, so that a
/// firewall can be told about it.
const kEchoReplyPort = 9468;

typedef _Reply = ({Uint8List wav, InternetAddress reader, DateTime until});

/// Hands the spoken answers to the Echos: they do not take audio on their
/// link, they fetch it from an address.
///
/// Open to the home network, so as little as possible: it listens only on
/// the address the Echo's own link uses and only while an answer waits to
/// be fetched; every answer has a random address, is given only to the Echo
/// it is for, and is gone after two minutes. Anything else gets a 404.
class EchoReplyServer {
  EchoReplyServer({
    this.port = kEchoReplyPort,
    this.keep = const Duration(minutes: 2),
  });

  final int port;
  final Duration keep;

  final _servers = <String, Future<HttpServer>>{};
  final _replies = <String, _Reply>{};
  final _random = Random.secure();
  Timer? _sweep;
  bool _closed = false;

  /// The addresses it is listening on now.
  Iterable<String> get listening => _servers.keys;

  /// Where [reader] finds [wav], coming in on [local].
  Future<Uri> publish(
    Uint8List wav, {
    required InternetAddress local,
    required InternetAddress reader,
  }) async {
    if (_closed) throw StateError('closed');
    final token = base64Url
        .encode(List.generate(24, (_) => _random.nextInt(256)))
        .replaceAll('=', '');
    _replies[token] = (
      wav: wav,
      reader: reader,
      until: DateTime.now().add(keep),
    );
    _sweep ??= Timer.periodic(keep ~/ 4, (_) => _clean());
    final server = await (_servers[local.address] ??= _listen(local));
    return Uri(
      scheme: 'http',
      host: local.address,
      port: server.port,
      path: '/echo/$token.wav',
    );
  }

  Future<HttpServer> _listen(InternetAddress local) async {
    try {
      HttpServer server;
      try {
        server = await HttpServer.bind(local, port);
      } on SocketException {
        // Taken by another program: any free one does.
        server = await HttpServer.bind(local, 0);
      }
      server.listen(_serve, onError: (Object _) {});
      return server;
    } on Object {
      unawaited(_servers.remove(local.address));
      rethrow;
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final match = RegExp(
        r'^/echo/([A-Za-z0-9_-]{32})\.wav$',
      ).firstMatch(request.uri.path);
      final reply = _replies[match?.group(1)];
      final from = request.connectionInfo?.remoteAddress;
      if (request.method != 'GET' ||
          reply == null ||
          from == null ||
          from.address != reply.reader.address ||
          DateTime.now().isAfter(reply.until)) {
        response.statusCode = HttpStatus.notFound;
      } else {
        response.headers.contentType = ContentType('audio', 'wav');
        response.contentLength = reply.wav.length;
        response.add(reply.wav);
      }
      await response.close();
    } on Object {
      // The Echo hung up (the person said «stop»).
    }
  }

  void _clean() {
    final now = DateTime.now();
    _replies.removeWhere((_, r) => now.isAfter(r.until));
    if (_replies.isNotEmpty) return;
    _sweep?.cancel();
    _sweep = null;
    _shut();
  }

  void _shut() {
    for (final server in _servers.values.toList()) {
      // An answer already on its way ends by itself.
      server.then((s) => s.close()).ignore();
    }
    _servers.clear();
  }

  void close() {
    _closed = true;
    _sweep?.cancel();
    _replies.clear();
    _shut();
  }
}
