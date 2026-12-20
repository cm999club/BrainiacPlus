import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _gb = 1024 * 1024 * 1024;

EngineLive _live({
  bool ollama = true,
  bool ds4 = false,
  bool qwen = false,
  bool rizzoOnGpu = false,
  List<OllamaLoadedModel> loaded = const [],
}) => EngineLive(
  up: {
    LocalAiBackend.ollama: ollama,
    LocalAiBackend.ds4: ds4,
    LocalAiBackend.llamacpp: qwen,
  },
  ollamaLoaded: loaded,
  rizzoOnGpu: rizzoOnGpu,
);

/// [gpuBlockFor] with Qwen's GGUF, the normal one unless said.
GpuBlock? _block(
  LocalAiBackend engine,
  EngineLive live, [
  QwenModel qwenModel = QwenModel.normale,
]) => gpuBlockFor(engine, live, qwenModel: qwenModel);

void main() {
  // The GPU holds one big model. An engine that cannot start says who holds
  // it and the one action that frees it — before «Avvia» fails.
  group('gpuBlockFor', () {
    test('DS4 with Qwen up: stop Qwen', () {
      final b = _block(LocalAiBackend.ds4, _live(qwen: true))!;
      expect(b.action, GpuFreeAction.stopQwen);
      expect(b.actionLabel, 'Ferma Qwen');
      expect(b.message, contains('Qwen'));
    });

    test('Qwen with DS4 up: stop DS4', () {
      final b = _block(LocalAiBackend.llamacpp, _live(ds4: true))!;
      expect(b.action, GpuFreeAction.stopDs4);
      expect(b.actionLabel, 'Ferma DS4');
    });

    test('a 20 GB model in Ollama blocks Qwen: unload it', () {
      final b = _block(
        LocalAiBackend.llamacpp,
        _live(loaded: const [OllamaLoadedModel('qwen3:32b', 20 * _gb)]),
      )!;
      expect(b.action, GpuFreeAction.unloadOllama);
      expect(b.ollamaModel, 'qwen3:32b');
      // «Togli», not «Scarica»: on a page that now downloads models,
      // «Scarica» would read as the opposite.
      expect(b.actionLabel, 'Togli qwen3:32b da Ollama');
    });

    test('a small Ollama model fits beside Qwen', () {
      expect(
        _block(
          LocalAiBackend.llamacpp,
          _live(loaded: const [OllamaLoadedModel('tiny', 2 * _gb)]),
        ),
        isNull,
      );
    });

    test('Rizzo on the GPU blocks DS4, not Qwen', () {
      expect(
        _block(LocalAiBackend.ds4, _live(rizzoOnGpu: true))!.action,
        GpuFreeAction.stopRizzo,
      );
      expect(_block(LocalAiBackend.llamacpp, _live(rizzoOnGpu: true)), isNull);
    });

    test('an engine already running is not blocked', () {
      expect(_block(LocalAiBackend.llamacpp, _live(qwen: true)), isNull);
    });

    test('Ollama beside Qwen: the model would spill to the CPU', () {
      final b = _block(LocalAiBackend.ollama, _live(qwen: true))!;
      expect(b.action, GpuFreeAction.stopQwen);
      expect(b.message, contains('CPU'));
    });

    test('nothing running: nothing blocks, and custom is never blocked', () {
      for (final e in LocalAiBackend.values) {
        expect(_block(e, _live()), isNull, reason: e.name);
      }
      expect(_block(LocalAiBackend.custom, _live(qwen: true)), isNull);
    });

    // Qwen's GGUF decides how much it holds: ~24,2 GB normal, ~26,8 GB
    // abliterated (2026-11-20). The room left to Ollama and every «Qwen
    // tiene …» follow the GGUF, not the normal one's numbers.
    test('beside the normal GGUF Ollama keeps its 6 GiB, as before', () {
      expect(
        _block(
          LocalAiBackend.llamacpp,
          _live(loaded: const [OllamaLoadedModel('m', 6 * _gb)]),
        ),
        isNull,
      );
      expect(
        _block(
          LocalAiBackend.llamacpp,
          _live(loaded: const [OllamaLoadedModel('m', 6 * _gb + 1)]),
        )?.action,
        GpuFreeAction.unloadOllama,
      );
    });

    test('beside abliterated a 5 GiB Ollama model no longer fits', () {
      final live = _live(
        loaded: const [OllamaLoadedModel('gemma3:12b', 5 * _gb)],
      );
      expect(_block(LocalAiBackend.llamacpp, live), isNull);
      final b = _block(LocalAiBackend.llamacpp, live, QwenModel.abliterated)!;
      expect(b.action, GpuFreeAction.unloadOllama);
      expect(b.actionLabel, 'Togli gemma3:12b da Ollama');
    });

    test('a 3 GiB Ollama model fits beside normale and abliterated', () {
      final live = _live(loaded: const [OllamaLoadedModel('m', 3 * _gb)]);
      for (final q in [QwenModel.normale, QwenModel.abliterated]) {
        expect(
          _block(LocalAiBackend.llamacpp, live, q),
          isNull,
          reason: q.name,
        );
      }
    });

    test('beside Turbo no Ollama model in the GPU fits, and one on the CPU '
        'alone keeps nothing off', () {
      // Turbo holds ~33.2 of the card's 34.2 GB: its extra over normale
      // (7.2 GB) is more than Ollama's 6 GiB, so the room is none, not
      // less than none.
      final tiny = _live(loaded: const [OllamaLoadedModel('embed', 1)]);
      final b = _block(LocalAiBackend.llamacpp, tiny, QwenModel.turbo)!;
      expect(b.action, GpuFreeAction.unloadOllama);
      expect(b.actionLabel, 'Togli embed da Ollama');
      final cpu = _live(loaded: const [OllamaLoadedModel('cpu', 0)]);
      expect(_block(LocalAiBackend.llamacpp, cpu, QwenModel.turbo), isNull);
    });

    test('«Qwen tiene …» says what the GGUF holds, beside DS4 and Ollama', () {
      for (final engine in [LocalAiBackend.ds4, LocalAiBackend.ollama]) {
        final normale = _block(engine, _live(qwen: true))!.message;
        final abliterated = _block(
          engine,
          _live(qwen: true),
          QwenModel.abliterated,
        )!.message;
        final turbo = _block(
          engine,
          _live(qwen: true),
          QwenModel.turbo,
        )!.message;
        expect(normale, startsWith('Qwen tiene ~24,2 GB della GPU: '));
        expect(abliterated, startsWith('Qwen tiene ~26,8 GB della GPU: '));
        expect(turbo, startsWith('Qwen tiene ~30,9 GB della GPU: '));
        expect('$normale $abliterated', isNot(contains('24,5')));
      }
    });
  });

  // A model that fits only once the GPU is free says who holds it and the
  // one button that frees it; a program the app does not run is left be.
  group('freeingBlockFor', () {
    test('DS4: stop DS4, with what it holds', () {
      final b = freeingBlockFor(
        const GpuHolder(kind: HolderKind.ds4, label: 'DS4', bytes: 23837068493),
      )!;
      expect(b.message, 'Ci sta, ma non adesso: DS4 tiene 22,2 GB della GPU.');
      expect(b.action, GpuFreeAction.stopDs4);
      expect(b.actionLabel, 'Ferma DS4');
    });

    test('Qwen: stop Qwen, in the same words', () {
      final b = freeingBlockFor(
        const GpuHolder(
          kind: HolderKind.qwen,
          label: 'Qwen',
          bytes: 25984552141,
        ),
      )!;
      expect(b.message, 'Ci sta, ma non adesso: Qwen tiene 24,2 GB della GPU.');
      expect(b.action, GpuFreeAction.stopQwen);
      expect(b.actionLabel, 'Ferma Qwen');
    });

    test('an Ollama model: take it out of Ollama', () {
      final b = freeingBlockFor(
        const GpuHolder(
          kind: HolderKind.ollama,
          label: 'gemma4:12b',
          bytes: 10737418240,
          ollamaModel: 'gemma4:12b',
        ),
      )!;
      expect(
        b.message,
        'Ci sta, ma non adesso: gemma4:12b tiene 10,0 GB della GPU.',
      );
      expect(b.action, GpuFreeAction.unloadOllama);
      expect(b.actionLabel, 'Togli gemma4:12b da Ollama');
      expect(b.ollamaModel, 'gemma4:12b');
    });

    test('bytes not read: who holds it, without a number', () {
      final b = freeingBlockFor(
        const GpuHolder(kind: HolderKind.ds4, label: 'DS4'),
      )!;
      expect(b.message, 'Ci sta, ma non adesso: DS4 tiene la GPU.');
      expect(b.actionLabel, 'Ferma DS4');
    });

    test('ComfyUI: a button that frees its VRAM', () {
      final b = freeingBlockFor(
        const GpuHolder(
          kind: HolderKind.comfyui,
          label: 'ComfyUI',
          bytes: 12 * 1024 * 1024 * 1024,
        ),
      )!;
      expect(b.action, GpuFreeAction.freeComfy);
      expect(b.actionLabel, 'Libera la VRAM di ComfyUI');
      expect(
        b.message,
        'Ci sta, ma non adesso: ComfyUI tiene 12,0 GB della GPU.',
      );
    });

    test('another program: no button, the app never stops it', () {
      expect(
        freeingBlockFor(
          const GpuHolder(
            kind: HolderKind.other,
            label: 'blender',
            bytes: 20401094656,
          ),
        ),
        isNull,
      );
    });
  });

  group('parseOllamaPs', () {
    test('reads name and VRAM of each loaded model', () {
      final loaded = EngineProbe.parseOllamaPs({
        'models': [
          {'name': 'qwen3:32b', 'size': 21 * _gb, 'size_vram': 20 * _gb},
          {'name': 'broken'},
        ],
      });
      expect(loaded, hasLength(2));
      expect(loaded.first.name, 'qwen3:32b');
      expect(loaded.first.vramBytes, 20 * _gb);
      expect(loaded.last.vramBytes, 0);
    });

    test('anything else is no model', () {
      expect(EngineProbe.parseOllamaPs('nope'), isEmpty);
      expect(EngineProbe.parseOllamaPs({'models': null}), isEmpty);
    });
  });

  // The context Ollama runs a loaded model with: the field `context_length`
  // of `/api/ps`. Its name is not yet proved on this machine (task 8), so a
  // reply without it is just «not said».
  group('parseOllamaPs: the context in use', () {
    test('reads context_length when Ollama says it', () {
      final loaded = EngineProbe.parseOllamaPs({
        'models': [
          {'name': 'qwen3:32b', 'size_vram': 20 * _gb, 'context_length': 4096},
          {'name': 'older', 'size_vram': 1},
        ],
      });
      expect(loaded.first.contextLength, 4096);
      expect(loaded.last.contextLength, isNull);
    });

    test('a context that is not a positive whole number is not said', () {
      final loaded = EngineProbe.parseOllamaPs({
        'models': [
          {'name': 'a', 'context_length': 'big'},
          {'name': 'b', 'context_length': 0},
          {'name': 'c', 'context_length': -3},
          {'name': 'd', 'context_length': 8192.0},
        ],
      });
      expect(loaded.map((m) => m.contextLength), [null, null, null, 8192]);
    });
  });

  // «Quando GET :8081/props risponde, i default veri si leggono da lì»: what
  // the server would use for a field left on «Predefinito del server».
  group('QwenProps', () {
    test('reads the defaults from default_generation_settings.params', () {
      final props = QwenProps.parse({
        'default_generation_settings': {
          'id': 0,
          'n_ctx': 65536,
          'params': {
            'temperature': 1.0,
            'top_k': 20,
            'top_p': 0.949999988079071,
            'min_p': 0.0,
          },
        },
        'total_slots': 4,
      });
      expect(props, isNotNull);
      expect(props!.temperature, 1.0);
      expect(props.topK, 20);
      expect(props.topP, closeTo(0.95, 1e-6));
      expect(props.minP, 0.0);
      expect(props.contextTokens, 65536);
    });

    test(
      'an older server puts them straight in default_generation_settings',
      () {
        final props = QwenProps.parse({
          'default_generation_settings': {
            'n_ctx': 8192,
            'temperature': 0.8,
            'top_k': 40,
            'top_p': 0.95,
            'min_p': 0.05,
          },
        });
        expect(props!.topK, 40);
        expect(props.minP, 0.05);
        expect(props.contextTokens, 8192);
      },
    );

    test('n_ctx at the top is read too', () {
      final props = QwenProps.parse({
        'n_ctx': 32768,
        'default_generation_settings': {
          'params': {'temperature': 0.7},
        },
      });
      expect(props!.contextTokens, 32768);
      expect(props.topK, isNull);
    });

    // «/props → model_path» says which GGUF qwenctl loaded (2026-11-20,
    // llama-server b11081: at the top of the reply).
    test('model_path alone is props', () {
      final props = QwenProps.parse({
        'model_path': '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf',
      });
      expect(props, isNotNull);
      expect(props!.modelPath, '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf');
      expect(props.temperature, isNull);
      expect(props.contextTokens, isNull);
    });

    test('model_path next to the defaults', () {
      final props = QwenProps.parse({
        'model_path': '/x/Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
        'default_generation_settings': {
          'n_ctx': 65536,
          'params': {'temperature': 0.6},
        },
      });
      expect(
        props!.modelPath,
        '/x/Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
      );
      expect(props.temperature, 0.6);
      expect(props.contextTokens, 65536);
    });

    test('an empty or wrong model_path is none', () {
      expect(QwenProps.parse({'model_path': ''}), isNull);
      expect(QwenProps.parse({'model_path': 7}), isNull);
      expect(
        QwenProps.parse({
          'model_path': '',
          'default_generation_settings': {
            'params': {'top_k': 20},
          },
        })!.modelPath,
        isNull,
      );
    });

    test('anything else is no props', () {
      expect(QwenProps.parse(null), isNull);
      expect(QwenProps.parse('nope'), isNull);
      expect(QwenProps.parse({'something': 1}), isNull);
      expect(QwenProps.parse({'default_generation_settings': 5}), isNull);
    });

    test('the probe asks Qwen\'s /props and nothing else', () async {
      final asked = <String>[];
      final probe = EngineProbe(
        getJson: (url) async {
          asked.add(url.toString());
          return {
            'default_generation_settings': {
              'params': {'top_k': 20},
              'n_ctx': 65536,
            },
          };
        },
      );
      final props = await probe.readQwenProps();
      expect(asked, ['http://127.0.0.1:8081/props']);
      expect(props!.topK, 20);
    });

    test('a server that does not answer is no props', () async {
      final probe = EngineProbe(getJson: (_) async => null);
      expect(await probe.readQwenProps(), isNull);
    });
  });

  // The replies of the live check of 2026-10-22 (llama-server b11081, Ollama
  // 0.40.3), word for word: the shapes the readers above were written for,
  // now seen on the machines that send them.
  group('the real replies', () {
    Object? fixture(String name) =>
        jsonDecode(File('test/fixtures/$name').readAsStringSync());

    test('llama-server b11081 /props: the defaults and the context', () {
      final props = QwenProps.parse(fixture('llamacpp_props_b11081.json'))!;
      // The GGUF's own defaults, as the «Avanzato» note says of Qwen.
      expect(props.temperature, 1.0);
      expect(props.topK, 20);
      expect(props.topP, closeTo(0.95, 1e-6));
      expect(props.minP, closeTo(0.05, 1e-6));
      // `n_ctx` sits inside `default_generation_settings`, not at the top.
      expect(props.contextTokens, 65536);
    });

    test('Ollama 0.40.3 /api/ps: the context of a loaded model', () {
      final loaded = EngineProbe.parseOllamaPs(
        fixture('ollama_ps_0.40.3.json'),
      );
      expect(loaded, hasLength(1));
      expect(loaded.single.name, 'qwen3:32b');
      expect(loaded.single.vramBytes, 7979935989);
      expect(loaded.single.contextLength, 32768);
    });
  });

  group('EngineProbe', () {
    test('reads every engine, what Ollama holds and Rizzo\'s device', () async {
      final asked = <String>[];
      final probe = EngineProbe(
        getJson: (url) async {
          asked.add(url.toString());
          return switch (url.toString()) {
            'http://127.0.0.1:11434/v1/models' => {'data': []},
            'http://127.0.0.1:8081/v1/models' => {'data': []},
            'http://127.0.0.1:9000/v1/models' => {'data': []},
            'http://127.0.0.1:11434/api/ps' => {
              'models': [
                {'name': 'qwen3:32b', 'size_vram': 20 * _gb},
              ],
            },
            'http://127.0.0.1:8017/health' => {
              'model': {'device': 'gpu'},
            },
            _ => null,
          };
        },
        telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
      );

      final live = await probe.read(customUrl: 'http://127.0.0.1:9000/');

      expect(live.isUp(LocalAiBackend.ollama), isTrue);
      expect(live.isUp(LocalAiBackend.ds4), isFalse);
      expect(live.isUp(LocalAiBackend.llamacpp), isTrue);
      expect(live.isUp(LocalAiBackend.custom), isTrue);
      expect(live.ollamaLoaded.single.name, 'qwen3:32b');
      expect(live.rizzoOnGpu, isTrue);
      expect(live.qwen, isNull);
    });

    test('without a custom address, custom is not probed', () async {
      final asked = <String>[];
      final probe = EngineProbe(
        getJson: (url) async {
          asked.add(url.toString());
          return null;
        },
        telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
      );
      final live = await probe.read();
      expect(live.up.containsKey(LocalAiBackend.custom), isFalse);
      expect(asked, isNot(contains(contains('9000'))));
    });

    test('unloading asks Ollama to keep the model for 0 seconds', () async {
      Uri? to;
      Map<String, Object?>? sent;
      final probe = EngineProbe(
        postJson: (url, body) async {
          to = url;
          sent = body;
          return true;
        },
      );
      expect(await probe.unloadOllama('qwen3:32b'), isTrue);
      expect(to.toString(), 'http://127.0.0.1:11434/api/generate');
      expect(sent, {'model': 'qwen3:32b', 'keep_alive': 0});
    });

    test(
      'answers: a JSON map on <base>/v1/models, the base read as the chat client reads it',
      () async {
        final asked = <String>[];
        final probe = EngineProbe(
          getJson: (u) async {
            asked.add('$u');
            return u.port == 8000 || u.port == 9000
                ? <String, Object?>{'data': []}
                : null;
          },
        );
        expect(await probe.answers('http://127.0.0.1:8000/'), isTrue);
        expect(await probe.answers('http://127.0.0.1:8081'), isFalse);
        expect(await probe.answers('http://127.0.0.1:9000/v1'), isTrue);
        expect(asked, [
          'http://127.0.0.1:8000/v1/models',
          'http://127.0.0.1:8081/v1/models',
          'http://127.0.0.1:9000/v1/models',
        ]);
      },
    );

    test(
      'read: a Personalizzato saved with /v1 answers at <base>/v1/models',
      () async {
        final asked = <String>[];
        final probe = EngineProbe(
          getJson: (u) async {
            asked.add('$u');
            return u.port == 9000 ? <String, Object?>{'data': []} : null;
          },
          telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
        );
        final live = await probe.read(customUrl: 'http://127.0.0.1:9000/v1');
        expect(live.up[LocalAiBackend.custom], isTrue);
        expect(asked.where((u) => u.contains(':9000')), [
          'http://127.0.0.1:9000/v1/models',
        ]);
      },
    );
  });

  // Whether the chat engine reads images is its own word, asked where each
  // engine says it: never guessed from the model's name.
  group('readVision', () {
    test('DS4: its /v1/models, and nothing else', () async {
      final asked = <String>[];
      final probe = EngineProbe(
        getJson: (url) async {
          asked.add('$url');
          return {
            'data': [
              {
                'id': 'deepseek-v4-flash',
                'architecture': {
                  'input_modalities': ['text'],
                },
              },
            ],
          };
        },
      );
      final v = await probe.readVision(
        LocalAiBackend.ds4,
        baseUrl: 'http://127.0.0.1:8000',
        model: 'deepseek-v4-flash',
      );
      expect(v.declared, isFalse);
      expect(v.evidence, VisionEvidence.inputModalities);
      expect(asked, ['http://127.0.0.1:8000/v1/models']);
    });

    test('llama.cpp: /props says it, /v1/models is not asked', () async {
      final asked = <String>[];
      final probe = EngineProbe(
        getJson: (url) async {
          asked.add('$url');
          return url.path == '/props'
              ? {
                  'modalities': {'vision': true, 'audio': false},
                }
              : null;
        },
      );
      final v = await probe.readVision(
        LocalAiBackend.llamacpp,
        baseUrl: 'http://127.0.0.1:8081',
        model: 'qwen3.8-27b',
      );
      expect(v.declared, isTrue);
      expect(v.evidence, VisionEvidence.llamaProps);
      expect(asked, ['http://127.0.0.1:8081/props']);
    });

    test(
      'llama.cpp: /props without modalities falls back to /v1/models',
      () async {
        final asked = <String>[];
        final probe = EngineProbe(
          getJson: (url) async {
            asked.add('$url');
            return switch (url.path) {
              '/props' => {
                'default_generation_settings': {'n_ctx': 65536},
              },
              '/v1/models' => {
                'models': [
                  {
                    'name': 'qwen3.8-27b',
                    'capabilities': ['completion'],
                  },
                ],
                'data': [
                  {'id': 'qwen3.8-27b'},
                ],
              },
              _ => null,
            };
          },
        );
        final v = await probe.readVision(
          LocalAiBackend.llamacpp,
          baseUrl: 'http://127.0.0.1:8081',
          model: 'qwen3.8-27b',
        );
        expect(v.declared, isFalse);
        expect(v.evidence, VisionEvidence.llamaModels);
        expect(asked, [
          'http://127.0.0.1:8081/props',
          'http://127.0.0.1:8081/v1/models',
        ]);
      },
    );

    test('Ollama: /api/show of the chat model', () async {
      Uri? to;
      Map<String, Object?>? sent;
      final probe = EngineProbe(
        getJson: (_) async => fail('Ollama answers through /api/show'),
        postJsonBody: (url, body) async {
          to = url;
          sent = body;
          return {
            'capabilities': ['completion', 'vision'],
          };
        },
      );
      final v = await probe.readVision(
        LocalAiBackend.ollama,
        baseUrl: 'http://127.0.0.1:11434',
        model: 'gemma4:12b',
      );
      expect('$to', 'http://127.0.0.1:11434/api/show');
      expect(sent, {'model': 'gemma4:12b'});
      expect(v.declared, isTrue);
      expect(v.evidence, VisionEvidence.ollamaCapabilities);
    });

    test('Ollama with no model chosen: unknown, nothing asked', () async {
      final probe = EngineProbe(
        getJson: (_) async => fail('nothing to ask'),
        postJsonBody: (_, _) async => fail('nothing to ask'),
      );
      for (final model in [null, '', '  ']) {
        expect(
          await probe.readVision(
            LocalAiBackend.ollama,
            baseUrl: 'http://127.0.0.1:11434',
            model: model,
          ),
          EngineVision.unknown,
        );
      }
    });

    test('a server that does not answer, or fails, says nothing', () async {
      final silent = EngineProbe(
        getJson: (_) async => null,
        postJsonBody: (_, _) async => null,
      );
      final broken = EngineProbe(
        getJson: (_) async => throw const SocketException('refused'),
        postJsonBody: (_, _) async => throw const SocketException('refused'),
      );
      for (final probe in [silent, broken]) {
        for (final (engine, base) in [
          (LocalAiBackend.ds4, 'http://127.0.0.1:8000'),
          (LocalAiBackend.llamacpp, 'http://127.0.0.1:8081'),
          (LocalAiBackend.ollama, 'http://127.0.0.1:11434'),
          (LocalAiBackend.custom, 'http://127.0.0.1:9000/'),
        ]) {
          expect(
            await probe.readVision(engine, baseUrl: base, model: 'm'),
            EngineVision.unknown,
            reason: engine.name,
          );
        }
      }
    });

    test(
      'a custom server is read like DS4, without the trailing slash',
      () async {
        final asked = <String>[];
        final probe = EngineProbe(
          getJson: (url) async {
            asked.add('$url');
            return {
              'data': [
                {
                  'id': 'mine',
                  'architecture': {
                    'input_modalities': ['text', 'image'],
                  },
                },
              ],
            };
          },
        );
        final v = await probe.readVision(
          LocalAiBackend.custom,
          baseUrl: 'http://127.0.0.1:9000/',
          model: 'mine',
        );
        expect(v.readsImages, isTrue);
        expect(asked, ['http://127.0.0.1:9000/v1/models']);
      },
    );
  });
}
