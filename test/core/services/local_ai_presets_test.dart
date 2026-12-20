import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';

void main() {
  group('LocalAiPresets.parse', () {
    test('defaults to ollama for null, empty and unknown ids', () {
      expect(LocalAiPresets.parse(null), LocalAiBackend.ollama);
      expect(LocalAiPresets.parse(''), LocalAiBackend.ollama);
      expect(LocalAiPresets.parse('nonsense'), LocalAiBackend.ollama);
    });

    test('recognizes explicit ids', () {
      expect(LocalAiPresets.parse('ollama'), LocalAiBackend.ollama);
      expect(LocalAiPresets.parse('ds4'), LocalAiBackend.ds4);
      expect(LocalAiPresets.parse('custom'), LocalAiBackend.custom);
    });
  });

  group('LocalAiPresets.resolve', () {
    test('ollama preset uses loopback daemon with ds4 failover', () {
      final target = LocalAiPresets.resolve(
        presetId: 'ollama',
        ollamaModel: 'gemma3:27b',
      );
      expect(target.baseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(target.model, 'gemma3:27b');
      expect(target.fallbackBaseUrl, LocalAiPresets.ds4BaseUrl);
      expect(target.fallbackModel, LocalAiPresets.ds4Model);
    });

    test('ds4 preset pins its model and falls back to ollama', () {
      final target = LocalAiPresets.resolve(
        presetId: 'ds4',
        ollamaModel: 'gemma3:27b',
      );
      expect(target.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(target.model, LocalAiPresets.ds4Model);
      expect(target.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
      // The user's everyday model rides along for the ollama fallback.
      expect(target.fallbackModel, 'gemma3:27b');
    });

    test('custom preset honors the user endpoint and has no failover', () {
      final target = LocalAiPresets.resolve(
        presetId: 'custom',
        customEndpoint: 'http://192.168.1.50:9999',
        customModelName: 'my-model',
      );
      expect(target.baseUrl, 'http://192.168.1.50:9999');
      expect(target.model, 'my-model');
      expect(target.fallbackBaseUrl, isNull);
      expect(target.fallbackModel, isNull);
    });

    test('custom preset with empty endpoint degrades to ollama URL', () {
      final target = LocalAiPresets.resolve(
        presetId: 'custom',
        customEndpoint: '  ',
      );
      expect(target.baseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(target.fallbackBaseUrl, isNull);
    });

    test('null preset behaves as ollama (backward compatibility)', () {
      final target = LocalAiPresets.resolve(presetId: null);
      expect(target.baseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(target.fallbackBaseUrl, LocalAiPresets.ds4BaseUrl);
    });
  });

  group('llamacpp preset (Qwen3.8-27B on :8081)', () {
    test('parses and labels', () {
      expect(LocalAiPresets.parse('llamacpp'), LocalAiBackend.llamacpp);
      expect(LocalAiPresets.label(LocalAiBackend.llamacpp), 'Qwen (llama.cpp)');
      expect(
        LocalAiPresets.labelForUrl('${LocalAiPresets.llamacppBaseUrl}/v1'),
        'Qwen (llama.cpp)',
      );
    });

    test('pins its model and falls back to Ollama', () {
      final target = LocalAiPresets.resolve(
        presetId: 'llamacpp',
        ollamaModel: 'qwen3:32b',
      );
      expect(target.baseUrl, 'http://127.0.0.1:8081');
      expect(target.model, LocalAiPresets.llamacppModel);
      expect(target.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(target.fallbackModel, 'qwen3:32b');
    });

    test('is configured without custom fields', () {
      expect(LocalAiPresets.isConfigured(presetId: 'llamacpp'), isTrue);
    });

    test('is a valid per-agent override backend', () {
      final target = LocalAiPresets.resolveForAgent(
        agentId: 'coder',
        overrides: const {'coder': AgentModelOverride(backendId: 'llamacpp')},
        presetId: 'ds4',
      );
      expect(target.baseUrl, LocalAiPresets.llamacppBaseUrl);
    });
  });

  // Il modello di riserva aveva tre lavori: modello di Ollama, modello del
  // server personalizzato e riserva di DS4/Qwen. Sul 2026-10-11 era il nome
  // GGUF di un vecchio server personalizzato, e Ollama non l'aveva: un
  // compito agente morì appena Qwen si fermò.
  group('reserve chosen on its own', () {
    test('a reserve model replaces the Ollama model as Qwen\'s reserve', () {
      final target = LocalAiPresets.resolve(
        presetId: 'llamacpp',
        ollamaModel: 'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M',
        fallbackModel: 'qwen3:32b',
      );
      expect(target.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(target.fallbackModel, 'qwen3:32b');
    });

    test('a blank reserve model falls back to the Ollama model, as before', () {
      final target = LocalAiPresets.resolve(
        presetId: 'ds4',
        ollamaModel: 'gemma3:27b',
        fallbackModel: '  ',
      );
      expect(target.fallbackModel, 'gemma3:27b');
    });

    test('a chosen reserve engine replaces the default pairing', () {
      final target = LocalAiPresets.resolve(
        presetId: 'llamacpp',
        ollamaModel: 'qwen3:32b',
        fallbackBackendId: 'ds4',
      );
      expect(target.fallbackBaseUrl, LocalAiPresets.ds4BaseUrl);
      // DS4 pins its model: the Ollama name must not ride along.
      expect(target.fallbackModel, LocalAiPresets.ds4Model);
    });

    test('Qwen as reserve of Ollama brings its own model', () {
      final target = LocalAiPresets.resolve(
        presetId: 'ollama',
        ollamaModel: 'qwen3:32b',
        fallbackBackendId: 'llamacpp',
      );
      expect(target.fallbackBaseUrl, LocalAiPresets.llamacppBaseUrl);
      expect(target.fallbackModel, LocalAiPresets.llamacppModel);
    });

    test('the primary itself, custom or an unknown id keep the default '
        'pairing', () {
      for (final id in ['llamacpp', 'custom', 'vllm', '']) {
        final target = LocalAiPresets.resolve(
          presetId: 'llamacpp',
          ollamaModel: 'qwen3:32b',
          fallbackBackendId: id,
        );
        expect(
          target.fallbackBaseUrl,
          LocalAiPresets.ollamaBaseUrl,
          reason: id,
        );
        expect(target.fallbackModel, 'qwen3:32b', reason: id);
      }
    });

    test('custom still has no reserve, whatever is chosen', () {
      final target = LocalAiPresets.resolve(
        presetId: 'custom',
        customEndpoint: 'http://127.0.0.1:9000',
        customModelName: 'm',
        fallbackBackendId: 'ollama',
        fallbackModel: 'qwen3:32b',
      );
      expect(target.fallbackBaseUrl, isNull);
      expect(target.fallbackModel, isNull);
    });

    test('a per-agent override reads the same reserve model', () {
      final target = LocalAiPresets.resolveForAgent(
        agentId: 'coder',
        overrides: const {'coder': AgentModelOverride(backendId: 'ds4')},
        presetId: 'llamacpp',
        ollamaModel: 'stale-gguf-name',
        fallbackModel: 'qwen3:32b',
      );
      expect(target.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(target.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(target.fallbackModel, 'qwen3:32b');
    });

    // DS4 runs one model, the one chosen in its card's menu: an assignment
    // saved before a pick kept asking for the old id (review, 2026-11-20).
    test('an agent assigned to DS4 asks for the model DS4 runs, not the one '
        'saved with the assignment', () {
      final target = LocalAiPresets.resolveForAgent(
        agentId: 'coder',
        overrides: const {
          'coder': AgentModelOverride(
            backendId: 'ds4',
            model: 'deepseek-v4-flash',
          ),
        },
        presetId: 'ollama',
        ds4ModelId: 'glm-5.3-flash',
      );
      expect(target.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(target.model, 'glm-5.3-flash');
    });
  });

  group('LocalAiPresets.describe', () {
    test('senza un modello lo dice in italiano: è la riga «Globale» degli '
        'agenti e la testata della chat', () {
      final line = LocalAiPresets.describe(presetId: 'ollama');
      expect(line, contains('nessun modello scelto'));
      expect(line, isNot(contains('no model selected')));
    });

    test('il server personalizzato si chiama «Personalizzato», come il suo '
        'segmento: prima l\'inglese «Custom» nel titolo, nella riga '
        '«Globale» e nella chat', () {
      expect(LocalAiPresets.label(LocalAiBackend.custom), 'Personalizzato');
      expect(
        LocalAiPresets.describe(
          presetId: 'custom',
          customEndpoint: 'http://127.0.0.1:9000',
          customModelName: 'mio-modello',
        ),
        'Personalizzato · mio-modello',
      );
    });
  });

  group('LocalAiPresets.sameOllamaModel', () {
    test('Ollama sottintende :latest: «qwen3» è «qwen3:latest», '
        'e viceversa', () {
      expect(LocalAiPresets.sameOllamaModel('qwen3', 'qwen3:latest'), isTrue);
      expect(LocalAiPresets.sameOllamaModel('qwen3:latest', 'qwen3'), isTrue);
      expect(LocalAiPresets.sameOllamaModel('qwen3:32b', 'qwen3:32b'), isTrue);
      expect(LocalAiPresets.sameOllamaModel('qwen3', 'qwen3'), isTrue);
    });

    test('un altro tag, o un altro nome, è un altro modello', () {
      expect(LocalAiPresets.sameOllamaModel('qwen3', 'qwen3:32b'), isFalse);
      expect(LocalAiPresets.sameOllamaModel('qwen3:8b', 'qwen3:32b'), isFalse);
      expect(
        LocalAiPresets.sameOllamaModel('qwen3', 'qwen3-coder:latest'),
        isFalse,
      );
      expect(LocalAiPresets.sameOllamaModel('', 'qwen3:latest'), isFalse);
    });
  });

  group('the DS4 model chosen in the engine card', () {
    test('DS4 as main engine asks for the chosen model', () {
      expect(
        LocalAiPresets.resolve(
          presetId: 'ds4',
          ds4ModelId: 'glm-5.3-flash',
        ).model,
        'glm-5.3-flash',
      );
    });

    test('and as reserve', () {
      final t = LocalAiPresets.resolve(
        presetId: 'ollama',
        ollamaModel: 'qwen3:32b',
        fallbackBackendId: 'ds4',
        ds4ModelId: 'glm-5.3-flash',
      );
      expect(t.fallbackModel, 'glm-5.3-flash');
    });

    test('without a choice, deepseek-v4-flash as before', () {
      expect(
        LocalAiPresets.resolve(presetId: 'ds4').model,
        LocalAiPresets.ds4Model,
      );
      expect(
        LocalAiPresets.resolve(presetId: 'ds4', ds4ModelId: '  ').model,
        LocalAiPresets.ds4Model,
      );
    });

    test('describe names it', () {
      expect(
        LocalAiPresets.describe(presetId: 'ds4', ds4ModelId: 'glm-5.3-flash'),
        '${LocalAiPresets.label(LocalAiBackend.ds4)} · glm-5.3-flash',
      );
    });
  });

  test('DS4 is called by its project, DwarfStar, not by one of its '
      'models', () {
    expect(LocalAiPresets.label(LocalAiBackend.ds4), 'DwarfStar (DS4)');
  });

  group('Personalizzato has its own model', () {
    test(
      'resolve: each engine its model; the Ollama reserve keeps Ollama\'s',
      () {
        expect(
          LocalAiPresets.resolve(
            presetId: 'custom',
            customEndpoint: 'http://127.0.0.1:9000/v1',
            ollamaModel: 'qwen3:32b',
            customModelName: 'gpt-oss:20b',
          ).model,
          'gpt-oss:20b',
        );
        expect(
          LocalAiPresets.resolve(
            presetId: 'ollama',
            ollamaModel: 'qwen3:32b',
            customModelName: 'gpt-oss:20b',
          ).model,
          'qwen3:32b',
        );
        expect(
          LocalAiPresets.resolve(
            presetId: 'ds4',
            ollamaModel: 'qwen3:32b',
            customModelName: 'gpt-oss:20b',
          ).fallbackModel,
          'qwen3:32b',
        );
      },
    );

    test('isConfigured and describe read the model of the engine in use', () {
      expect(
        LocalAiPresets.isConfigured(
          presetId: 'custom',
          customEndpoint: 'http://127.0.0.1:9000/v1',
          ollamaModel: 'qwen3:32b',
        ),
        isFalse,
      );
      expect(
        LocalAiPresets.isConfigured(
          presetId: 'custom',
          customEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'gpt-oss:20b',
        ),
        isTrue,
      );
      expect(
        LocalAiPresets.isConfigured(
          presetId: 'ollama',
          customModelName: 'gpt-oss:20b',
        ),
        isFalse,
      );
      expect(
        LocalAiPresets.describe(
          presetId: 'custom',
          customEndpoint: 'http://127.0.0.1:9000/v1',
          ollamaModel: 'qwen3:32b',
          customModelName: 'gpt-oss:20b',
        ),
        'Personalizzato · gpt-oss:20b',
      );
    });
  });

  test('off Linux Ollama has no default reserve: DS4 lives only there', () {
    for (final os in [HostOs.macos, HostOs.windows]) {
      expect(
        LocalAiPresets.defaultFallback(LocalAiBackend.ollama, os: os),
        isNull,
      );
      expect(
        LocalAiPresets.fallbackFor(LocalAiBackend.ollama, null, os: os),
        isNull,
      );
    }
    expect(
      LocalAiPresets.defaultFallback(LocalAiBackend.ollama, os: HostOs.linux),
      LocalAiBackend.ds4,
    );
  });
}
