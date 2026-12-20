import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/engine_advanced.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_text.dart';
import 'package:flutter_test/flutter_test.dart';

/// The space that does not break a line: a number and its unit stay
/// together («5 min», «≈ 90 s»).
const _n = '\u00A0';

void main() {
  group('numbers as the screen says them', () {
    test('tokens have a space between thousands that does not break', () {
      expect(formatTokens(16384), '16 384');
      expect(formatTokens(600), '600');
      expect(formatTokens(262144), '262 144');
      expect(formatTokens(1000000), '1 000 000');
    });

    test('decimals use the comma and drop a useless zero', () {
      expect(formatDecimal(0.7), '0,7');
      expect(formatDecimal(0.05), '0,05');
      expect(formatDecimal(1), '1');
      expect(formatDecimal(2.0), '2');
      expect(formatDecimal(-0.5), '-0,5');
      expect(formatDecimal(0.30000000000000004), '0,3');
      expect(formatDecimal(1.0 / 3, maxDecimals: 3), '0,333');
    });

    test('a number is read with a comma or a dot, and only as a number', () {
      expect(parseDecimal('0,7'), 0.7);
      expect(parseDecimal('0.7'), 0.7);
      expect(parseDecimal(' 1 '), 1);
      expect(parseDecimal('-0,5'), -0.5);
      expect(parseDecimal(''), isNull);
      expect(parseDecimal('abc'), isNull);
      expect(parseDecimal('1,2,3'), isNull);
      expect(parseDecimal('NaN'), isNull);
      expect(parseDecimal('Infinity'), isNull);
    });
  });

  group('how long', () {
    test('an estimate is rounded to the minute', () {
      expect(formatEstimate(const Duration(seconds: 12)), '12${_n}s');
      expect(formatEstimate(const Duration(seconds: 328)), '5${_n}min');
      expect(formatEstimate(const Duration(seconds: 1310)), '22${_n}min');
      expect(formatEstimate(const Duration(seconds: 775)), '13${_n}min');
      expect(
        formatEstimate(const Duration(seconds: 6827)),
        '1${_n}h${_n}54${_n}min',
      );
      expect(
        formatEstimate(const Duration(seconds: 41667)),
        '11${_n}h${_n}34${_n}min',
      );
      expect(
        formatEstimate(const Duration(seconds: 16153)),
        '4${_n}h${_n}29${_n}min',
      );
      expect(formatEstimate(const Duration(minutes: 60)), '1${_n}h');
      // 59 min 40 s is an hour, not «60 min».
      expect(formatEstimate(const Duration(seconds: 3580)), '1${_n}h');
    });

    test('an estimate that the time limit capped is never rounded past it', () {
      const ninety = Duration(seconds: 90);
      // «≈ 2 min» next to «tempo massimo 90 s» would say two things.
      expect(formatEstimate(ninety, cap: ninety), '90${_n}s');
      expect(
        formatEstimate(
          const Duration(seconds: 150),
          cap: const Duration(seconds: 150),
        ),
        '2${_n}min${_n}30${_n}s',
      );
      // Rounding up from below the limit must not carry it over either.
      expect(
        formatEstimate(
          const Duration(seconds: 95),
          cap: const Duration(seconds: 100),
        ),
        '100${_n}s',
      );
      // Under its limit, or with none, the estimate is rounded as ever.
      expect(
        formatEstimate(
          const Duration(seconds: 328),
          cap: const Duration(minutes: 30),
        ),
        '5${_n}min',
      );
      expect(formatEstimate(ninety), '2${_n}min');
    });

    test('a limit is said as it was set', () {
      expect(formatLimit(const Duration(seconds: 90)), '90${_n}s');
      expect(formatLimit(const Duration(seconds: 30)), '30${_n}s');
      expect(formatLimit(const Duration(minutes: 1)), '1${_n}min');
      expect(formatLimit(const Duration(minutes: 5)), '5${_n}min');
      expect(formatLimit(const Duration(hours: 1)), '1${_n}h');
      expect(formatLimit(const Duration(hours: 2)), '2${_n}h');
      expect(
        formatLimit(const Duration(minutes: 90)),
        '1${_n}h${_n}30${_n}min',
      );
      expect(formatLimit(const Duration(minutes: 45)), '45${_n}min');
    });

    // «… 1 024 token ≈ 90» / «s · tempo massimo 90 s»: the summary of
    // «Strumenti rapidi» went to a new line between the number and its unit,
    // in the page's 712 px column at every window width.
    test('a number and its unit, and «≈» and its figure, never part', () {
      for (final d in const [
        Duration(seconds: 12),
        Duration(seconds: 90),
        Duration(seconds: 150),
        Duration(minutes: 5),
        Duration(minutes: 90),
        Duration(hours: 2),
        Duration(seconds: 6827),
      ]) {
        for (final text in [
          formatEstimate(d),
          formatEstimate(d, cap: d),
          formatLimit(d),
          formatApprox(d),
        ]) {
          expect(text, isNot(contains(' ')), reason: '$d: «$text»');
        }
      }
      expect(formatApprox(const Duration(seconds: 90)), '≈${_n}2${_n}min');
      expect(
        formatApprox(
          const Duration(seconds: 90),
          cap: const Duration(seconds: 90),
        ),
        '≈${_n}90${_n}s',
      );
    });

    test('what is typed for «Altro…»: a bare number is minutes', () {
      expect(parseDurationInput('45'), const Duration(minutes: 45));
      expect(parseDurationInput('45 min'), const Duration(minutes: 45));
      expect(parseDurationInput('45m'), const Duration(minutes: 45));
      expect(parseDurationInput('90 s'), const Duration(seconds: 90));
      expect(parseDurationInput('90s'), const Duration(seconds: 90));
      expect(parseDurationInput('2 h'), const Duration(hours: 2));
      expect(parseDurationInput('2h'), const Duration(hours: 2));
      expect(parseDurationInput('1,5 h'), const Duration(minutes: 90));
      expect(parseDurationInput('1.5h'), const Duration(minutes: 90));
      expect(parseDurationInput(' 10 MIN '), const Duration(minutes: 10));
      expect(parseDurationInput('1 h 30'), isNull);
      expect(parseDurationInput(''), isNull);
      expect(parseDurationInput('abc'), isNull);
      expect(parseDurationInput('-5'), isNull);
      expect(parseDurationInput('0'), isNull);
      expect(parseDurationInput('5 giorni'), isNull);
    });
  });

  group('the words of the profiles and of the engines', () {
    // Chi risponde ai compiti in sfondo si sceglie nella scheda Agente: la
    // descrizione dice il percorso intero, non solo il nome della sezione.
    test('«Sfondo e team» says where its models are chosen', () {
      expect(
        profileDescription(ModelProfileId.background),
        endsWith('Chi risponde lo scegli in $kSettingsAgentModels.'),
      );
      expect(
        kSettingsAgentModels,
        'Impostazioni → Agente → Modelli per agente',
      );
    });

    test('every profile and every use has a name', () {
      for (final id in ModelProfileId.values) {
        expect(profileLabel(id), isNotEmpty);
        expect(profileDescription(id), isNotEmpty);
        expect(summaryUses(id), isNotEmpty);
        for (final use in summaryUses(id)) {
          expect(use.profile, id);
        }
      }
      for (final use in ModelUse.values) {
        expect(useLabel(use), isNotEmpty, reason: use.name);
      }
      expect(profileLabel(ModelProfileId.background), 'Sfondo e team');
      expect(profileLabel(ModelProfileId.quick), 'Strumenti rapidi');
      expect(useLabel(ModelUse.researchCompose), 'Testo proposto');
    });

    test('the summary reads the uses of the spec, not the audit', () {
      expect(summaryUses(ModelProfileId.research), [
        ModelUse.researchQuestions,
        ModelUse.researchNote,
        ModelUse.researchCompose,
      ]);
      expect(summaryUses(ModelProfileId.background), [
        ModelUse.backgroundStep,
        ModelUse.teamPlanner,
        ModelUse.teamSynthesis,
      ]);
    });

    test('engines have a short name', () {
      expect(engineShortName(LocalAiBackend.llamacpp), 'Qwen');
      expect(engineShortName(LocalAiBackend.ds4), 'DS4');
      expect(engineShortName(LocalAiBackend.ollama), 'Ollama');
      expect(engineShortName(LocalAiBackend.custom), 'Personalizzato');
    });
  });

  group('a reasoning that differs from its profile', () {
    ModelProfile research() =>
        ModelProfiles.defaults.profileFor(ModelProfileId.research);

    test('the defaults have none', () {
      expect(thinkingExceptions(research()), isNull);
    });

    test('names the rows that think differently, grouped by what they do', () {
      var p = research();
      p = p.withCall(
        ModelUse.researchCompose,
        p.calls[ModelUse.researchCompose]!.copyWith(thinking: ThinkingMode.on),
      );
      expect(thinkingExceptions(p), 'acceso nel testo proposto');

      p = p.withCall(
        ModelUse.researchContext,
        p.calls[ModelUse.researchContext]!.copyWith(thinking: ThinkingMode.on),
      );
      expect(
        thinkingExceptions(p),
        'acceso nel testo proposto e nel contesto delle fonti',
      );

      final on = p.copyWith(thinking: ThinkingMode.on);
      final off = on.withCall(
        ModelUse.researchNote,
        on.calls[ModelUse.researchNote]!.copyWith(thinking: ThinkingMode.off),
      );
      // The two that already follow the profile are not exceptions.
      expect(thinkingExceptions(off), 'spento nelle note');
    });

    test('a row that says what the profile says is not an exception', () {
      final p = research();
      final same = p.withCall(
        ModelUse.researchNote,
        p.calls[ModelUse.researchNote]!.copyWith(thinking: ThinkingMode.off),
      );
      expect(thinkingExceptions(same), isNull);
    });
  });

  group('«JSON extra»', () {
    test('an empty field is an empty object: it says nothing', () {
      for (final text in ['', '   ', '\n']) {
        final r = validateExtraJson(text);
        expect(r.error, isNull, reason: '«$text»');
        expect(r.value, isEmpty);
      }
    });

    test('an object is read as it is, nested values and all', () {
      final r = validateExtraJson(' {"top_a": 0.2, "x": [1, {"y": null}]} ');
      expect(r.error, isNull);
      expect(r.value, {
        'top_a': 0.2,
        'x': [
          1,
          {'y': null},
        ],
      });
    });

    test('anything that is not an object has the one message', () {
      const message = 'Deve essere un oggetto JSON, per esempio {"top_k": 40}';
      for (final text in ['[1]', '5', '"a"', 'true', 'null', '{', 'nope']) {
        final r = validateExtraJson(text);
        expect(r.error, message, reason: text);
        expect(r.value, isNull);
      }
    });

    test('a key the app decides is refused by name', () {
      expect(
        validateExtraJson('{"top_k": 1, "model": "x"}').error,
        '"model" è riservata: la decide l\'app',
      );
      expect(
        validateExtraJson('{"max_tokens": 5}').error,
        '"max_tokens" è riservata: la decide l\'app',
      );
      // Only at the top: a nested key of that name is the server's business.
      expect(validateExtraJson('{"x": {"model": 1}}').error, isNull);
    });

    test('four kilobytes at most, counted in bytes', () {
      final fits = '{"x": "${'a' * (ParamLimits.extraJsonMaxBytes - 9)}"}';
      expect(validateExtraJson(fits).error, isNull);
      final tooBig = '{"x": "${'a' * ParamLimits.extraJsonMaxBytes}"}';
      expect(validateExtraJson(tooBig).error, 'Fino a 4 KB');
      // Four thousand letters with an accent are eight thousand bytes.
      final accents = '{"x": "${'è' * 2100}"}';
      expect(validateExtraJson(accents).error, 'Fino a 4 KB');
    });

    test('the four kilobytes are the stored object\'s, not the typed text\'s: '
        'an object that fits compactly is not refused for its indentation', () {
      // What the field shows is the object indented by two; what is saved,
      // and what EngineTuning.fromJson checks, is the compact form.
      final map = {for (var i = 0; i < 350; i++) 'k$i': i};
      final compact = utf8.encode(jsonEncode(map)).length;
      final shown = const JsonEncoder.withIndent('  ').convert(map);
      expect(compact, lessThanOrEqualTo(ParamLimits.extraJsonMaxBytes));
      expect(
        utf8.encode(shown).length,
        greaterThan(ParamLimits.extraJsonMaxBytes),
        reason: 'the case needs an object only its indentation makes too big',
      );

      final r = validateExtraJson(shown);

      expect(r.error, isNull);
      expect(r.value, map);
    });

    test('an object over four kilobytes compactly is refused, however it is '
        'written', () {
      final map = {for (var i = 0; i < 600; i++) 'k$i': i};
      expect(
        utf8.encode(jsonEncode(map)).length,
        greaterThan(ParamLimits.extraJsonMaxBytes),
      );
      for (final text in [
        jsonEncode(map),
        const JsonEncoder.withIndent('  ').convert(map),
      ]) {
        final r = validateExtraJson(text);
        expect(r.error, 'Fino a 4 KB');
        expect(r.value, isNull);
      }
    });

    test('the typed text is bounded too, so parsing it stays cheap', () {
      final padded = '{"x":${' ' * (3 * ParamLimits.extraJsonMaxBytes)}1}';
      expect(validateExtraJson(padded).error, 'Fino a 4 KB');
    });

    test('a number JSON cannot write is refused, not thrown at the field', () {
      for (final text in [
        '{"x": 1e999}',
        '{"x": -1e999}',
        '{"a": {"b": [1, 2e400]}}',
      ]) {
        final r = validateExtraJson(text);
        expect(r.error, isNotNull, reason: text);
        expect(r.error, contains('numero'), reason: text);
        expect(r.value, isNull, reason: text);
      }
      // A big number that fits a double is fine.
      expect(validateExtraJson('{"x": 1e300}').error, isNull);
    });
  });

  group('what Qwen says it generates with', () {
    test('only what /props said, with the comma', () {
      expect(
        qwenDefaultsLine(
          const QwenProps(temperature: 0.6, topK: 40, topP: 0.9, minP: 0.05),
        ),
        'temperatura 0,6, top-k 40, top-p 0,9, min-p 0,05',
      );
      expect(qwenDefaultsLine(const QwenProps(topK: 20)), 'top-k 20');
      expect(qwenDefaultsLine(const QwenProps(contextTokens: 65536)), '');
    });
  });

  group('Ollama\'s context line', () {
    test('says it is not set here, and what is in use when it is known', () {
      expect(
        ollamaContextLine(tokens: 4096, loaded: true),
        'Contesto del modello: non si imposta da qui. '
        'In uso: ${formatTokens(4096)} token (da /api/ps).',
      );
    });

    test('a loaded model whose context Ollama does not say', () {
      final line = ollamaContextLine(tokens: null, loaded: true);
      expect(line, contains('non si imposta da qui'));
      expect(line, contains('non dice il contesto in uso'));
    });

    test('a model that is not loaded', () {
      final line = ollamaContextLine(tokens: null, loaded: false);
      expect(line, contains('non è caricato'));
      expect(line, isNot(contains('In uso:')));
    });

    test('the context in use is the one of the model that answers', () {
      const live = EngineLive(
        up: {},
        ollamaLoaded: [
          OllamaLoadedModel('a', 1, contextLength: 2048),
          OllamaLoadedModel('b', 1, contextLength: 8192),
          OllamaLoadedModel('c', 1),
        ],
      );
      expect(ollamaContextInUse(live, 'b'), 8192);
      expect(ollamaContextInUse(live, 'c'), isNull);
      expect(ollamaContextInUse(live, 'z'), isNull);
      expect(ollamaContextInUse(live, null), isNull);
      expect(ollamaContextInUse(live, ''), isNull);
      expect(ollamaContextInUse(null, 'a'), isNull);
    });

    test('a model saved without its tag is the one /api/ps lists with '
        '«:latest»: Ollama takes the one for the other', () {
      const live = EngineLive(
        up: {},
        ollamaLoaded: [
          OllamaLoadedModel('qwen3:latest', 1, contextLength: 4096),
          OllamaLoadedModel('qwen3:32b', 1, contextLength: 8192),
        ],
      );
      expect(ollamaContextInUse(live, 'qwen3'), 4096);
      expect(ollamaContextInUse(live, 'qwen3:latest'), 4096);
      expect(ollamaContextInUse(live, 'qwen3:32b'), 8192);
      expect(ollamaContextInUse(live, 'qwen3:8b'), isNull);
      expect(ollamaModelLoaded(live, 'qwen3'), isTrue);
      expect(ollamaModelLoaded(live, 'qwen3:32b'), isTrue);
      expect(ollamaModelLoaded(live, 'qwen3:8b'), isFalse);
      expect(ollamaModelLoaded(live, 'llama3'), isFalse);
      expect(ollamaModelLoaded(live, null), isFalse);
      expect(ollamaModelLoaded(live, ''), isFalse);
      expect(ollamaModelLoaded(null, 'qwen3'), isFalse);
    });
  });

  group('where a request for an engine goes', () {
    const base = ExtendedAppSettings(ollamaModelName: 'qwen3:32b');

    test('an engine the route does not pass through has its own address', () {
      final s = base.copyWith(aiBackendPreset: 'ollama');
      expect(engineTargetOf(s, LocalAiBackend.llamacpp), (
        url: LocalAiPresets.llamacppBaseUrl,
        model: LocalAiPresets.llamacppModel,
      ));
      expect(engineTargetOf(s, LocalAiBackend.ds4), (
        url: LocalAiPresets.ds4BaseUrl,
        model: LocalAiPresets.ds4Model,
      ));
    });

    test('the primary is asked with the model it is asked with', () {
      final s = base.copyWith(aiBackendPreset: 'ollama');
      expect(engineTargetOf(s, LocalAiBackend.ollama), (
        url: LocalAiPresets.ollamaBaseUrl,
        model: 'qwen3:32b',
      ));
    });

    test('the reserve, while failover is on, with its own model', () {
      final s = base.copyWith(
        aiBackendPreset: 'llamacpp',
        aiFallbackBackend: 'ollama',
        aiFallbackModel: 'llama3:8b',
      );
      expect(engineTargetOf(s, LocalAiBackend.ollama), (
        url: LocalAiPresets.ollamaBaseUrl,
        model: 'llama3:8b',
      ));
    });

    test('«Personalizzato» is its address, and nothing without one', () {
      // Its own model, not the one chosen under Ollama (base).
      expect(
        engineTargetOf(
          base.copyWith(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://127.0.0.1:9000',
            customModelName: 'gpt-oss:20b',
          ),
          LocalAiBackend.custom,
        ),
        (url: 'http://127.0.0.1:9000', model: 'gpt-oss:20b'),
      );
      expect(
        engineTargetOf(
          base.copyWith(aiBackendPreset: 'ollama'),
          LocalAiBackend.custom,
        ),
        isNull,
      );
    });

    test('an engine with no model chosen says so with an empty one', () {
      expect(
        engineTargetOf(
          const ExtendedAppSettings(aiBackendPreset: 'ollama'),
          LocalAiBackend.ollama,
        )!.model,
        isEmpty,
      );
    });
  });
}
