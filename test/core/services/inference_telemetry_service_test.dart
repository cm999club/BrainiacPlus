import 'dart:io';

import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The gauges are the last interval only and read 0 between answers: the
  // engine picker needs a speed that means something while Qwen is idle.
  // Sample from this machine, 2026-10-12.
  group('averages since the server started', () {
    const totals = '''
llamacpp:prompt_tokens_total 43796
llamacpp:prompt_seconds_total 48.07
llamacpp:tokens_predicted_total 90321
llamacpp:tokens_predicted_seconds_total 1888.43
llamacpp:spec_decode_num_draft_tokens_total 92278
llamacpp:spec_decode_num_accepted_tokens_total 59560
llamacpp:prompt_tokens_seconds 0
llamacpp:predicted_tokens_seconds 0
llamacpp:requests_processing 0
''';

    test('generation, prompt reading and draft acceptance', () {
      final t = InferenceTelemetryService.parse(totals);
      expect(t.averagePredictedTps, closeTo(47.83, 0.01));
      expect(t.averagePromptTps, closeTo(911.1, 0.1));
      expect(t.draftAcceptance, closeTo(0.645, 0.001));
      expect(t.hasData, isTrue);
    });

    test('no totals, or zero seconds, give no average', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:tokens_predicted_total 5\n'
        'llamacpp:tokens_predicted_seconds_total 0\n',
      );
      expect(t.averagePredictedTps, isNull);
      expect(t.averagePromptTps, isNull);
      expect(t.draftAcceptance, isNull);
    });
  });

  group('InferenceTelemetryService.parse', () {
    // A trimmed sample in the exact llama.cpp /metrics exposition format.
    const sample = '''
# HELP llamacpp:prompt_tokens_seconds Average prompt throughput in tokens/s.
# TYPE llamacpp:prompt_tokens_seconds gauge
llamacpp:prompt_tokens_seconds 939.302
# TYPE llamacpp:predicted_tokens_seconds gauge
llamacpp:predicted_tokens_seconds 34.3328
llamacpp:requests_processing 2
llamacpp:requests_deferred 0
llamacpp:kv_cache_usage_ratio 0.12
''';

    test('reads the queue metrics; busy and queued are data', () {
      final t = InferenceTelemetryService.parse(sample);
      expect(t.requestsProcessing, 2);
      expect(t.requestsDeferred, 0);
      expect(t.hasData, isTrue);
      expect(t.isBusy, isTrue); // 2 processing
    });

    // The two gauges cover the last scrape only and read 0 between
    // answers: a reader that showed them said «0 tok/s» while the model
    // worked. They are gone (D10): no field, no parse, no data.
    test(
      'the per-scrape speed gauges are not read: alone they are no data',
      () {
        final t = InferenceTelemetryService.parse(
          'llamacpp:prompt_tokens_seconds 939.302\n'
          'llamacpp:predicted_tokens_seconds 34.3328\n',
        );
        expect(t.hasData, isFalse);
        expect(t.averagePredictedTps, isNull);
        expect(t.requestsProcessing, isNull);
      },
    );

    test('ignores comments and unrelated series without throwing', () {
      final t = InferenceTelemetryService.parse(
        '# a comment\nnode_cpu_seconds_total 5\ngarbage line here\n',
      );
      expect(t.hasData, isFalse);
      expect(t.requestsProcessing, isNull);
    });

    test('malformed values leave the field null, not an exception', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:requests_processing not_a_number\n'
        'llamacpp:tokens_predicted_total x\n'
        'llamacpp:tokens_predicted_seconds_total 2\n',
      );
      expect(t.requestsProcessing, isNull);
      expect(t.averagePredictedTps, isNull);
      expect(t.hasData, isFalse);
    });

    test('idle server: zero processing/deferred is not busy, but is data', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:requests_processing 0\n'
        'llamacpp:requests_deferred 0\n',
      );
      expect(t.isBusy, isFalse);
      expect(t.hasData, isTrue);
    });
  });

  group('InferenceTelemetryService.read', () {
    test('by default reads the llama.cpp preset, where qwenctl serves '
        '/metrics', () {
      // Prima puntava a :8080, il vecchio container spento da mesi: il
      // badge della velocità non compariva mai, anche con Qwen acceso.
      expect(
        InferenceTelemetryService().metricsUrl,
        Uri.parse('http://127.0.0.1:8081/metrics'),
      );
    });

    test('returns parsed telemetry from the injected fetcher', () async {
      final service = InferenceTelemetryService(
        fetcher: (_) async =>
            'llamacpp:tokens_predicted_total 90321\n'
            'llamacpp:tokens_predicted_seconds_total 1888.43\n',
      );
      final t = await service.read();
      expect(t, isNotNull);
      expect(t!.averagePredictedTps, closeTo(47.83, 0.01));
    });

    test('a scrape with only the gauges reads as no telemetry', () async {
      final service = InferenceTelemetryService(
        fetcher: (_) async => 'llamacpp:predicted_tokens_seconds 34.3\n',
      );
      expect(await service.read(), isNull);
    });

    test('returns null when the server is unreachable', () async {
      final service = InferenceTelemetryService(
        fetcher: (_) async => throw const SocketException('refused'),
      );
      expect(await service.read(), isNull);
    });

    test('returns null when metrics carry nothing we recognise', () async {
      final service = InferenceTelemetryService(
        fetcher: (_) async => '# nothing useful\nother_metric 1\n',
      );
      expect(await service.read(), isNull);
    });
  });
}
