// test() only, never testWidgets or a binding: flutter_test's widget binding
// swaps HttpClient for a mock that answers 400, and these tests talk to a
// fake Ollama bound on the loopback.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:flutter_test/flutter_test.dart';

/// One NDJSON line, as Ollama writes it.
String _line(Map<String, Object?> json) => '${jsonEncode(json)}\n';

/// The progress of every [PullStatus] in [events].
List<PullProgress> _progressOf(List<PullEvent> events) => [
  for (final e in events)
    if (e is PullStatus) e.progress,
];

/// A fake Ollama on 127.0.0.1, answering each request with [handle].
Future<HttpServer> _ollama(
  Future<void> Function(HttpRequest request) handle,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => unawaited(handle(request)));
  addTearDown(() => server.close(force: true));
  return server;
}

String _base(HttpServer server) => 'http://127.0.0.1:${server.port}';

/// [outcome] is a [PullFailed] for [reason].
void _expectFailed(PullOutcome outcome, String reason) => expect(
  outcome,
  isA<PullFailed>().having((f) => f.reason, 'reason', reason),
);

void main() {
  group('PullNdjson', () {
    test('sums completed and total over digests', () {
      final parser = PullNdjson();
      final events = [
        for (final json in [
          {'status': 'pulling manifest'},
          {
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 40,
          },
          {
            'status': 'pulling b',
            'digest': 'sha256:b',
            'total': 50,
            'completed': 50,
          },
          {
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 100,
          },
          {'status': 'success'},
        ])
          parser.feed(_line(json)),
      ];
      final third = _progressOf(events[2]).single;
      expect((third.doneBytes, third.totalBytes), (90, 150));
      expect(third.status, 'pulling b');
      final fourth = _progressOf(events[3]).single;
      expect((fourth.doneBytes, fourth.totalBytes), (150, 150));
      expect(events.last.single, isA<PullSucceeded>());
    });

    test('what each layer had when the pull began is its base', () {
      // A retried pull: Ollama's first line for a layer it kept part of
      // carries that part as completed; a new layer starts with none.
      final parser = PullNdjson();
      final events = [
        for (final json in [
          {
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 40,
          },
          {'status': 'pulling b', 'digest': 'sha256:b', 'total': 50},
          {
            'status': 'pulling b',
            'digest': 'sha256:b',
            'total': 50,
            'completed': 10,
          },
          {
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 60,
          },
        ])
          parser.feed(_line(json)),
      ];
      final first = _progressOf(events.first).single;
      expect((first.doneBytes, first.baseBytes), (40, 40));
      final last = _progressOf(events.last).single;
      expect((last.doneBytes, last.baseBytes), (70, 40));
    });

    test('a line split across chunks is read whole', () {
      final parser = PullNdjson();
      expect(
        parser.feed('{"status":"pulling a","digest":"sha256:a","to'),
        isEmpty,
      );
      final events = parser.feed('tal":10,"completed":5}\n');
      expect(_progressOf(events).single.doneBytes, 5);
      expect(_progressOf(events).single.totalBytes, 10);
    });

    test('manifest lines without digests do not count', () {
      final events = PullNdjson().feed(_line({'status': 'pulling manifest'}));
      final progress = _progressOf(events).single;
      expect(progress.status, 'pulling manifest');
      expect(progress.doneBytes, 0);
      expect(progress.totalBytes, isNull);
    });

    test('a line without a digest changes only the status', () {
      final parser = PullNdjson()
        ..feed(
          _line({
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 100,
          }),
        );
      final progress = _progressOf(
        parser.feed(_line({'status': 'verifying sha256 digest'})),
      ).single;
      expect(progress.status, 'verifying sha256 digest');
      expect((progress.doneBytes, progress.totalBytes), (100, 100));
    });

    test('a digest seen before its first byte counts its total', () {
      final progress = _progressOf(
        PullNdjson().feed(
          _line({'status': 'pulling a', 'digest': 'sha256:a', 'total': 100}),
        ),
      ).single;
      expect((progress.doneBytes, progress.totalBytes), (0, 100));
    });

    test('several lines in one chunk, blank and broken ones skipped', () {
      final events = PullNdjson().feed(
        '${_line({'status': 'pulling manifest'})}\n'
        'not json\n'
        '${_line({'status': 'success'})}',
      );
      expect(events, hasLength(2));
      expect(events.last, isA<PullSucceeded>());
    });

    test('an error line is Ollama\'s error, in its words', () {
      final events = PullNdjson().feed(
        _line({'error': 'pull model manifest: file does not exist'}),
      );
      expect(
        events.single,
        isA<PullError>().having(
          (e) => e.message,
          'message',
          'pull model manifest: file does not exist',
        ),
      );
    });
  });

  group('OllamaPullClient', () {
    test('pulls through POST /api/pull with stream true', () async {
      final requests = <String>[];
      final bodies = <Object?>[];
      final server = await _ollama((request) async {
        requests.add('${request.method} ${request.uri.path}');
        bodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response
          ..statusCode = 200
          ..headers.contentType = ContentType('application', 'x-ndjson');
        for (final json in [
          {'status': 'pulling manifest'},
          {
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 40,
          },
          {
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 100,
          },
          {'status': 'verifying sha256 digest'},
          {'status': 'writing manifest'},
          {'status': 'success'},
        ]) {
          response.write(_line(json));
          await response.flush();
        }
        await response.close();
      });

      final pull = OllamaPullClient(baseUrl: _base(server)).pull('qwen3-vl:4b');
      final progress = pull.progress.toList();
      expect(await pull.outcome, isA<PullDone>());
      // One request, and nothing loaded afterwards.
      expect(requests, ['POST /api/pull']);
      expect(bodies, [
        {'model': 'qwen3-vl:4b', 'stream': true},
      ]);
      expect(
        [for (final p in await progress) (p.status, p.doneBytes, p.totalBytes)],
        [
          ('pulling manifest', 0, null),
          ('pulling a', 40, 100),
          ('pulling a', 100, 100),
          ('verifying sha256 digest', 100, 100),
          ('writing manifest', 100, 100),
        ],
      );
    });

    test('an error line fails with Ollama\'s words', () async {
      final server = await _ollama((request) async {
        await request.drain<void>();
        request.response
          ..statusCode = 200
          ..write(_line({'status': 'pulling manifest'}))
          ..write(_line({'error': 'pull model manifest: file does not exist'}));
        await request.response.close();
      });
      _expectFailed(
        await OllamaPullClient(baseUrl: _base(server)).pull('nope:1b').outcome,
        'Ollama: pull model manifest: file does not exist',
      );
    });

    test('cancel closes the connection and says cancelled', () async {
      final ended = Completer<void>();
      final server = await _ollama((request) async {
        await request.drain<void>();
        // The raw socket, so the test sees the client hang up.
        final socket = await request.response.detachSocket(writeHeaders: false);
        final line = utf8.encode(
          _line({
            'status': 'pulling a',
            'digest': 'sha256:a',
            'total': 100,
            'completed': 10,
          }),
        );
        socket
          ..write(
            'HTTP/1.1 200 OK\r\n'
            'content-type: application/x-ndjson\r\n'
            'transfer-encoding: chunked\r\n\r\n',
          )
          ..write('${line.length.toRadixString(16)}\r\n')
          ..add(line)
          ..write('\r\n');
        await socket.flush();
        void end([Object? _]) {
          if (!ended.isCompleted) ended.complete();
        }

        socket.listen((_) {}, onDone: end, onError: end);
      });

      final pull = OllamaPullClient(baseUrl: _base(server)).pull('qwen3-vl:4b');
      final first = await pull.progress.first.timeout(
        const Duration(seconds: 2),
      );
      expect(first.doneBytes, 10);
      pull.cancel();
      expect(
        await pull.outcome.timeout(const Duration(seconds: 2)),
        isA<PullCancelled>(),
      );
      await ended.future.timeout(const Duration(seconds: 2));
    });

    test('a refused connection says Ollama does not answer', () async {
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close(force: true);
      _expectFailed(
        await OllamaPullClient(
          baseUrl: 'http://127.0.0.1:$port',
        ).pull('qwen3-vl:4b').outcome,
        'Ollama non risponde su 127.0.0.1:$port',
      );
    });

    test('a silent server fails after the idle limit', () async {
      // Headers and then nothing; or not even the headers.
      for (final sendsHeaders in [true, false]) {
        final server = await _ollama((request) async {
          await request.drain<void>();
          if (sendsHeaders) {
            request.response.statusCode = 200;
            request.response.write(_line({'status': 'pulling manifest'}));
            await request.response.flush();
          }
        });
        _expectFailed(
          await OllamaPullClient(
            baseUrl: _base(server),
            idle: const Duration(milliseconds: 200),
          ).pull('qwen3-vl:4b').outcome.timeout(const Duration(seconds: 5)),
          'Ollama non manda più niente: lo scaricamento si è fermato',
        );
      }
    });

    test('a stream that ends before success says so', () async {
      final server = await _ollama((request) async {
        await request.drain<void>();
        request.response
          ..statusCode = 200
          ..write(
            _line({
              'status': 'pulling a',
              'digest': 'sha256:a',
              'total': 100,
              'completed': 10,
            }),
          );
        await request.response.close();
      });
      _expectFailed(
        await OllamaPullClient(baseUrl: _base(server)).pull('x').outcome,
        'Ollama ha chiuso lo scaricamento a metà',
      );
    });

    test('a non-loopback base URL is refused without a request', () async {
      for (final base in [
        'http://192.168.1.6:11434',
        'http://example.com:11434',
        'http://127.0.0.1.example.com:11434',
        'not a url',
      ]) {
        var clients = 0;
        final pull = OllamaPullClient(
          baseUrl: base,
          newClient: () {
            clients++;
            return HttpClient();
          },
        ).pull('x');
        _expectFailed(
          await pull.outcome,
          'Ollama si scarica solo dal loopback',
        );
        expect(clients, 0, reason: base);
      }
    });

    test('a 404 says the code, and Ollama\'s error', () async {
      final server = await _ollama((request) async {
        await request.drain<void>();
        request.response
          ..statusCode = 404
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'model "x" not found'}));
        await request.response.close();
      });
      final outcome = await OllamaPullClient(
        baseUrl: _base(server),
      ).pull('x').outcome;
      expect(
        outcome,
        isA<PullFailed>().having(
          (f) => f.reason,
          'reason',
          startsWith('Ollama ha risposto 404'),
        ),
      );
      _expectFailed(outcome, 'Ollama ha risposto 404: model "x" not found');
    });

    test('a 500 without JSON says only the code', () async {
      final server = await _ollama((request) async {
        await request.drain<void>();
        request.response
          ..statusCode = 500
          ..write('boom');
        await request.response.close();
      });
      _expectFailed(
        await OllamaPullClient(baseUrl: _base(server)).pull('x').outcome,
        'Ollama ha risposto 500',
      );
    });

    test('cancel after the end changes nothing', () async {
      final server = await _ollama((request) async {
        await request.drain<void>();
        request.response
          ..statusCode = 200
          ..write(_line({'status': 'success'}));
        await request.response.close();
      });
      final pull = OllamaPullClient(baseUrl: _base(server)).pull('x');
      expect(await pull.outcome, isA<PullDone>());
      pull.cancel();
      expect(await pull.outcome, isA<PullDone>());
    });
  });
}
