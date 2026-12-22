import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/gpu_lease.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers every request, and remembers what was asked.
class _Engine implements HttpClientAdapter {
  final asked = <String>[];

  /// Refuses the connection, after [onDown], while true.
  bool down = false;
  void Function()? onDown;

  /// Holds the replies back until completed.
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    asked.add(options.uri.path);
    if (down) {
      onDown?.call();
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'refused',
      );
    }
    await hold?.future;
    final stream = (options.data is Map) && options.data['stream'] == true;
    if (stream) {
      final delta = jsonEncode({
        'choices': [
          {
            'delta': {'content': 'ciao'},
            'finish_reason': 'stop',
          },
        ],
      });
      return ResponseBody.fromString(
        'data: $delta\n\ndata: [DONE]\n\n',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/event-stream'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'ciao'},
            'finish_reason': 'stop',
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final _hello = [ChatMessage(role: 'user', content: 'ciao')];

void main() {
  late _Engine engine;
  late GpuLease lease;
  OllamaService service([String url = 'http://127.0.0.1:8081']) =>
      OllamaService(
        baseUrl: url,
        model: 'm',
        httpClientAdapter: engine,
        gpuLease: lease,
      );
  setUp(() {
    engine = _Engine();
    lease = GpuLease();
  });

  for (final stream in [false, true]) {
    test('stopped under a call (stream: $stream): asked again once '
        'back', () async {
      final turn = (await lease.takeTurn())!;
      engine
        ..down = true
        ..onDown = turn.pauseText;
      final s = service();
      final answer = stream ? s.chatStream(_hello).join() : s.chat(_hello);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(engine.asked, hasLength(1));
      engine.down = false;
      turn.end();
      expect(await answer, 'ciao');
      expect(engine.asked, hasLength(2));
      expect(lease.textCalls, 0);
    });
  }

  for (final stream in [false, true]) {
    test('the engine is back before the error is read (stream: $stream): '
        'asked again all the same', () async {
      final turn = (await lease.takeTurn())!;
      engine
        ..down = true
        ..onDown = () {
          turn
            ..pauseText()
            ..end();
          engine.down = false;
        };
      final s = service();
      final answer = stream ? s.chatStream(_hello).join() : s.chat(_hello);
      expect(await answer, 'ciao');
      expect(engine.asked, hasLength(2));
      expect(lease.textCalls, 0);
    });
  }

  test('chat waits for the generation, then answers', () async {
    final turn = (await lease.takeTurn())!..pauseText();
    final reply = service().chat(_hello);
    await pumpEventQueue();
    expect(engine.asked, isEmpty);
    turn.end();
    expect(await reply, 'ciao');
    expect(lease.textCalls, 0);
  });

  test('a streamed reply waits too, and gives its place back', () async {
    final turn = (await lease.takeTurn())!..pauseText();
    final reply = service().chatStream(_hello).join();
    await pumpEventQueue();
    expect(engine.asked, isEmpty);
    turn.end();
    expect(await reply, 'ciao');
    expect(lease.textCalls, 0);
  });

  test('a running reply counts until it ends', () async {
    engine.hold = Completer();
    final reply = service().chat(_hello);
    await pumpEventQueue();
    expect(lease.textCalls, 1);
    engine.hold!.complete();
    await reply;
    expect(lease.textCalls, 0);
  });

  test('«Ferma» while it waits ends the call as cancelled', () async {
    (await lease.takeTurn())!.pauseText();
    final token = CancelToken();
    final reply = service().chat(_hello, cancelToken: token);
    await pumpEventQueue();
    token.cancel();
    await expectLater(reply, throwsA(isA<OllamaCancelledException>()));
    expect(engine.asked, isEmpty);
  });

  test('a paused engine counts as available', () async {
    (await lease.takeTurn())!.pauseText();
    expect(await service().isAnyBackendAvailable(), isTrue);
    expect(engine.asked, isEmpty);
  });

  test('a persona of the same client shares the card', () async {
    (await lease.takeTurn())!.pauseText();
    unawaited(service().copyWithModel('other').chat(_hello));
    await pumpEventQueue();
    expect(engine.asked, isEmpty);
  });
}
