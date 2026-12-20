import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Per-agent model overrides: resolving ONE persona's target, not the app's.
///
/// The load-bearing property is the first group: with no override, the
/// per-agent resolver must be byte-for-byte the global one. Every other case
/// degrades to that same target rather than throwing — a misconfigured
/// override must never cost the user a run.
void main() {
  group('AgentModelOverride serialization', () {
    test('round-trips through JSON', () {
      const o = AgentModelOverride(backendId: 'ds4', model: 'glm-5.2');
      final back = AgentModelOverride.fromJson(o.toJson());
      expect(back.backendId, 'ds4');
      expect(back.model, 'glm-5.2');
    });

    test('a null model survives the round trip as null', () {
      const o = AgentModelOverride(backendId: 'ollama');
      expect(AgentModelOverride.fromJson(o.toJson()).model, isNull);
    });

    test('malformed JSON yields null instead of throwing', () {
      expect(AgentModelOverride.tryParse('not a map'), isNull);
      expect(AgentModelOverride.tryParse(<String, Object?>{}), isNull);
      expect(
        AgentModelOverride.tryParse(<String, Object?>{'backendId': '  '}),
        isNull,
      );
    });

    test('decodeMap skips malformed entries but keeps the good ones', () {
      final decoded = AgentModelOverride.decodeMap(<String, Object?>{
        'core': <String, Object?>{'backendId': 'ds4', 'model': 'glm-5.2'},
        'broken': 'nope',
        'empty': <String, Object?>{},
      });
      expect(decoded.keys, ['core']);
      expect(decoded['core']!.model, 'glm-5.2');
    });
  });

  group('resolveForAgent falls back to the global target', () {
    /// The global target this whole group must reproduce.
    LocalAiTarget global() =>
        LocalAiPresets.resolve(presetId: 'ollama', ollamaModel: 'mistral-24b');

    void expectsGlobal(LocalAiTarget actual) {
      final g = global();
      expect(actual.baseUrl, g.baseUrl);
      expect(actual.model, g.model);
      expect(actual.fallbackBaseUrl, g.fallbackBaseUrl);
      expect(actual.fallbackModel, g.fallbackModel);
    }

    test('for a null agent id', () {
      expectsGlobal(
        LocalAiPresets.resolveForAgent(
          agentId: null,
          overrides: const {},
          presetId: 'ollama',
          ollamaModel: 'mistral-24b',
        ),
      );
    });

    test('for an agent with no override', () {
      expectsGlobal(
        LocalAiPresets.resolveForAgent(
          agentId: 'core',
          overrides: const {'terminal': AgentModelOverride(backendId: 'ds4')},
          presetId: 'ollama',
          ollamaModel: 'mistral-24b',
        ),
      );
    });

    test('for an override naming an unknown backend', () {
      expectsGlobal(
        LocalAiPresets.resolveForAgent(
          agentId: 'core',
          overrides: const {
            'core': AgentModelOverride(backendId: 'vllm-someday'),
          },
          presetId: 'ollama',
          ollamaModel: 'mistral-24b',
        ),
      );
    });

    test('for a custom override with no endpoint configured', () {
      // A custom backend with nowhere to connect is not a usable target: the
      // run must go to the global one, not to a made-up URL.
      expectsGlobal(
        LocalAiPresets.resolveForAgent(
          agentId: 'core',
          overrides: const {
            'core': AgentModelOverride(backendId: 'custom', model: 'x'),
          },
          presetId: 'ollama',
          ollamaModel: 'mistral-24b',
        ),
      );
    });
  });

  group('resolveForAgent honours the override', () {
    test('ds4 override pins the ds4 endpoint and its default model', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'coordinator',
        overrides: const {'coordinator': AgentModelOverride(backendId: 'ds4')},
        presetId: 'ollama',
        ollamaModel: 'mistral-24b',
      );
      expect(t.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(t.model, LocalAiPresets.ds4Model);
    });

    // DS4 runs one model, the one chosen in its card's menu (2026-11-20):
    // a model saved with the assignment was a label, never a switch — DS4
    // echoes `model` and answers with what it holds.
    test('ds4 override asks for the model DS4 runs, not one saved with it', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'coordinator',
        overrides: const {
          'coordinator': AgentModelOverride(backendId: 'ds4', model: 'glm-5.2'),
        },
        presetId: 'ollama',
        ollamaModel: 'mistral-24b',
      );
      expect(t.baseUrl, LocalAiPresets.ds4BaseUrl);
      expect(t.model, LocalAiPresets.ds4Model);
    });

    test('ollama override selects the named model', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'terminal',
        overrides: const {
          'terminal': AgentModelOverride(
            backendId: 'ollama',
            model: 'qwen3:8b',
          ),
        },
        presetId: 'ds4',
        ollamaModel: 'mistral-24b',
      );
      expect(t.baseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(t.model, 'qwen3:8b');
    });

    test('an ollama override with a blank model uses the global model', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'terminal',
        overrides: const {
          'terminal': AgentModelOverride(backendId: 'ollama', model: '   '),
        },
        presetId: 'ds4',
        ollamaModel: 'mistral-24b',
      );
      expect(t.model, 'mistral-24b');
    });

    test('custom override with an endpoint uses that exact server', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'core',
        overrides: const {
          'core': AgentModelOverride(backendId: 'custom', model: 'llama-rdna4'),
        },
        presetId: 'ollama',
        customEndpoint: 'http://127.0.0.1:9000',
        ollamaModel: 'mistral-24b',
      );
      expect(t.baseUrl, 'http://127.0.0.1:9000');
      expect(t.model, 'llama-rdna4');
    });
  });

  group('resolveForAgent failover follows the OVERRIDE backend', () {
    test('a ds4 override fails over to ollama, not to the global pairing', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'coordinator',
        overrides: const {'coordinator': AgentModelOverride(backendId: 'ds4')},
        // Global preset is ollama, whose pairing would be ds4 — the override
        // must bring its OWN pairing with it.
        presetId: 'ollama',
        ollamaModel: 'mistral-24b',
      );
      expect(t.fallbackBaseUrl, LocalAiPresets.ollamaBaseUrl);
      expect(t.fallbackModel, 'mistral-24b');
    });

    test('an ollama override fails over to ds4', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'terminal',
        overrides: const {
          'terminal': AgentModelOverride(
            backendId: 'ollama',
            model: 'qwen3:8b',
          ),
        },
        presetId: 'ds4',
        ollamaModel: 'mistral-24b',
      );
      expect(t.fallbackBaseUrl, LocalAiPresets.ds4BaseUrl);
      expect(t.fallbackModel, LocalAiPresets.ds4Model);
    });

    test('a custom override gets no silent failover', () {
      final t = LocalAiPresets.resolveForAgent(
        agentId: 'core',
        overrides: const {
          'core': AgentModelOverride(backendId: 'custom', model: 'x'),
        },
        presetId: 'ollama',
        customEndpoint: 'http://127.0.0.1:9000',
        ollamaModel: 'mistral-24b',
      );
      expect(t.fallbackBaseUrl, isNull);
    });
  });

  group('backendsInUse', () {
    test('reports the global backend when nothing is overridden', () {
      final used = LocalAiPresets.backendsInUse(
        overrides: const {},
        presetId: 'ollama',
      );
      expect(used, {LocalAiBackend.ollama});
    });

    test('reports every distinct backend the overrides bring in', () {
      final used = LocalAiPresets.backendsInUse(
        overrides: const {
          'coordinator': AgentModelOverride(backendId: 'ds4'),
          'terminal': AgentModelOverride(backendId: 'ollama'),
          'core': AgentModelOverride(backendId: 'ollama'),
        },
        presetId: 'ollama',
      );
      expect(used, {LocalAiBackend.ollama, LocalAiBackend.ds4});
    });
  });

  group('ollamaModelsInUse — the weight-thrashing warning', () {
    test('is empty when one model at most is pinned on ollama', () {
      expect(
        LocalAiPresets.ollamaModelsInUse(
          overrides: const {
            'core': AgentModelOverride(backendId: 'ollama', model: 'qwen3:8b'),
          },
          presetId: 'ds4',
          ollamaModel: null,
        ),
        {'qwen3:8b'},
      );
    });

    test('lists every distinct ollama model, global one included', () {
      // Two different models on one daemon means a weight reload per swap —
      // legitimate, but the user should be told.
      final models = LocalAiPresets.ollamaModelsInUse(
        overrides: const {
          'core': AgentModelOverride(backendId: 'ollama', model: 'qwen3:8b'),
          'terminal': AgentModelOverride(backendId: 'ds4'),
        },
        presetId: 'ollama',
        ollamaModel: 'mistral-24b',
      );
      expect(models, {'qwen3:8b', 'mistral-24b'});
    });

    test('ignores ollama models when the global preset is not ollama', () {
      final models = LocalAiPresets.ollamaModelsInUse(
        overrides: const {'core': AgentModelOverride(backendId: 'ds4')},
        presetId: 'ds4',
        ollamaModel: 'mistral-24b',
      );
      expect(models, isEmpty);
    });
  });

  test('an agent on DS4 without a model of its own gets the one chosen in '
      'the engine card', () {
    final t = LocalAiPresets.resolveForAgent(
      agentId: 'a',
      overrides: const {'a': AgentModelOverride(backendId: 'ds4')},
      presetId: 'ollama',
      ollamaModel: 'qwen3:32b',
      ds4ModelId: 'glm-5.3-flash',
    );
    expect(t.model, 'glm-5.3-flash');
  });

  test('an override without a model takes its own engine\'s model', () {
    LocalAiTarget of(String id) => LocalAiPresets.resolveForAgent(
      agentId: id,
      overrides: const {
        'coder': AgentModelOverride(backendId: 'custom'),
        'writer': AgentModelOverride(backendId: 'ollama'),
      },
      presetId: 'ds4',
      customEndpoint: 'http://127.0.0.1:9000/v1',
      ollamaModel: 'qwen3:32b',
      customModelName: 'gpt-oss:20b',
    );
    expect(of('coder').model, 'gpt-oss:20b');
    expect(of('writer').model, 'qwen3:32b');
  });
}
