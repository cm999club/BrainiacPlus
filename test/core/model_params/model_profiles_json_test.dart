import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Json = Map<String, Object?>;

/// What a settings file holds after a trip through the disk.
Json _wire(Object? x) => jsonDecode(jsonEncode(x)) as Json;

Json _defaultsJson() => _wire(ModelProfiles.defaults.toJson());

Json _profile(Json root, String id) => (root['profiles']! as Json)[id]! as Json;

Json _call(Json root, String profile, String use) =>
    (_profile(root, profile)['calls']! as Json)[use]! as Json;

Json _engine(Json root, String id) => (root['engines']! as Json)[id]! as Json;

ModelProfiles _read(Json json) => ModelProfiles.fromJson(_wire(json));

ModelProfile _of(ModelProfiles p, ModelProfileId id) => p.profiles[id]!;

void main() {
  group('absent or unreadable', () {
    test('absent modelProfiles is defaults', () {
      for (final raw in <Object?>[
        null,
        'x',
        5,
        <Object?>[],
        <String, Object?>{},
      ]) {
        expect(
          _wire(ModelProfiles.fromJson(raw).toJson()),
          _defaultsJson(),
          reason: '$raw',
        );
      }
    });

    test('defaults write and read back identically', () {
      expect(_wire(_read(_defaultsJson()).toJson()), _defaultsJson());
    });

    test('a partial file keeps what it says and defaults the rest', () {
      final p = ModelProfiles.fromJson({
        'profiles': {
          'research': {'thinking': 'on'},
        },
      });
      expect(_of(p, ModelProfileId.research).thinking, ThinkingMode.on);
      // Nothing else of the research profile was said: today's numbers.
      expect(
        _of(
          p,
          ModelProfileId.research,
        ).calls[ModelUse.researchNote]!.answerTokens,
        const TokenLimit.limited(400),
      );
      expect(_of(p, ModelProfileId.chat).thinking, ThinkingMode.on);
      expect(p.engines.keys, containsAll(LocalAiBackend.values));
      expect(p.customDialect, CustomDialect.openai);
    });
  });

  group('the written markers', () {
    test('"unlimited" "none" "server" read and write', () {
      final json = _defaultsJson();
      _call(json, 'chat', 'chatReply')['answerTokens'] = 'unlimited';
      _call(json, 'chat', 'chatReply')['temperature'] = 'server';
      _profile(json, 'chat')['thinkingTokens'] = 'unlimited';
      _profile(json, 'chat')['timeLimitSec'] = 'none';
      _profile(json, 'chat')['seed'] = 'server';
      _profile(json, 'chat')['topP'] = 'server';

      final chat = _of(_read(json), ModelProfileId.chat);
      expect(
        chat.calls[ModelUse.chatReply]!.answerTokens,
        TokenLimit.unlimited,
      );
      expect(chat.calls[ModelUse.chatReply]!.temperature, isNull);
      expect(chat.thinkingTokens, TokenLimit.unlimited);
      expect(chat.timeLimit, isNull);
      expect(chat.seed, isNull);
      expect(chat.topP, isNull);

      // And back: a null is never written as a bare null.
      final back = _wire(_read(json).toJson());
      expect(_call(back, 'chat', 'chatReply')['answerTokens'], 'unlimited');
      expect(_call(back, 'chat', 'chatReply')['temperature'], 'server');
      expect(_profile(back, 'chat')['thinkingTokens'], 'unlimited');
      expect(_profile(back, 'chat')['timeLimitSec'], 'none');
      expect(_profile(back, 'chat')['seed'], 'server');
      expect(_profile(back, 'chat')['topP'], 'server');
    });

    test('a number is a number: seconds, minutes, tokens, degrees', () {
      final json = _defaultsJson();
      _profile(json, 'chat')['timeLimitSec'] = 1800;
      _profile(json, 'chat')['topP'] = 0.9;
      _profile(json, 'chat')['seed'] = 42;
      _profile(json, 'research')['researchCeilingMin'] = 30;
      _call(json, 'chat', 'chatReply')['answerTokens'] = 4096;

      final p = _read(json);
      expect(
        _of(p, ModelProfileId.chat).timeLimit,
        const Duration(minutes: 30),
      );
      expect(_of(p, ModelProfileId.chat).topP, 0.9);
      expect(_of(p, ModelProfileId.chat).seed, 42);
      expect(
        _of(p, ModelProfileId.research).researchCeiling,
        const Duration(minutes: 30),
      );
      expect(
        _of(p, ModelProfileId.chat).calls[ModelUse.chatReply]!.answerTokens,
        const TokenLimit.limited(4096),
      );
      final back = _wire(p.toJson());
      expect(_profile(back, 'chat')['timeLimitSec'], 1800);
      expect(_profile(back, 'research')['researchCeilingMin'], 30);
    });

    test('the effort has a marker too, and only low, medium, high', () {
      final json = _defaultsJson();
      _profile(json, 'agent')['effort'] = 'high';
      expect(
        _of(_read(json), ModelProfileId.agent).effort,
        ReasoningEffort.high,
      );
      _profile(json, 'agent')['effort'] = 'server';
      expect(_of(_read(json), ModelProfileId.agent).effort, isNull);
      // D17: «minimal» and «max» crash the Qwen template (a 500).
      for (final never in ['minimal', 'max', 'xhigh', 'none', 7, true]) {
        _profile(json, 'agent')['effort'] = never;
        expect(
          _of(_read(json), ModelProfileId.agent).effort,
          isNull,
          reason: '$never',
        );
      }
    });
  });

  group('null, missing or wrong type is the default, never unlimited', () {
    const bad = <Object?>[
      null,
      true,
      'abc',
      <Object?>[],
      <String, Object?>{'a': 1},
      1.5,
      -5,
      0,
      10,
      99999999,
    ];

    test('lengths come back to the field\'s own number', () {
      for (final value in bad) {
        final json = _defaultsJson();
        _call(json, 'chat', 'chatReply')['answerTokens'] = value;
        _profile(json, 'chat')['thinkingTokens'] = value;
        _call(json, 'research', 'researchNote')['answerTokens'] = value;
        final p = _read(json);
        final chat = _of(p, ModelProfileId.chat);
        expect(
          chat.calls[ModelUse.chatReply]!.answerTokens,
          const TokenLimit.limited(8192),
          reason: '$value',
        );
        expect(chat.thinkingTokens, const TokenLimit.limited(8192));
        expect(
          _of(
            p,
            ModelProfileId.research,
          ).calls[ModelUse.researchNote]!.answerTokens,
          const TokenLimit.limited(400),
        );
      }
    });

    test('an absent key is the default too', () {
      final json = _defaultsJson();
      _call(json, 'chat', 'chatReply').remove('answerTokens');
      _call(json, 'chat', 'chatReply').remove('temperature');
      _profile(json, 'chat').remove('thinkingTokens');
      _profile(json, 'quick').remove('timeLimitSec');
      final p = _read(json);
      expect(
        _of(p, ModelProfileId.chat).calls[ModelUse.chatReply]!.answerTokens,
        const TokenLimit.limited(8192),
      );
      expect(
        _of(p, ModelProfileId.chat).calls[ModelUse.chatReply]!.temperature,
        0.7,
      );
      expect(
        _of(p, ModelProfileId.chat).thinkingTokens,
        const TokenLimit.limited(8192),
      );
      expect(
        _of(p, ModelProfileId.quick).timeLimit,
        const Duration(seconds: 90),
      );
    });

    test('a time limit that is not readable is not «Nessuno»', () {
      for (final value in <Object?>[
        null,
        true,
        'abc',
        'unlimited',
        -5,
        0,
        10,
        29,
        21601,
        1.5,
      ]) {
        final json = _defaultsJson();
        _profile(json, 'quick')['timeLimitSec'] = value;
        expect(
          _of(_read(json), ModelProfileId.quick).timeLimit,
          const Duration(seconds: 90),
          reason: '$value',
        );
      }
      final json = _defaultsJson();
      _profile(json, 'research')['researchCeilingMin'] = 4;
      expect(
        _of(_read(json), ModelProfileId.research).researchCeiling,
        const Duration(minutes: 15),
      );
      _profile(json, 'research')['researchCeilingMin'] = 121;
      expect(
        _of(_read(json), ModelProfileId.research).researchCeiling,
        const Duration(minutes: 15),
      );
    });

    test('a temperature that is not readable is today\'s, not «server»', () {
      for (final value in <Object?>[
        null,
        true,
        'abc',
        'none',
        'unlimited',
        -0.1,
        2.01,
        <Object?>[],
      ]) {
        final json = _defaultsJson();
        _call(json, 'chat', 'chatReply')['temperature'] = value;
        expect(
          _of(
            _read(json),
            ModelProfileId.chat,
          ).calls[ModelUse.chatReply]!.temperature,
          0.7,
          reason: '$value',
        );
      }
      final json = _defaultsJson();
      _call(json, 'chat', 'chatReply')['temperature'] = 0;
      expect(
        _of(
          _read(json),
          ModelProfileId.chat,
        ).calls[ModelUse.chatReply]!.temperature,
        0.0,
      );
      _call(json, 'chat', 'chatReply')['temperature'] = 2;
      expect(
        _of(
          _read(json),
          ModelProfileId.chat,
        ).calls[ModelUse.chatReply]!.temperature,
        2.0,
      );
    });

    test('out of range is the default, field by field', () {
      final json = _defaultsJson();
      final chat = _profile(json, 'chat');
      chat['topP'] = 0.01; // floor 0.05
      chat['seed'] = 0; // floor 1
      chat['presencePenalty'] = 2.5;
      chat['frequencyPenalty'] = -2.5;
      chat['historyMessages'] = 1; // floor 2
      final p = _of(_read(json), ModelProfileId.chat);
      expect(p.topP, isNull);
      expect(p.seed, isNull);
      expect(p.presencePenalty, isNull);
      expect(p.frequencyPenalty, isNull);
      expect(p.historyMessages, 10);

      chat['topP'] = 1;
      chat['seed'] = 2147483647;
      chat['presencePenalty'] = -2;
      chat['frequencyPenalty'] = 2;
      chat['historyMessages'] = 50;
      final edge = _of(_read(json), ModelProfileId.chat);
      expect(edge.topP, 1.0);
      expect(edge.seed, 2147483647);
      expect(edge.presencePenalty, -2.0);
      expect(edge.frequencyPenalty, 2.0);
      expect(edge.historyMessages, 50);

      chat['historyMessages'] = 51;
      expect(_of(_read(json), ModelProfileId.chat).historyMessages, 10);
    });

    test('wrong enum names are the default', () {
      final json = _defaultsJson();
      _profile(json, 'research')['thinking'] = 'maybe';
      _call(json, 'research', 'researchCompose')['thinking'] = 7;
      json['customDialect'] = 'vllm';
      final p = _read(json);
      expect(_of(p, ModelProfileId.research).thinking, ThinkingMode.off);
      expect(
        _of(
          p,
          ModelProfileId.research,
        ).calls[ModelUse.researchCompose]!.thinking,
        isNull,
      );
      expect(p.customDialect, CustomDialect.openai);
    });

    test('stop words: up to four of up to 32 characters, else none', () {
      final json = _defaultsJson();
      _profile(json, 'chat')['stop'] = ['###', 'END'];
      expect(_of(_read(json), ModelProfileId.chat).stop, ['###', 'END']);
      for (final value in <Object?>[
        ['1', '2', '3', '4', '5'],
        ['x' * 33],
        ['ok', 3],
        [''],
        'END',
        null,
      ]) {
        _profile(json, 'chat')['stop'] = value;
        expect(
          _of(_read(json), ModelProfileId.chat).stop,
          isEmpty,
          reason: '$value',
        );
      }
    });
  });

  group('per-use calls', () {
    test('a profile holds exactly its own uses', () {
      final p = ModelProfiles.defaults;
      expect(_of(p, ModelProfileId.chat).calls.keys, [ModelUse.chatReply]);
      expect(_of(p, ModelProfileId.agent).calls.keys, [ModelUse.agentStep]);
      expect(_of(p, ModelProfileId.background).calls.keys, [
        ModelUse.backgroundStep,
        ModelUse.teamPlanner,
        ModelUse.teamSynthesis,
      ]);
      expect(_of(p, ModelProfileId.research).calls.keys, [
        ModelUse.researchQuestions,
        ModelUse.researchNote,
        ModelUse.researchCompose,
        ModelUse.researchAudit,
        ModelUse.researchContext,
      ]);
      expect(_of(p, ModelProfileId.quick).calls.keys, [
        ModelUse.architect,
        ModelUse.automationAssistant,
        ModelUse.machineExpert,
        ModelUse.newsDigest,
        ModelUse.historyExplainer,
      ]);
      for (final use in ModelUse.values) {
        expect(
          _of(p, use.profile).calls.containsKey(use),
          isTrue,
          reason: '$use',
        );
      }
    });

    test('a use filed under the wrong profile is dropped', () {
      final json = _defaultsJson();
      (_profile(json, 'chat')['calls']! as Json)['agentStep'] = {
        'answerTokens': 100,
      };
      final p = _read(json);
      expect(_of(p, ModelProfileId.chat).calls.keys, [ModelUse.chatReply]);
      expect(
        ((_wire(p.toJson())['profiles']! as Json)['chat']! as Json)['calls'],
        isNot(contains('agentStep')),
      );
    });

    test('a research profile saved before the audit and context rows existed '
        'keeps the user\'s rows and gets those two at their defaults', () {
      final json = _defaultsJson();
      final calls = _profile(json, 'research')['calls']! as Json;
      calls
        ..remove('researchAudit')
        ..remove('researchContext');
      _call(json, 'research', 'researchCompose')['answerTokens'] = 2000;
      final research = _of(_read(json), ModelProfileId.research);
      expect(
        research.calls[ModelUse.researchCompose]!.answerTokens,
        const TokenLimit.limited(2000),
      );
      expect(
        research.calls[ModelUse.researchAudit]!.answerTokens,
        const TokenLimit.limited(3000),
      );
      expect(research.calls[ModelUse.researchAudit]!.temperature, 0.1);
      expect(
        research.calls[ModelUse.researchContext]!.answerTokens,
        const TokenLimit.limited(600),
      );
      expect(research.calls[ModelUse.researchContext]!.temperature, 0.1);
    });

    test('a corrupt call costs only itself', () {
      final json = _defaultsJson();
      (_profile(json, 'research')['calls']! as Json)['researchNote'] = 'oops';
      _call(json, 'research', 'researchCompose')['answerTokens'] = 2000;
      final research = _of(_read(json), ModelProfileId.research);
      expect(
        research.calls[ModelUse.researchNote]!.answerTokens,
        const TokenLimit.limited(400),
      );
      expect(
        research.calls[ModelUse.researchCompose]!.answerTokens,
        const TokenLimit.limited(2000),
      );
    });
  });

  group('changing the reasoning of one profile keeps everything else', () {
    /// A file with something unknown at every level the change passes
    /// through, and a row with a reasoning of its own.
    Json withUnknowns() {
      final json = _defaultsJson();
      json['futureTop'] = 'x';
      (json['profiles']! as Json)['newerProfile'] = {'a': 1};
      final research = _profile(json, 'research');
      research['futureKey'] = [1, 2];
      (research['calls']! as Json)['futureUse'] = {'answerTokens': 5};
      _call(json, 'research', 'researchCompose')['thinking'] = 'on';
      return json;
    }

    test('copyWith changes the reasoning and nothing else of the profile', () {
      final research = _of(_read(withUnknowns()), ModelProfileId.research);
      final changed = research.copyWith(thinking: ThinkingMode.on);
      expect(changed.thinking, ThinkingMode.on);
      expect(_wire(changed.toJson()), {
        ..._wire(research.toJson()),
        'thinking': 'on',
      });
    });

    test('copyWith with nothing to change is the same profile', () {
      final research = _of(_read(withUnknowns()), ModelProfileId.research);
      expect(_wire(research.copyWith().toJson()), _wire(research.toJson()));
    });

    test('withProfile replaces that profile only; the others and every '
        'unknown key stay', () {
      final p = _read(withUnknowns());
      final research = _of(p, ModelProfileId.research);
      final changed = p.withProfile(
        ModelProfileId.research,
        research.copyWith(thinking: ThinkingMode.on),
      );
      final want = _wire(p.toJson());
      _profile(want, 'research')['thinking'] = 'on';
      expect(_wire(changed.toJson()), want);
      expect(want['futureTop'], 'x');
      expect(_profile(want, 'newerProfile'), {'a': 1});
      expect(
        changed.profileFor(ModelProfileId.chat),
        same(p.profileFor(ModelProfileId.chat)),
      );
    });
  });

  group('one corrupt profile keeps the others', () {
    test('a profile that is not an object is its default', () {
      final json = _defaultsJson();
      (json['profiles']! as Json)['chat'] = 'garbage';
      _profile(json, 'agent')['thinkingTokens'] = 2048;
      final p = _read(json);
      expect(
        _wire(_of(p, ModelProfileId.chat).toJson()),
        _wire(ModelProfiles.defaults.profiles[ModelProfileId.chat]!.toJson()),
      );
      expect(
        _of(p, ModelProfileId.agent).thinkingTokens,
        const TokenLimit.limited(2048),
      );
    });

    test('profiles, calls or engines that are not objects are defaults', () {
      for (final key in ['profiles', 'engines']) {
        final json = _defaultsJson();
        json[key] = [1, 2, 3];
        expect(_wire(_read(json).toJson()), _defaultsJson(), reason: key);
      }
      final json = _defaultsJson();
      _profile(json, 'research')['calls'] = 'nope';
      expect(_wire(_read(json).toJson()), _defaultsJson());
    });

    test('an unknown profile id does not cost the known ones', () {
      final json = _defaultsJson();
      (json['profiles']! as Json)['ghost'] = {'thinking': 'on'};
      _profile(json, 'quick')['thinkingTokens'] = 4096;
      final p = _read(json);
      expect(p.profiles.keys, ModelProfileId.values);
      expect(
        _of(p, ModelProfileId.quick).thinkingTokens,
        const TokenLimit.limited(4096),
      );
    });
  });

  group('the agent tools', () {
    test('only Agente and Sfondo e team carry them', () {
      final p = ModelProfiles.defaults;
      expect(_of(p, ModelProfileId.agent).tools, isNotNull);
      expect(_of(p, ModelProfileId.background).tools, isNotNull);
      for (final id in [
        ModelProfileId.chat,
        ModelProfileId.research,
        ModelProfileId.quick,
      ]) {
        expect(_of(p, id).tools, isNull, reason: '$id');
      }
    });

    test('codeMapTool without brief is false', () {
      final json = _defaultsJson();
      final tools = _profile(json, 'agent')['tools']! as Json;
      tools['codeMapBrief'] = false;
      tools['codeMapTool'] = true;
      final read = _of(_read(json), ModelProfileId.agent).tools!;
      expect(read.codeMapBrief, isFalse);
      expect(read.codeMapTool, isFalse);

      tools['codeMapBrief'] = true;
      final both = _of(_read(json), ModelProfileId.agent).tools!;
      expect(both.codeMapBrief, isTrue);
      expect(both.codeMapTool, isTrue);
    });

    test('a switch that is not a boolean is the default', () {
      final json = _defaultsJson();
      final tools = _profile(json, 'agent')['tools']! as Json;
      tools['nativeToolCalls'] = 'yes';
      tools['codeMapApi'] = 1;
      tools['plannerMap'] = null;
      final read = _of(_read(json), ModelProfileId.agent).tools!;
      expect(read.nativeToolCalls, isTrue);
      expect(read.codeMapApi, isFalse);
      expect(read.plannerMap, isTrue);
    });

    test(
      'a profile without tools gets the defaults\' when one is expected',
      () {
        final json = _defaultsJson();
        _profile(json, 'background').remove('tools');
        final read = _of(_read(json), ModelProfileId.background).tools;
        expect(read, isNotNull);
        expect(read!.nativeToolCalls, isTrue);
      },
    );
  });

  group('fields that belong to one profile', () {
    test('on the wrong profile they are dropped, not kept', () {
      final json = _defaultsJson();
      _profile(json, 'chat')['researchCeilingMin'] = 30;
      _profile(json, 'chat')['tools'] = {'nativeToolCalls': false};
      _profile(json, 'research')['historyMessages'] = 20;
      _profile(json, 'quick')['tools'] = {'nativeToolCalls': false};
      final p = _read(json);
      expect(_of(p, ModelProfileId.chat).researchCeiling, isNull);
      expect(_of(p, ModelProfileId.chat).tools, isNull);
      expect(_of(p, ModelProfileId.research).historyMessages, isNull);
      expect(_of(p, ModelProfileId.quick).tools, isNull);

      final back = _wire(p.toJson());
      expect(_profile(back, 'chat').containsKey('researchCeilingMin'), isFalse);
      expect(_profile(back, 'chat').containsKey('tools'), isFalse);
      expect(
        _profile(back, 'research').containsKey('historyMessages'),
        isFalse,
      );
      expect(_profile(back, 'quick').containsKey('tools'), isFalse);
      expect(_profile(back, 'chat')['historyMessages'], 10);
      expect(_profile(back, 'research')['researchCeilingMin'], 15);
    });
  });

  group('the engines', () {
    test('every engine has a tuning, the context is 120 000 on Qwen only', () {
      final e = ModelProfiles.defaults.engines;
      expect(e.keys, unorderedEquals(LocalAiBackend.values));
      expect(e[LocalAiBackend.llamacpp]!.contextChars, 120000);
      expect(e[LocalAiBackend.ollama]!.contextChars, 24000);
      expect(e[LocalAiBackend.ds4]!.contextChars, 24000);
      expect(e[LocalAiBackend.custom]!.contextChars, 24000);
      for (final t in e.values) {
        expect(t.topK, isNull);
        expect(t.extraJson, isEmpty);
        expect(t.keepAlive, isNull);
      }
    });

    test('reads what it knows and defaults what is out of range', () {
      final json = _defaultsJson();
      _engine(json, 'llamacpp')
        ..['topK'] = 40
        ..['minP'] = 0.05
        ..['typicalP'] = 0.9
        ..['repeatPenalty'] = 1.1
        ..['repeatLastN'] = 64
        ..['dryMultiplier'] = 0.8
        ..['dryBase'] = 1.75
        ..['dryAllowedLength'] = 2
        ..['dryPenaltyLastN'] = 256
        ..['xtcProbability'] = 0.5
        ..['xtcThreshold'] = 0.1
        ..['topNSigma'] = 1.5
        ..['dynatempRange'] = 0.5
        ..['dynatempExponent'] = 1
        ..['mirostat'] = 2
        ..['mirostatTau'] = 5
        ..['mirostatEta'] = 0.1
        ..['samplers'] = 'top_k;top_p;temperature'
        ..['reasoningBudgetMessage'] = 'Basta così.'
        ..['contextChars'] = 200000
        ..['extraJson'] = {'n_probs': 3};
      _engine(json, 'ollama')['keepAlive'] = '30m';
      final p = _read(json);
      final q = p.engines[LocalAiBackend.llamacpp]!;
      expect(q.topK, 40);
      expect(q.minP, 0.05);
      expect(q.typicalP, 0.9);
      expect(q.repeatPenalty, 1.1);
      expect(q.repeatLastN, 64);
      expect(q.dryMultiplier, 0.8);
      expect(q.dryBase, 1.75);
      expect(q.dryAllowedLength, 2);
      expect(q.dryPenaltyLastN, 256);
      expect(q.xtcProbability, 0.5);
      expect(q.xtcThreshold, 0.1);
      expect(q.topNSigma, 1.5);
      expect(q.dynatempRange, 0.5);
      expect(q.dynatempExponent, 1.0);
      expect(q.mirostat, 2);
      expect(q.mirostatTau, 5.0);
      expect(q.mirostatEta, 0.1);
      expect(q.samplers, 'top_k;top_p;temperature');
      expect(q.reasoningBudgetMessage, 'Basta così.');
      expect(q.contextChars, 200000);
      expect(q.extraJson, {'n_probs': 3});
      expect(p.engines[LocalAiBackend.ollama]!.keepAlive, '30m');

      // Every number below is outside its interval (or the wrong type).
      _engine(json, 'llamacpp')
        ..['topK'] = 201
        ..['minP'] = 1.5
        ..['typicalP'] = 0.01
        ..['repeatPenalty'] = 0.5
        ..['repeatLastN'] =
            -1 // b11081 answers 400
        ..['dryMultiplier'] = 3
        ..['dryBase'] =
            0.5 // < 1 falls back silently to 1.75 server side
        ..['dryAllowedLength'] = 0
        ..['dryPenaltyLastN'] = -1
        ..['xtcProbability'] = 2
        ..['xtcThreshold'] = 0.9
        ..['topNSigma'] = 9
        ..['dynatempRange'] = 5
        ..['dynatempExponent'] = 0
        ..['mirostat'] = 3
        ..['mirostatTau'] = 11
        ..['mirostatEta'] = 2
        ..['samplers'] = 7
        ..['reasoningBudgetMessage'] = 7
        ..['contextChars'] = 100
        ..['extraJson'] = 'not an object';
      _engine(json, 'ollama')['keepAlive'] = 'forever';
      final d = _read(json);
      final dq = d.engines[LocalAiBackend.llamacpp]!;
      expect(dq.topK, isNull);
      expect(dq.minP, isNull);
      expect(dq.typicalP, isNull);
      expect(dq.repeatPenalty, isNull);
      expect(dq.repeatLastN, isNull);
      expect(dq.dryMultiplier, isNull);
      expect(dq.dryBase, isNull);
      expect(dq.dryAllowedLength, isNull);
      expect(dq.dryPenaltyLastN, isNull);
      expect(dq.xtcProbability, isNull);
      expect(dq.xtcThreshold, isNull);
      expect(dq.topNSigma, isNull);
      expect(dq.dynatempRange, isNull);
      expect(dq.dynatempExponent, isNull);
      expect(dq.mirostat, isNull);
      expect(dq.mirostatTau, isNull);
      expect(dq.mirostatEta, isNull);
      expect(dq.samplers, isNull);
      expect(dq.reasoningBudgetMessage, isNull);
      expect(dq.contextChars, 120000);
      expect(dq.extraJson, isEmpty);
      expect(d.engines[LocalAiBackend.ollama]!.keepAlive, isNull);
    });

    test('the samplers list has at most twelve entries', () {
      final json = _defaultsJson();
      _engine(json, 'llamacpp')['samplers'] = List.filled(
        12,
        'top_k',
      ).join(';');
      expect(_read(json).engines[LocalAiBackend.llamacpp]!.samplers, isNotNull);
      _engine(json, 'llamacpp')['samplers'] = List.filled(
        13,
        'top_k',
      ).join(';');
      expect(_read(json).engines[LocalAiBackend.llamacpp]!.samplers, isNull);
    });

    test('the extra JSON is an object of at most 4 KB', () {
      final json = _defaultsJson();
      _engine(json, 'custom')['extraJson'] = {'a': 'x' * 4000};
      expect(_read(json).engines[LocalAiBackend.custom]!.extraJson.keys, ['a']);
      _engine(json, 'custom')['extraJson'] = {'a': 'x' * 4100};
      expect(_read(json).engines[LocalAiBackend.custom]!.extraJson, isEmpty);
    });

    test('keep-alive takes only the five choices of the screen', () {
      final json = _defaultsJson();
      for (final ok in ['0', '5m', '30m', '1h', '-1']) {
        _engine(json, 'ollama')['keepAlive'] = ok;
        expect(_read(json).engines[LocalAiBackend.ollama]!.keepAlive, ok);
      }
      _engine(json, 'ollama')['keepAlive'] = '2h';
      expect(_read(json).engines[LocalAiBackend.ollama]!.keepAlive, isNull);
    });

    // A reader turn asks Ollama for 2 minutes (phase 3 of the images): a
    // value of that turn, never a choice of «Avanzato». One written to the
    // file anyway reads back as what was there before, or the screen's menu
    // would hold a value it does not list.
    test('a reader turn\'s keep-alive never comes back from the file', () {
      final json = _defaultsJson();
      _engine(json, 'ollama')['keepAlive'] = ParamLimits.readerKeepAlive;
      expect(_read(json).engines[LocalAiBackend.ollama]!.keepAlive, isNull);
      final saved = EngineTuning.fromJson({
        'keepAlive': ParamLimits.readerKeepAlive,
      }, const EngineTuning(keepAlive: '30m'));
      expect(saved.keepAlive, '30m');
      expect(ParamLimits.keepAliveChoices, {'0', '5m', '30m', '1h', '-1'});
    });

    test('an unknown engine id is kept for a newer build', () {
      final json = _defaultsJson();
      (json['engines']! as Json)['tpu'] = {'topK': 1};
      final p = _read(json);
      expect(p.engines.keys, unorderedEquals(LocalAiBackend.values));
      expect(_wire(p.toJson()), json);
    });
  });

  group('round-trips with unknown keys at every level', () {
    test('what a newer build wrote survives this build\'s save', () {
      final json = _defaultsJson();
      json['futureTop'] = {
        'a': [1, 2],
      };
      (json['profiles']! as Json)['ghost'] = {'thinking': 'on', 'x': 1};
      (json['engines']! as Json)['tpu'] = {'topK': 1};
      _engine(json, 'llamacpp')['futureEngineKnob'] = 'zeta';
      _profile(json, 'chat')['futureProfileKnob'] = [1, 2, 3];
      (_profile(json, 'chat')['calls']! as Json)['ghostUse'] = {
        'answerTokens': 9,
      };
      _call(json, 'chat', 'chatReply')['futureCallKnob'] = true;
      (_profile(json, 'agent')['tools']! as Json)['futureTool'] = 'x';

      final back = _wire(_read(json).toJson());
      expect(back, json);
      expect(back['futureTop'], {
        'a': [1, 2],
      });
      expect((back['profiles']! as Json)['ghost'], {'thinking': 'on', 'x': 1});
      expect((back['engines']! as Json)['tpu'], {'topK': 1});
      expect(_engine(back, 'llamacpp')['futureEngineKnob'], 'zeta');
      expect(_profile(back, 'chat')['futureProfileKnob'], [1, 2, 3]);
      expect((_profile(back, 'chat')['calls']! as Json)['ghostUse'], {
        'answerTokens': 9,
      });
      expect(_call(back, 'chat', 'chatReply')['futureCallKnob'], true);
      expect((_profile(back, 'agent')['tools']! as Json)['futureTool'], 'x');
    });

    test('a key this build knows is never shadowed by an unknown copy', () {
      final json = _defaultsJson();
      _profile(json, 'chat')['thinking'] = 'off';
      final p = _read(json);
      expect(_of(p, ModelProfileId.chat).thinking, ThinkingMode.off);
      expect(_profile(_wire(p.toJson()), 'chat')['thinking'], 'off');
      expect(_of(p, ModelProfileId.chat).unknown, isEmpty);
    });

    test('the version is written', () {
      expect(_defaultsJson()['v'], 1);
    });
  });
}
