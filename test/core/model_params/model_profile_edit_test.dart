import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Json = Map<String, Object?>;

/// What a settings file holds after a trip through the disk.
Json _wire(Object? x) => jsonDecode(jsonEncode(x)) as Json;

ModelProfile _chat() => ModelProfiles.defaults.profileFor(ModelProfileId.chat);
ModelProfile _agent() =>
    ModelProfiles.defaults.profileFor(ModelProfileId.agent);
ModelProfile _research() =>
    ModelProfiles.defaults.profileFor(ModelProfileId.research);

/// A profile read from a file that says something this build does not know
/// at every level the editor passes through.
ModelProfile _withUnknowns() {
  final json = _wire(ModelProfiles.defaults.toJson());
  final research = (json['profiles']! as Json)['research']! as Json
    ..['futureKey'] = [1, 2];
  (research['calls']! as Json)['futureUse'] = {'answerTokens': 5};
  ((research['calls']! as Json)['researchNote']! as Json)['futureCall'] = 'x';
  return ModelProfiles.fromJson(json).profileFor(ModelProfileId.research);
}

void main() {
  group('ModelProfile.copyWith', () {
    test('nothing to change is the same profile, unknown keys included', () {
      final p = _withUnknowns();
      expect(_wire(p.copyWith().toJson()), _wire(p.toJson()));
    });

    test('changes the fields it is given and no other', () {
      final p = _withUnknowns();
      final changed = p.copyWith(
        thinking: ThinkingMode.on,
        effort: ReasoningEffort.high,
        thinkingTokens: TokenLimit.unlimited,
        topP: 0.9,
        seed: 7,
        stop: const ['###'],
        presencePenalty: 0.5,
        frequencyPenalty: -0.5,
        timeLimit: const Duration(minutes: 5),
        stopOnRepetition: false,
        researchCeiling: const Duration(minutes: 30),
      );
      expect(changed.thinking, ThinkingMode.on);
      expect(changed.effort, ReasoningEffort.high);
      expect(changed.thinkingTokens, TokenLimit.unlimited);
      expect(changed.topP, 0.9);
      expect(changed.seed, 7);
      expect(changed.stop, ['###']);
      expect(changed.presencePenalty, 0.5);
      expect(changed.frequencyPenalty, -0.5);
      expect(changed.timeLimit, const Duration(minutes: 5));
      expect(changed.stopOnRepetition, isFalse);
      expect(changed.researchCeiling, const Duration(minutes: 30));
      // The rest, and everything this build does not know, goes through.
      expect(_wire(changed.toJson())['futureKey'], [1, 2]);
      expect((_wire(changed.toJson())['calls']! as Json)['futureUse'], {
        'answerTokens': 5,
      });
      expect(changed.calls, same(p.calls));
    });

    test('an explicit null clears a field that can be «server» or «none»', () {
      final set = _chat().copyWith(
        effort: ReasoningEffort.low,
        topP: 0.9,
        seed: 3,
        presencePenalty: 1,
        frequencyPenalty: 1,
        timeLimit: const Duration(minutes: 1),
      );
      final cleared = set.copyWith(
        effort: null,
        topP: null,
        seed: null,
        presencePenalty: null,
        frequencyPenalty: null,
        timeLimit: null,
      );
      expect(cleared.effort, isNull);
      expect(cleared.topP, isNull);
      expect(cleared.seed, isNull);
      expect(cleared.presencePenalty, isNull);
      expect(cleared.frequencyPenalty, isNull);
      expect(cleared.timeLimit, isNull);
      // Omitted is not cleared.
      expect(set.copyWith(stopOnRepetition: false).topP, 0.9);
    });

    test('withCall replaces one row and keeps the others', () {
      final research = _research();
      const row = CallSettings(
        answerTokens: TokenLimit.unlimited,
        temperature: 0.5,
        thinking: ThinkingMode.on,
      );
      final changed = research.withCall(ModelUse.researchNote, row);
      expect(changed.calls[ModelUse.researchNote], same(row));
      for (final use in ModelUse.values) {
        if (use.profile != ModelProfileId.research ||
            use == ModelUse.researchNote) {
          continue;
        }
        expect(changed.calls[use], same(research.calls[use]));
      }
    });
  });

  group('CallSettings.copyWith', () {
    test(
      'changes a length, clears a temperature and a reasoning of its own',
      () {
        const row = CallSettings(
          answerTokens: TokenLimit.limited(600),
          temperature: 0.2,
          thinking: ThinkingMode.on,
          unknown: {'future': 1},
        );
        final changed = row.copyWith(
          answerTokens: TokenLimit.unlimited,
          temperature: null,
          thinking: null,
        );
        expect(changed.answerTokens, TokenLimit.unlimited);
        expect(changed.temperature, isNull);
        expect(changed.thinking, isNull);
        expect(changed.unknown, {'future': 1});
        expect(row.copyWith().temperature, 0.2);
        expect(row.copyWith().thinking, ThinkingMode.on);
      },
    );
  });

  group('AgentTools.copyWith', () {
    test('changes a switch and keeps the rest', () {
      const tools = AgentTools(
        codeMapBrief: true,
        codeMapTool: true,
        plannerMap: true,
        unknown: {'future': 1},
      );
      final changed = tools.copyWith(codeMapApi: true);
      expect(changed.codeMapApi, isTrue);
      expect(changed.codeMapBrief, isTrue);
      expect(changed.codeMapTool, isTrue);
      expect(changed.plannerMap, isTrue);
      expect(changed.nativeToolCalls, isTrue);
      expect(changed.unknown, {'future': 1});
    });

    test('the tool without the map is not a thing', () {
      const tools = AgentTools(codeMapBrief: true, codeMapTool: true);
      expect(tools.copyWith(codeMapBrief: false).codeMapTool, isFalse);
      // And it can not be asked for without the map.
      expect(
        const AgentTools().copyWith(codeMapTool: true).codeMapTool,
        isFalse,
      );
    });
  });

  group('the quick starts', () {
    test('Preciso writes a temperature on every row, top-p and no penalty', () {
      final p = _research().copyWith(
        presencePenalty: 0.7,
        frequencyPenalty: 0.7,
      );
      final precise = p.withPreset(SamplingPreset.precise);
      for (final row in precise.calls.values) {
        expect(row.temperature, 0.2);
      }
      expect(precise.topP, 0.9);
      expect(precise.presencePenalty, 0);
      expect(precise.frequencyPenalty, 0);
    });

    test('Creativo: temperature, top-p and presence', () {
      final creative = _chat()
          .copyWith(frequencyPenalty: 0.4)
          .withPreset(SamplingPreset.creative);
      expect(creative.calls[ModelUse.chatReply]!.temperature, 0.9);
      expect(creative.topP, 0.95);
      expect(creative.presencePenalty, 0.3);
      // Not said: left as it was.
      expect(creative.frequencyPenalty, 0.4);
    });

    test('a quick start touches sampling only', () {
      final p = _withUnknowns().copyWith(thinking: ThinkingMode.on);
      final precise = p.withPreset(SamplingPreset.precise);
      expect(precise.thinking, ThinkingMode.on);
      expect(precise.thinkingTokens, p.thinkingTokens);
      expect(precise.timeLimit, p.timeLimit);
      expect(precise.researchCeiling, p.researchCeiling);
      for (final e in precise.calls.entries) {
        expect(e.value.answerTokens, p.calls[e.key]!.answerTokens);
        expect(e.value.thinking, p.calls[e.key]!.thinking);
        expect(e.value.unknown, p.calls[e.key]!.unknown);
      }
      expect(_wire(precise.toJson())['futureKey'], [1, 2]);
    });
  });

  group('«Senza limiti»', () {
    test('every answer and the space to reason have no limit', () {
      final p = _research().withoutLimits();
      for (final row in p.calls.values) {
        expect(row.answerTokens, TokenLimit.unlimited);
      }
      expect(p.thinkingTokens, TokenLimit.unlimited);
    });

    test('it does not choose a time: that is asked of the person', () {
      final p = _chat().copyWith(timeLimit: const Duration(minutes: 4));
      expect(p.withoutLimits().timeLimit, const Duration(minutes: 4));
      expect(_chat().withoutLimits().timeLimit, isNull);
    });

    test('the time proposed, per profile, in the spec\'s words', () {
      expect(
        ModelProfiles.suggestedTimeLimit(ModelProfileId.chat),
        const Duration(minutes: 30),
      );
      expect(
        ModelProfiles.suggestedTimeLimit(ModelProfileId.agent),
        const Duration(minutes: 30),
      );
      expect(
        ModelProfiles.suggestedTimeLimit(ModelProfileId.background),
        const Duration(minutes: 60),
      );
      expect(
        ModelProfiles.suggestedTimeLimit(ModelProfileId.research),
        const Duration(minutes: 10),
      );
      expect(
        ModelProfiles.suggestedTimeLimit(ModelProfileId.quick),
        const Duration(minutes: 2),
      );
    });
  });

  group('«Ripristina»', () {
    test('puts the defaults of that profile back', () {
      final changed = _agent()
          .copyWith(
            thinking: ThinkingMode.off,
            timeLimit: const Duration(minutes: 3),
            topP: 0.5,
            tools: const AgentTools(codeMapBrief: true, codeMapApi: true),
          )
          .withPreset(SamplingPreset.creative)
          .withoutLimits();
      final back = changed.restoredToDefault(ModelProfileId.agent);
      expect(_wire(back.toJson()), _wire(_agent().toJson()));
    });

    test('a key a newer build wrote survives the reset', () {
      final p = _withUnknowns();
      final back = p.restoredToDefault(ModelProfileId.research);
      final json = _wire(back.toJson());
      expect(json['futureKey'], [1, 2]);
      expect((json['calls']! as Json)['futureUse'], {'answerTokens': 5});
      expect(
        ((json['calls']! as Json)['researchNote']! as Json)['futureCall'],
        'x',
      );
      // The numbers are the defaults again.
      expect(back.thinking, _research().thinking);
      expect(
        back.calls[ModelUse.researchNote]!.answerTokens,
        _research().calls[ModelUse.researchNote]!.answerTokens,
      );
    });

    test('the tools of a profile keep their unknown keys too', () {
      final agent = _agent().copyWith(
        tools: const AgentTools(unknown: {'futureTool': true}),
      );
      final back = agent.restoredToDefault(ModelProfileId.agent);
      expect(back.tools!.unknown, {'futureTool': true});
      expect(back.tools!.plannerMap, _agent().tools!.plannerMap);
    });
  });

  group('EngineTuning.copyWith', () {
    const base = EngineTuning(
      topK: 20,
      minP: 0.05,
      repeatLastN: 64,
      mirostat: 2,
      samplers: 'penalties;top_k',
      reasoningBudgetMessage: 'basta',
      keepAlive: '1h',
      contextChars: 90000,
      extraJson: {'top_a': 0.2},
      unknown: {'future': 1},
    );

    test('nothing to change is the same tuning, unknown keys included', () {
      expect(_wire(base.copyWith().toJson()), _wire(base.toJson()));
    });

    test('changes what it is given and keeps the rest', () {
      final changed = base.copyWith(
        topK: 40,
        typicalP: 0.9,
        dryMultiplier: 0.8,
        keepAlive: '-1',
        contextChars: 24000,
        extraJson: const {'top_a': 0.5},
      );
      expect(changed.topK, 40);
      expect(changed.typicalP, 0.9);
      expect(changed.dryMultiplier, 0.8);
      expect(changed.keepAlive, '-1');
      expect(changed.contextChars, 24000);
      expect(changed.extraJson, {'top_a': 0.5});
      expect(changed.minP, 0.05);
      expect(changed.repeatLastN, 64);
      expect(changed.mirostat, 2);
      expect(changed.samplers, 'penalties;top_k');
      expect(changed.unknown, {'future': 1});
    });

    test(
      'an explicit null is «Predefinito del server»; leaving it out keeps',
      () {
        final cleared = base.copyWith(
          topK: null,
          minP: null,
          repeatLastN: null,
          mirostat: null,
          samplers: null,
          reasoningBudgetMessage: null,
          keepAlive: null,
        );
        expect(cleared.topK, isNull);
        expect(cleared.minP, isNull);
        expect(cleared.repeatLastN, isNull);
        expect(cleared.mirostat, isNull);
        expect(cleared.samplers, isNull);
        expect(cleared.reasoningBudgetMessage, isNull);
        expect(cleared.keepAlive, isNull);
        // The context is a number the agent always has, and the JSON an object.
        expect(cleared.contextChars, 90000);
        expect(cleared.extraJson, {'top_a': 0.2});
        expect(base.copyWith(contextChars: 8000).topK, 20);
      },
    );

    test('a whole number given for a decimal field is a decimal', () {
      expect(base.copyWith(minP: 1).minP, 1.0);
      expect(base.copyWith(xtcProbability: 0).xtcProbability, 0.0);
    });

    test('every field of the tuning is reachable and writes its own key', () {
      final all = const EngineTuning().copyWith(
        topK: 1,
        minP: 0.1,
        typicalP: 0.2,
        repeatPenalty: 1.1,
        repeatLastN: 2,
        dryMultiplier: 0.3,
        dryBase: 1.5,
        dryAllowedLength: 3,
        dryPenaltyLastN: 4,
        xtcProbability: 0.4,
        xtcThreshold: 0.1,
        topNSigma: 1.0,
        dynatempRange: 0.5,
        dynatempExponent: 1.0,
        mirostat: 1,
        mirostatTau: 5.0,
        mirostatEta: 0.1,
        samplers: 'top_k',
        reasoningBudgetMessage: 'x',
        keepAlive: '30m',
      );
      expect(
        _wire(all.toJson()).keys.toSet(),
        containsAll([
          'topK',
          'minP',
          'typicalP',
          'repeatPenalty',
          'repeatLastN',
          'dryMultiplier',
          'dryBase',
          'dryAllowedLength',
          'dryPenaltyLastN',
          'xtcProbability',
          'xtcThreshold',
          'topNSigma',
          'dynatempRange',
          'dynatempExponent',
          'mirostat',
          'mirostatTau',
          'mirostatEta',
          'samplers',
          'reasoningBudgetMessage',
          'keepAlive',
        ]),
      );
    });
  });

  group('ModelProfiles: an engine and the dialect', () {
    test('withEngine replaces one engine and nothing else', () {
      final json = _wire(ModelProfiles.defaults.toJson());
      json['futureTop'] = 1;
      (json['engines']! as Json)['futureEngine'] = {'x': 1};
      (json['profiles']! as Json)['futureProfile'] = {'y': 2};
      final base = ModelProfiles.fromJson(json);
      const tuning = EngineTuning(topK: 33, contextChars: 50000);
      final changed = base.withEngine(LocalAiBackend.ollama, tuning);
      expect(changed.engineFor(LocalAiBackend.ollama), same(tuning));
      for (final e in LocalAiBackend.values) {
        if (e == LocalAiBackend.ollama) continue;
        expect(changed.engineFor(e), same(base.engineFor(e)));
      }
      expect(changed.profiles, same(base.profiles));
      expect(changed.customDialect, base.customDialect);
      final out = _wire(changed.toJson());
      expect(out['futureTop'], 1);
      expect((out['engines']! as Json)['futureEngine'], {'x': 1});
      expect((out['profiles']! as Json)['futureProfile'], {'y': 2});
      expect(
        ModelProfiles.fromJson(out).engineFor(LocalAiBackend.ollama).topK,
        33,
      );
    });

    test('withCustomDialect changes the dialect and nothing else', () {
      final json = _wire(ModelProfiles.defaults.toJson());
      json['futureTop'] = 1;
      final base = ModelProfiles.fromJson(json);
      final changed = base.withCustomDialect(CustomDialect.llamacpp);
      expect(changed.customDialect, CustomDialect.llamacpp);
      expect(changed.profiles, same(base.profiles));
      expect(changed.engines, same(base.engines));
      final out = _wire(changed.toJson());
      expect(out['futureTop'], 1);
      expect(out['customDialect'], 'llamacpp');
    });
  });
}
