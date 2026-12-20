import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:dio/dio.dart';

const fakeKey = 'sk-ant-test-LEAKCHECK-0001';

/// A request the fake upstream received.
class Seen {
  Seen(this.options, this.body);
  final RequestOptions options;
  final List<int> body;

  Map<String, dynamic> get json =>
      jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
}

typedef Upstream = FutureOr<ResponseBody> Function(Seen seen);

/// The network under the bridge: records what it receives.
class FakeInner implements HttpClientAdapter {
  FakeInner(this.answer);
  final Upstream answer;
  final List<Seen> seen = [];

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
    final s = Seen(options, bytes);
    seen.add(s);
    return answer(s);
  }

  @override
  void close({bool force = false}) {}
}

class MemoryLedger implements CloudSpendLedger {
  final List<CloudSpendRecord> records = [];
  bool failAppend = false;

  @override
  Future<void> append(CloudSpendRecord record) async {
    if (failAppend) throw const FileSystemException('disco pieno');
    records.add(record);
  }

  @override
  Future<List<CloudSpendRecord>> readAll() async => records;
}

/// An Anthropic SSE fixture as an upstream answer, in odd-sized pieces.
ResponseBody sseFixture(String name, {int status = 200}) {
  final text = File(
    'test/fixtures/cloud/anthropic/$name.sse',
  ).readAsStringSync();
  final bytes = utf8.encode(text);
  final pieces = <Uint8List>[
    for (var i = 0; i < bytes.length; i += 29)
      Uint8List.fromList(
        bytes.sublist(i, i + 29 > bytes.length ? bytes.length : i + 29),
      ),
  ];
  return ResponseBody(
    Stream.fromIterable(pieces),
    status,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );
}

ResponseBody jsonAnswer(int status, Object body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

CloudBridgeAdapter bridge(
  FakeInner inner, {
  String? key = fakeKey,
  CloudGate gate = const CloudGate(
    state: BudgetState.ok,
    capUsd: 20,
    spentUsd: 0,
  ),
  MemoryLedger? ledger,
  bool refusalFallback = false,
  void Function(CloudSpendRecord)? onRecord,
}) => CloudBridgeAdapter(
  provider: CloudProviders.anthropic,
  projectPath: '/p/alfa/',
  keyOf: () => key,
  ledger: ledger ?? MemoryLedger(),
  gate: () => gate,
  refusalFallback: (_) => refusalFallback,
  onRecord: onRecord,
  inner: inner,
  clock: () => DateTime(2026, 11, 21, 12),
);

RequestOptions chatOptions() => RequestOptions(
  method: 'POST',
  path: 'https://api.anthropic.com/v1/chat/completions',
  responseType: ResponseType.stream,
);

Stream<Uint8List> jsonBody(Map<String, Object?> body) =>
    Stream.value(Uint8List.fromList(utf8.encode(jsonEncode(body))));

Map<String, Object?> chatBody({bool stream = true}) => {
  'model': 'claude-opus-5-5',
  'messages': [
    {'role': 'system', 'content': 'Sei un assistente.'},
    {'role': 'user', 'content': 'Ciao'},
  ],
  'stream': stream,
  'stream_options': {'include_usage': true},
};

/// The whole text of a bridge's answer.
Future<String> textOf(ResponseBody body) =>
    body.stream.cast<List<int>>().transform(utf8.decoder).join();

/// The OpenAI-wire fixtures (OpenAI, Gemini, OpenRouter): one file's text.
String openAiFixtureText(String name) =>
    File('test/fixtures/cloud/openai/$name.sse').readAsStringSync();

/// An OpenAI-wire SSE fixture, in odd-sized pieces.
ResponseBody openAiFixture(String name, {int status = 200}) {
  final bytes = utf8.encode(openAiFixtureText(name));
  return ResponseBody(
    Stream.fromIterable([
      for (var i = 0; i < bytes.length; i += 23)
        Uint8List.fromList(
          bytes.sublist(i, i + 23 > bytes.length ? bytes.length : i + 23),
        ),
    ]),
    status,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );
}

CloudBridgeAdapter openAiBridge(
  CloudProvider provider,
  FakeInner inner, {
  String? key = fakeKey,
  MemoryLedger? ledger,
  CloudGate gate = const CloudGate(
    state: BudgetState.ok,
    capUsd: 20,
    spentUsd: 0,
  ),
}) => CloudBridgeAdapter(
  provider: provider,
  projectPath: '/p/alfa/',
  keyOf: () => key,
  ledger: ledger ?? MemoryLedger(),
  gate: () => gate,
  refusalFallback: (_) => false,
  inner: inner,
  clock: () => DateTime(2026, 11, 21, 12),
);
