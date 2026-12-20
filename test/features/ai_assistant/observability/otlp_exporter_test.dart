import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:flutter_test/flutter_test.dart';

RunMeta _meta({String outcome = 'completed', int? pTok, int? cTok}) => RunMeta(
  outcome: outcome,
  startedAt: DateTime.utc(2026, 8, 25, 10, 0, 0),
  durationMs: 2500,
  iterations: 3,
  source: 'background',
  planMode: false,
  promptTokens: pTok,
  completionTokens: cTok,
);

Map<String, dynamic> _span(Map<String, dynamic> payload) =>
    ((payload['resourceSpans'] as List).first['scopeSpans'] as List)
            .first['spans']
            .first
        as Map<String, dynamic>;

Map<String, dynamic> _attrs(Map<String, dynamic> span) => {
  for (final a in span['attributes'] as List)
    (a as Map<String, dynamic>)['key'] as String: a['value'],
};

void main() {
  final exporter = OtlpRunExporter();

  group('buildPayload', () {
    test('well-formed span: ids, times, service name', () {
      final payload = exporter.buildPayload('task-1', 'fai una cosa', _meta());
      final span = _span(payload);
      expect((span['traceId'] as String).length, 32);
      expect((span['spanId'] as String).length, 16);
      expect(span['traceId'], isNot('0' * 32));
      expect(span['name'], 'agent.run');

      final startNs = int.parse(span['startTimeUnixNano'] as String);
      final endNs = int.parse(span['endTimeUnixNano'] as String);
      expect(endNs - startNs, 2500 * 1000000);

      final resource =
          (payload['resourceSpans'] as List).first['resource']
              as Map<String, dynamic>;
      final serviceName = (resource['attributes'] as List).firstWhere(
        (a) => a['key'] == 'service.name',
      );
      expect(serviceName['value'], {'stringValue': 'brainiacplus'});
    });

    test(
      'deterministic ids per (taskId, startedAt), distinct across tasks',
      () {
        final a = _span(exporter.buildPayload('t1', 'x', _meta()));
        final b = _span(exporter.buildPayload('t1', 'x', _meta()));
        final c = _span(exporter.buildPayload('t2', 'x', _meta()));
        expect(a['traceId'], b['traceId']);
        expect(a['traceId'], isNot(c['traceId']));
      },
    );

    test('status ERROR on failed, OK otherwise', () {
      final ok = _span(exporter.buildPayload('t', 'x', _meta()));
      expect((ok['status'] as Map)['code'], 1);
      final failed = _span(
        exporter.buildPayload('t', 'x', _meta(outcome: 'failed')),
      );
      expect((failed['status'] as Map)['code'], 2);
    });

    test('attributes: outcome/source/tokens, prompt capped at 500', () {
      final attrs = _attrs(
        _span(exporter.buildPayload('t', 'p' * 900, _meta(pTok: 10, cTok: 20))),
      );
      expect(attrs['brainiac.outcome'], {'stringValue': 'completed'});
      expect(attrs['brainiac.source'], {'stringValue': 'background'});
      expect(attrs['gen_ai.usage.input_tokens'], {'intValue': '10'});
      expect(attrs['gen_ai.usage.output_tokens'], {'intValue': '20'});
      final prompt = (attrs['gen_ai.prompt'] as Map)['stringValue'] as String;
      expect(prompt.length, lessThanOrEqualTo(501)); // 500 + ellipsis
    });

    test('token attributes absent when meta has none', () {
      final attrs = _attrs(_span(exporter.buildPayload('t', 'x', _meta())));
      expect(attrs.containsKey('gen_ai.usage.input_tokens'), isFalse);
      expect(attrs.containsKey('gen_ai.usage.output_tokens'), isFalse);
    });
  });

  group('export', () {
    test('POSTs the payload as JSON to the endpoint', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      Map<String, dynamic>? received;
      String? contentType;
      final done = server.first.then((req) async {
        contentType = req.headers.contentType.toString();
        received =
            jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        req.response.statusCode = 200;
        await req.response.close();
      });

      final e = OtlpRunExporter(
        endpoint: 'http://127.0.0.1:${server.port}/v1/traces',
      );
      await e.export('task-9', 'ciao', _meta());
      await done;
      await server.close(force: true);

      expect(contentType, startsWith('application/json'));
      expect(_span(received!)['name'], 'agent.run');
    });

    test('collector down: completes without throwing', () async {
      // Bind+close to grab a port that is certainly not listening.
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = probe.port;
      await probe.close(force: true);

      final e = OtlpRunExporter(
        endpoint: 'http://127.0.0.1:$deadPort/v1/traces',
      );
      await e.export('task-9', 'ciao', _meta());
    });
  });
}
