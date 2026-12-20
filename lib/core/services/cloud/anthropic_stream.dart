/// Anthropic's Messages stream, as the OpenAI chunks the transport already
/// reads (spec 2026-11-20-cloud-engine-keys, §6.6). Pure Dart.
///
/// | Anthropic event | OpenAI chunk |
/// |---|---|
/// | `message_start` | none; remembers the model and the first usage |
/// | `content_block_start` `tool_use` | `delta.tool_calls[{index, id, function: {name, arguments: ""}}]` |
/// | `text_delta` | `delta.content` |
/// | `thinking_delta` | `delta.reasoning_content` |
/// | `input_json_delta` | `delta.tool_calls[{index, function: {arguments}}]` |
/// | `signature_delta`, `fallback` blocks, `ping`, unknown | none (a `fallback` block names the model that answers) |
/// | `message_delta` | `finish_reason`, and the output tokens |
/// | `error` | none: [AnthropicStreamTranslator.failure] |
///
/// The final usage chunk ([AnthropicStreamTranslator.finalUsageChunk]) is
/// the caller's to emit, after the last event.
library;

import 'dart:convert';

import 'cloud_prices.dart';

/// Why a stream did not end with an answer.
sealed class AnthropicStreamFailure {
  const AnthropicStreamFailure();
}

/// `stop_reason: "refusal"`: the safety classifiers declined, and so did
/// every model of the fallback chain.
final class AnthropicRefusal extends AnthropicStreamFailure {
  const AnthropicRefusal(this.category);

  /// `stop_details.category`: `cyber`, `bio`, … or null.
  final String? category;
}

/// An `error` event in the middle of the stream (`overloaded_error`, …).
final class AnthropicStreamError extends AnthropicStreamFailure {
  const AnthropicStreamError(this.type, this.message);

  final String type;
  final String message;
}

Map<String, Object?>? _decode(String block) {
  final data = [
    for (final line in block.split('\n'))
      if (line.startsWith('data:')) line.substring(5).trimLeft(),
  ].join('\n');
  if (data.isEmpty) return null;
  try {
    final json = jsonDecode(data);
    return json is Map<String, Object?> ? json : null;
  } catch (_) {
    return null;
  }
}

/// The events of an SSE text that arrives in arbitrary pieces: one JSON map
/// per `data:` block. A block that is not JSON is skipped.
Stream<Map<String, Object?>> anthropicEvents(Stream<String> text) async* {
  var buffer = '';
  await for (final piece in text) {
    buffer = (buffer + piece).replaceAll('\r\n', '\n');
    var sep = buffer.indexOf('\n\n');
    while (sep >= 0) {
      final event = _decode(buffer.substring(0, sep));
      buffer = buffer.substring(sep + 2);
      if (event != null) yield event;
      sep = buffer.indexOf('\n\n');
    }
  }
  final last = _decode(buffer.trim());
  if (last != null) yield last;
}

Map<String, Object?> _chunk(Map<String, Object?> delta) => {
  'choices': [
    {'index': 0, 'delta': delta},
  ],
};

String _finishFor(String stopReason) => switch (stopReason) {
  'max_tokens' => 'length',
  'tool_use' => 'tool_calls',
  _ => 'stop',
};

/// One stream's translation, event by event.
class AnthropicStreamTranslator {
  AnthropicStreamTranslator({required this.requestedModel})
    : _served = requestedModel;

  final String requestedModel;

  String _served;
  int _input = 0;
  int _cacheWrite = 0;
  int _cacheRead = 0;
  int _output = 0;
  List<Map<String, Object?>>? _iterations;
  final Map<Object?, int> _toolIndex = {};
  int _nextTool = 0;
  String? _finish;
  AnthropicStreamFailure? _failure;
  int _chars = 0;

  /// The model that answered: `message_start`'s, or a fallback block's.
  String get servedModel => _served;

  String? get finishReason => _finish;

  AnthropicStreamFailure? get failure => _failure;

  /// Characters of text, reasoning and tool arguments received so far: an
  /// estimate of the output when the stream breaks before its usage.
  int get streamedChars => _chars;

  /// The usage of the attempt that produced the message.
  CloudUsage get usage => CloudUsage(
    inputTokens: _input,
    cacheWriteTokens: _cacheWrite,
    cacheReadTokens: _cacheRead,
    outputTokens: _output,
  );

  /// What to bill, by model: every iteration of a refusal fallback on its
  /// own model, or the one usage on the served model.
  List<(String, CloudUsage)> get billed {
    final iterations = _iterations;
    if (iterations == null || iterations.isEmpty) return [(_served, usage)];
    int n(Map<String, Object?> m, String k) => m[k] is int ? m[k]! as int : 0;
    return [
      for (final it in iterations)
        (
          it['model'] is String
              ? it['model']! as String
              : (it['type'] == 'fallback_message' ? _served : requestedModel),
          CloudUsage(
            inputTokens: n(it, 'input_tokens'),
            cacheWriteTokens: n(it, 'cache_creation_input_tokens'),
            cacheReadTokens: n(it, 'cache_read_input_tokens'),
            outputTokens: n(it, 'output_tokens'),
          ),
        ),
    ];
  }

  void _readUsage(Object? raw) {
    if (raw is! Map) return;
    int? n(String k) => raw[k] is int ? raw[k] as int : null;
    _input = n('input_tokens') ?? _input;
    _cacheWrite = n('cache_creation_input_tokens') ?? _cacheWrite;
    _cacheRead = n('cache_read_input_tokens') ?? _cacheRead;
    _output = n('output_tokens') ?? _output;
    final iterations = raw['iterations'];
    if (iterations is List) {
      _iterations = [
        for (final it in iterations)
          if (it is Map) it.cast<String, Object?>(),
      ];
    }
  }

  /// The OpenAI chunks [event] becomes; often none.
  List<Map<String, Object?>> onEvent(Map<String, Object?> event) {
    switch (event['type']) {
      case 'message_start':
        final message = event['message'];
        if (message is Map) {
          if (message['model'] is String) _served = message['model'] as String;
          _readUsage(message['usage']);
        }
        return const [];
      case 'content_block_start':
        final block = event['content_block'];
        if (block is! Map) return const [];
        if (block['type'] == 'tool_use') {
          final k = _nextTool++;
          _toolIndex[event['index']] = k;
          return [
            _chunk({
              'tool_calls': [
                {
                  'index': k,
                  'id': block['id'],
                  'type': 'function',
                  'function': {'name': block['name'], 'arguments': ''},
                },
              ],
            }),
          ];
        }
        if (block['type'] == 'fallback') {
          final to = block['to'];
          if (to is Map && to['model'] is String) {
            _served = to['model'] as String;
          }
        }
        return const [];
      case 'content_block_delta':
        final delta = event['delta'];
        if (delta is! Map) return const [];
        switch (delta['type']) {
          case 'text_delta':
            final text = delta['text'];
            if (text is String && text.isNotEmpty) {
              _chars += text.length;
              return [
                _chunk({'content': text}),
              ];
            }
          case 'thinking_delta':
            final text = delta['thinking'];
            if (text is String && text.isNotEmpty) {
              _chars += text.length;
              return [
                _chunk({'reasoning_content': text}),
              ];
            }
          case 'input_json_delta':
            final k = _toolIndex[event['index']];
            final part = delta['partial_json'];
            if (k != null && part is String && part.isNotEmpty) {
              _chars += part.length;
              return [
                _chunk({
                  'tool_calls': [
                    {
                      'index': k,
                      'function': {'arguments': part},
                    },
                  ],
                }),
              ];
            }
        }
        return const [];
      case 'message_delta':
        _readUsage(event['usage']);
        final delta = event['delta'];
        if (delta is! Map) return const [];
        final reason = delta['stop_reason'];
        if (reason == 'refusal') {
          final details = delta['stop_details'];
          _failure = AnthropicRefusal(
            details is Map && details['category'] is String
                ? details['category'] as String
                : null,
          );
          return const [];
        }
        if (reason is! String) return const [];
        _finish = _finishFor(reason);
        return [
          {
            'choices': [
              {
                'index': 0,
                'delta': <String, Object?>{},
                'finish_reason': _finish,
              },
            ],
          },
        ];
      case 'error':
        final error = event['error'];
        _failure = AnthropicStreamError(
          error is Map && error['type'] is String
              ? error['type'] as String
              : 'error',
          error is Map && error['message'] is String
              ? error['message'] as String
              : '',
        );
        return const [];
      default:
        return const [];
    }
  }

  /// The OpenAI usage chunk of the whole call, to emit after the last event.
  Map<String, Object?> finalUsageChunk() {
    final prompt = _input + _cacheWrite + _cacheRead;
    return {
      // The model that answered: after a refusal fallback, not the asked one.
      'model': _served,
      'choices': const <Object?>[],
      'usage': {
        'prompt_tokens': prompt,
        'completion_tokens': _output,
        'total_tokens': prompt + _output,
        'prompt_tokens_details': {'cached_tokens': _cacheRead},
      },
    };
  }
}

class _ToolSlot {
  String id = '';
  String name = '';
  final StringBuffer args = StringBuffer();
}

/// The chunks of a stream put together as one `chat.completion`: what a
/// request that did not ask for streaming gets back.
class OpenAiChunkAccumulator {
  final StringBuffer _content = StringBuffer();
  final StringBuffer _reasoning = StringBuffer();
  final Map<int, _ToolSlot> _tools = {};
  String? _finish;
  Map<String, Object?>? _usage;

  void add(Map<String, Object?> chunk) {
    final usage = chunk['usage'];
    if (usage is Map) _usage = usage.cast<String, Object?>();
    final choices = chunk['choices'];
    if (choices is! List || choices.isEmpty) return;
    final choice = choices.first;
    if (choice is! Map) return;
    if (choice['finish_reason'] is String) {
      _finish = choice['finish_reason'] as String;
    }
    final delta = choice['delta'];
    if (delta is! Map) return;
    if (delta['content'] is String) _content.write(delta['content']);
    if (delta['reasoning_content'] is String) {
      _reasoning.write(delta['reasoning_content']);
    }
    final calls = delta['tool_calls'];
    if (calls is! List) return;
    for (final call in calls) {
      if (call is! Map || call['index'] is! int) continue;
      final slot = _tools.putIfAbsent(call['index'] as int, _ToolSlot.new);
      final id = call['id'];
      if (id is String && id.isNotEmpty) slot.id = id;
      final function = call['function'];
      if (function is! Map) continue;
      final name = function['name'];
      if (name is String && name.isNotEmpty) slot.name = name;
      final args = function['arguments'];
      if (args is String) slot.args.write(args);
    }
  }

  Map<String, Object?> completion({required String model}) {
    final indices = _tools.keys.toList()..sort();
    return {
      'id': 'chatcmpl-cloud',
      'object': 'chat.completion',
      'model': model,
      'choices': [
        {
          'index': 0,
          'message': {
            'role': 'assistant',
            'content': _content.toString(),
            if (_reasoning.isNotEmpty)
              'reasoning_content': _reasoning.toString(),
            if (indices.isNotEmpty)
              'tool_calls': [
                for (final i in indices)
                  {
                    'id': _tools[i]!.id,
                    'type': 'function',
                    'function': {
                      'name': _tools[i]!.name,
                      'arguments': _tools[i]!.args.toString(),
                    },
                  },
              ],
          },
          'finish_reason': _finish ?? 'stop',
        },
      ],
      'usage': ?_usage,
    };
  }
}
