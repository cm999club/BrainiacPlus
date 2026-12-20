import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/anthropic_stream.dart';
import 'package:flutter_test/flutter_test.dart';

const _dir = 'test/fixtures/cloud/anthropic';

/// The chunks a fixture produces, and the translator after the last event.
Future<(List<Map<String, Object?>>, AnthropicStreamTranslator)> _run(
  String fixture,
) async {
  final text = File('$_dir/$fixture.sse').readAsStringSync();
  // Cut in odd places, as TCP would: events must be put together again.
  final pieces = <String>[
    for (var i = 0; i < text.length; i += 37)
      text.substring(i, i + 37 > text.length ? text.length : i + 37),
  ];
  final t = AnthropicStreamTranslator(requestedModel: 'claude-opus-5-5');
  final chunks = <Map<String, Object?>>[];
  await for (final event in anthropicEvents(Stream.fromIterable(pieces))) {
    chunks.addAll(t.onEvent(event));
  }
  return (chunks, t);
}

Map<String, Object?>? _delta(Map<String, Object?> chunk) {
  final choices = chunk['choices'];
  if (choices is! List || choices.isEmpty) return null;
  return (choices.first as Map)['delta'] as Map<String, Object?>?;
}

void main() {
  test('testo: i delta in ordine, e la fine', () async {
    final (chunks, t) = await _run('text');
    expect(
      [for (final c in chunks) _delta(c)?['content']].whereType<String>(),
      ['Ciao', ', mondo'],
    );
    expect(t.finishReason, 'stop');
    expect(
      ((chunks.last['choices']! as List).first as Map)['finish_reason'],
      'stop',
    );
    expect(t.failure, isNull);
  });

  test('l\'uso finale: prompt con la cache, output, token in cache', () async {
    final (_, t) = await _run('text');
    expect(t.finalUsageChunk()['usage'], {
      'prompt_tokens': 1150,
      'completion_tokens': 42,
      'total_tokens': 1192,
      'prompt_tokens_details': {'cached_tokens': 1000},
    });
    expect(t.usage.inputTokens, 120);
    expect(t.usage.cacheWriteTokens, 30);
    expect(t.usage.cacheReadTokens, 1000);
    expect(t.usage.outputTokens, 42);
    expect(t.billed.single.$1, 'claude-opus-5-5');
    expect(t.finalUsageChunk()['choices'], isEmpty);
  });

  test('strumenti: un indice per chiamata, gli argomenti a pezzi', () async {
    final (chunks, t) = await _run('tool_use');
    final calls = [
      for (final c in chunks)
        if (_delta(c)?['tool_calls'] case final List l) ...l.cast<Map>(),
    ];
    expect(calls.first, {
      'index': 0,
      'id': 'toolu_A',
      'type': 'function',
      'function': {'name': 'read_file', 'arguments': ''},
    });
    expect(calls[1], {
      'index': 0,
      'function': {'arguments': '{"path": "lib/'},
    });
    expect(calls[2], {
      'index': 0,
      'function': {'arguments': 'main.dart"}'},
    });
    expect(calls[3]['index'], 1);
    expect(calls[3]['id'], 'toolu_B');
    expect(t.finishReason, 'tool_calls');
  });

  test('ragionamento: reasoning_content, la firma no', () async {
    final (chunks, t) = await _run('thinking');
    final deltas = [for (final c in chunks) _delta(c)].whereType<Map>();
    expect(deltas.map((d) => d['reasoning_content']).whereType<String>(), [
      'Penso alla risposta.',
    ]);
    expect(deltas.map((d) => d['content']).whereType<String>(), ['Eccola.']);
    expect(chunks.toString(), isNot(contains('EqQBCgIYAhIM')));
    expect(t.finishReason, 'stop');
  });

  test('ripiego: due iterazioni, ognuna col suo modello', () async {
    final (chunks, t) = await _run('fallback');
    expect(t.servedModel, 'claude-opus-4-8');
    expect(t.billed.map((b) => b.$1), ['claude-opus-5-5', 'claude-opus-4-8']);
    expect(t.billed.last.$2.outputTokens, 10);
    expect(t.billed.first.$2.inputTokens, 300);
    expect(chunks.toString(), isNot(contains('fallback')));
  });

  test('rifiuto: la categoria arriva come fallimento', () async {
    final (_, t) = await _run('refusal');
    final f = t.failure;
    expect(f, isA<AnthropicRefusal>());
    expect((f! as AnthropicRefusal).category, 'cyber');
  });

  test('errore a metà: tipo, messaggio e caratteri già arrivati', () async {
    final (_, t) = await _run('error_midstream');
    expect(t.failure, isA<AnthropicStreamError>());
    final f = t.failure! as AnthropicStreamError;
    expect(f.type, 'overloaded_error');
    expect(f.message, 'Overloaded');
    expect(t.streamedChars, 'Inizio della risposta'.length);
    expect(t.usage.inputTokens, 90);
  });

  test('l\'accumulo non in streaming: argomenti interi e la fine', () async {
    final (chunks, t) = await _run('tool_use');
    final acc = OpenAiChunkAccumulator();
    chunks.forEach(acc.add);
    acc.add(t.finalUsageChunk());
    final done = acc.completion(model: 'claude-opus-5-5');
    final choice = (done['choices']! as List).single as Map;
    expect(choice['finish_reason'], 'tool_calls');
    final message = choice['message'] as Map;
    expect(message['content'], 'Leggo due file.');
    expect(message['tool_calls'], [
      {
        'id': 'toolu_A',
        'type': 'function',
        'function': {
          'name': 'read_file',
          'arguments': '{"path": "lib/main.dart"}',
        },
      },
      {
        'id': 'toolu_B',
        'type': 'function',
        'function': {'name': 'read_file', 'arguments': '{"path": "README.md"}'},
      },
    ]);
    expect((done['usage']! as Map)['completion_tokens'], 60);
    expect(done['model'], 'claude-opus-5-5');
  });
}
