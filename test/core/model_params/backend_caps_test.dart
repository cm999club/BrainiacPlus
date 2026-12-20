import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The fields a profile or a call carries that a request can say something
/// about (the rest of the row ids come from [EngineTuning]).
const _profileFields = [
  'answerTokens',
  'thinking',
  'effort',
  'thinkingTokens',
  'temperature',
  'topP',
  'seed',
  'stop',
  'presencePenalty',
  'frequencyPenalty',
  'timeLimit',
  'stopOnRepetition',
];

/// Every field of [EngineTuning], set, so its JSON names them all.
const _fullTuning = EngineTuning(
  topK: 1,
  minP: 0.1,
  typicalP: 0.9,
  repeatPenalty: 1.1,
  repeatLastN: 1,
  dryMultiplier: 1,
  dryBase: 1.5,
  dryAllowedLength: 2,
  dryPenaltyLastN: 1,
  xtcProbability: 0.5,
  xtcThreshold: 0.1,
  topNSigma: 1,
  dynatempRange: 1,
  dynatempExponent: 1,
  mirostat: 1,
  mirostatTau: 5,
  mirostatEta: 0.1,
  samplers: 'top_k',
  reasoningBudgetMessage: 'x',
  keepAlive: '5m',
);

void main() {
  group('the table is the screen\'s and the wire\'s', () {
    test('every UI field has a row', () {
      final tuningFields = _fullTuning.toJson().keys;
      expect(tuningFields.length, greaterThan(20));
      for (final field in [..._profileFields, ...tuningFields]) {
        expect(capRowFor(field), isNotNull, reason: 'no row for «$field»');
      }
    });

    test('row ids are unique, and every row has an Italian label', () {
      final ids = [for (final r in kCapRows) r.field];
      expect(ids.toSet().length, ids.length);
      for (final r in kCapRows.where((r) => !r.internal)) {
        expect(r.label.trim(), isNotEmpty, reason: r.field);
        // A field no engine takes on the wire (the app does it) names no key.
        final appOnly = r.cells.values.every((c) => c is AppSide);
        if (!appOnly && r.field != 'extraJson') {
          expect(r.keys, isNotEmpty, reason: r.field);
        }
      }
    });

    test('every field has a cell for each dialect', () {
      for (final r in kCapRows.where((r) => !r.internal)) {
        expect(r.cells.keys, unorderedEquals(Dialect.values), reason: r.field);
      }
    });

    test('every UI field has an Italian note for every dialect that drops '
        'it, ignores it or leaves it to the app', () {
      for (final r in kCapRows.where((r) => !r.internal)) {
        for (final d in Dialect.values) {
          final note = switch (r.cells[d]!) {
            Drop(:final note) => note,
            WhenThinkingOff(:final note) => note,
            AppSide(:final note) => note,
            Send(:final note) => note ?? '',
          };
          final mustSpeak = r.cells[d] is! Send;
          if (mustSpeak) {
            expect(
              note.trim().length,
              greaterThan(12),
              reason: '${r.field} $d',
            );
          }
          if (note.isNotEmpty) {
            // Italian, not English: the screen shows it as it is.
            expect(
              note,
              isNot(matches(RegExp(r'\b(the|is not|does not|with)\b'))),
              reason: '${r.field} $d',
            );
            expect(note.trim(), endsWith('.'), reason: '${r.field} $d');
          }
        }
      }
    });

    test('rows come in the fixed order of the wire: core, thinking, '
        'extensions, extra (I9)', () {
      var last = -1;
      for (final r in kCapRows) {
        expect(r.group.index, greaterThanOrEqualTo(last), reason: r.field);
        last = r.group.index;
      }
      expect(kCapRows.last.field, 'extraJson');
    });

    test('the telemetry keys of a streamed Qwen request are internal rows, '
        'for llama.cpp only', () {
      final internal = kCapRows.where((r) => r.internal).toList();
      expect(
        [for (final r in internal) r.field],
        ['timingsPerToken', 'returnProgress'],
      );
      for (final r in internal) {
        expect(r.streamOnly, isTrue);
        expect(r.cells.keys, [Dialect.llamacpp]);
        expect(r.group, RowGroup.extensions);
      }
      expect(capRowFor('timingsPerToken')!.keys, ['timings_per_token']);
      expect(capRowFor('returnProgress')!.keys, ['return_progress']);
    });

    test('an unknown field has no row', () {
      expect(capRowFor('nope'), isNull);
    });
  });

  group('the dialect of an engine', () {
    test('the three presets speak their own', () {
      for (final custom in CustomDialect.values) {
        expect(dialectFor(LocalAiBackend.llamacpp, custom), Dialect.llamacpp);
        expect(dialectFor(LocalAiBackend.ollama, custom), Dialect.ollama);
        expect(dialectFor(LocalAiBackend.ds4, custom), Dialect.ds4);
      }
    });

    test('«Personalizzato» follows what the user said it speaks', () {
      expect(
        dialectFor(LocalAiBackend.custom, CustomDialect.openai),
        Dialect.openai,
      );
      expect(
        dialectFor(LocalAiBackend.custom, CustomDialect.llamacpp),
        Dialect.llamacpp,
      );
      expect(
        dialectFor(LocalAiBackend.custom, CustomDialect.ollama),
        Dialect.ollama,
      );
    });

    test('the engine a dialect belongs to when nobody says otherwise', () {
      expect(engineOfDialect(Dialect.llamacpp), LocalAiBackend.llamacpp);
      expect(engineOfDialect(Dialect.ollama), LocalAiBackend.ollama);
      expect(engineOfDialect(Dialect.ds4), LocalAiBackend.ds4);
      expect(engineOfDialect(Dialect.openai), LocalAiBackend.custom);
    });
  });

  // The live check of 2026-10-22 (llama-server b11081): with
  // `t_max_predict_ms: 2000` a reply with line breaks stopped after 2.9–3.5 s,
  // and a reply on one line (400 tokens, no newline) ran to its cap. The
  // server's limit waits for a newline, so the sure one is the app's timer,
  // which closes the connection: Qwen's slot was idle 0.2 s after.
  group('the time limit on llama.cpp says what was measured', () {
    final cell = capRowFor('timeLimit')!.cells[Dialect.llamacpp]! as Send;

    test('the server waits for a newline', () {
      expect(cell.note, contains('a-capo'));
    });

    test('the app\'s timer is the one that always stops it', () {
      expect(cell.note, contains('timer dell\'app'));
      expect(cell.note, isNot(contains('libera lo slot da sé')));
    });
  });

  group('LocalAiPresets.backendForUrl', () {
    test('the three presets by prefix, «Personalizzato» for anything else', () {
      expect(
        LocalAiPresets.backendForUrl(LocalAiPresets.llamacppBaseUrl),
        LocalAiBackend.llamacpp,
      );
      expect(
        LocalAiPresets.backendForUrl('${LocalAiPresets.ds4BaseUrl}/v1'),
        LocalAiBackend.ds4,
      );
      expect(
        LocalAiPresets.backendForUrl(LocalAiPresets.ollamaBaseUrl),
        LocalAiBackend.ollama,
      );
      expect(
        LocalAiPresets.backendForUrl('http://127.0.0.1:9000'),
        LocalAiBackend.custom,
      );
      expect(LocalAiPresets.backendForUrl(''), LocalAiBackend.custom);
    });
  });

  group('the Anthropic column', () {
    MappedRequest map(ModelParams p) =>
        mapRequest(p, Dialect.anthropic, engine: LocalAiBackend.custom);
    const base = ModelParams(use: ModelUse.agentStep);

    test('max_tokens is kept within 1..128 000', () {
      // With the thinking off the limit is the answer's alone.
      final off = base.copyWith(thinking: ThinkingMode.off);
      expect(
        map(off.copyWith(answerTokens: const TokenLimit.limited(900))).body,
        containsPair('max_tokens', 900),
      );
      expect(
        map(off.copyWith(answerTokens: const TokenLimit.limited(200000))).body,
        containsPair('max_tokens', 128000),
      );
    });

    test('reasoning: «off» is low effort, the rest is the bridge\'s', () {
      for (final mode in [ThinkingMode.on, ThinkingMode.engineDefault]) {
        final body = map(base.copyWith(thinking: mode)).body;
        expect(body.containsKey('thinking'), isFalse, reason: mode.name);
        expect(body.containsKey('output_config'), isFalse, reason: mode.name);
      }
      final off = map(base.copyWith(thinking: ThinkingMode.off)).body;
      expect(off['output_config'], {'effort': 'low'});
      final high = map(
        base.copyWith(thinking: ThinkingMode.on, effort: ReasoningEffort.high),
      ).body;
      expect(high['output_config'], {'effort': 'high'});
    });

    test('sampling never leaves, and says so in Italian', () {
      final m = map(base.copyWith(temperature: 0.2, topP: 0.9, seed: 3));
      for (final k in ['temperature', 'top_p', 'seed', 'top_k']) {
        expect(m.body.containsKey(k), isFalse, reason: k);
      }
      final temperature = m.dropped.singleWhere(
        (n) => n.field == 'temperature',
      );
      expect(temperature.note, contains('Claude 5.5'));
    });

    test('the engine of the dialect is Personalizzato', () {
      expect(engineOfDialect(Dialect.anthropic), LocalAiBackend.custom);
    });
  });
}
