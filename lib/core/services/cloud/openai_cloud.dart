/// The OpenAI wire of the cloud bridge (spec 2026-11-20-cloud-engine-keys,
/// phase 2): OpenAI, Gemini's OpenAI-compatible endpoint and OpenRouter
/// already speak what the transport sends, so the bridge only adjusts the
/// body for each service and reads the spend off the answer. Pure Dart.
library;

import 'dart:convert';

import 'cloud_prices.dart';
import 'cloud_provider.dart';

/// The transport's OpenAI body, adjusted for [provider]:
/// - a stream always asks for its usage chunk, where the spend is read;
/// - `max_tokens` takes the service's own name ([CloudProvider.maxTokensKey]);
/// - `reasoning_effort: none` becomes [CloudProvider.reasoningOff] where the
///   service cannot turn the reasoning off;
/// - the keys the service refuses ([CloudProvider.refusedKeys]) are left out.
Map<String, Object?> toOpenAiCloudBody(
  Map<String, Object?> openAi,
  CloudProvider provider,
) {
  final body = {...openAi};
  if (body['stream'] == true) {
    final options = body['stream_options'];
    body['stream_options'] = {
      if (options is Map) ...options.cast<String, Object?>(),
      'include_usage': true,
    };
  }
  final maxKey = provider.maxTokensKey;
  if (maxKey != null && body.containsKey('max_tokens')) {
    final value = body.remove('max_tokens');
    body.putIfAbsent(maxKey, () => value);
  }
  final off = provider.reasoningOff;
  if (off != null && body['reasoning_effort'] == 'none') {
    body['reasoning_effort'] = off;
  }
  provider.refusedKeys.forEach(body.remove);
  return body;
}

int _int(Object? v) => v is num ? v.toInt() : 0;

/// An OpenAI `usage` object as the four kinds the price list knows: what was
/// read from the cache and written to it is not counted again as input.
CloudUsage cloudUsageOf(Map<dynamic, dynamic> usage) {
  final details = usage['prompt_tokens_details'];
  final cached = details is Map ? _int(details['cached_tokens']) : 0;
  final written = details is Map ? _int(details['cache_write_tokens']) : 0;
  final prompt = _int(usage['prompt_tokens']);
  final input = prompt - cached - written;
  return CloudUsage(
    inputTokens: input < 0 ? 0 : input,
    cacheWriteTokens: written,
    cacheReadTokens: cached,
    outputTokens: _int(usage['completion_tokens']),
  );
}

/// What one SSE line of an OpenAI stream means to the bridge.
enum TapLine {
  /// Pass it on to the transport.
  forward,

  /// The service's error inside the stream: [OpenAiUsageTap.error] says
  /// what; the line is not passed on.
  error,
}

/// Reads an OpenAI stream as it passes: the usage chunk, the model that
/// answered, `[DONE]`, an error the service sends inside the stream, and
/// how much text arrived (for the estimate of a broken stream).
class OpenAiUsageTap {
  OpenAiUsageTap({required this.requestedModel});

  final String requestedModel;

  String? _served;
  Map<dynamic, dynamic>? _usage;
  bool _done = false;
  String? _error;
  int _chars = 0;

  String get servedModel => _served ?? requestedModel;

  /// The last `usage` object the service sent, or null.
  Map<dynamic, dynamic>? get usage => _usage;

  /// Whether `data: [DONE]` arrived.
  bool get done => _done;

  /// The service's message when it reported an error inside the stream.
  String? get error => _error;

  /// The characters of text, reasoning and tool arguments that arrived.
  int get streamedChars => _chars;

  /// One line of the stream, without its line end.
  TapLine onLine(String line) {
    final text = line.trimRight();
    if (!text.startsWith('data:')) return TapLine.forward;
    final payload = text.substring(5).trim();
    if (payload == '[DONE]') {
      _done = true;
      return TapLine.forward;
    }
    final Object? chunk;
    try {
      chunk = jsonDecode(payload);
    } catch (_) {
      return TapLine.forward;
    }
    if (chunk is! Map) return TapLine.forward;
    onAnswer(chunk);
    final error = chunk['error'];
    if (error is Map) {
      _error = '${error['message'] ?? 'errore senza messaggio'}';
      return TapLine.error;
    }
    final choices = chunk['choices'];
    if (choices is List) {
      for (final c in choices) {
        final delta = c is Map ? c['delta'] : null;
        if (delta is! Map) continue;
        for (final k in ['content', 'reasoning', 'reasoning_content']) {
          final v = delta[k];
          if (v is String) _chars += v.length;
        }
        final calls = delta['tool_calls'];
        if (calls is List) {
          for (final call in calls) {
            final f = call is Map ? call['function'] : null;
            final args = f is Map ? f['arguments'] : null;
            if (args is String) _chars += args.length;
          }
        }
      }
    }
    return TapLine.forward;
  }

  /// A whole chunk, or a whole non-streamed answer: its model and usage.
  void onAnswer(Map<dynamic, dynamic> answer) {
    final model = answer['model'];
    if (_served == null && model is String && model.isNotEmpty) {
      _served = model;
    }
    final usage = answer['usage'];
    if (usage is Map) _usage = usage;
  }
}
