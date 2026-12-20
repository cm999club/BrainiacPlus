import 'package:brainiac_plus/core/services/cloud/anthropic_request.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _sys(String t) => {'role': 'system', 'content': t};
Map<String, Object?> _user(Object c) => {'role': 'user', 'content': c};
Map<String, Object?> _asst(String t) => {'role': 'assistant', 'content': t};
Map<String, Object?> _text(String t) => {'type': 'text', 'text': t};

AnthropicRequest _tr(
  List<Map<String, Object?>> messages, {
  Map<String, Object?> extra = const {},
  bool refusalFallback = false,
}) => toAnthropicRequest({
  'model': 'claude-opus-5-5',
  'messages': messages,
  ...extra,
}, refusalFallback: refusalFallback);

List<Object?> _messages(AnthropicRequest r) => r.body['messages']! as List;

void main() {
  group('system', () {
    test('quelli in testa diventano il campo system', () {
      final r = _tr([_sys('A'), _sys('B'), _user('u')]);
      expect(r.body['system'], 'A\n\nB');
      expect(_messages(r), [
        {
          'role': 'user',
          'content': [_text('u')],
        },
      ]);
    });

    test('dopo un user e prima di un assistant resta un system', () {
      final r = _tr([_sys('A'), _user('u'), _sys('S'), _asst('a')]);
      expect(_messages(r), [
        {
          'role': 'user',
          'content': [_text('u')],
        },
        {'role': 'system', 'content': 'S'},
        {
          'role': 'assistant',
          'content': [_text('a')],
        },
      ]);
    });

    test('dopo un user e in coda resta un system', () {
      final r = _tr([_sys('A'), _user('u'), _sys('S')]);
      expect(_messages(r).last, {'role': 'system', 'content': 'S'});
    });

    test('dopo un assistant entra nel turno user seguente', () {
      // L'API vuole un system a metà solo dopo un user: qui non si può.
      final r = _tr([_sys('A'), _user('u'), _asst('a'), _sys('S'), _user('v')]);
      expect(_messages(r), [
        {
          'role': 'user',
          'content': [_text('u')],
        },
        {
          'role': 'assistant',
          'content': [_text('a')],
        },
        {
          'role': 'user',
          'content': [_text('[Istruzione di sistema] S'), _text('v')],
        },
      ]);
    });

    test('dopo un assistant, senza user dopo, diventa un user in coda', () {
      final r = _tr([_sys('A'), _asst('a'), _sys('S')]);
      expect(_messages(r), [
        {
          'role': 'user',
          'content': [_text('(inizio)')],
        },
        {
          'role': 'assistant',
          'content': [_text('a')],
        },
        {
          'role': 'user',
          'content': [_text('[Istruzione di sistema] S')],
        },
      ]);
    });

    test('senza system in testa il campo non c\'è', () {
      expect(_tr([_user('u')]).body.containsKey('system'), isFalse);
    });
  });

  group('turni', () {
    test('due user di fila sono un turno con due blocchi', () {
      final r = _tr([_user('a'), _user('b')]);
      expect(_messages(r), [
        {
          'role': 'user',
          'content': [_text('a'), _text('b')],
        },
      ]);
    });

    test('un turno vuoto cade', () {
      final r = _tr([_user('a'), _asst(''), _user('b')]);
      expect(_messages(r), [
        {
          'role': 'user',
          'content': [_text('a'), _text('b')],
        },
      ]);
    });
  });

  group('immagini', () {
    test('un data URI diventa un blocco base64', () {
      final r = _tr([
        _user([
          _text('guarda'),
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/png;base64,AAAA'},
          },
        ]),
      ]);
      expect((_messages(r).single! as Map)['content'], [
        _text('guarda'),
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': 'image/png',
            'data': 'AAAA',
          },
        },
      ]);
    });

    test('un URL https resta un URL', () {
      final r = _tr([
        _user([
          {
            'type': 'image_url',
            'image_url': {'url': 'https://x.test/a.jpg'},
          },
        ]),
      ]);
      expect((_messages(r).single! as Map)['content'], [
        {
          'type': 'image',
          'source': {'type': 'url', 'url': 'https://x.test/a.jpg'},
        },
      ]);
    });

    test('un formato che Claude non legge diventa una nota', () {
      final r = _tr([
        _user([
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/tiff;base64,AAAA'},
          },
        ]),
      ]);
      expect((_messages(r).single! as Map)['content'], [
        _text('[immagine non supportata: image/tiff]'),
      ]);
    });
  });

  group('strumenti', () {
    test('function diventa input_schema, la scelta è sempre auto', () {
      final r = _tr(
        [_user('u')],
        extra: {
          'tools': [
            {
              'type': 'function',
              'function': {
                'name': 'read_file',
                'description': 'Legge un file',
                'parameters': {'type': 'object'},
              },
            },
          ],
          'tool_choice': 'required',
        },
      );
      expect(r.body['tools'], [
        {
          'name': 'read_file',
          'description': 'Legge un file',
          'input_schema': {'type': 'object'},
        },
      ]);
      expect(r.body['tool_choice'], {'type': 'auto'});
    });

    test('senza strumenti non c\'è tool_choice', () {
      final r = _tr([_user('u')], extra: {'tool_choice': 'auto'});
      expect(r.body.containsKey('tools'), isFalse);
      expect(r.body.containsKey('tool_choice'), isFalse);
    });
  });

  group('max_tokens', () {
    test('assente: 64 000', () {
      expect(_tr([_user('u')]).body['max_tokens'], 64000);
    });
    test('oltre il massimo: 128 000', () {
      expect(
        _tr([_user('u')], extra: {'max_tokens': 500000}).body['max_tokens'],
        128000,
      );
    });
    test('max_completion_tokens vale come max_tokens', () {
      expect(
        _tr(
          [_user('u')],
          extra: {'max_completion_tokens': 900},
        ).body['max_tokens'],
        900,
      );
    });
  });

  test('le chiavi OpenAI che Claude non prende cadono, stop si traduce', () {
    final r = _tr(
      [_user('u')],
      extra: {
        'stop': ['FINE'],
        'stream': false,
        'stream_options': {'include_usage': true},
        'temperature': 0.2,
        'top_p': 0.9,
        'top_k': 40,
        'presence_penalty': 1,
        'frequency_penalty': 1,
        'seed': 7,
        'reasoning_effort': 'low',
        'n': 1,
      },
    );
    expect(r.body['stop_sequences'], ['FINE']);
    for (final k in [
      'stop',
      'stream_options',
      'temperature',
      'top_p',
      'top_k',
      'presence_penalty',
      'frequency_penalty',
      'seed',
      'reasoning_effort',
      'n',
    ]) {
      expect(r.body.containsKey(k), isFalse, reason: k);
    }
    expect(r.body['stream'], isTrue, reason: 'si chiede sempre in streaming');
    expect(r.body['model'], 'claude-opus-5-5');
  });

  test('cache automatica sempre; le chiavi native passano identiche', () {
    final r = _tr(
      [_user('u')],
      extra: {
        'thinking': {'type': 'adaptive', 'display': 'summarized'},
        'output_config': {'effort': 'high'},
      },
    );
    expect(r.body['cache_control'], {'type': 'ephemeral'});
    expect(r.body['thinking'], {'type': 'adaptive', 'display': 'summarized'});
    expect(r.body['output_config'], {'effort': 'high'});
  });

  test('il riassunto del ragionamento si chiede sempre', () {
    expect(_tr([_user('u')]).body['thinking'], {
      'type': 'adaptive',
      'display': 'summarized',
    });
  });

  test('il ripiego sui rifiuti: corpo e intestazione insieme', () {
    final on = _tr([_user('u')], refusalFallback: true);
    expect(on.body['fallbacks'], 'default');
    expect(on.betas, ['server-side-fallback-2026-07-01']);
    final off = _tr([_user('u')]);
    expect(off.body.containsKey('fallbacks'), isFalse);
    expect(off.betas, isEmpty);
  });
}
