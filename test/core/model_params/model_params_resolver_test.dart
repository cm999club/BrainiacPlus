import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Json = Map<String, Object?>;

/// The defaults, edited the way a settings file would be.
ModelProfiles _edited(void Function(Json root) edit) {
  final root = jsonDecode(jsonEncode(ModelProfiles.defaults.toJson())) as Json;
  edit(root);
  return ModelProfiles.fromJson(root);
}

Json _profile(Json root, String id) => (root['profiles']! as Json)[id]! as Json;

Json _call(Json root, String profile, String use) =>
    (_profile(root, profile)['calls']! as Json)[use]! as Json;

ModelParams _resolve(ModelUse use, [ModelProfiles? profiles]) =>
    resolveModelParams(profiles ?? ModelProfiles.defaults, use);

void main() {
  group('every use passes through its own profile', () {
    test('each ModelUse resolves, and carries its own use', () {
      for (final use in ModelUse.values) {
        expect(_resolve(use).use, use);
      }
    });

    test('a profile edit reaches its uses and no other', () {
      final profiles = _edited((root) {
        for (final (i, id) in ModelProfileId.values.indexed) {
          _profile(root, id.name)['topP'] = 0.5 + i * 0.1;
          _profile(root, id.name)['seed'] = 100 + i;
        }
      });
      for (final use in ModelUse.values) {
        final i = use.profile.index;
        expect(_resolve(use, profiles).topP, closeTo(0.5 + i * 0.1, 1e-9));
        expect(_resolve(use, profiles).seed, 100 + i);
      }
    });

    test('a call\'s own length and temperature, not the profile\'s', () {
      final p = _resolve(ModelUse.researchNote);
      expect(p.answerTokens, const TokenLimit.limited(400));
      expect(p.temperature, 0.1);
      final q = _resolve(ModelUse.researchCompose);
      expect(q.answerTokens, const TokenLimit.limited(3000));
      expect(q.temperature, 0.3);
    });

    test('the profile\'s protections and sampling come along', () {
      final profiles = _edited((root) {
        _profile(root, 'chat')
          ..['effort'] = 'high'
          ..['timeLimitSec'] = 600
          ..['stopOnRepetition'] = false
          ..['stop'] = ['###']
          ..['presencePenalty'] = 0.3
          ..['frequencyPenalty'] = -0.2
          ..['thinkingTokens'] = 2048;
      });
      final p = _resolve(ModelUse.chatReply, profiles);
      expect(p.effort, ReasoningEffort.high);
      expect(p.timeLimit, const Duration(minutes: 10));
      expect(p.stopOnRepetition, isFalse);
      expect(p.stop, ['###']);
      expect(p.presencePenalty, 0.3);
      expect(p.frequencyPenalty, -0.2);
      expect(p.thinkingTokens, const TokenLimit.limited(2048));
    });

    test('the engines and the dialect are a snapshot of «Avanzato»', () {
      final profiles = _edited((root) {
        ((root['engines']! as Json)['llamacpp']! as Json)['topK'] = 40;
        root['customDialect'] = 'llamacpp';
      });
      final p = _resolve(ModelUse.agentStep, profiles);
      expect(p.tuningFor(LocalAiBackend.llamacpp).topK, 40);
      expect(p.tuningFor(LocalAiBackend.llamacpp).contextChars, 120000);
      expect(p.tuningFor(LocalAiBackend.ollama).contextChars, 24000);
      expect(p.customDialect, CustomDialect.llamacpp);
    });

    test('profiles built by hand with a row, a profile or an engine missing '
        'fall back to the defaults', () {
      const byHand = ModelProfiles(
        profiles: {ModelProfileId.chat: ModelProfile(calls: {})},
        engines: {},
      );
      final chat = resolveModelParams(byHand, ModelUse.chatReply);
      expect(chat.answerTokens, const TokenLimit.limited(8192));
      expect(chat.temperature, 0.7);
      final agent = resolveModelParams(byHand, ModelUse.agentStep);
      expect(agent.answerTokens, const TokenLimit.limited(8192));
      expect(agent.tuningFor(LocalAiBackend.llamacpp).contextChars, 120000);
      expect(agent.tuningFor(LocalAiBackend.ds4).contextChars, 24000);
    });

    test('the Ollama backstop is handed on', () {
      expect(_resolve(ModelUse.chatReply).backstopTokens, isNull);
      expect(
        resolveModelParams(
          ModelProfiles.defaults,
          ModelUse.chatReply,
          backstopTokens: 40960,
        ).backstopTokens,
        40960,
      );
    });
  });

  group('row thinking beats profile', () {
    test('a call that says on while its profile is off', () {
      final profiles = _edited((root) {
        _call(root, 'research', 'researchCompose')['thinking'] = 'on';
      });
      expect(
        _resolve(ModelUse.researchCompose, profiles).thinking,
        ThinkingMode.on,
      );
      expect(
        _resolve(ModelUse.researchQuestions, profiles).thinking,
        ThinkingMode.off,
      );
      expect(
        _resolve(ModelUse.researchNote, profiles).thinking,
        ThinkingMode.off,
      );
    });

    test('a call that says nothing follows the profile', () {
      final profiles = _edited((root) {
        _profile(root, 'background')['thinking'] = 'engineDefault';
      });
      for (final use in [
        ModelUse.backgroundStep,
        ModelUse.teamPlanner,
        ModelUse.teamSynthesis,
      ]) {
        expect(_resolve(use, profiles).thinking, ThinkingMode.engineDefault);
      }
    });

    test('a call can turn thinking off in a profile that reasons', () {
      final profiles = _edited((root) {
        _call(root, 'background', 'teamPlanner')['thinking'] = 'off';
      });
      expect(
        _resolve(ModelUse.teamPlanner, profiles).thinking,
        ThinkingMode.off,
      );
      expect(
        _resolve(ModelUse.teamSynthesis, profiles).thinking,
        ThinkingMode.on,
      );
    });
  });

  group('D2 arithmetic', () {
    const answer = TokenLimit.limited(1000);
    const space = TokenLimit.limited(500);

    ModelParams make(
      ThinkingMode thinking,
      TokenLimit answerTokens,
      TokenLimit thinkingTokens,
    ) => ModelParams(
      use: ModelUse.chatReply,
      thinking: thinking,
      answerTokens: answerTokens,
      thinkingTokens: thinkingTokens,
    );

    test('thinking off: the answer alone, and no budget', () {
      final p = make(ThinkingMode.off, answer, space);
      expect(p.maxTokens, 1000);
      expect(p.reasoningBudget, isNull);
      expect(
        make(ThinkingMode.off, TokenLimit.unlimited, space).maxTokens,
        isNull,
      );
    });

    test('thinking on: answer + space is the total, space is the budget', () {
      final p = make(ThinkingMode.on, answer, space);
      expect(p.maxTokens, 1500);
      expect(p.reasoningBudget, 500);
    });

    test('either one without limit: no total at all', () {
      expect(
        make(ThinkingMode.on, TokenLimit.unlimited, space).maxTokens,
        isNull,
      );
      expect(
        make(ThinkingMode.on, answer, TokenLimit.unlimited).maxTokens,
        isNull,
      );
      expect(
        make(
          ThinkingMode.on,
          TokenLimit.unlimited,
          TokenLimit.unlimited,
        ).maxTokens,
        isNull,
      );
    });

    test('the budget needs a limited space, whatever the answer is', () {
      expect(
        make(ThinkingMode.on, TokenLimit.unlimited, space).reasoningBudget,
        500,
      );
      expect(
        make(ThinkingMode.on, answer, TokenLimit.unlimited).reasoningBudget,
        isNull,
      );
    });

    test('engineDefault counts as on for the arithmetic and carries the '
        'Qwen budget', () {
      final p = make(ThinkingMode.engineDefault, answer, space);
      expect(p.maxTokens, 1500);
      expect(p.reasoningBudget, 500);
    });

    test('a space of zero adds nothing and budgets nothing: the way a bare '
        'max_tokens is said', () {
      final p = make(ThinkingMode.on, answer, const TokenLimit.limited(0));
      expect(p.maxTokens, 1000);
      expect(p.reasoningBudget, isNull);
    });

    test('the defaults\' totals are today\'s', () {
      expect(_resolve(ModelUse.chatReply).maxTokens, 16384);
      expect(_resolve(ModelUse.researchQuestions).maxTokens, 600);
      expect(_resolve(ModelUse.architect).maxTokens, 4096);
      expect(_resolve(ModelUse.chatReply).reasoningBudget, 8192);
      expect(_resolve(ModelUse.researchQuestions).reasoningBudget, isNull);
    });
  });

  group('doubled', () {
    test('doubles both lengths, and a null stays a null', () {
      const p = ModelParams(
        use: ModelUse.researchNote,
        thinking: ThinkingMode.on,
        answerTokens: TokenLimit.limited(400),
        thinkingTokens: TokenLimit.limited(4096),
        temperature: 0.1,
        timeLimit: Duration(seconds: 90),
      );
      final d = p.doubled();
      expect(d.answerTokens, const TokenLimit.limited(800));
      expect(d.thinkingTokens, const TokenLimit.limited(8192));
      expect(d.maxTokens, 800 + 8192);
      expect(d.temperature, 0.1);
      expect(d.timeLimit, const Duration(seconds: 90));
      expect(d.use, ModelUse.researchNote);

      final open = p.copyWith(answerTokens: TokenLimit.unlimited).doubled();
      expect(open.answerTokens, TokenLimit.unlimited);
      expect(open.maxTokens, isNull);
    });
  });

  group('copyWith', () {
    test('keeps what it is not told to change', () {
      final p = _resolve(ModelUse.chatReply);
      final q = p.copyWith(temperature: 0.2);
      expect(q.temperature, 0.2);
      expect(q.use, p.use);
      expect(q.thinking, p.thinking);
      expect(q.answerTokens, p.answerTokens);
      expect(q.thinkingTokens, p.thinkingTokens);
      expect(q.stopOnRepetition, p.stopOnRepetition);
      expect(q.customDialect, p.customDialect);
      expect(q.engines, p.engines);
    });

    test('replaces every field it is given', () {
      const base = ModelParams(use: ModelUse.chatReply);
      final p = base.copyWith(
        use: ModelUse.agentStep,
        thinking: ThinkingMode.off,
        effort: ReasoningEffort.low,
        answerTokens: const TokenLimit.limited(100),
        thinkingTokens: const TokenLimit.limited(300),
        temperature: 0.4,
        topP: 0.8,
        presencePenalty: 0.1,
        frequencyPenalty: 0.2,
        seed: 7,
        stop: const ['x'],
        timeLimit: const Duration(seconds: 40),
        stopOnRepetition: true,
        backstopTokens: 9,
        engines: const {LocalAiBackend.ds4: EngineTuning(topK: 3)},
        customDialect: CustomDialect.ollama,
      );
      expect(p.use, ModelUse.agentStep);
      expect(p.thinking, ThinkingMode.off);
      expect(p.effort, ReasoningEffort.low);
      expect(p.answerTokens, const TokenLimit.limited(100));
      expect(p.thinkingTokens, const TokenLimit.limited(300));
      expect(p.temperature, 0.4);
      expect(p.topP, 0.8);
      expect(p.presencePenalty, 0.1);
      expect(p.frequencyPenalty, 0.2);
      expect(p.seed, 7);
      expect(p.stop, ['x']);
      expect(p.timeLimit, const Duration(seconds: 40));
      expect(p.stopOnRepetition, isTrue);
      expect(p.backstopTokens, 9);
      expect(p.tuningFor(LocalAiBackend.ds4).topK, 3);
      expect(p.customDialect, CustomDialect.ollama);
    });
  });

  group('serverDefaults sends nothing', () {
    test('no length, no sampling, no budget, no protection', () {
      const p = ModelParams.serverDefaults;
      expect(p.maxTokens, isNull);
      expect(p.reasoningBudget, isNull);
      expect(p.temperature, isNull);
      expect(p.topP, isNull);
      expect(p.seed, isNull);
      expect(p.stop, isEmpty);
      expect(p.presencePenalty, isNull);
      expect(p.frequencyPenalty, isNull);
      expect(p.effort, isNull);
      expect(p.thinking, ThinkingMode.engineDefault);
      expect(p.timeLimit, isNull);
      expect(p.stopOnRepetition, isFalse);
      expect(p.backstopTokens, isNull);
      expect(p.customDialect, CustomDialect.openai);
    });

    test('and an engine it knows nothing about has its default tuning', () {
      const p = ModelParams.serverDefaults;
      expect(p.tuningFor(LocalAiBackend.llamacpp).topK, isNull);
      expect(p.tuningFor(LocalAiBackend.llamacpp).contextChars, 120000);
      expect(p.tuningFor(LocalAiBackend.custom).contextChars, 24000);
    });
  });

  group('replyTotals: every limited total, as the server log reads them', () {
    test('the defaults\' are today\'s: the agent\'s 16 384, the research\'s '
        '600, 400 and 3 000, the architect\'s 4 096, the automations\' and '
        'the news digest\'s 1 024', () {
      expect(replyTotals(ModelProfiles.defaults), {
        16384,
        600,
        400,
        3000,
        4096,
        3072,
        1024,
      });
    });

    test('is every use\'s resolved total and nothing else', () {
      final all = {
        for (final use in ModelUse.values)
          if (_resolve(use).maxTokens != null) _resolve(use).maxTokens!,
      };
      expect(replyTotals(ModelProfiles.defaults), all);
    });

    test('follows the profiles: a changed total moves, a use with no limit '
        'has none to hit', () {
      final profiles = _edited((root) {
        _call(root, 'chat', 'chatReply')['answerTokens'] = 'unlimited';
        _call(root, 'agent', 'agentStep')['answerTokens'] = 20000;
      });
      final totals = replyTotals(profiles);
      // 20 000 + the 8 192 to reason; chat on its own has no limit.
      expect(totals, contains(28192));
      // The background profile still holds the 16 384 of today.
      expect(totals, contains(16384));
      expect(totals, isNot(contains(null)));
    });

    test('a profile with no limit anywhere has no totals', () {
      final profiles = _edited((root) {
        for (final profile in (root['profiles']! as Json).values) {
          for (final call in ((profile! as Json)['calls']! as Json).values) {
            (call! as Json)['answerTokens'] = 'unlimited';
          }
        }
      });
      expect(replyTotals(profiles), isEmpty);
    });
  });
}
