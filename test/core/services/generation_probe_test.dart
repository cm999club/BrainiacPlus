import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un backend finto su loopback: risponde a `/v1/chat/completions` con
/// quello che il test decide. Stessa convenzione di
/// ollama_service_backend_test — niente rete vera, niente GPU.
class _FakeBackend {
  final HttpServer _server;
  int status;
  Object? body;

  /// Quando > 0, il server tace: serve a provare il timeout.
  Duration stall;

  _FakeBackend._(this._server, this.status, this.body, this.stall) {
    _server.listen((req) async {
      if (stall > Duration.zero) await Future<void>.delayed(stall);
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body ?? {}));
      await req.response.close();
    });
  }

  static Future<_FakeBackend> start({
    int status = 200,
    Object? body,
    Duration stall = Duration.zero,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeBackend._(server, status, body, stall);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> stop() => _server.close(force: true);
}

void main() {
  test('un token vero generato: esito positivo, col modello', () async {
    final backend = await _FakeBackend.start(
      body: {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'ok'},
          },
        ],
      },
    );
    addTearDown(backend.stop);

    final probe = await OllamaService(
      baseUrl: backend.baseUrl,
      model: 'modello-di-prova',
    ).probeGeneration();

    expect(probe.ok, isTrue);
    expect(probe.model, 'modello-di-prova');
    expect(probe.message, contains('Generazione riuscita'));
  });

  test('REGRESSIONE: 200 senza choices NON è un successo — il server ha '
      'accettato la richiesta e non ha prodotto niente', () async {
    final backend = await _FakeBackend.start(body: {'choices': <dynamic>[]});
    addTearDown(backend.stop);

    final probe = await OllamaService(
      baseUrl: backend.baseUrl,
      model: 'm',
    ).probeGeneration();

    expect(probe.ok, isFalse);
    expect(probe.message, contains('non ha prodotto nessun token'));
  });

  test('errore del backend: riporta codice e corpo, non «non '
      'raggiungibile» — è il caso di ds4 in out of memory', () async {
    final backend = await _FakeBackend.start(
      status: 500,
      body: {'error': 'ROCm model arena alloc failed: out of memory'},
    );
    addTearDown(backend.stop);

    final probe = await OllamaService(
      baseUrl: backend.baseUrl,
      model: 'm',
    ).probeGeneration();

    expect(probe.ok, isFalse);
    expect(probe.message, contains('HTTP 500'));
    expect(probe.message, contains('out of memory'));
  });

  test('silenzio oltre il tempo: dice che il modello può essere '
      'occupato, non che è rotto', () async {
    final backend = await _FakeBackend.start(
      stall: const Duration(seconds: 5),
      body: {'choices': <dynamic>[]},
    );
    addTearDown(backend.stop);

    final probe = await OllamaService(
      baseUrl: backend.baseUrl,
      model: 'm',
    ).probeGeneration(timeout: const Duration(milliseconds: 300));

    expect(probe.ok, isFalse);
    expect(probe.message, contains('occupato'));
  });

  test('backend spento: lo dice con l\'indirizzo', () async {
    final backend = await _FakeBackend.start();
    final url = backend.baseUrl;
    await backend.stop();

    final probe = await OllamaService(
      baseUrl: url,
      model: 'm',
    ).probeGeneration(timeout: const Duration(seconds: 2));

    expect(probe.ok, isFalse);
    expect(probe.message, contains('127.0.0.1'));
  });
}
