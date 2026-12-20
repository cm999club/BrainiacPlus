import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/param_probe.dart';
import 'package:brainiac_plus/core/services/probe_http.dart';
import 'package:flutter_test/flutter_test.dart';

/// A loopback server that answers what the test says, and records what it was
/// asked. Nothing leaves the machine.
class _Server {
  _Server._(this._server) {
    _server.listen(_handle);
  }

  final HttpServer _server;
  final List<(String, String)> requests = [];

  /// How the next requests are answered: status, content type, body. A null
  /// body never answers.
  int status = 200;
  String contentType = 'application/json';
  String? body = '{"ok": true}';

  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    final sent = await utf8.decoder.bind(request).join();
    requests.add(('${request.method} ${request.uri.path}', sent));
    final answer = body;
    if (answer == null) return; // never answers
    request.response.statusCode = status;
    request.response.headers.set('content-type', contentType);
    request.response.write(answer);
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  late _Server server;
  late DioProbeHttp http;

  setUp(() async {
    server = await _Server.start();
    http = DioProbeHttp();
  });
  tearDown(() => server.stop());

  group('postJson', () {
    test(
      'sends the body as JSON and returns the status and the object',
      () async {
        server.body = '{"choices": [{"finish_reason": "length"}]}';
        final r = await http.postJson('${server.url}/v1/chat/completions', {
          'model': 'm',
          'max_tokens': 16,
        }, timeout: const Duration(seconds: 5));
        expect(r.status, 200);
        expect((r.data! as Map)['choices'], isNotEmpty);
        expect(server.requests.single.$1, 'POST /v1/chat/completions');
        expect(jsonDecode(server.requests.single.$2), {
          'model': 'm',
          'max_tokens': 16,
        });
      },
    );

    test('a 400 is an answer to read, with its body', () async {
      server.status = 400;
      server.body = '{"error": {"message": "Unknown field top_k"}}';
      final r = await http.postJson('${server.url}/v1/chat/completions', {
        'model': 'm',
      }, timeout: const Duration(seconds: 5));
      expect(r.status, 400);
      expect(jsonEncode(r.data), contains('top_k'));
    });

    test('so is a 500, and a body that is not JSON', () async {
      server.status = 500;
      server.contentType = 'text/plain';
      server.body = 'boom';
      final r = await http.postJson(server.url, {
        'x': 1,
      }, timeout: const Duration(seconds: 5));
      expect(r.status, 500);
      expect(r.data, 'boom');
    });

    test('an engine that does not answer in time says so', () async {
      server.body = null;
      await expectLater(
        http.postJson(server.url, {
          'x': 1,
        }, timeout: const Duration(milliseconds: 150)),
        throwsA(
          isA<ProbeHttpException>()
              .having((e) => e.timedOut, 'timedOut', isTrue)
              .having(
                (e) => e.message,
                'message',
                contains('Nessuna risposta'),
              ),
        ),
      );
    });

    test('an engine that is not there says where it did not answer', () async {
      final url = server.url;
      await server.stop();
      await expectLater(
        http.postJson('$url/v1/chat/completions', {
          'x': 1,
        }, timeout: const Duration(seconds: 2)),
        throwsA(
          isA<ProbeHttpException>()
              .having((e) => e.timedOut, 'timedOut', isFalse)
              .having(
                (e) => e.message,
                'message',
                'Non riesco a collegarmi a $url.',
              ),
        ),
      );
      // The tear-down stops it again: closing twice is fine.
    });

    test('«Annulla» stops the request, and it is not a failure', () async {
      server.body = null;
      final cancel = ProbeCancel();
      final done = http.postJson(
        server.url,
        {'x': 1},
        timeout: const Duration(seconds: 5),
        cancel: cancel,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      cancel.cancel();
      await expectLater(done, throwsA(isA<ProbeCancelled>()));
    });

    test(
      'a cancel that came before the request stops it all the same',
      () async {
        server.body = null;
        final cancel = ProbeCancel()..cancel();
        await expectLater(
          http.postJson(
            server.url,
            {'x': 1},
            timeout: const Duration(seconds: 5),
            cancel: cancel,
          ),
          throwsA(isA<ProbeCancelled>()),
        );
      },
    );
  });

  group('getJson', () {
    test('reads a JSON document', () async {
      server.body = '{"slots": [1, 2]}';
      final data = await http.getJson('${server.url}/slots');
      expect(data, {
        'slots': [1, 2],
      });
      expect(server.requests.single.$1, 'GET /slots');
    });

    test('a list is a list', () async {
      server.body = '[{"id": 0}]';
      expect(await http.getJson('${server.url}/slots'), [
        {'id': 0},
      ]);
    });

    test('anything but a 200 is nothing to read', () async {
      server.status = 404;
      server.body = '{"error": "not found"}';
      expect(await http.getJson('${server.url}/slots'), isNull);
    });

    test('a server that is not there is nothing to read', () async {
      final url = server.url;
      await server.stop();
      expect(await http.getJson('$url/slots'), isNull);
    });

    test('a server that does not answer is nothing to read, soon', () async {
      server.body = null;
      expect(
        await http.getJson(
          '${server.url}/slots',
          timeout: const Duration(milliseconds: 150),
        ),
        isNull,
      );
    });
  });
}
