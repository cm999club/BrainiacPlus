import 'dart:convert';
import 'dart:math';

import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// The oracle: the table of the spec («Mappatura per backend»), written out
// by hand and independent of the code under test.
// ---------------------------------------------------------------------------

const _base = ModelParams(
  use: ModelUse.chatReply,
  thinking: ThinkingMode.on,
  answerTokens: TokenLimit.limited(1000),
  thinkingTokens: TokenLimit.limited(500),
);

/// A tuning on every engine, so whichever one a dialect reads has it.
Map<LocalAiBackend, EngineTuning> _all(EngineTuning t) => {
  for (final e in LocalAiBackend.values) e: t,
};

sealed class _Exp {
  const _Exp();
}

/// These keys are in the body with these values.
final class _Sent extends _Exp {
  const _Sent(this.body, {this.inert = false});
  final Map<String, Object> body;

  /// Sent, and listed under «Senza effetto».
  final bool inert;
}

/// Not in the body, listed under «Non inviato» with the table's note.
final class _Dropped extends _Exp {
  const _Dropped();
}

/// Neither in the body nor in any list: the app does it.
final class _App extends _Exp {
  const _App();
}

class _Case {
  const _Case(
    this.field,
    this.params, {
    required this.q,
    required this.o,
    required this.d,
    required this.p,
    required this.a,
  });

  _Case.all(this.field, this.params, _Exp all)
    : q = all,
      o = all,
      d = all,
      p = all,
      a = all;

  final String field;
  final ModelParams params;
  final _Exp q, o, d, p, a;

  _Exp of(Dialect dialect) => switch (dialect) {
    Dialect.llamacpp => q,
    Dialect.ollama => o,
    Dialect.ds4 => d,
    Dialect.openai => p,
    Dialect.anthropic => a,
  };
}

/// A sampler only llama.cpp takes: dropped everywhere else.
_Case _qwenOnly(String field, EngineTuning t, Map<String, Object> sent) =>
    _Case(
      field,
      _base.copyWith(engines: _all(t)),
      q: _Sent(sent),
      o: const _Dropped(),
      d: const _Dropped(),
      p: const _Dropped(),
      a: const _Dropped(),
    );

final _cases = <_Case>[
  _Case.all(
    'answerTokens',
    _base.copyWith(thinking: ThinkingMode.off),
    const _Sent({'max_tokens': 1000}),
  ),
  _Case(
    'temperature',
    _base.copyWith(temperature: 0.3),
    q: const _Sent({'temperature': 0.3}),
    o: const _Sent({'temperature': 0.3}),
    d: const _Sent({'temperature': 0.3}, inert: true),
    p: const _Sent({'temperature': 0.3}),
    a: const _Dropped(),
  ),
  _Case(
    'topP',
    _base.copyWith(topP: 0.9),
    q: const _Sent({'top_p': 0.9}),
    o: const _Sent({'top_p': 0.9}),
    d: const _Sent({'top_p': 0.9}, inert: true),
    p: const _Sent({'top_p': 0.9}),
    a: const _Dropped(),
  ),
  _Case(
    'presencePenalty',
    _base.copyWith(presencePenalty: 0.4),
    q: const _Sent({'presence_penalty': 0.4}),
    o: const _Sent({'presence_penalty': 0.4}),
    d: const _Dropped(),
    p: const _Sent({'presence_penalty': 0.4}),
    a: const _Dropped(),
  ),
  _Case(
    'frequencyPenalty',
    _base.copyWith(frequencyPenalty: -0.5),
    q: const _Sent({'frequency_penalty': -0.5}),
    o: const _Sent({'frequency_penalty': -0.5}),
    d: const _Dropped(),
    p: const _Sent({'frequency_penalty': -0.5}),
    a: const _Dropped(),
  ),
  _Case(
    'seed',
    _base.copyWith(seed: 42),
    q: const _Sent({'seed': 42}),
    o: const _Sent({'seed': 42}),
    d: const _Sent({'seed': 42}),
    p: const _Sent({'seed': 42}),
    a: const _Dropped(),
  ),
  _Case.all(
    'stop',
    _base.copyWith(stop: const ['a', 'b']),
    const _Sent({
      'stop': ['a', 'b'],
    }),
  ),
  _Case(
    'thinking',
    _base.copyWith(thinking: ThinkingMode.off),
    q: const _Sent({
      'chat_template_kwargs': {'enable_thinking': false},
      'reasoning_effort': 'none',
    }),
    o: const _Sent({'reasoning_effort': 'none'}),
    d: const _Sent({'reasoning_effort': 'none', 'think': false}),
    p: const _Sent({'reasoning_effort': 'none'}),
    a: const _Sent({
      'output_config': {'effort': 'low'},
    }),
  ),
  _Case(
    'effort',
    _base.copyWith(effort: ReasoningEffort.high),
    q: const _Sent({'reasoning_effort': 'high'}),
    o: const _Sent({'reasoning_effort': 'high'}),
    d: const _Dropped(),
    p: const _Sent({'reasoning_effort': 'high'}),
    a: const _Sent({
      'output_config': {'effort': 'high'},
    }),
  ),
  _Case(
    'thinkingTokens',
    _base,
    q: const _Sent({'reasoning_budget_tokens': 500}),
    o: const _Dropped(),
    d: const _Dropped(),
    p: const _Dropped(),
    a: const _Dropped(),
  ),
  _qwenOnly(
    'reasoningBudgetMessage',
    const EngineTuning(reasoningBudgetMessage: 'Basta così.'),
    {'reasoning_budget_message': 'Basta così.'},
  ),
  _Case(
    'topK',
    _base.copyWith(engines: _all(const EngineTuning(topK: 40))),
    q: const _Sent({'top_k': 40}),
    o: const _Dropped(),
    d: const _Sent({'top_k': 40}, inert: true),
    p: const _Dropped(),
    a: const _Dropped(),
  ),
  _Case(
    'minP',
    _base.copyWith(engines: _all(const EngineTuning(minP: 0.05))),
    q: const _Sent({'min_p': 0.05}),
    o: const _Dropped(),
    d: const _Sent({'min_p': 0.05}, inert: true),
    p: const _Dropped(),
    a: const _Dropped(),
  ),
  _qwenOnly('typicalP', const EngineTuning(typicalP: 0.9), {'typical_p': 0.9}),
  _qwenOnly('repeatPenalty', const EngineTuning(repeatPenalty: 1.1), {
    'repeat_penalty': 1.1,
  }),
  _qwenOnly('repeatLastN', const EngineTuning(repeatLastN: 64), {
    'repeat_last_n': 64,
  }),
  _qwenOnly('dryMultiplier', const EngineTuning(dryMultiplier: 0.8), {
    'dry_multiplier': 0.8,
  }),
  _qwenOnly('dryBase', const EngineTuning(dryBase: 1.75), {'dry_base': 1.75}),
  _qwenOnly('dryAllowedLength', const EngineTuning(dryAllowedLength: 2), {
    'dry_allowed_length': 2,
  }),
  _qwenOnly('dryPenaltyLastN', const EngineTuning(dryPenaltyLastN: 256), {
    'dry_penalty_last_n': 256,
  }),
  _qwenOnly('xtcProbability', const EngineTuning(xtcProbability: 0.5), {
    'xtc_probability': 0.5,
  }),
  _qwenOnly('xtcThreshold', const EngineTuning(xtcThreshold: 0.1), {
    'xtc_threshold': 0.1,
  }),
  _qwenOnly('topNSigma', const EngineTuning(topNSigma: 1.5), {
    'top_n_sigma': 1.5,
  }),
  _qwenOnly('dynatempRange', const EngineTuning(dynatempRange: 0.5), {
    'dynatemp_range': 0.5,
  }),
  _qwenOnly('dynatempExponent', const EngineTuning(dynatempExponent: 1.5), {
    'dynatemp_exponent': 1.5,
  }),
  _qwenOnly('mirostat', const EngineTuning(mirostat: 2), {'mirostat': 2}),
  _qwenOnly('mirostatTau', const EngineTuning(mirostatTau: 5), {
    'mirostat_tau': 5.0,
  }),
  _qwenOnly('mirostatEta', const EngineTuning(mirostatEta: 0.1), {
    'mirostat_eta': 0.1,
  }),
  _qwenOnly(
    'samplers',
    const EngineTuning(samplers: 'top_k;top_p;temperature'),
    // An array of names: a string is read letter by letter by llama-server.
    {
      'samplers': ['top_k', 'top_p', 'temperature'],
    },
  ),
  _Case(
    'timeLimit',
    _base.copyWith(timeLimit: const Duration(minutes: 30)),
    q: const _Sent({'t_max_predict_ms': 1800000}),
    o: const _App(),
    d: const _App(),
    p: const _App(),
    a: const _App(),
  ),
  _Case(
    'keepAlive',
    _base.copyWith(engines: _all(const EngineTuning(keepAlive: '30m'))),
    q: const _Dropped(),
    o: const _Sent({'keep_alive': '30m'}),
    d: const _Dropped(),
    p: const _Dropped(),
    a: const _Dropped(),
  ),
  _Case.all(
    'stopOnRepetition',
    _base.copyWith(stopOnRepetition: true),
    const _App(),
  ),
  _Case.all(
    'contextChars',
    _base.copyWith(engines: _all(const EngineTuning(contextChars: 50000))),
    const _App(),
  ),
  _Case(
    'extraJson',
    _base.copyWith(
      engines: _all(
        const EngineTuning(
          extraJson: {
            'my_flag': 1,
            'nested': {'a': 1},
          },
        ),
      ),
    ),
    q: const _Sent({
      'my_flag': 1,
      'nested': {'a': 1},
    }),
    o: const _Sent({
      'my_flag': 1,
      'nested': {'a': 1},
    }),
    d: const _Sent({
      'my_flag': 1,
      'nested': {'a': 1},
    }),
    p: const _Sent({
      'my_flag': 1,
      'nested': {'a': 1},
    }),
    a: const _Dropped(),
  ),
];

void _verify(_Case c, Dialect dialect) {
  final exp = c.of(dialect);
  final m = mapRequest(c.params, dialect);
  final row = capRowFor(c.field)!;
  final dropped = [for (final n in m.dropped) n.field];
  final inert = [for (final n in m.inert) n.field];
  final why = '${c.field} on $dialect';
  switch (exp) {
    case _Sent():
      for (final e in exp.body.entries) {
        expect(m.body[e.key], e.value, reason: '$why: ${e.key}');
      }
      if (c.field != 'extraJson') {
        expect(row.keysFor(dialect), containsAll(exp.body.keys), reason: why);
      }
      expect(dropped, isNot(contains(c.field)), reason: why);
      expect(inert.contains(c.field), exp.inert, reason: why);
    case _Dropped():
      for (final k in row.keysFor(dialect)) {
        expect(m.body.containsKey(k), isFalse, reason: '$why: $k');
      }
      expect(dropped, contains(c.field), reason: why);
      expect(inert, isNot(contains(c.field)), reason: why);
      final note = m.dropped.firstWhere((n) => n.field == c.field);
      expect(note.note, (row.cells[dialect]! as Drop).note, reason: why);
      expect(note.label, row.label, reason: why);
    case _App():
      for (final k in row.keys) {
        expect(m.body.containsKey(k), isFalse, reason: '$why: $k');
      }
      expect(dropped, isNot(contains(c.field)), reason: why);
      expect(inert, isNot(contains(c.field)), reason: why);
  }
}

// ---------------------------------------------------------------------------
// Generated parameters for the invariants.
// ---------------------------------------------------------------------------

const _extraKeys = ['x_flag', 'x_obj', 'x_text'];

ModelParams _random(Random r) {
  T? maybe<T>(T Function() make) => r.nextInt(3) == 0 ? null : make();
  // Values that go beyond every interval, on both sides, and NaN now and
  // then: what the screen never produces but the mapper must survive.
  double wild(double lo, double hi) => r.nextInt(40) == 0
      ? double.nan
      : lo - (hi - lo) * 0.5 + r.nextDouble() * (hi - lo) * 2;
  int wildInt(int lo, int hi) =>
      lo -
      (hi - lo) ~/ 2 +
      r.nextInt(((hi - lo) * 2).clamp(1, 1 << 30).toInt());
  TokenLimit limit() => r.nextInt(4) == 0
      ? TokenLimit.unlimited
      : TokenLimit.limited(r.nextInt(500000) - 1000);

  EngineTuning tuning() => EngineTuning(
    topK: maybe(() => wildInt(0, 200)),
    minP: maybe(() => wild(0, 1)),
    typicalP: maybe(() => wild(0.05, 1)),
    repeatPenalty: maybe(() => wild(1, 2)),
    repeatLastN: maybe(() => wildInt(0, 4096)),
    dryMultiplier: maybe(() => wild(0, 2)),
    dryBase: maybe(() => wild(1, 4)),
    dryAllowedLength: maybe(() => wildInt(1, 20)),
    dryPenaltyLastN: maybe(() => wildInt(0, 4096)),
    xtcProbability: maybe(() => wild(0, 1)),
    xtcThreshold: maybe(() => wild(0, 0.5)),
    topNSigma: maybe(() => wild(0, 5)),
    dynatempRange: maybe(() => wild(0, 2)),
    dynatempExponent: maybe(() => wild(0.1, 4)),
    mirostat: maybe(() => wildInt(0, 2)),
    mirostatTau: maybe(() => wild(0, 10)),
    mirostatEta: maybe(() => wild(0, 1)),
    samplers: maybe(() => List.generate(r.nextInt(16), (i) => 's$i').join(';')),
    reasoningBudgetMessage: maybe(() => 'fine'),
    keepAlive: maybe(
      () => ['0', '5m', '30m', '1h', '-1', 'forever'][r.nextInt(6)],
    ),
    extraJson: {
      for (final k in _extraKeys)
        if (r.nextBool())
          k: switch (k) {
            'x_obj' => {'a': r.nextInt(9)},
            'x_text' => 'hello',
            _ => 1,
          },
    },
  );

  return ModelParams(
    use: ModelUse.values[r.nextInt(ModelUse.values.length)],
    thinking: ThinkingMode.values[r.nextInt(3)],
    effort: maybe(() => ReasoningEffort.values[r.nextInt(3)]),
    answerTokens: limit(),
    thinkingTokens: limit(),
    temperature: maybe(() => wild(0, 2)),
    topP: maybe(() => wild(0.05, 1)),
    presencePenalty: maybe(() => wild(-2, 2)),
    frequencyPenalty: maybe(() => wild(-2, 2)),
    seed: maybe(() => wildInt(1, 2147483647)),
    stop: List.generate(
      r.nextInt(7),
      (i) => r.nextInt(5) == 0 ? '' : 'stop-$i-' * (1 + r.nextInt(6)),
    ),
    timeLimit: maybe(() => Duration(seconds: r.nextInt(30000) - 100)),
    stopOnRepetition: r.nextBool(),
    backstopTokens: maybe(() => 1000 + r.nextInt(100000)),
    engines: {for (final e in LocalAiBackend.values) e: tuning()},
    customDialect: CustomDialect.values[r.nextInt(3)],
  );
}

/// The order keys leave in (I9): core and sampling, thinking, extensions;
/// anything else is the user's «JSON extra» and comes last.
const _order = [
  'max_tokens',
  'temperature',
  'top_p',
  'presence_penalty',
  'frequency_penalty',
  'seed',
  'stop',
  'chat_template_kwargs',
  'reasoning_effort',
  'think',
  'reasoning_budget_tokens',
  'reasoning_budget_message',
  'top_k',
  'min_p',
  'typical_p',
  'repeat_penalty',
  'repeat_last_n',
  'dry_multiplier',
  'dry_base',
  'dry_allowed_length',
  'dry_penalty_last_n',
  'xtc_probability',
  'xtc_threshold',
  'top_n_sigma',
  'dynatemp_range',
  'dynatemp_exponent',
  'mirostat',
  'mirostat_tau',
  'mirostat_eta',
  'samplers',
  't_max_predict_ms',
  'keep_alive',
  'timings_per_token',
  'return_progress',
];

const _coreKeys = {
  'max_tokens',
  'temperature',
  'top_p',
  'presence_penalty',
  'frequency_penalty',
  'seed',
  'stop',
};

/// Every numeric key and the interval the request keeps it in (I7).
final _ranges = <String, NumRange>{
  'temperature': ParamLimits.temperature,
  'top_p': ParamLimits.topP,
  'presence_penalty': ParamLimits.penalty,
  'frequency_penalty': ParamLimits.penalty,
  'seed': ParamLimits.seed,
  'top_k': ParamLimits.topK,
  'min_p': ParamLimits.minP,
  'typical_p': ParamLimits.typicalP,
  'repeat_penalty': ParamLimits.repeatPenalty,
  'repeat_last_n': ParamLimits.repeatLastN,
  'dry_multiplier': ParamLimits.dryMultiplier,
  'dry_base': ParamLimits.dryBase,
  'dry_allowed_length': ParamLimits.dryAllowedLength,
  'dry_penalty_last_n': ParamLimits.dryPenaltyLastN,
  'xtc_probability': ParamLimits.xtcProbability,
  'xtc_threshold': ParamLimits.xtcThreshold,
  'top_n_sigma': ParamLimits.topNSigma,
  'dynatemp_range': ParamLimits.dynatempRange,
  'dynatemp_exponent': ParamLimits.dynatempExponent,
  'mirostat': ParamLimits.mirostat,
  'mirostat_tau': ParamLimits.mirostatTau,
  'mirostat_eta': ParamLimits.mirostatEta,
};

void _noNulls(Object? v, String where) {
  expect(v, isNotNull, reason: where);
  if (v is Map) v.forEach((k, x) => _noNulls(x, '$where.$k'));
  if (v is List) {
    for (final (i, x) in v.indexed) {
      _noNulls(x, '$where[$i]');
    }
  }
}

void main() {
  group('every caps row × four dialects', () {
    test('the oracle covers every row but the internal ones', () {
      expect(
        {for (final c in _cases) c.field},
        {for (final r in kCapRows.where((r) => !r.internal)) r.field},
      );
    });

    for (final c in _cases) {
      for (final dialect in Dialect.values) {
        test('${c.field} on ${dialect.name}', () => _verify(c, dialect));
      }
    }

    test('a note is the table\'s, quoted: Ollama says where top_k lives', () {
      final m = mapRequest(
        _base.copyWith(engines: _all(const EngineTuning(topK: 40))),
        Dialect.ollama,
      );
      final topK = m.dropped.singleWhere((n) => n.field == 'topK');
      expect(topK.note, contains('Modelfile'));
      expect(topK.keys, ['top_k']);
      final ds4 = mapRequest(_base.copyWith(temperature: 0.7), Dialect.ds4);
      expect(ds4.inert.single.note, contains('ragion'));
      expect(ds4.inert.single.field, 'temperature');
      final strict = mapRequest(
        _base.copyWith(engines: _all(const EngineTuning(topK: 40))),
        Dialect.openai,
      );
      expect(
        strict.dropped.singleWhere((n) => n.field == 'topK').note,
        contains('JSON extra'),
      );
    });

    test('a list entry reads «label — why»', () {
      const note = ParamNote(
        field: 'topK',
        label: 'Top-k',
        keys: ['top_k'],
        note: 'Ollama «/v1» non lo riceve: si imposta nel Modelfile.',
      );
      expect(
        note.toString(),
        'Top-k — Ollama «/v1» non lo riceve: si imposta nel Modelfile.',
      );
    });

    test('a field left to the server is neither sent nor listed', () {
      for (final dialect in Dialect.values) {
        final m = mapRequest(
          _base.copyWith(
            thinking: ThinkingMode.off,
            answerTokens: TokenLimit.unlimited,
          ),
          dialect,
        );
        expect(m.dropped, isEmpty, reason: '$dialect');
        expect(m.inert, isEmpty, reason: '$dialect');
      }
    });
  });

  group('what thinking says to each engine', () {
    Map<String, Object> thinkingKeys(ModelParams p, Dialect d) {
      final m = mapRequest(p, d);
      return {
        for (final k in m.groups[ParamGroup.thinking] ?? const <String>{})
          k: m.body[k]!,
      };
    }

    test('off: reasoning_effort none on every dialect, plus the engine\'s '
        'own switch (I6)', () {
      final off = _base.copyWith(thinking: ThinkingMode.off);
      expect(thinkingKeys(off, Dialect.llamacpp), {
        'chat_template_kwargs': {'enable_thinking': false},
        'reasoning_effort': 'none',
      });
      expect(thinkingKeys(off, Dialect.ollama), {'reasoning_effort': 'none'});
      expect(thinkingKeys(off, Dialect.ds4), {
        'reasoning_effort': 'none',
        'think': false,
      });
      expect(thinkingKeys(off, Dialect.openai), {'reasoning_effort': 'none'});
    });

    test('on: Qwen is told, the others reason by themselves', () {
      final on = _base.copyWith(thinkingTokens: TokenLimit.unlimited);
      expect(thinkingKeys(on, Dialect.llamacpp), {
        'chat_template_kwargs': {'enable_thinking': true},
      });
      for (final d in [Dialect.ollama, Dialect.ds4, Dialect.openai]) {
        expect(thinkingKeys(on, d), isEmpty, reason: '$d');
      }
    });

    test('engineDefault asks nothing but the room to reason on Qwen', () {
      final p = _base.copyWith(thinking: ThinkingMode.engineDefault);
      expect(thinkingKeys(p, Dialect.llamacpp), {
        'reasoning_budget_tokens': 500,
      });
      for (final d in [Dialect.ollama, Dialect.ds4, Dialect.openai]) {
        expect(thinkingKeys(p, d), isEmpty, reason: '$d');
      }
    });

    test('reasoning_budget_tokens only with thinking not off and a limited '
        'space, on llama.cpp only', () {
      for (final mode in ThinkingMode.values) {
        for (final space in [
          const TokenLimit.limited(500),
          TokenLimit.unlimited,
        ]) {
          final p = _base.copyWith(thinking: mode, thinkingTokens: space);
          for (final d in Dialect.values) {
            final has = mapRequest(
              p,
              d,
            ).body.containsKey('reasoning_budget_tokens');
            expect(
              has,
              d == Dialect.llamacpp &&
                  mode != ThinkingMode.off &&
                  !space.isUnlimited,
              reason: '$mode $space $d',
            );
          }
        }
      }
    });

    test(
      'DS4 never gets an effort, only «none» to switch reasoning off (I3)',
      () {
        for (final mode in ThinkingMode.values) {
          for (final effort in [null, ...ReasoningEffort.values]) {
            final body = mapRequest(
              _base.copyWith(thinking: mode, effort: effort),
              Dialect.ds4,
            ).body;
            expect(
              body['reasoning_effort'],
              mode == ThinkingMode.off ? 'none' : isNull,
              reason: '$mode $effort',
            );
          }
        }
      },
    );

    test('an effort is low, medium or high; «off» wins over it', () {
      for (final d in [Dialect.llamacpp, Dialect.ollama, Dialect.openai]) {
        for (final effort in ReasoningEffort.values) {
          final on = mapRequest(_base.copyWith(effort: effort), d).body;
          expect(on['reasoning_effort'], effort.name, reason: '$d $effort');
          final off = mapRequest(
            _base.copyWith(effort: effort, thinking: ThinkingMode.off),
            d,
          ).body;
          expect(off['reasoning_effort'], 'none', reason: '$d $effort off');
        }
      }
    });

    test('the closing phrase is sent only with a budget to close at', () {
      const t = EngineTuning(reasoningBudgetMessage: 'Basta così.');
      expect(
        mapRequest(
          _base.copyWith(engines: _all(t)),
          Dialect.llamacpp,
        ).body['reasoning_budget_message'],
        'Basta così.',
      );
      expect(
        mapRequest(
          _base.copyWith(engines: _all(t), thinking: ThinkingMode.off),
          Dialect.llamacpp,
        ).body.containsKey('reasoning_budget_message'),
        isFalse,
      );
      expect(
        mapRequest(
          _base.copyWith(
            engines: _all(t),
            thinkingTokens: TokenLimit.unlimited,
          ),
          Dialect.llamacpp,
        ).body.containsKey('reasoning_budget_message'),
        isFalse,
      );
    });
  });

  group('lengths', () {
    test('«Nessun limite» is the key left out, never -1 or 0 (I2)', () {
      for (final d in Dialect.values) {
        final p = _base.copyWith(answerTokens: TokenLimit.unlimited);
        expect(mapRequest(p, d).body.containsKey('max_tokens'), isFalse);
        final q = _base.copyWith(
          thinking: ThinkingMode.off,
          answerTokens: TokenLimit.unlimited,
        );
        expect(mapRequest(q, d).body.containsKey('max_tokens'), isFalse);
      }
    });

    test('the total is the answer plus the room to reason', () {
      for (final d in Dialect.values) {
        expect(mapRequest(_base, d).body['max_tokens'], 1500);
        expect(
          mapRequest(
            _base.copyWith(thinking: ThinkingMode.off),
            d,
          ).body['max_tokens'],
          1000,
        );
      }
    });

    test(
      'a length at or below zero is one token, not the end of the world',
      () {
        for (final bad in [0, -1, -999]) {
          final p = _base.copyWith(
            thinking: ThinkingMode.off,
            answerTokens: TokenLimit.limited(bad),
          );
          expect(
            mapRequest(p, Dialect.ds4).body['max_tokens'],
            1,
            reason: '$bad',
          );
        }
      },
    );
  });

  group('the app\'s own part', () {
    test('the time limit is the app\'s timer on every dialect, and the '
        'server\'s too on llama.cpp only', () {
      final p = _base.copyWith(timeLimit: const Duration(minutes: 5));
      for (final d in Dialect.values) {
        expect(mapRequest(p, d).appTimeLimit, const Duration(minutes: 5));
        expect(
          mapRequest(p, d).body.containsKey('t_max_predict_ms'),
          d == Dialect.llamacpp,
          reason: '$d',
        );
      }
      expect(mapRequest(_base, Dialect.llamacpp).appTimeLimit, isNull);
      expect(
        mapRequest(
          _base,
          Dialect.llamacpp,
        ).body.containsKey('t_max_predict_ms'),
        isFalse,
      );
    });

    test('t_max_predict_ms follows a custom server that speaks llama.cpp', () {
      final p = _base.copyWith(
        timeLimit: const Duration(minutes: 5),
        customDialect: CustomDialect.llamacpp,
      );
      expect(
        mapRequestForEngine(p, LocalAiBackend.custom).body['t_max_predict_ms'],
        300000,
      );
      expect(
        mapRequestForEngine(
          p.copyWith(customDialect: CustomDialect.openai),
          LocalAiBackend.custom,
        ).body.containsKey('t_max_predict_ms'),
        isFalse,
      );
    });

    test('a time under a millisecond is a millisecond for the server', () {
      final p = _base.copyWith(timeLimit: Duration.zero);
      // Zero means «off» to llama-server: the key must not be sent as 0.
      expect(mapRequest(p, Dialect.llamacpp).body['t_max_predict_ms'], 1);
    });
  });

  group('the live counters of a streamed Qwen request', () {
    test('timings_per_token and return_progress only when streaming, only '
        'for llama.cpp', () {
      for (final d in Dialect.values) {
        final streamed = mapRequest(_base, d, streaming: true);
        final plain = mapRequest(_base, d);
        expect(
          streamed.body['timings_per_token'],
          d == Dialect.llamacpp ? true : isNull,
          reason: '$d',
        );
        expect(
          streamed.body['return_progress'],
          d == Dialect.llamacpp ? true : isNull,
          reason: '$d',
        );
        expect(plain.body.containsKey('timings_per_token'), isFalse);
        expect(plain.body.containsKey('return_progress'), isFalse);
      }
    });

    test('they are extensions: a server that refuses them can lose them', () {
      final m = mapRequest(_base, Dialect.llamacpp, streaming: true);
      expect(
        m.groups[ParamGroup.extensions],
        containsAll(['timings_per_token', 'return_progress']),
      );
      final without = m.without({ParamGroup.extensions});
      expect(without.body.containsKey('timings_per_token'), isFalse);
      expect(without.body.containsKey('return_progress'), isFalse);
      expect(without.body['max_tokens'], 1500);
    });

    test('they are not a parameter anyone set: nothing to list', () {
      final m = mapRequest(
        ModelParams.serverDefaults,
        Dialect.ollama,
        streaming: true,
      );
      expect(m.dropped, isEmpty);
      expect(m.inert, isEmpty);
      final qwen = mapRequest(
        ModelParams.serverDefaults,
        Dialect.llamacpp,
        streaming: true,
      );
      expect(qwen.dropped, isEmpty);
      expect(qwen.inert, isEmpty);
    });
  });

  group('JSON extra', () {
    test('cannot set the keys the app decides (I5)', () {
      final p = _base.copyWith(
        engines: _all(
          const EngineTuning(
            extraJson: {
              'model': 'x',
              'messages': [],
              'stream': true,
              'stream_options': {},
              'tools': [],
              'tool_choice': 'none',
              'max_tokens': 5,
              'top_k': 7,
            },
          ),
        ),
      );
      for (final d in Dialect.values) {
        final body = mapRequest(p, d).body;
        for (final reserved in kReservedExtraKeys) {
          expect(
            body[reserved],
            reserved == 'max_tokens' ? 1500 : isNull,
            reason: '$d $reserved',
          );
        }
        // The cloud takes no «JSON extra» (spec 2026-11-20, §6.8).
        expect(
          body['top_k'],
          d == Dialect.anthropic ? isNull : 7,
          reason: '$d',
        );
      }
      expect(kReservedExtraKeys, {
        'model',
        'messages',
        'stream',
        'stream_options',
        'tools',
        'tool_choice',
        'max_tokens',
      });
    });

    test('comes last, and wins over the same key', () {
      final p = _base.copyWith(
        temperature: 0.7,
        engines: _all(
          const EngineTuning(extraJson: {'temperature': 0.1, 'x_after': 1}),
        ),
      );
      final m = mapRequest(p, Dialect.openai);
      expect(m.body['temperature'], 0.1);
      expect(m.body.keys.last, 'x_after');
      expect(m.groups[ParamGroup.extra], {'temperature', 'x_after'});
      expect(
        m.groups[ParamGroup.thinking] ?? {},
        isNot(contains('temperature')),
      );
    });

    test(
      'a server that refuses it gets the value it would have had without',
      () {
        final p = _base.copyWith(
          temperature: 0.7,
          engines: _all(const EngineTuning(extraJson: {'temperature': 0.1})),
        );
        final m = mapRequest(p, Dialect.openai);
        expect(m.without({ParamGroup.extra}).body['temperature'], 0.7);
      },
    );

    test('is read from the engine that answers, not from another', () {
      final p = _base.copyWith(
        engines: {
          LocalAiBackend.llamacpp: const EngineTuning(extraJson: {'q': 1}),
          LocalAiBackend.ollama: const EngineTuning(extraJson: {'o': 1}),
          LocalAiBackend.ds4: const EngineTuning(extraJson: {'d': 1}),
          LocalAiBackend.custom: const EngineTuning(extraJson: {'c': 1}),
        },
      );
      expect(mapRequest(p, Dialect.llamacpp).body.containsKey('q'), isTrue);
      expect(mapRequest(p, Dialect.llamacpp).body.containsKey('o'), isFalse);
      expect(mapRequest(p, Dialect.ollama).body.containsKey('o'), isTrue);
      expect(mapRequest(p, Dialect.ds4).body.containsKey('d'), isTrue);
      expect(mapRequest(p, Dialect.openai).body.containsKey('c'), isTrue);
      // A custom server that speaks llama.cpp keeps the custom tuning.
      final custom = mapRequestForEngine(
        p.copyWith(customDialect: CustomDialect.llamacpp),
        LocalAiBackend.custom,
      );
      expect(custom.body.containsKey('c'), isTrue);
      expect(custom.body.containsKey('q'), isFalse);
    });
  });

  group('each attempt has its own body (I8)', () {
    test('a Qwen call that fails over to Ollama loses what Ollama cannot '
        'take', () {
      final p = _base.copyWith(
        temperature: 0.7,
        timeLimit: const Duration(minutes: 5),
        engines: {LocalAiBackend.llamacpp: const EngineTuning(topK: 40)},
      );
      final qwen = mapRequestForEngine(p, LocalAiBackend.llamacpp);
      expect(qwen.body['top_k'], 40);
      expect(qwen.body['reasoning_budget_tokens'], 500);
      expect(qwen.body['chat_template_kwargs'], {'enable_thinking': true});
      final ollama = mapRequestForEngine(p, LocalAiBackend.ollama);
      expect(ollama.body.containsKey('top_k'), isFalse);
      expect(ollama.body.containsKey('reasoning_budget_tokens'), isFalse);
      expect(ollama.body.containsKey('chat_template_kwargs'), isFalse);
      expect(ollama.body.containsKey('t_max_predict_ms'), isFalse);
      expect(ollama.body['temperature'], 0.7);
      expect(ollama.body['max_tokens'], 1500);
      // The vision chat goes to Ollama whatever the primary is.
      expect(mapRequestForEngine(p, LocalAiBackend.ds4).dialect, Dialect.ds4);
    });

    test('«Personalizzato» follows the dialect its user chose', () {
      final p = _base.copyWith(
        temperature: 0.5,
        engines: _all(const EngineTuning(topK: 12, keepAlive: '1h')),
      );
      final strict = mapRequestForEngine(
        p.copyWith(customDialect: CustomDialect.openai),
        LocalAiBackend.custom,
      );
      expect(strict.dialect, Dialect.openai);
      expect(strict.body.containsKey('top_k'), isFalse);
      expect(strict.body.containsKey('keep_alive'), isFalse);
      final qwen = mapRequestForEngine(
        p.copyWith(customDialect: CustomDialect.llamacpp),
        LocalAiBackend.custom,
      );
      expect(qwen.dialect, Dialect.llamacpp);
      expect(qwen.body['top_k'], 12);
      expect(qwen.body.containsKey('keep_alive'), isFalse);
      final ollama = mapRequestForEngine(
        p.copyWith(customDialect: CustomDialect.ollama),
        LocalAiBackend.custom,
      );
      expect(ollama.dialect, Dialect.ollama);
      expect(ollama.body['keep_alive'], '1h');
      expect(ollama.body.containsKey('top_k'), isFalse);
    });
  });

  group('what leaves in range', () {
    test('every value is clamped into the interval of its key (I7)', () {
      final p = _base.copyWith(
        thinking: ThinkingMode.off,
        temperature: 5,
        topP: 0,
        presencePenalty: 9,
        frequencyPenalty: -9,
        seed: 0,
        engines: _all(
          const EngineTuning(
            topK: 9999,
            minP: 3,
            repeatLastN: -1,
            dryPenaltyLastN: -5,
            dryBase: 0.2,
            mirostat: 9,
            xtcThreshold: 0.9,
          ),
        ),
      );
      final b = mapRequest(p, Dialect.llamacpp).body;
      expect(b['temperature'], 2.0);
      expect(b['top_p'], 0.05);
      expect(b['presence_penalty'], 2.0);
      expect(b['frequency_penalty'], -2.0);
      expect(b['seed'], 1);
      expect(b['top_k'], 200);
      expect(b['min_p'], 1.0);
      // b11081 answers 400 to a negative window.
      expect(b['repeat_last_n'], 0);
      expect(b['dry_penalty_last_n'], 0);
      // A base under 1 silently goes back to 1.75 server side.
      expect(b['dry_base'], 1.0);
      expect(b['mirostat'], 2);
      expect(b['xtc_threshold'], 0.5);
    });

    test(
      'a number that is not a number is left out, not sent as null (I1)',
      () {
        final p = _base.copyWith(
          temperature: double.nan,
          topP: double.infinity,
        );
        for (final d in Dialect.values) {
          final b = mapRequest(p, d).body;
          expect(b.containsKey('temperature'), isFalse, reason: '$d');
          expect(b.containsKey('top_p'), isFalse, reason: '$d');
          expect(() => jsonEncode(b), returnsNormally);
        }
      },
    );

    test('stop words: at most four, at most 32 characters, none empty', () {
      final p = _base.copyWith(stop: ['', 'a' * 40, 'b', 'c', 'd', 'e', 'f']);
      final stop = mapRequest(p, Dialect.openai).body['stop']! as List;
      expect(stop, ['a' * 32, 'b', 'c', 'd']);
      expect(
        mapRequest(
          _base.copyWith(stop: const ['', '']),
          Dialect.openai,
        ).body.containsKey('stop'),
        isFalse,
      );
    });

    test('the sampler order: trimmed, no empty entries, at most twelve', () {
      final p = _base.copyWith(
        engines: _all(
          EngineTuning(
            samplers: ' top_k ; ;top_p;${List.filled(14, 'x').join(';')}',
          ),
        ),
      );
      final samplers =
          mapRequest(p, Dialect.llamacpp).body['samplers']! as List;
      expect(samplers.length, 12);
      expect(samplers.take(3), ['top_k', 'top_p', 'x']);
      expect(
        mapRequest(
          _base.copyWith(
            engines: _all(const EngineTuning(samplers: 'top_k;top_p')),
          ),
          Dialect.llamacpp,
        ).body['samplers'],
        isA<List<String>>(),
        reason:
            'llama-server reads a string one letter at a time: names go in '
            'an array',
      );
      expect(
        mapRequest(
          _base.copyWith(engines: _all(const EngineTuning(samplers: ' ; '))),
          Dialect.llamacpp,
        ).body.containsKey('samplers'),
        isFalse,
      );
    });

    test('keep-alive takes only the five choices of the screen', () {
      for (final ok in ['0', '5m', '30m', '1h']) {
        expect(
          mapRequest(
            _base.copyWith(engines: _all(EngineTuning(keepAlive: ok))),
            Dialect.ollama,
          ).body['keep_alive'],
          ok,
        );
      }
      // «Sempre»: a bare "-1" is not a Go duration (no unit), Ollama answers
      // 400 before it looks the model up. The number -1 is the documented
      // «keep it loaded forever».
      final always = mapRequest(
        _base.copyWith(engines: _all(const EngineTuning(keepAlive: '-1'))),
        Dialect.ollama,
      );
      expect(always.body['keep_alive'], -1);
      expect(jsonEncode(always.body), contains('"keep_alive":-1'));
      expect(
        mapRequest(
          _base.copyWith(
            engines: _all(const EngineTuning(keepAlive: 'forever')),
          ),
          Dialect.ollama,
        ).body.containsKey('keep_alive'),
        isFalse,
      );
    });

    // A turn that hands an image to the reader in Ollama while DS4 or Qwen
    // answers the rest (spec 2026-11-20-images-settings, phase 3): the
    // reader leaves the GPU two minutes after it read, not Ollama's five.
    // The one value outside the screen's choices, and through the table.
    test('a reader turn\'s 2m goes to Ollama, and only there', () {
      expect(ParamLimits.readerKeepAlive, '2m');
      expect(ParamLimits.keepAliveChoices, isNot(contains('2m')));
      final reader = _base.copyWith(
        engines: _all(
          const EngineTuning(keepAlive: ParamLimits.readerKeepAlive),
        ),
      );
      expect(
        mapRequestForEngine(reader, LocalAiBackend.ollama).body['keep_alive'],
        '2m',
      );
      for (final engine in [
        LocalAiBackend.llamacpp,
        LocalAiBackend.ds4,
        LocalAiBackend.custom,
      ]) {
        expect(
          mapRequestForEngine(reader, engine).body.containsKey('keep_alive'),
          isFalse,
          reason: '$engine',
        );
      }
      for (final dialect in [Dialect.llamacpp, Dialect.ds4, Dialect.openai]) {
        expect(
          mapRequest(reader, dialect).body.containsKey('keep_alive'),
          isFalse,
          reason: '$dialect',
        );
      }
    });
  });

  group('serverDefaults sends nothing', () {
    test('an empty body on every dialect', () {
      for (final d in Dialect.values) {
        final m = mapRequest(ModelParams.serverDefaults, d);
        expect(m.body, isEmpty, reason: '$d');
        expect(m.groups, isEmpty, reason: '$d');
        expect(m.dropped, isEmpty, reason: '$d');
        expect(m.inert, isEmpty, reason: '$d');
        expect(m.appTimeLimit, isNull, reason: '$d');
      }
    });

    test('streaming adds the counters of Qwen and nothing else', () {
      expect(
        mapRequest(
          ModelParams.serverDefaults,
          Dialect.llamacpp,
          streaming: true,
        ).body,
        {'timings_per_token': true, 'return_progress': true},
      );
      for (final d in [Dialect.ollama, Dialect.ds4, Dialect.openai]) {
        expect(
          mapRequest(ModelParams.serverDefaults, d, streaming: true).body,
          isEmpty,
          reason: '$d',
        );
      }
    });
  });

  group('DS4, binary 03967ef (13 July)', () {
    // R3: these rows describe the binary that runs, not HEAD. If someone
    // relinks ds4-server from HEAD (it would respect the sampling while it
    // reasons, and read enable_thinking) the table changes by a row and this
    // test by a line.
    test('switches reasoning off with reasoning_effort and think, not with '
        'chat_template_kwargs', () {
      final b = mapRequest(
        _base.copyWith(thinking: ThinkingMode.off),
        Dialect.ds4,
      ).body;
      expect(b['reasoning_effort'], 'none');
      expect(b['think'], false);
      expect(b.containsKey('chat_template_kwargs'), isFalse);
    });

    test('takes the sampling it will override, and says so', () {
      final m = mapRequest(
        _base.copyWith(temperature: 0.7, topP: 0.9),
        Dialect.ds4,
      );
      expect(m.body['temperature'], 0.7);
      expect(m.inert.map((n) => n.field), ['temperature', 'topP']);
      final off = mapRequest(
        _base.copyWith(thinking: ThinkingMode.off, temperature: 0.7, topP: 0.9),
        Dialect.ds4,
      );
      expect(off.body['temperature'], 0.7);
      expect(off.inert, isEmpty);
    });

    test('does not know the penalties', () {
      final m = mapRequest(
        _base.copyWith(presencePenalty: 0.1, frequencyPenalty: 0.1),
        Dialect.ds4,
      );
      expect(m.body.containsKey('presence_penalty'), isFalse);
      expect(m.body.containsKey('frequency_penalty'), isFalse);
      expect(
        m.dropped.map((n) => n.field).where((f) => f.endsWith('Penalty')),
        ['presencePenalty', 'frequencyPenalty'],
      );
    });
  });

  group('invariants over generated parameters', () {
    final rand = Random(20261020);
    final cases = List.generate(500, (_) => _random(rand));

    test('I1–I4, I6, I7 hold for every dialect', () {
      for (final (i, p) in cases.indexed) {
        for (final d in Dialect.values) {
          final why = 'case $i on $d';
          final body = mapRequest(p, d).body;

          // I1: nothing is ever null, and it all encodes.
          body.forEach((k, v) => _noNulls(v, '$why $k'));
          expect(() => jsonEncode(body), returnsNormally, reason: why);

          // I2: a length is a positive integer, or the key is not there.
          if (body.containsKey('max_tokens')) {
            expect(body['max_tokens'], isA<int>(), reason: why);
            expect(body['max_tokens'] as int, greaterThan(0), reason: why);
          }
          if (p.maxTokens == null) {
            expect(body.containsKey('max_tokens'), isFalse, reason: why);
          }

          // I3: the effort is one of four words; DS4 only knows «none».
          final effort = body['reasoning_effort'];
          if (effort != null) {
            expect(
              ['none', 'low', 'medium', 'high'],
              contains(effort),
              reason: why,
            );
            if (d == Dialect.ds4) expect(effort, 'none', reason: why);
          }

          // I4: a strict OpenAI server gets the core, the thinking switch
          // the user asked for, and the JSON extra.
          if (d == Dialect.openai) {
            final extra = p
                .tuningFor(LocalAiBackend.custom)
                .extraJson
                .keys
                .toSet();
            expect(
              body.keys.toSet().difference({
                ..._coreKeys,
                'reasoning_effort',
                ...extra,
              }),
              isEmpty,
              reason: why,
            );
          }

          // I6: off says «none» to every OpenAI dialect; Claude cannot
          // switch reasoning off, and gets the lowest effort instead.
          if (p.thinking == ThinkingMode.off) {
            if (d == Dialect.anthropic) {
              expect(body['output_config'], {'effort': 'low'}, reason: why);
              expect(body.containsKey('reasoning_effort'), isFalse);
            } else {
              expect(body['reasoning_effort'], 'none', reason: why);
            }
          }

          // I7: every number is inside its interval.
          for (final e in _ranges.entries) {
            final v = body[e.key];
            if (v != null) {
              expect(
                e.value.contains(v as num),
                isTrue,
                reason: '$why ${e.key}=$v',
              );
            }
          }
        }
      }
    });

    test('I9: keys leave in a fixed order, the user\'s JSON extra last', () {
      for (final (i, p) in cases.indexed) {
        for (final d in Dialect.values) {
          final keys = mapRequest(p, d, streaming: i.isEven).body.keys.toList();
          var last = -1;
          var inExtra = false;
          for (final k in keys) {
            final at = _order.indexOf(k);
            if (at < 0) {
              inExtra = true;
              continue;
            }
            expect(inExtra, isFalse, reason: 'case $i $d: $k after extra');
            expect(
              at,
              greaterThan(last),
              reason: 'case $i $d: $k out of order',
            );
            last = at;
          }
        }
      }
    });

    test('each key is in exactly one group, and the core is in none', () {
      for (final (i, p) in cases.indexed) {
        for (final d in Dialect.values) {
          final m = mapRequest(p, d, streaming: i.isEven);
          final seen = <String>{};
          for (final e in m.groups.entries) {
            expect(e.key, isNot(ParamGroup.tools), reason: 'case $i $d');
            expect(e.value, isNotEmpty);
            for (final k in e.value) {
              expect(m.body.containsKey(k), isTrue, reason: 'case $i $d: $k');
              expect(seen.add(k), isTrue, reason: 'case $i $d: $k twice');
            }
          }
          final ungrouped = m.body.keys.toSet().difference(seen);
          expect(_coreKeys, containsAll(ungrouped), reason: 'case $i $d');
        }
      }
    });

    test('without() drops exactly the groups it is given', () {
      final subsets = <Set<ParamGroup>>[
        for (var mask = 0; mask < 16; mask++)
          {
            for (final (j, g) in ParamGroup.values.indexed)
              if (mask & (1 << j) != 0) g,
          },
      ];
      for (final (i, p) in cases.indexed.take(120)) {
        for (final d in Dialect.values) {
          final m = mapRequest(p, d, streaming: i.isEven);
          // JSON extra here never repeats a key another group sets, so a
          // key belongs to the one group that wrote it.
          for (final refused in subsets) {
            final gone = {for (final g in refused) ...?m.groups[g]};
            final less = m.without(refused);
            expect(
              less.body.keys.toSet(),
              m.body.keys.toSet().difference(gone),
              reason: 'case $i $d $refused',
            );
            for (final g in refused) {
              expect(less.groups.containsKey(g), isFalse);
            }
          }
          // It composes.
          final twice = m.without({ParamGroup.extra}).without({
            ParamGroup.thinking,
          });
          expect(
            twice.body.keys.toSet(),
            m
                .without({ParamGroup.extra, ParamGroup.thinking})
                .body
                .keys
                .toSet(),
            reason: 'case $i $d',
          );
        }
      }
    });

    test('refusing nothing is the same request', () {
      final m = mapRequest(cases.first, Dialect.llamacpp);
      expect(identical(m.without(const {}), m), isTrue);
      expect(m.without({ParamGroup.tools}).body, m.body);
    });

    test('the body can not be changed from outside', () {
      final m = mapRequest(_base, Dialect.llamacpp);
      expect(() => m.body['x'] = 1, throwsUnsupportedError);
      expect(() => m.groups[ParamGroup.extra] = {'x'}, throwsUnsupportedError);
      expect(
        () => m.dropped.add(
          const ParamNote(field: 'a', label: 'b', keys: [], note: 'c'),
        ),
        throwsUnsupportedError,
      );
    });
  });
}
