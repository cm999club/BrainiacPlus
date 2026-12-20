import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/observability/metrics_http_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MetricsHttpServer', () {
    test('serves /metrics with the Prometheus content type', () async {
      final srv = MetricsHttpServer(() => 'x_total 1\n', port: 0);
      final status = await srv.start();
      expect(status.running, isTrue);
      final port = srv.boundPort!;
      final rsp = await HttpClient()
          .getUrl(Uri.parse('http://127.0.0.1:$port/metrics'))
          .then((r) => r.close());
      expect(rsp.statusCode, 200);
      expect(
        rsp.headers.contentType.toString(),
        startsWith('text/plain; version=0.0.4'),
      );
      expect(await utf8.decodeStream(rsp), 'x_total 1\n');
      await srv.stop();
    });

    test('non-/metrics path is 404', () async {
      final srv = MetricsHttpServer(() => '', port: 0);
      await srv.start();
      final rsp = await HttpClient()
          .getUrl(Uri.parse('http://127.0.0.1:${srv.boundPort}/altro'))
          .then((r) => r.close());
      expect(rsp.statusCode, 404);
      await srv.stop();
    });

    // Prometheus giù da settimane e nessuna superficie lo diceva: l'ora
    // dell'ultimo scrape è il segnale onesto e a costo zero.
    group('lastScrapeAt', () {
      Future<int> get(MetricsHttpServer srv, String path) async {
        final rsp = await HttpClient()
            .getUrl(Uri.parse('http://127.0.0.1:${srv.boundPort}$path'))
            .then((r) => r.close());
        await rsp.drain<void>();
        return rsp.statusCode;
      }

      test('is null before any scrape', () async {
        final srv = MetricsHttpServer(() => '', port: 0);
        await srv.start();
        addTearDown(srv.stop);
        expect(srv.lastScrapeAt, isNull);
      });

      test('is set by a successful GET /metrics and reported', () async {
        final seen = <DateTime>[];
        final srv = MetricsHttpServer(
          () => 'x_total 1\n',
          port: 0,
          onScrape: seen.add,
        );
        await srv.start();
        addTearDown(srv.stop);
        expect(await get(srv, '/metrics'), 200);
        expect(srv.lastScrapeAt, isNotNull);
        expect(seen, [srv.lastScrapeAt]);
      });

      test('a 404 is not a scrape', () async {
        final seen = <DateTime>[];
        final srv = MetricsHttpServer(() => '', port: 0, onScrape: seen.add);
        await srv.start();
        addTearDown(srv.stop);
        expect(await get(srv, '/altro'), 404);
        expect(srv.lastScrapeAt, isNull);
        expect(seen, isEmpty);
      });

      test('a render failure (500) is not a scrape', () async {
        final srv = MetricsHttpServer(() => throw StateError('boom'), port: 0);
        await srv.start();
        addTearDown(srv.stop);
        expect(await get(srv, '/metrics'), 500);
        expect(srv.lastScrapeAt, isNull);
      });

      test('a throwing onScrape does not break the response', () async {
        final srv = MetricsHttpServer(
          () => 'x_total 1\n',
          port: 0,
          onScrape: (_) => throw StateError('observer'),
        );
        await srv.start();
        addTearDown(srv.stop);
        expect(await get(srv, '/metrics'), 200);
        expect(srv.lastScrapeAt, isNotNull);
      });
    });

    test('busy port -> disabled status, no throw', () async {
      final blocker = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final srv = MetricsHttpServer(() => '', port: blocker.port);
      final status = await srv.start();
      expect(status.running, isFalse);
      expect(status.reason, isNotNull);
      await blocker.close();
    });

    test('stop releases the port', () async {
      final srv = MetricsHttpServer(() => '', port: 0);
      await srv.start();
      final port = srv.boundPort!;
      await srv.stop();
      // Rebinding the same port must succeed once stopped.
      final again = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      await again.close();
    });

    test('a real port binds loopback only, never a Docker bridge', () async {
      // Prometheus gira in rete host (~/ai/compose/monitoring.yml) e legge
      // 127.0.0.1:9464: aprire l'exporter sui bridge Docker non serve più.
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final srv = MetricsHttpServer(() => '', port: port);
      final status = await srv.start();
      addTearDown(srv.stop);

      expect(status.running, isTrue);
      expect(status.addresses, ['127.0.0.1:$port']);
    });
  });
}
