import 'dart:async';
import 'dart:io';

/// The three services of the workstation's observability stack the app
/// reports to (Docker, `~/ai/compose/monitoring.yml`).
enum StackService { prometheus, grafana, openlit }

/// One loopback endpoint that says whether a [StackService] is up.
class StackEndpoint {
  final StackService service;

  /// What the card shows next to the dot: name and port.
  final String label;
  final Uri uri;

  /// true when any HTTP reply proves the service listens. Il ricevitore
  /// OTLP di openlit non ha una rotta di salute: un 404 o un 405 su `/`
  /// dicono già che c'è qualcuno sulla porta.
  final bool anyResponse;

  const StackEndpoint({
    required this.service,
    required this.label,
    required this.uri,
    this.anyResponse = false,
  });
}

/// The stack as the Settings card probes it. Loopback only, by the
/// project's rule: the app never calls a non-loopback address.
final observabilityStackEndpoints = <StackEndpoint>[
  StackEndpoint(
    service: StackService.prometheus,
    label: 'Prometheus :9090',
    uri: Uri.parse('http://127.0.0.1:9090/-/ready'),
  ),
  StackEndpoint(
    service: StackService.grafana,
    label: 'Grafana :3001',
    uri: Uri.parse('http://127.0.0.1:3001/api/health'),
  ),
  StackEndpoint(
    service: StackService.openlit,
    label: 'openlit :4318',
    uri: Uri.parse('http://127.0.0.1:4318/'),
    anyResponse: true,
  ),
];

/// Answers whether one endpoint is up. Injectable so tests never touch the
/// network.
typedef StackProber = Future<bool> Function(StackEndpoint endpoint);

/// Probes every endpoint in parallel, each capped at [timeout]. Never
/// throws: a probe that fails, throws or hangs reads as down. Prima un
/// Prometheus spento era indistinguibile da uno acceso: le dashboard
/// restavano vuote e l'app taceva.
Future<Map<StackService, bool>> probeObservabilityStack(
  StackProber prober, {
  Duration timeout = const Duration(seconds: 1),
}) async {
  Future<bool> one(StackEndpoint e) async {
    try {
      return await Future.sync(
        () => prober(e),
      ).timeout(timeout, onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  final results = await Future.wait([
    for (final e in observabilityStackEndpoints) one(e),
  ]);
  return {
    for (final (i, e) in observabilityStackEndpoints.indexed)
      e.service: results[i],
  };
}

/// The real probe: one GET, up on 200 (or on any reply for [anyResponse]).
///
/// Anche openlit passa da HTTP, non da un connect TCP nudo: una risposta
/// qualunque prova lo stesso che la porta ascolta, e il client HTTP è
/// l'unico che il binding dei test sostituisce senza rete né timer.
///
/// Sempre diretta e senza redirect: prima il client seguiva `http_proxy`
/// dell'ambiente e i 3xx, quindi una sonda «su loopback» poteva uscire
/// dalla macchina, e la risposta del proxy accendeva il pallino di un
/// servizio spento. Un 3xx è una risposta: conta solo per [anyResponse].
Future<bool> httpStackProber(StackEndpoint endpoint) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 1)
    ..findProxy = ((_) => 'DIRECT');
  try {
    final req = await client.getUrl(endpoint.uri);
    req.followRedirects = false;
    final rsp = await req.close();
    await rsp.drain<void>();
    return endpoint.anyResponse || rsp.statusCode == HttpStatus.ok;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}
