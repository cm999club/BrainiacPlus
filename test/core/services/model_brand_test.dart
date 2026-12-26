import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/model_brand.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('modelBrandOf: the maker, from the name alone', () {
    // The examples of the spec (2026-11-20-model-logos-everywhere-design.md).
    const byMaker = <ModelMaker, List<String>>{
      ModelMaker.qwen: ['qwen3:32b', 'qwen3.8-27b', 'qwen2.5-coder:14b'],
      ModelMaker.deepseek: [
        'deepseek-v4-flash',
        // A distill on Qwen or Llama is still DeepSeek's model.
        'deepseek-r1:7b',
        'deepseek-r1-distill-llama-8b',
      ],
      ModelMaker.meta: ['llama3.1:8b', 'codellama', 'llava-llama3'],
      // NVIDIA's remake of a Llama: the remaker named it, so it wins.
      ModelMaker.nvidia: ['llama3.1-nemotron:70b'],
      ModelMaker.mistral: ['dolphin-mixtral', 'mistral-nemo'],
      ModelMaker.google: ['gemma3:12b', 'codegemma'],
      // Whole words only: «dolphin» holds the letters p-h-i.
      ModelMaker.microsoft: ['phi4-mini', 'dolphin-phi'],
      ModelMaker.zai: ['glm-5.2'],
      ModelMaker.openai: ['gpt-oss:20b'],
      ModelMaker.ibm: ['granite3.3'],
    };
    for (final entry in byMaker.entries) {
      for (final name in entry.value) {
        test('$name → ${entry.key.label}', () {
          expect(modelBrandOf(name), ModelBrand(entry.key));
        });
      }
    }

    test('the catalog names its models in words, and they are read too', () {
      expect(modelBrandOf('Llama 3.1 8B'), const ModelBrand(ModelMaker.meta));
      expect(modelBrandOf('Code Llama'), const ModelBrand(ModelMaker.meta));
      expect(modelBrandOf('CodeGemma 7B'), const ModelBrand(ModelMaker.google));
      expect(modelBrandOf('GLM 5.2'), const ModelBrand(ModelMaker.zai));
      expect(
        modelBrandOf('DeepSeek V4 Flash'),
        const ModelBrand(ModelMaker.deepseek),
      );
      expect(
        modelBrandOf('Mistral Large 2'),
        const ModelBrand(ModelMaker.mistral),
      );
    });

    test('a cloud name is no logo: on Ollama it is a renamed local model', () {
      // On this machine «claude-3-5-sonnet-latest» was a Qwen2.5 32B.
      for (final name in [
        'claude-3-5-sonnet-latest',
        'Claude Sonnet 5.5',
        'claude-opus-5-5',
        'gemini-2.5-pro',
        'gpt-4o',
        'chatgpt-4o-latest',
        'gpt',
      ]) {
        expect(modelBrandOf(name), isNull, reason: name);
      }
    });

    test('an unknown or empty name has no maker', () {
      for (final name in [
        'tinyllama',
        'TinyLlama',
        'orca-mini',
        'neural-chat',
        'zephyr',
        'gpt4all',
        'nomic-embed-text',
        'aqwenb',
        'unsloth',
        ':latest',
        '',
        '   ',
        null,
      ]) {
        expect(modelBrandOf(name), isNull, reason: '$name');
      }
    });

    test('case, tags and registries do not change the maker', () {
      expect(modelBrandOf('QWEN3:32B'), const ModelBrand(ModelMaker.qwen));
      expect(modelBrandOf('qwen3:latest'), const ModelBrand(ModelMaker.qwen));
      expect(
        modelBrandOf('registry.ollama.ai/library/llama3.1:8b'),
        const ModelBrand(ModelMaker.meta),
      );
      // The maker's own organization is no remake.
      expect(
        modelBrandOf('meta-llama/Llama-3.1-8B-Instruct'),
        const ModelBrand(ModelMaker.meta),
      );
    });

    test('who remade it goes on the corner badge', () {
      expect(
        modelBrandOf('huihui_ai/qwen3-abliterated:32b'),
        const ModelBrand(ModelMaker.qwen, remaker: ModelMaker.huihui),
      );
      expect(
        modelBrandOf('Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf'),
        const ModelBrand(ModelMaker.qwen, remaker: ModelMaker.huihui),
      );
      expect(
        modelBrandOf('hf.co/unsloth/Qwen3-32B-GGUF:Q4_K_M'),
        const ModelBrand(ModelMaker.qwen, remaker: ModelMaker.unsloth),
      );
      expect(
        modelBrandOf('unsloth/gemma-3-12b-it-GGUF'),
        const ModelBrand(ModelMaker.google, remaker: ModelMaker.unsloth),
      );
      expect(
        modelBrandOf('huihui_ai/deepseek-r1-abliterated'),
        const ModelBrand(ModelMaker.deepseek, remaker: ModelMaker.huihui),
      );
      expect(
        modelBrandOf(
          'hf.co/DavidAU/Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-'
          'Heretic-Uncensored-NEO-CODER-MAX-MTP-GGUF:Q6_K',
        ),
        const ModelBrand(ModelMaker.qwen, remaker: ModelMaker.davidau),
      );
    });

    test('the makers of image and video models', () {
      const cases = <String, ModelMaker?>{
        'FLUX.2 klein 4B': ModelMaker.blackForestLabs,
        'flux1-dev-Q6_K.gguf': ModelMaker.blackForestLabs,
        'Stable Diffusion 3.5': ModelMaker.stabilityAi,
        'sd_xl_base_1.0.safetensors': ModelMaker.stabilityAi,
        'sdxl-turbo': ModelMaker.stabilityAi,
        'Z-Image Turbo': ModelMaker.tongyi,
        'z_image_turbo_bf16.safetensors': ModelMaker.tongyi,
        'zimage-base': ModelMaker.tongyi,
        'wan2.2_ti2v_5B_fp16.safetensors': ModelMaker.wan,
        'LTX-2.3': ModelMaker.lightricks,
        'ltxv-13b': ModelMaker.lightricks,
        'HunyuanVideo 1.5': ModelMaker.tencent,
        'MiniMax Hailuo': ModelMaker.minimax,
        'FLUX.1 Krea dev': ModelMaker.blackForestLabs,
        'Krea Realtime': ModelMaker.krea,
        'Qwen-Image 2512': ModelMaker.qwen,
        'SeedVR2': null,
        'stable': null,
        'image': null,
      };
      cases.forEach((name, maker) {
        expect(modelBrandOf(name)?.maker, maker, reason: name);
      });
    });
  });

  test('the iPhone app gives the same logos', () {
    const root = 'mobile/brainiacplus_ios';
    final fixture =
        jsonDecode(
              File(
                '$root/Tests/BrainiacLinkTests/Fixtures/model_logos.json',
              ).readAsStringSync(),
            )
            as Map;
    for (final item in (fixture['logos'] as List).cast<Map>()) {
      final asset = modelBrandOf(item['model'] as String)?.maker.asset;
      final logo = asset?.split('/').last.split('.').first;
      expect(logo, item['logo'], reason: '${item['model']}');
      if (logo == null) continue;
      expect(
        File('$root/Sources/BrainiacPlus/Art/model-$logo.webp').existsSync(),
        isTrue,
        reason: logo,
      );
    }
  });
}
