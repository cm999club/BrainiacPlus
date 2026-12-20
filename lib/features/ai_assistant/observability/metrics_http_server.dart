import 'dart:async';
import 'dart:developer' show log;
import 'dart:io';

/// Outcome of [MetricsHttpServer.start]. Observability must never crash the
/// app, so failures come back as a status, not an exception.
class MetricsServerStatus {
  final bool running;
  final List<String> addresses;
  final String? reason;
  const MetricsServerStatus({
    required this.running,
    required this.addresses,
    this.reason,
  });
}

/// Serves `GET /metrics` for Prometheus.
///
/// Binding policy (the security-relevant part): loopback only, never
/// `0.0.0.0`. Prometheus runs with host networking on 127.0.0.1
/// (`~/ai/compose/monitoring.yml`) and scrapes `127.0.0.1:9464`, so nothing
/// else needs to see this port. Until 2026-10-11 the exporter also listened
/// on every Docker bridge gateway, because Prometheus sat on a bridge
/// network and could not reach the host's loopback.
class MetricsHttpServer {
  MetricsHttpServer(this._render, {this.port = 9464, this.onScrape});

  final String Function() _render;

  /// Called with the time of every successful scrape (`GET /metrics`, 200).
  /// Prima l'app non sapeva se qualcuno la leggesse: Prometheus è rimasto
  /// giù per settimane mentre l'exporter rispondeva al vuoto, e nessuna
  /// superficie lo diceva. Guarded: an observer must never break a scrape.
  final void Function(DateTime at)? onScrape;

  DateTime? _lastScrapeAt;

  /// When Prometheus (or anyone) last read `/metrics` successfully; null =
  /// never since this server started. A 404 or a failed render is not a
  /// scrape: only a body Prometheus could store counts.
  DateTime? get lastScrapeAt => _lastScrapeAt;

  /// 9464 in production (conventional exporter port). Port 0 (tests) binds an
  /// ephemeral port.
  final int port;

  final List<HttpServer> _servers = [];

  /// Actual port of the first bound listener; null before [start].
  int? get boundPort => _servers.isEmpty ? null : _servers.first.port;

  Future<MetricsServerStatus> start() async {
    // Port 0 (tests) gets an ephemeral port; any port binds loopback only.
    final addr = InternetAddress.loopbackIPv4;
    final bound = <String>[];
    try {
      final server = await HttpServer.bind(addr, port);
      server.listen(
        _handle,
        onError: (Object e) {
          log('metrics: server error on ${addr.address}: $e');
        },
      );
      _servers.add(server);
      bound.add('${addr.address}:${server.port}');
    } catch (e) {
      // Without loopback the exporter serves nobody: report it disabled.
      await stop();
      return MetricsServerStatus(
        running: false,
        addresses: const [],
        reason: 'bind ${addr.address}:$port failed: $e',
      );
    }
    return MetricsServerStatus(running: true, addresses: bound);
  }

  void _handle(HttpRequest req) {
    try {
      if (req.method == 'GET' && req.uri.path == '/metrics') {
        final body = _render();
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'text/plain; version=0.0.4; charset=utf-8',
        );
        req.response.write(body);
        _recordScrape();
      } else {
        req.response.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      // A rendering bug must not wedge the connection.
      log('metrics: render failed: $e');
      req.response.statusCode = HttpStatus.internalServerError;
    } finally {
      unawaited(req.response.close());
    }
  }

  void _recordScrape() {
    final at = DateTime.now();
    _lastScrapeAt = at;
    try {
      onScrape?.call(at);
    } catch (e) {
      log('metrics: onScrape observer failed: $e');
    }
  }

  Future<void> stop() async {
    for (final s in _servers) {
      await s.close(force: true);
    }
    _servers.clear();
  }
}
