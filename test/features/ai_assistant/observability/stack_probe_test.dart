import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/stack_probe.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('observabilityStackEndpoints', () {
    test('one endpoint per service, in the order the card shows them', () {
      expect(observabilityStackEndpoints.map((e) => e.service), [
        StackService.prometheus,
        StackService.grafana,
        StackService.openlit,
      ]);
    });

    // La regola del progetto: ogni sonda resta su loopback.
    test('every endpoint is loopback', () {
      for (final e in observabilityStackEndpoints) {
        expect(e.uri.host, '127.0.0.1', reason: e.label);
      }
    });

    test('probes the ports of the local stack', () {
      final byService = {
        for (final e in observabilityStackEndpoints) e.service: e.uri,
      };
      expect(
        byService[StackService.prometheus].toString(),
        endsWith(':9090/-/ready'),
      );
      expect(
        byService[StackService.grafana].toString(),
        endsWith(':3001/api/health'),
      );
      expect(byService[StackService.openlit]!.port, 4318);
    });
  });

  group('probeObservabilityStack', () {
    test('up, down, throwing and hanging probes give three states and never '
        'throw', () async {
      Future<bool> prober(StackEndpoint e) => switch (e.service) {
        StackService.prometheus => Future.value(false),
        StackService.grafana => Future.value(true),
        // Mai risponde: la sonda non deve aspettarla oltre il suo tempo.
        StackService.openlit => Completer<bool>().future,
      };
      final status = await probeObservabilityStack(
        prober,
        timeout: Duration.zero,
      );
      expect(status, {
        StackService.prometheus: false,
        StackService.grafana: true,
        StackService.openlit: false,
      });
    });

    test('a probe that throws reads as down', () async {
      final status = await probeObservabilityStack(
        (e) => e.service == StackService.grafana
            ? throw const SocketExceptionLike()
            : Future.value(true),
      );
      expect(status[StackService.grafana], isFalse);
      expect(status[StackService.prometheus], isTrue);
      expect(status[StackService.openlit], isTrue);
    });

    test('an async error reads as down', () async {
      final status = await probeObservabilityStack(
        (e) => Future<bool>.error(StateError('refused')),
      );
      expect(status.values, everyElement(isFalse));
      expect(status.length, 3);
    });
  });

  // La sonda vera, contro server su loopback aperti dal test.
  group('httpStackProber', () {
    Future<StackEndpoint> serve(int status, {bool anyResponse = false}) async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((req) {
        req.response.statusCode = status;
        req.response.close();
      });
      return StackEndpoint(
        service: StackService.prometheus,
        label: 'test',
        uri: Uri.parse('http://127.0.0.1:${srv.port}/-/ready'),
        anyResponse: anyResponse,
      );
    }

    test('200 is up', () async {
      expect(await httpStackProber(await serve(200)), isTrue);
    });

    test('503 is down', () async {
      expect(await httpStackProber(await serve(503)), isFalse);
    });

    test('any reply is up for a service without a health route', () async {
      expect(
        await httpStackProber(await serve(404, anyResponse: true)),
        isTrue,
      );
    });

    // La sonda dice 127.0.0.1 e deve parlare con 127.0.0.1: un http_proxy
    // nell'ambiente o un redirect la porterebbero altrove, e la risposta di
    // qualcun altro accenderebbe il pallino di un servizio spento.
    test('never goes through a proxy from the environment', () async {
      var proxied = 0;
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      proxy.listen((req) {
        proxied++;
        req.response.statusCode = HttpStatus.ok;
        req.response.close();
      });
      final down = await serve(503);
      final up = await HttpOverrides.runZoned(
        () => httpStackProber(down),
        findProxyFromEnvironment: (_, _) => 'PROXY 127.0.0.1:${proxy.port}',
      );
      expect(up, isFalse);
      expect(proxied, 0);
    });

    test('a redirect is an answer, not a place to go', () async {
      var followed = 0;
      final elsewhere = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => elsewhere.close(force: true));
      elsewhere.listen((req) {
        followed++;
        req.response.close();
      });
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((req) {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${elsewhere.port}/',
          )
          ..close();
      });
      final ready = StackEndpoint(
        service: StackService.prometheus,
        label: 'test',
        uri: Uri.parse('http://127.0.0.1:${srv.port}/-/ready'),
      );
      expect(await httpStackProber(ready), isFalse);
      expect(followed, 0);
    });

    test('nobody listening is down, not an exception', () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = srv.port;
      await srv.close(force: true);
      final closed = StackEndpoint(
        service: StackService.openlit,
        label: 'test',
        uri: Uri.parse('http://127.0.0.1:$port/'),
        anyResponse: true,
      );
      expect(await httpStackProber(closed), isFalse);
    });
  });

  group('observabilityStackProvider', () {
    test('uses the injected prober and never throws', () async {
      final asked = <StackService>[];
      final container = ProviderContainer(
        overrides: [
          stackProberProvider.overrideWithValue((e) {
            asked.add(e.service);
            if (e.service == StackService.openlit) {
              throw StateError('boom');
            }
            return Future.value(e.service == StackService.grafana);
          }),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(observabilityStackProvider, (_, _) {});
      addTearDown(sub.close);
      final status = await container.read(observabilityStackProvider.future);
      expect(asked, unorderedEquals(StackService.values));
      expect(status, {
        StackService.prometheus: false,
        StackService.grafana: true,
        StackService.openlit: false,
      });
    });
  });
}

/// Un errore sincrono qualunque, lanciato prima che la sonda restituisca
/// un Future.
class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}
