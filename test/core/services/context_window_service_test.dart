import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/context_window_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake llama-server: one answer per path, a 404 for the rest. An
/// [Exception] as the answer is thrown; a [Completer] never answers.
ContextWindowService _service({
  Map<String, Object> answers = const {},
  List<Uri>? log,
  Duration timeout = const Duration(seconds: 1),
  DateTime Function()? now,
}) => ContextWindowService(
  fetcher: (uri) async {
    log?.add(uri);
    final answer = answers[uri.path];
    if (answer == null) throw HttpException('HTTP 404', uri: uri);
    if (answer is Exception) throw answer;
    if (answer is Completer<String>) return answer.future;
    return answer as String;
  },
  timeout: timeout,
  now: now,
);

const _qwen = LocalAiPresets.llamacppBaseUrl;

const _ds4 = LocalAiPresets.ds4BaseUrl;
const _slots =
    '[{"id":0,"n_ctx":65536,"is_processing":false},'
    '{"id":1,"n_ctx":65536}]';
const _props =
    '{"default_generation_settings":{"n_ctx":32768,"id":0},'
    '"total_slots":4}';

void main() {
  group('ContextWindowService.windowFor', () {
    test(
      '/slots gives the n_ctx of the first slot, declared by the server',
      () async {
        final log = <Uri>[];
        final window = await _service(
          answers: {'/slots': _slots},
          log: log,
        ).windowFor(_qwen);
        expect(window, isNotNull);
        expect(window!.tokens, 65536);
        expect(window.source, ContextWindowSource.server);
        expect(log.map((u) => u.path), ['/slots']);
      },
    );

    test('/slots 404 → /props default_generation_settings.n_ctx', () async {
      final log = <Uri>[];
      final window = await _service(
        answers: {'/props': _props},
        log: log,
      ).windowFor(_qwen);
      expect(window!.tokens, 32768);
      expect(window.source, ContextWindowSource.server);
      expect(log.map((u) => u.path), ['/slots', '/props']);
    });

    test(
      'both down → the preset: 65 536 for llamacpp, 100 000 for ds4',
      () async {
        final service = _service(
          answers: {
            '/slots': const SocketException('refused'),
            '/props': const SocketException('refused'),
          },
        );
        final qwen = await service.windowFor(_qwen);
        expect(qwen!.tokens, 65536);
        expect(qwen.source, ContextWindowSource.preset);
        final ds4 = await service.windowFor(_ds4);
        expect(ds4!.tokens, 100000);
        expect(ds4.source, ContextWindowSource.preset);
      },
    );

    test(
      'an Ollama url → null, without a fetch: /v1 does not say it',
      () async {
        final log = <Uri>[];
        final window = await _service(
          answers: {'/slots': _slots},
          log: log,
        ).windowFor(LocalAiPresets.ollamaBaseUrl);
        expect(window, isNull);
        expect(log, isEmpty);
      },
    );

    test('malformed JSON → the preset', () async {
      final window = await _service(
        answers: {'/slots': 'not json', '/props': '{"oops": [}'},
      ).windowFor(_qwen);
      expect(window!.tokens, 65536);
      expect(window.source, ContextWindowSource.preset);
    });

    test('a JSON of another shape → the preset, never a throw', () async {
      final window = await _service(
        answers: {'/slots': '{"n_ctx": "big"}', '/props': '[1, 2, 3]'},
      ).windowFor(_qwen);
      expect(window!.source, ContextWindowSource.preset);
    });

    test('a timeout → the preset, and /props is not waited for too', () async {
      final log = <Uri>[];
      final window = await _service(
        answers: {'/slots': Completer<String>(), '/props': _props},
        log: log,
        timeout: const Duration(milliseconds: 20),
      ).windowFor(_qwen);
      expect(window!.tokens, 65536);
      expect(window.source, ContextWindowSource.preset);
      expect(log.map((u) => u.path), ['/slots']);
    });

    test('cache: two reads in ten minutes, one fetch', () async {
      var now = DateTime(2026, 10, 21, 10);
      final log = <Uri>[];
      final service = _service(
        answers: {'/slots': _slots},
        log: log,
        now: () => now,
      );
      expect((await service.windowFor(_qwen))!.tokens, 65536);
      now = now.add(const Duration(minutes: 9));
      expect((await service.windowFor(_qwen))!.tokens, 65536);
      expect(log.length, 1);
      // Per url: another server is another fetch.
      await service.windowFor(_ds4);
      expect(log.length, 2);
    });

    test('after ten minutes it asks again; an error drops the cached value, '
        'so a restarted qwenctl with another -c is never read stale', () async {
      var now = DateTime(2026, 10, 21, 10);
      final answers = <String, Object>{'/slots': _slots};
      final log = <Uri>[];
      final service = _service(answers: answers, log: log, now: () => now);
      expect((await service.windowFor(_qwen))!.tokens, 65536);

      now = now.add(const Duration(minutes: 11));
      answers['/slots'] = const SocketException('restarting');
      final down = await service.windowFor(_qwen);
      expect(down!.source, ContextWindowSource.preset);
      expect(log.length, greaterThan(1));

      answers['/slots'] = '[{"id":0,"n_ctx":131072}]';
      final back = await service.windowFor(_qwen);
      expect(back!.tokens, 131072);
      expect(back.source, ContextWindowSource.server);
    });

    test(
      'a preset answer is not cached: the next read asks the server',
      () async {
        final answers = <String, Object>{
          '/slots': const SocketException('down'),
        };
        final log = <Uri>[];
        final service = _service(answers: answers, log: log);
        expect(
          (await service.windowFor(_qwen))!.source,
          ContextWindowSource.preset,
        );
        answers['/slots'] = _slots;
        expect(
          (await service.windowFor(_qwen))!.source,
          ContextWindowSource.server,
        );
      },
    );

    test('a non-loopback url → null, without a fetch', () async {
      final log = <Uri>[];
      final window = await _service(
        answers: {'/slots': _slots},
        log: log,
      ).windowFor('http://192.168.1.20:8081');
      expect(window, isNull);
      expect(log, isEmpty);
    });

    test('a custom loopback server answers /slots like llama-server; without '
        'it there is no preset and the window is hidden', () async {
      final log = <Uri>[];
      final service = _service(answers: {'/slots': _slots}, log: log);
      expect((await service.windowFor('http://localhost:9000'))!.tokens, 65536);
      expect(await _service().windowFor('http://127.0.0.1:9000/'), isNull);
    });

    test('a fetcher that throws an Error still gives the preset', () async {
      final service = ContextWindowService(
        fetcher: (_) => throw StateError('boom'),
      );
      expect(
        (await service.windowFor(_qwen))!.source,
        ContextWindowSource.preset,
      );
    });

    test(
      'a trailing slash or /v1 on the url is not part of the server root',
      () async {
        final log = <Uri>[];
        await _service(
          answers: {'/slots': _slots},
          log: log,
        ).windowFor('$_qwen/');
        expect(log.single.toString(), '$_qwen/slots');
      },
    );

    test('a custom server behind a path prefix is probed under that prefix; '
        'a query or fragment on the url never reaches the probe', () async {
      final log = <Uri>[];
      final window = await _service(
        answers: {'/qwen/slots': _slots},
        log: log,
      ).windowFor('http://127.0.0.1:9000/qwen/v1/');
      expect(window!.tokens, 65536);
      expect(log.map((u) => u.toString()), [
        'http://127.0.0.1:9000/qwen/slots',
      ]);

      log.clear();
      await _service(
        answers: {'/qwen/props': _props},
        log: log,
      ).windowFor('http://127.0.0.1:9000/qwen');
      expect(log.map((u) => u.path), ['/qwen/slots', '/qwen/props']);

      log.clear();
      await _service(
        answers: {'/slots': _slots},
        log: log,
      ).windowFor('$_qwen/v1?x=1#f');
      expect(log.single.toString(), '$_qwen/slots');
    });

    test('a server that never answers: the request is dropped at the '
        'deadline, not kept open until the server speaks', () async {
      // A raw socket, not an HttpServer: that one pauses its parser while a
      // request is being handled and would not notice the client hang up.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final request = StringBuffer();
      final hungUp = Completer<void>();
      server.listen((socket) {
        addTearDown(socket.destroy);
        socket.listen(
          (bytes) => request.write(utf8.decode(bytes)),
          onDone: hungUp.complete,
          onError: (_) => hungUp.complete(),
        );
      });
      final service = ContextWindowService(
        timeout: const Duration(milliseconds: 50),
      );
      final window = await service.windowFor('http://127.0.0.1:${server.port}');
      expect(window, isNull); // a custom port has no preset
      // The client hung up at the deadline instead of waiting on the server.
      await expectLater(
        hungUp.future.timeout(const Duration(seconds: 1)),
        completes,
        reason: 'the /slots connection is still open',
      );
      expect(request.toString(), startsWith('GET /slots HTTP/1.1'));
    });
  });

  group('EngineProfile.serverContextTokens', () {
    test('is the window the start script gives, null where it is unknown', () {
      expect(LocalAiPresets.backendForUrl(_qwen), LocalAiBackend.llamacpp);
      expect(LocalAiPresets.backendForUrl(_ds4), LocalAiBackend.ds4);
      expect(
        LocalAiPresets.backendForUrl(LocalAiPresets.ollamaBaseUrl),
        LocalAiBackend.ollama,
      );
      // «Personalizzato» for any server this build does not know: it has no
      // window of its own to give.
      expect(
        LocalAiPresets.backendForUrl('http://127.0.0.1:9000'),
        LocalAiBackend.custom,
      );
      expect(ContextWindowService.presetTokens(_qwen), 65536);
      expect(ContextWindowService.presetTokens(_ds4), 100000);
      expect(
        ContextWindowService.presetTokens(LocalAiPresets.ollamaBaseUrl),
        isNull,
      );
    });
  });
}
