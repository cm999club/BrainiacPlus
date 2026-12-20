import 'package:brainiac_plus/core/model_params/rejection.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart'
    show ParamGroup;
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a request carries today: the thinking switches and the tools.
const _sent = {
  ParamGroup.thinking: {'chat_template_kwargs', 'reasoning_effort'},
  ParamGroup.tools: {'tools', 'tool_choice'},
};

/// llama-server b11081, verbatim: a prompt larger than the slot.
const _llamaOverflow =
    '{"error":{"code":400,"message":"request (70112 tokens) exceeds the '
    'available context size (65536 tokens), try increasing it",'
    '"type":"exceed_context_size_error"}}';

/// llama-server b11081 as it answered the live check of 2026-10-22, to a
/// 195 060-token prompt: the same message, and the numbers again as fields.
const _llamaOverflowLive =
    '{"error":{"code":400,"message":"request (195060 tokens) exceeds the '
    'available context size (65536 tokens), try increasing it",'
    '"type":"exceed_context_size_error","n_prompt_tokens":195060,'
    '"n_ctx":65536}}';

/// DS4, verbatim message.
const _ds4Overflow =
    '{"error":{"message":"Prompt has 70112 tokens, but the configured '
    'context size is 65536 tokens","type":"invalid_request_error"}}';

const _ds4Short = '{"error":"prompt exceeds context"}';

const _openAiOverflow =
    '{"error":{"message":"This model\'s maximum context length is 128000 '
    'tokens. However, you requested 130112 tokens (128112 in the messages, '
    '2000 in the completion). Please reduce the length of the messages or '
    'completion.","type":"invalid_request_error","param":"messages",'
    '"code":"context_length_exceeded"}}';

const _vllmOverflow =
    '{"object":"error","message":"This model\'s maximum context length is '
    '32768 tokens. However, you requested 40000 tokens (39000 in the '
    'messages, 1000 in the completion). Please reduce the length of the '
    'messages or completion.","type":"BadRequestError","param":null,'
    '"code":400}';

Rejection? classify(
  String body, {
  int? status = 400,
  Map<ParamGroup, Set<String>> sent = _sent,
}) => classifyRejection(status: status, body: body, sent: sent);

void main() {
  group('a context overflow is read before any parameter is blamed', () {
    test('Anthropic: «prompt is too long», numbers included', () {
      // The body as the cloud bridge passes it on: Anthropic's own message.
      const body =
          '{"type":"error","error":{"type":"invalid_request_error",'
          '"message":"prompt is too long: 250000 tokens > 200000 maximum"}}';
      final verdict = classify(body);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.promptTokens, 250000);
      expect(overflow.contextTokens, 200000);
    });

    test('classifies llama-server b11081 exceed_context_size_error as '
        'overflow', () {
      final verdict = classify(_llamaOverflow);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.promptTokens, 70112);
      expect(overflow.contextTokens, 65536);
    });

    test('classifies the body a real llama-server b11081 sent, with its '
        'extra fields', () {
      final verdict = classify(_llamaOverflowLive);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.promptTokens, 195060);
      expect(overflow.contextTokens, 65536);
    });

    test('classifies DS4 «Prompt has … configured context size …» as '
        'overflow', () {
      final verdict = classify(_ds4Overflow);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.promptTokens, 70112);
      expect(overflow.contextTokens, 65536);
    });

    test('classifies DS4 «prompt exceeds context» as overflow', () {
      final verdict = classify(_ds4Short);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.promptTokens, isNull);
      expect(overflow.contextTokens, isNull);
    });

    test('classifies OpenAI context_length_exceeded as overflow', () {
      final verdict = classify(_openAiOverflow);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.contextTokens, 128000);
      expect(overflow.promptTokens, 128112);
    });

    test('classifies vLLM maximum context length as overflow', () {
      final verdict = classify(_vllmOverflow);
      expect(verdict, isA<ContextOverflow>());
      final overflow = verdict! as ContextOverflow;
      expect(overflow.contextTokens, 32768);
      expect(overflow.promptTokens, 39000);
    });

    test('an overflow names no parameter, whatever was sent', () {
      expect(classify(_llamaOverflow, sent: const {}), isA<ContextOverflow>());
      expect(classify(_llamaOverflow, status: 422), isA<ContextOverflow>());
    });
  });

  group('a body that names a sent key blames its group', () {
    test('names thinking for «invalid type for "enable_thinking"» and «does '
        'not support thinking»', () {
      for (final body in [
        '{"error":{"message":"invalid type for \\"enable_thinking\\": '
            'expected boolean"}}',
        '{"error":{"message":"this model does not support thinking"}}',
        // Ollama 0.40.3, as it answered the live check of 2026-10-22 to
        // `reasoning_effort: low` on a model without the capability.
        '{"error":{"message":"\\"qwen2.5-coder:32b-instruct-q4_K_M\\" does '
            'not support thinking","type":"invalid_request_error",'
            '"param":null,"code":null}}',
        '{"error":"Unrecognized request argument supplied: reasoning_effort"}',
      ]) {
        final verdict = classify(body);
        expect(verdict, isA<NamedParams>(), reason: body);
        final named = verdict! as NamedParams;
        expect(named.groups, {ParamGroup.thinking}, reason: body);
        expect(named.keys, isNotEmpty, reason: body);
        expect(named.keys, isNot(contains('tools')), reason: body);
      }
    });

    test('names tools for «does not support tools»', () {
      final verdict = classify(
        '{"error":{"message":"this model does not support tools",'
        '"type":"invalid_request_error"}}',
      );
      expect(verdict, isA<NamedParams>());
      final named = verdict! as NamedParams;
      expect(named.groups, {ParamGroup.tools});
      expect(named.keys, contains('tools'));
    });

    test('a key that was not sent does not count', () {
      // top_k was never sent: the body blames nothing of ours.
      expect(
        classify('{"error":"Unrecognized request argument supplied: top_k"}'),
        isA<Anonymous>(),
      );
      // Tools were not sent on this request: «tools» is not about it.
      expect(
        classify(
          '{"error":{"message":"this model does not support tools"}}',
          sent: const {
            ParamGroup.thinking: {'chat_template_kwargs'},
          },
        ),
        isA<Anonymous>(),
      );
      // A key that merely shares a prefix with a sent one is not it.
      expect(
        classify(
          '{"error":"Unrecognized request argument supplied: '
          'reasoning_budget"}',
        ),
        isA<Anonymous>(),
      );
    });

    test('a body naming both groups blames both', () {
      final verdict = classify(
        '{"error":"unknown fields: chat_template_kwargs, tool_choice"}',
      );
      final named = verdict! as NamedParams;
      expect(named.groups, {ParamGroup.thinking, ParamGroup.tools});
      expect(named.keys, {'chat_template_kwargs', 'tool_choice'});
    });

    test('names tools for «does not support tool calling» and «tool_calls '
        'not supported»', () {
      for (final body in [
        '{"error":"this model does not support tool calling"}',
        '{"error":"tool_calls are not supported by this model"}',
      ]) {
        final verdict = classify(body);
        expect(verdict, isA<NamedParams>(), reason: body);
        expect((verdict! as NamedParams).groups, {ParamGroup.tools});
      }
    });

    test("a model name that contains the group's word does not blame it", () {
      // Ollama interpolates the full model name into its refusal:
      // «registry.ollama.ai/library/<model>:<tag> does not support X». A
      // name that carries «tool» or «thinking» is not a refusal of it.
      final toolInName = classify(
        '{"error":"registry.ollama.ai/library/llama3-groq-tool-use:latest '
        'does not support thinking"}',
      );
      expect(toolInName, isA<NamedParams>());
      expect((toolInName! as NamedParams).groups, {ParamGroup.thinking});

      final thinkingInName = classify(
        '{"error":"hf.co/unsloth/Qwen3-30B-A3B-Thinking-2507-GGUF:Q4_K_M '
        'does not support tools"}',
      );
      expect(thinkingInName, isA<NamedParams>());
      expect((thinkingInName! as NamedParams).groups, {ParamGroup.tools});

      // The name without any refusal phrase names nothing.
      expect(
        classify(
          '{"error":"invalid options for '
          'registry.ollama.ai/library/llama3-groq-tool-use:latest"}',
        ),
        isA<Anonymous>(),
      );
    });
  });

  group('everything else', () {
    test('empty or generic 400 is anonymous', () {
      for (final body in ['', '{"error":"unknown field"}', 'Bad Request']) {
        expect(classify(body), isA<Anonymous>(), reason: '«$body»');
        expect(classify(body, status: 422), isA<Anonymous>(), reason: body);
      }
    });

    test('500, 404, 503 are not rejections', () {
      for (final status in [500, 404, 503, 200, null]) {
        expect(classify(_llamaOverflow, status: status), isNull);
        expect(classify('{"error":"unknown field"}', status: status), isNull);
        expect(
          classify('{"error":"does not support tools"}', status: status),
          isNull,
        );
      }
    });

    test('a body larger than 4 KB is read up to there', () {
      final padded = '{"error":"${'x' * 5000}"}';
      expect(classify(padded), isA<Anonymous>());
      final late = '{"error":"${'x' * 5000} does not support tools"}';
      expect(classify(late), isA<Anonymous>(), reason: 'past the cap');
    });
  });
  group('ParamRejection', () {
    final at = DateTime(2026, 10, 22, 14, 32);

    test('says what a backend named, and that it is now left out', () {
      final r = ParamRejection(
        at: at,
        url: LocalAiPresets.llamacppBaseUrl,
        model: 'qwen',
        groups: const {ParamGroup.extensions},
        keys: const {'repeat_last_n'},
        remembered: true,
      );
      expect(
        r.describe(),
        'Qwen (llama.cpp) ha rifiutato repeat_last_n alle 14:32: ora lo '
        'omette.',
      );
    });

    test('several keys are all left out', () {
      final r = ParamRejection(
        at: DateTime(2026, 10, 22, 9, 5),
        url: LocalAiPresets.ollamaBaseUrl,
        model: 'm',
        groups: const {ParamGroup.thinking},
        keys: const {'chat_template_kwargs', 'reasoning_effort'},
        remembered: true,
      );
      expect(
        r.describe(),
        'Ollama ha rifiutato chat_template_kwargs, reasoning_effort alle '
        '09:05: ora li omette.',
      );
    });

    test('a mute 400 gives up one group, for that request only', () {
      final r = ParamRejection(
        at: at,
        url: LocalAiPresets.llamacppBaseUrl,
        model: 'qwen',
        groups: const {ParamGroup.extra},
        keys: const {'x_custom'},
        remembered: false,
      );
      expect(
        r.describe(),
        'Qwen (llama.cpp) ha risposto 400 senza dire perché: inviata senza '
        'il JSON extra, solo questa volta.',
      );
    });

    test('every group has its words', () {
      final words = {
        for (final g in ParamGroup.values)
          g: ParamRejection(
            at: at,
            url: 'http://127.0.0.1:9',
            model: 'm',
            groups: {g},
            keys: const {'k'},
            remembered: false,
          ).describe(),
      };
      expect(words[ParamGroup.thinking], contains('gli interruttori del '));
      expect(words[ParamGroup.extensions], contains('le chiavi estese'));
      expect(words[ParamGroup.tools], contains('le chiamate native'));
      // A server this build does not know is named by its address.
      expect(words[ParamGroup.extra], startsWith('http://127.0.0.1:9 ha '));
    });
  });
}
