import 'dart:async';
import 'dart:convert';
import 'dart:developer' show log;
import 'dart:io';

import '../knowledge/graph_recorder.dart';
import 'metrics_labels.dart';

/// Exports one OTLP span per agent run to the openlit collector of the
/// workstation stack (`127.0.0.1:4318`, OTLP/HTTP with JSON encoding —
/// spec-legal, hand-rolled because pubspec is locked). Fire-and-forget:
/// a down collector costs one silent 3s attempt per run, never an error.
class OtlpRunExporter {
  final String endpoint;

  /// Cap on the request text carried in `gen_ai.prompt`. The span stays on
  /// this machine (loopback), but a full agent prompt can be huge.
  static const int maxPromptChars = 500;

  const OtlpRunExporter({this.endpoint = 'http://127.0.0.1:4318/v1/traces'});

  /// FNV-1a 64-bit over [seed], hex-padded to [hexLen], never all-zero.
  static String _idFrom(String seed, int hexLen) {
    const prime = 0x100000001b3;
    var hash = 0xcbf29ce484222325;
    for (final unit in seed.codeUnits) {
      hash = (hash ^ unit) * prime;
      // Dart ints are 64-bit: overflow wraps, which is what FNV wants.
    }
    var hex = hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
    while (hex.length < hexLen) {
      hash = (hash ^ 0x9e3779b97f4a7c15) * prime;
      hex += hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
    }
    hex = hex.substring(0, hexLen);
    // An all-zero id is invalid per the OTLP spec.
    return hex == '0' * hexLen ? '1'.padLeft(hexLen, '0') : hex;
  }

  Map<String, dynamic> _attr(String key, Object value) => {
    'key': key,
    'value': switch (value) {
      int() => {'intValue': '$value'},
      double() => {'doubleValue': value},
      _ => {'stringValue': '$value'},
    },
  };

  /// The OTLP JSON payload for one finished run. Pure — tests assert on it.
  /// [projectLabel] is the metrics' project label, only with the opt-in on
  /// (null leaves `brainiac.project` out): never the project's path.
  Map<String, dynamic> buildPayload(
    String taskId,
    String request,
    RunMeta meta, {
    String? projectLabel,
  }) {
    final seed = '$taskId|${meta.startedAt.microsecondsSinceEpoch}';
    final startNs = meta.startedAt.microsecondsSinceEpoch * 1000;
    final endNs = startNs + meta.durationMs * 1000000;
    final prompt = request.length > maxPromptChars
        ? '${request.substring(0, maxPromptChars)}…'
        : request;

    // The same closed values as the metric labels: never the rationale,
    // never a free-form persona name.
    final stop = stopLabels(meta.verdict);
    final attributes = <Map<String, dynamic>>[
      _attr('gen_ai.operation.name', 'agent.run'),
      _attr('gen_ai.prompt', prompt),
      _attr('brainiac.task_id', taskId),
      _attr('brainiac.outcome', meta.outcome),
      _attr('brainiac.source', meta.source),
      _attr('brainiac.plan_mode', '${meta.planMode}'),
      _attr('brainiac.iterations', meta.iterations),
      _attr('brainiac.verdict', stop.verdict),
      _attr('brainiac.stop_code', stop.stopCode),
      _attr('brainiac.agent', agentLabel(meta.agent)),
      if (projectLabel != null) _attr('brainiac.project', projectLabel),
      // The whole GPU in the run's window: a maximum, never the run's own.
      if (meta.energyWh != null)
        _attr('brainiac.gpu_window_energy_wh', meta.energyWh!),
      if (meta.promptTokens != null)
        _attr('gen_ai.usage.input_tokens', meta.promptTokens!),
      if (meta.completionTokens != null)
        _attr('gen_ai.usage.output_tokens', meta.completionTokens!),
    ];

    return {
      'resourceSpans': [
        {
          'resource': {
            'attributes': [_attr('service.name', 'brainiacplus')],
          },
          'scopeSpans': [
            {
              'scope': {'name': 'brainiacplus.agent'},
              'spans': [
                {
                  'traceId': _idFrom(seed, 32),
                  'spanId': _idFrom('span|$seed', 16),
                  'name': 'agent.run',
                  'kind': 1, // INTERNAL
                  'startTimeUnixNano': '$startNs',
                  'endTimeUnixNano': '$endNs',
                  'status': {'code': meta.outcome == 'failed' ? 2 : 1},
                  'attributes': attributes,
                },
              ],
            },
          ],
        },
      ],
    };
  }

  /// Sends the run's span. Never throws: observability must not break the
  /// run it observes.
  Future<void> export(
    String taskId,
    String request,
    RunMeta meta, {
    String? projectLabel,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client.postUrl(Uri.parse(endpoint));
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode(
          buildPayload(taskId, request, meta, projectLabel: projectLabel),
        ),
      );
      final rsp = await req.close().timeout(const Duration(seconds: 3));
      await rsp.drain<void>();
      if (rsp.statusCode >= 400) {
        log('otlp: collector answered ${rsp.statusCode}');
      }
    } catch (e) {
      log('otlp: export skipped: $e');
    } finally {
      client.close(force: true);
    }
  }
}
