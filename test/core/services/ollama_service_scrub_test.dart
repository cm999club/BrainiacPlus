import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/history/history_explainer.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud/cloud_bridge_support.dart';

final _age = 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
    .substring(0, 74);
final _token = newGatewayToken();
const _pem =
    '-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASC\n'
    '-----END PRIVATE KEY-----';
const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB';

String get _typed => 'Ecco: $_token e $_age\n$_pem\nfine';

/// The wire: records every body, answers like an OpenAI server.
class _Wire implements HttpClientAdapter {
  final bodies = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final c in requestStream) {
        bytes.addAll(c);
      }
    }
    if (options.uri.path.endsWith('/chat/completions')) {
      bodies.add(utf8.decode(bytes));
    }
    final stream = options.responseType == ResponseType.stream;
    final text = stream
        ? 'data: ${jsonEncode({
            'choices': [
              {
                'index': 0,
                'delta': {'content': 'ok'},
              },
              {'index': 0, 'delta': <String, Object>{}, 'finish_reason': 'stop'},
            ],
          })}\n\ndata: [DONE]\n\n'
        : jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': 'ok'},
              },
            ],
          });
    return ResponseBody.fromString(
      text,
      200,
      headers: {
        Headers.contentTypeHeader: [
          stream ? 'text/event-stream' : 'application/json',
        ],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void _noSecrets(String body) {
  expect(body, isNot(contains(_token)));
  expect(body, isNot(contains(_age)));
  expect(body, isNot(contains('MIIEvQIBADANBgkqhkiG9w0BAQEFAASC')));
}

void main() {
  late _Wire wire;
  late OllamaService svc;
  late Directory home;
  late String? Function() previousHome;

  setUp(() {
    home = Directory.systemTemp.createTempSync('ollama_scrub_home');
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
    wire = _Wire();
    svc = OllamaService(
      baseUrl: 'http://127.0.0.1:8081',
      model: 'm',
      httpClientAdapter: wire,
    );
  });

  tearDown(() {
    appHomeDir = previousHome;
    home.deleteSync(recursive: true);
  });

  test('chat hides the secrets in every message', () async {
    await svc.chat([ChatMessage.system(_typed), ChatMessage.user(_typed)]);
    expect(wire.bodies, hasLength(1));
    _noSecrets(wire.bodies.single);
    expect(wire.bodies.single, contains('Ecco:'));
    expect(wire.bodies.single, contains('fine'));
  });

  test('chatCollected hides the secrets', () async {
    await svc.chatCollected([ChatMessage.user(_typed)]);
    expect(wire.bodies, hasLength(1));
    _noSecrets(wire.bodies.single);
  });

  test('chatStream hides the secrets', () async {
    await svc.chatStream([ChatMessage.user(_typed)]).join();
    expect(wire.bodies, hasLength(1));
    _noSecrets(wire.bodies.single);
  });

  test(
    'an image part stays byte for byte; its text part is scrubbed',
    () async {
      await svc.chat([
        ChatMessage.user(_typed, images: const [_png]),
      ]);
      final body = jsonDecode(wire.bodies.single) as Map<String, dynamic>;
      final content =
          ((body['messages'] as List).single as Map)['content'] as List;
      expect(content[1], {
        'type': 'image_url',
        'image_url': {'url': _png},
      });
      _noSecrets(wire.bodies.single);
    },
  );

  test('the Anthropic body of the cloud bridge has none of them', () async {
    final inner = FakeInner((_) => sseFixture('text'));
    final cloud = OllamaService(
      baseUrl: 'https://api.anthropic.com',
      model: 'claude-opus-5-5',
      httpClientAdapter: bridge(inner),
    );
    await cloud.chatStream([
      ChatMessage.system(_typed),
      ChatMessage.user(_typed),
    ]).join();
    expect(inner.seen, isNotEmpty);
    final sent = utf8.decode(inner.seen.first.body);
    expect(sent, contains('Ecco:'));
    _noSecrets(sent);
  });

  test(
    'the history explainer: a token in a diff never reaches the wire',
    () async {
      final ex = HistoryExplainer(
        llm: svc,
        params: () => const ModelParams(use: ModelUse.historyExplainer),
        gate: InferenceGate(),
      );
      await ex.summarize('Diff:\n+token = $_token').join();
      expect(wire.bodies, hasLength(1));
      expect(wire.bodies.single, isNot(contains(_token)));
    },
  );
}
