import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/observability/prometheus_client.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §7.2, commit 32: a Prometheus client that only talks to loopback,
// reads defensively and never throws: every failure is a PromDown with its
// reason, every answer a PromOk with when it came.

/// A Prometheus stand-in on 127.0.0.1, port 0: [handle] answers each
/// request; [paths] lists what was asked.
class _Server {
  _Server._(this.server);

  final HttpServer server;
  final paths = <String>[];
  final queries = <String?>[];
  late Future<void> Function(HttpRequest request) handle;

  static Future<_Server> start() async {
    final s = _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s.server.listen((request) async {
      s.paths.add(request.uri.path);
      s.queries.add(request.uri.queryParameters['query']);
      await s.handle(request);
    });
    return s;
  }

  Uri get base => Uri.parse('http://127.0.0.1:${server.port}');

  void json(Object? body, {int status = 200}) {
    handle = (request) async {
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    };
  }

  void raw(String body, {int status = 200}) {
    handle = (request) async {
      request.response
        ..statusCode = status
        ..write(body);
      await request.response.close();
    };
  }

  Future<void> close() => server.close(force: true);
}

/// An [HttpClient] that says how it was set up.
class _Recording implements HttpClient {
  final _inner = HttpClient();
  String Function(Uri url)? proxy;
  bool closed = false;

  @override
  set findProxy(String Function(Uri url)? f) {
    proxy = f;
    _inner.findProxy = f;
  }

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;

  @override
  set connectionTimeout(Duration? d) => _inner.connectionTimeout = d;

  @override
  Future<HttpClientRequest> getUrl(Uri url) => _inner.getUrl(url);

  @override
  void close({bool force = false}) {
    closed = true;
    _inner.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> _vector(List<Map<String, Object?>> result) => {
  'status': 'success',
  'data': {'resultType': 'vector', 'result': result},
};

Map<String, Object?> _sample(Map<String, Object?> metric, Object? value) => {
  'metric': metric,
  'value': [1791800000.123, value],
};

const _q = 'sum by (outcome) (increase(brainiacplus_runs_total[15d]))';

void main() {
  late _Server server;
  late PrometheusClient client;

  setUp(() async {
    server = await _Server.start();
    client = PrometheusClient(base: server.base);
  });
  tearDown(() => server.close());

  group('a loopback base only', () {
    test('127.0.0.1, ::1 and localhost are fine; the default is '
        '127.0.0.1:9090', () {
      for (final base in [
        'http://127.0.0.1:9090',
        'http://[::1]:9090',
        'http://localhost:9090',
      ]) {
        expect(
          () => PrometheusClient(base: Uri.parse(base)),
          returnsNormally,
          reason: base,
        );
      }
      expect(PrometheusClient().base, Uri.parse('http://127.0.0.1:9090'));
    });

    test('10.0.0.1, a name, another scheme or credentials throw an '
        'ArgumentError in the constructor', () {
      for (final base in [
        'http://10.0.0.1:9090',
        'http://192.168.1.10:9090',
        'http://prometheus.example.com',
        'http://host.docker.internal:9090',
        'ftp://127.0.0.1:9090',
        'http://user:pw@127.0.0.1:9090',
      ]) {
        expect(
          () => PrometheusClient(base: Uri.parse(base)),
          throwsArgumentError,
          reason: base,
        );
      }
    });
  });

  group('an answer', () {
    test('a vector: one sample per series, labels and value, when it '
        'came', () async {
      server.json(
        _vector([
          _sample({'outcome': 'completed'}, '12'),
          _sample({'outcome': 'failed'}, '3.0036'),
        ]),
      );
      final before = DateTime.now().toUtc();
      final r = await client.instant(_q);
      expect(r, isA<PromOk<List<PromSample>>>());
      final ok = r as PromOk<List<PromSample>>;
      expect(ok.value, [
        const PromSample({'outcome': 'completed'}, 12),
        const PromSample({'outcome': 'failed'}, 3.0036),
      ]);
      expect(ok.at.isUtc, isTrue);
      expect(ok.at.isBefore(before), isFalse);
      expect(server.paths, ['/api/v1/query']);
      expect(server.queries, [_q]);
    });

    test('a sample with a label that is not a string is left out; NaN and '
        '±Inf too; a negative value is 0; the same labels twice add up', () {
      final samples = parseInstantQuery(
        _vector([
          _sample({'outcome': 7}, '1'),
          _sample({'outcome': 'a'}, 'NaN'),
          _sample({'outcome': 'b'}, '+Inf'),
          _sample({'outcome': 'c'}, '-Inf'),
          _sample({'outcome': 'd'}, '-2.5'),
          _sample({'outcome': 'e'}, '1.5'),
          _sample({'outcome': 'e'}, '2'),
          _sample({'outcome': 'f'}, 'tre'),
          {
            'metric': 'x',
            'value': [1, '1'],
          },
          {
            'metric': {'outcome': 'g'},
          },
        ]),
      );
      expect(samples, [
        const PromSample({'outcome': 'd'}, 0),
        const PromSample({'outcome': 'e'}, 3.5),
      ]);
    });

    test('parsePromValue: Prometheus\' strings and plain numbers', () {
      expect(parsePromValue('3.0036'), 3.0036);
      expect(parsePromValue(2), 2.0);
      expect(parsePromValue('-1'), 0);
      expect(parsePromValue('NaN'), isNull);
      expect(parsePromValue('Inf'), isNull);
      expect(parsePromValue('+Inf'), isNull);
      expect(parsePromValue('-Inf'), isNull);
      expect(parsePromValue(double.nan), isNull);
      expect(parsePromValue(null), isNull);
      expect(parsePromValue('tre'), isNull);
      expect(parsePromValue([1]), isNull);
    });
  });

  group('every failure is a PromDown, never a throw', () {
    Future<PromDown<List<PromSample>>> down(
      PrometheusClient c, [
      String q = _q,
    ]) async {
      final r = await c.instant(q);
      expect(r, isA<PromDown<List<PromSample>>>());
      return r as PromDown<List<PromSample>>;
    }

    test('HTTP other than 200: httpStatus, with the code', () async {
      server.json({'status': 'error'}, status: 503);
      final d = await down(client);
      expect(d.failure, PromFailure.httpStatus);
      expect(d.detail, '503');
    });

    test('a redirect is not followed: httpStatus, the target never '
        'asked', () async {
      server.handle = (request) async {
        if (request.uri.path == '/elsewhere') {
          server.json(_vector([]));
          return server.handle(request);
        }
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(HttpHeaders.locationHeader, '/elsewhere');
        await request.response.close();
      };
      final d = await down(client);
      expect(d.failure, PromFailure.httpStatus);
      expect(d.detail, '302');
      expect(server.paths, ['/api/v1/query']);
    });

    test('not JSON: notJson', () async {
      server.raw('<html>proxy</html>');
      expect((await down(client)).failure, PromFailure.notJson);
    });

    test('past 256 KB: tooLarge, before reading the rest', () async {
      server.raw('[${List.filled(300 * 1024, '1').join()}]');
      expect((await down(client)).failure, PromFailure.tooLarge);
      server.raw(jsonEncode(_vector([])));
      final small = PrometheusClient(base: server.base, maxBytes: 16);
      expect((await down(small)).failure, PromFailure.tooLarge);
    });

    test('status other than success: promError, with Prometheus\' '
        'error', () async {
      server.json({
        'status': 'error',
        'errorType': 'bad_data',
        'error': 'parse error',
      });
      final d = await down(client);
      expect(d.failure, PromFailure.promError);
      expect(d.detail, 'parse error');
    });

    test('a matrix, a string or no data: badShape', () async {
      for (final body in [
        {
          'status': 'success',
          'data': {'resultType': 'matrix', 'result': []},
        },
        {
          'status': 'success',
          'data': {
            'resultType': 'string',
            'result': [1, 'x'],
          },
        },
        {'status': 'success'},
        {
          'status': 'success',
          'data': {'resultType': 'vector', 'result': 'x'},
        },
        [1, 2],
      ]) {
        server.json(body);
        expect(
          (await down(client)).failure,
          PromFailure.badShape,
          reason: '$body',
        );
      }
    });

    test('nobody on the port: unreachable', () async {
      final port = server.server.port;
      await server.close();
      final gone = PrometheusClient(base: Uri.parse('http://127.0.0.1:$port'));
      expect((await down(gone)).failure, PromFailure.unreachable);
    });

    test(
      'an answer that never comes: timeout, within the time given',
      () async {
        final hold = Completer<void>();
        addTearDown(() {
          if (!hold.isCompleted) hold.complete();
        });
        server.handle = (request) => hold.future;
        final slow = PrometheusClient(
          base: server.base,
          timeout: const Duration(milliseconds: 200),
        );
        final watch = Stopwatch()..start();
        expect((await down(slow)).failure, PromFailure.timeout);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      },
    );

    test('a client that throws while it is made is unreachable too', () async {
      final broken = PrometheusClient(
        base: server.base,
        httpClient: () => throw const SocketException('no'),
      );
      expect((await down(broken)).failure, PromFailure.unreachable);
    });
  });

  test('always direct, never through a proxy; a connection gets 1 s; the '
      'client is closed after each query', () async {
    late _Recording made;
    final watched = PrometheusClient(
      base: server.base,
      httpClient: () => made = _Recording(),
    );
    server.json(_vector([]));
    expect(await watched.instant(_q), isA<PromOk<List<PromSample>>>());
    expect(made.proxy!(Uri.parse('http://127.0.0.1:9090')), 'DIRECT');
    expect(made.connectionTimeout, const Duration(seconds: 1));
    expect(made.closed, isTrue);
  });
}
