import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_text.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/preview_figures.dart';
import 'package:flutter_test/flutter_test.dart';

/// The space that does not break a line: a number and its unit stay
/// together («5 min», «≈ 90 s»).
const _n = '\u00A0';

ModelParams _call(ModelUse use, {ModelProfiles? profiles}) =>
    resolveModelParams(profiles ?? ModelProfiles.defaults, use);

ModelProfiles _tuned(Map<LocalAiBackend, EngineTuning> engines) {
  var p = ModelProfiles.defaults;
  for (final e in engines.entries) {
    p = p.withEngine(e.key, e.value);
  }
  return p;
}

Map<String, Object?> _json(RequestPreviewData p) =>
    jsonDecode(p.json) as Map<String, Object?>;

void main() {
  group('the body, as the transport sends it', () {
    test('model, messages, stream and usage come first, then the mapped keys '
        'in the order of the table', () {
      final params = _call(ModelUse.chatReply);
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.llamacpp,
        model: 'qwen3.8-27b',
      );
      final body = _json(preview);
      final mapped = mapRequestForEngine(
        params,
        LocalAiBackend.llamacpp,
        streaming: true,
      ).body;
      expect(body.keys.toList(), [
        'model',
        'messages',
        'stream',
        'stream_options',
        ...mapped.keys,
      ]);
      expect(body['model'], 'qwen3.8-27b');
      expect(body['stream'], true);
      expect(body['stream_options'], {'include_usage': true});
      for (final e in mapped.entries) {
        expect(body[e.key], e.value, reason: e.key);
      }
    });

    test('the messages are folded to one line, however many there are', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.chatReply),
        engine: LocalAiBackend.ollama,
        model: 'qwen3:32b',
      );
      expect(_json(preview)['messages'], ['…']);
    });

    test('the tools are folded to their count, with tool_choice', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.agentStep),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
        toolCount: 23,
      );
      final body = _json(preview);
      expect(body['tools'], ['… 23 strumenti']);
      expect(body['tool_choice'], 'auto');
      // Before the mapped keys, as the transport puts them.
      final keys = body.keys.toList();
      expect(keys.indexOf('tools'), lessThan(keys.indexOf('max_tokens')));
    });

    test('one tool is said in the singular', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.agentStep),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
        toolCount: 1,
      );
      expect(_json(preview)['tools'], ['… 1 strumento']);
    });

    test('no tools when the call has none to offer', () {
      final body = _json(
        buildRequestPreview(
          params: _call(ModelUse.chatReply),
          engine: LocalAiBackend.llamacpp,
          model: 'm',
        ),
      );
      expect(body.containsKey('tools'), isFalse);
      expect(body.containsKey('tool_choice'), isFalse);
    });

    test('a model not chosen yet is three dots, not an empty string', () {
      final body = _json(
        buildRequestPreview(
          params: _call(ModelUse.chatReply),
          engine: LocalAiBackend.ollama,
          model: '',
        ),
      );
      expect(body['model'], '…');
    });

    test('the text is indented JSON, so it reads and copies', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.chatReply),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(preview.json, startsWith('{\n  "model": "m",'));
      expect(preview.json, endsWith('\n}'));
    });

    test('the engine decides the keys: Qwen\'s live counters, no other\'s', () {
      Map<String, Object?> on(LocalAiBackend e) => _json(
        buildRequestPreview(
          params: _call(ModelUse.chatReply),
          engine: e,
          model: 'm',
        ),
      );
      expect(on(LocalAiBackend.llamacpp)['timings_per_token'], true);
      expect(on(LocalAiBackend.llamacpp)['return_progress'], true);
      expect(on(LocalAiBackend.ollama).containsKey('timings_per_token'), false);
      expect(on(LocalAiBackend.ds4).containsKey('return_progress'), false);
    });

    test('«Personalizzato» speaks the dialect of the profiles', () {
      final params = _call(
        ModelUse.chatReply,
        profiles: _tuned({
          LocalAiBackend.custom: const EngineTuning(topK: 25),
        }).withCustomDialect(CustomDialect.llamacpp),
      );
      final llama = _json(
        buildRequestPreview(
          params: params,
          engine: LocalAiBackend.custom,
          model: 'm',
        ),
      );
      expect(llama['top_k'], 25);
      final strict = _json(
        buildRequestPreview(
          params: params.copyWith(customDialect: CustomDialect.openai),
          engine: LocalAiBackend.custom,
          model: 'm',
        ),
      );
      expect(strict.containsKey('top_k'), isFalse);
    });
  });

  group('«Non inviato»: what was set and does not leave', () {
    test('Ollama does not get top-k and min-p, and says why', () {
      final params = _call(
        ModelUse.chatReply,
        profiles: _tuned({
          LocalAiBackend.ollama: const EngineTuning(topK: 40, minP: 0.1),
        }),
      );
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ollama,
        model: 'm',
      );
      final body = _json(preview);
      expect(body.containsKey('top_k'), isFalse);
      expect(body.containsKey('min_p'), isFalse);
      final topK = preview.notSent.where((l) => l.startsWith('top_k — '));
      final minP = preview.notSent.where((l) => l.startsWith('min_p — '));
      expect(topK, hasLength(1));
      expect(topK.single, contains('Modelfile'));
      expect(minP, hasLength(1));
    });

    test('nothing set, nothing missing', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.chatReply),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(preview.notSent, isEmpty);
    });

    test('DS4 gets no reasoning effort, and says why', () {
      final params = _call(
        ModelUse.chatReply,
      ).copyWith(thinking: ThinkingMode.on, effort: ReasoningEffort.high);
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ds4,
        model: 'm',
      );
      expect(
        preview.notSent.any((l) => l.startsWith('reasoning_effort — ')),
        isTrue,
        reason: '${preview.notSent}',
      );
    });
  });

  group('«Senza effetto»: sent, and the engine overrides it', () {
    test('DS4 with the reasoning on overrides the temperature', () {
      final params = _call(
        ModelUse.chatReply,
      ).copyWith(thinking: ThinkingMode.on, topP: 0.8);
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ds4,
        model: 'm',
      );
      expect(_json(preview)['temperature'], 0.7);
      expect(preview.noEffect, hasLength(2));
      expect(preview.noEffect[0], startsWith('Temperatura 0,7 — '));
      expect(preview.noEffect[0], contains('DS4'));
      expect(preview.noEffect[1], startsWith('Top-p 0,8 — '));
    });

    test('with the reasoning off, they have effect', () {
      final params = _call(
        ModelUse.chatReply,
      ).copyWith(thinking: ThinkingMode.off);
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ds4,
        model: 'm',
      );
      expect(preview.noEffect, isEmpty);
    });

    test('Qwen overrides nothing', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.chatReply).copyWith(thinking: ThinkingMode.on),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(preview.noEffect, isEmpty);
    });
  });

  group('no limit', () {
    ModelParams noLimit() => _call(
      ModelUse.chatReply,
      profiles: ModelProfiles.defaults.withProfile(
        ModelProfileId.chat,
        ModelProfiles.defaults.profileFor(ModelProfileId.chat).withoutLimits(),
      ),
    );

    test('no max_tokens with no limit, and the note says where it stops', () {
      final preview = buildRequestPreview(
        params: noLimit(),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(_json(preview).containsKey('max_tokens'), isFalse);
      expect(
        preview.maxTokensNote,
        'niente max_tokens: si ferma al contesto del server',
      );
    });

    test('with a limit there is a max_tokens and no note', () {
      final preview = buildRequestPreview(
        params: _call(ModelUse.chatReply),
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(_json(preview)['max_tokens'], isNotNull);
      expect(preview.maxTokensNote, isNull);
    });

    test('Ollama does not stop by itself: the note names what does', () {
      final preview = buildRequestPreview(
        params: noLimit(),
        engine: LocalAiBackend.ollama,
        model: 'm',
      );
      expect(preview.maxTokensNote, startsWith('niente max_tokens: '));
      expect(preview.maxTokensNote, contains('Ollama non si ferma da solo'));
      expect(preview.maxTokensNote, contains('tetto di riserva'));
    });
  });

  group('the part the app does', () {
    test('no time limit and no guard', () {
      final params = _call(
        ModelUse.agentStep,
      ).copyWith(stopOnRepetition: false);
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ds4,
        model: 'm',
      );
      expect(preview.appSide, [
        'Tempo massimo: nessuno',
        'Fermati se si ripete: no',
      ]);
    });

    test('a time limit is the app\'s timer; on Qwen the server counts too', () {
      final params = _call(ModelUse.chatReply).copyWith(
        timeLimit: const Duration(minutes: 30),
        stopOnRepetition: true,
      );
      final ds4 = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ds4,
        model: 'm',
      );
      expect(ds4.appSide, [
        'Tempo massimo: 30${_n}min, timer dell\'app',
        'Fermati se si ripete: sì',
      ]);
      final qwen = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(
        qwen.appSide.first,
        startsWith('Tempo massimo: 30${_n}min, timer'),
      );
      expect(qwen.appSide.first, contains('t_max_predict_ms'));
      expect(_json(qwen)['t_max_predict_ms'], 1800000);
    });

    test('Ollama with no limit of any kind falls back on the model\'s '
        'context', () {
      final params = _call(ModelUse.chatReply).copyWith(
        answerTokens: TokenLimit.unlimited,
        thinking: ThinkingMode.off,
        backstopTokens: 40960,
      );
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ollama,
        model: 'm',
      );
      expect(
        preview.appSide,
        contains(
          'Tetto di riserva: ${formatTokens(40960)} token, il contesto del '
          'modello',
        ),
      );
      // A limit of any kind takes it away.
      final limited = buildRequestPreview(
        params: params.copyWith(timeLimit: const Duration(minutes: 5)),
        engine: LocalAiBackend.ollama,
        model: 'm',
      );
      expect(
        limited.appSide.any((l) => l.startsWith('Tetto di riserva')),
        isFalse,
      );
      // And no other engine has one.
      final qwen = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.llamacpp,
        model: 'm',
      );
      expect(
        qwen.appSide.any((l) => l.startsWith('Tetto di riserva')),
        isFalse,
      );
    });

    test('an unknown context says the largest one the machine has', () {
      final params = _call(ModelUse.chatReply).copyWith(
        answerTokens: TokenLimit.unlimited,
        thinking: ThinkingMode.off,
      );
      final preview = buildRequestPreview(
        params: params,
        engine: LocalAiBackend.ollama,
        model: 'm',
      );
      expect(
        preview.appSide,
        contains(
          'Tetto di riserva: ${formatTokens(262144)} token, il contesto più '
          'grande di questa macchina',
        ),
      );
    });
  });
}
