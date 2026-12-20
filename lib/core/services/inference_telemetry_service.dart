import 'dart:async';
import 'dart:io';

import 'local_ai_presets.dart';

/// What the local inference server says about itself on the llama.cpp
/// Prometheus endpoint (`/metrics`): the average speed since it started and
/// whether it is busy or queuing — the same counters the Grafana "LLM
/// Locale — R9700" dashboard plots. The live speed of a call is not read
/// here: `llamacpp:predicted_tokens_seconds` and `prompt_tokens_seconds`
/// cover the last scrape only and read 0 between answers, so a reader
/// showed «0 tok/s» while the model worked; they are gone (D10) and the
/// live speed comes from the inference meter, where the tokens pass.
class InferenceTelemetry {
  /// Requests currently decoding.
  final int? requestsProcessing;

  /// Requests queued because every slot is busy.
  final int? requestsDeferred;

  /// Counters since the server started: a speed that still means
  /// something while the engine is idle, said as «media».
  final double? promptTokensTotal;
  final double? promptSecondsTotal;
  final double? predictedTokensTotal;
  final double? predictedSecondsTotal;

  /// Speculative decoding (MTP): tokens the draft proposed, and how many
  /// the model kept.
  final double? draftTokensTotal;
  final double? draftAcceptedTotal;

  const InferenceTelemetry({
    this.requestsProcessing,
    this.requestsDeferred,
    this.promptTokensTotal,
    this.promptSecondsTotal,
    this.predictedTokensTotal,
    this.predictedSecondsTotal,
    this.draftTokensTotal,
    this.draftAcceptedTotal,
  });

  static double? _ratio(double? a, double? b) =>
      a == null || b == null || b <= 0 ? null : a / b;

  /// Average generation speed since the server started, tokens/second.
  double? get averagePredictedTps =>
      _ratio(predictedTokensTotal, predictedSecondsTotal);

  /// Average prompt reading speed since the server started, tokens/second.
  double? get averagePromptTps => _ratio(promptTokensTotal, promptSecondsTotal);

  /// Share of drafted tokens the model kept, 0–1.
  double? get draftAcceptance => _ratio(draftAcceptedTotal, draftTokensTotal);

  /// True when the server said something a reader can show: an average
  /// since it started, or whether it is busy.
  bool get hasData => averagePredictedTps != null || requestsProcessing != null;

  /// Whether the server is actively working on or queuing requests.
  bool get isBusy =>
      (requestsProcessing ?? 0) > 0 || (requestsDeferred ?? 0) > 0;
}

/// Reads and parses the local LLM's Prometheus metrics.
///
/// The endpoint is injectable (and the HTTP call is a typedef) so the parser —
/// the only part with real logic — is unit tested without a live server, and
/// a test can point [fetch] at any host.
typedef MetricsFetcher = Future<String> Function(Uri url);

class InferenceTelemetryService {
  /// Where a llama.cpp-style server exposes Prometheus `/metrics`. The
  /// default is the llamacpp preset (Qwen via `~/ai/scripts/qwenctl`, which
  /// starts llama-server with `--metrics`, loopback only). Neither Ollama nor
  /// DS4 expose this endpoint: with those, [read] returns null and the UI
  /// hides the telemetry badge.
  final Uri metricsUrl;
  final MetricsFetcher _fetch;
  final Duration timeout;

  InferenceTelemetryService({
    Uri? metricsUrl,
    MetricsFetcher? fetcher,
    this.timeout = const Duration(seconds: 3),
  }) : metricsUrl =
           metricsUrl ?? Uri.parse('${LocalAiPresets.llamacppBaseUrl}/metrics'),
       _fetch = fetcher ?? _httpGet;

  /// Fetches and parses current telemetry, or null when the server is
  /// unreachable / not exposing metrics — the UI then simply hides the badge.
  Future<InferenceTelemetry?> read() async {
    try {
      final body = await _fetch(metricsUrl).timeout(timeout);
      final t = parse(body);
      return t.hasData ? t : null;
    } catch (_) {
      return null;
    }
  }

  /// Parses the Prometheus text exposition format for the llama.cpp metrics we
  /// care about. Comment lines (`# HELP`/`# TYPE`) and unrelated series are
  /// ignored; a malformed value leaves that field null rather than throwing.
  static InferenceTelemetry parse(String text) {
    int? processing, deferred;
    double? promptTotal, promptSeconds, predictedTotal, predictedSeconds;
    double? drafted, accepted;

    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      // "metric_name value" — the metric name may contain a ':' (llamacpp:…).
      final sp = line.indexOf(RegExp(r'\s'));
      if (sp <= 0) continue;
      final name = line.substring(0, sp);
      final value = line.substring(sp + 1).trim();
      switch (name) {
        case 'llamacpp:requests_processing':
          processing = double.tryParse(value)?.round();
        case 'llamacpp:requests_deferred':
          deferred = double.tryParse(value)?.round();
        case 'llamacpp:prompt_tokens_total':
          promptTotal = double.tryParse(value);
        case 'llamacpp:prompt_seconds_total':
          promptSeconds = double.tryParse(value);
        case 'llamacpp:tokens_predicted_total':
          predictedTotal = double.tryParse(value);
        case 'llamacpp:tokens_predicted_seconds_total':
          predictedSeconds = double.tryParse(value);
        case 'llamacpp:spec_decode_num_draft_tokens_total':
          drafted = double.tryParse(value);
        case 'llamacpp:spec_decode_num_accepted_tokens_total':
          accepted = double.tryParse(value);
      }
    }

    return InferenceTelemetry(
      requestsProcessing: processing,
      requestsDeferred: deferred,
      promptTokensTotal: promptTotal,
      promptSecondsTotal: promptSeconds,
      predictedTokensTotal: predictedTotal,
      predictedSecondsTotal: predictedSeconds,
      draftTokensTotal: drafted,
      draftAcceptedTotal: accepted,
    );
  }

  static Future<String> _httpGet(Uri url) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(url);
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}', uri: url);
      }
      final buf = StringBuffer();
      await for (final chunk in resp.transform(
        const SystemEncoding().decoder,
      )) {
        buf.write(chunk);
      }
      return buf.toString();
    } finally {
      client.close(force: true);
    }
  }
}
