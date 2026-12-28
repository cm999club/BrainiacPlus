import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_graphs.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// What ComfyUI 0.46.0 says of every node the trial graphs use
/// (`/object_info/<node>`), trimmed: no tooltips, the checkpoint list cut
/// to the recipes'. Hand-made in it: `UnetLoaderGGUF`, written from
/// `custom_nodes/ComfyUI-GGUF/nodes.py`, which this ComfyUI fails to load.
final _objectInfoBody = File(
  'test/fixtures/image_engine/object_info_trial.json',
).readAsStringSync();
final _objectInfo = jsonDecode(_objectInfoBody) as Map<String, Object?>;
final _facts = parseObjectInfo(_objectInfoBody)!;

ModelCatalogEntry _recipe(String id) => catalogEntryById(id)!;

/// Each file of [r] as ComfyUI lists it from a folder of the user's own,
/// `here/`, not where the app would write it: what a graph names must come
/// from `listed`.
Map<String, String> _listedHere(ModelCatalogEntry r) => {
  for (final f in r.files) '${f.folder}/${f.path}': 'here/${f.fileName}',
};

TrialGraph _graph(
  String id, {
  int seed = kTrialSeed,
  String prompt = kTrialPrompt,
}) {
  final r = _recipe(id);
  return buildTrialGraph(
    r,
    trialSpecs[id]!,
    listed: _listedHere(r),
    prefix: trialPrefix(id),
    seed: seed,
    prompt: prompt,
  );
}

Map<String, Object?> _node(TrialGraph g, String id) =>
    g.prompt[id]! as Map<String, Object?>;

String _typeOf(Map<String, Object?> node) => node['class_type']! as String;

Map<String, Object?> _inputsOf(Map<String, Object?> node) =>
    node['inputs']! as Map<String, Object?>;

List<String> _types(TrialGraph g) => [
  for (final id in g.prompt.keys) _typeOf(_node(g, id)),
];

/// The ids of the nodes of [type] in [g].
List<String> _idsOf(TrialGraph g, String type) => [
  for (final id in g.prompt.keys)
    if (_typeOf(_node(g, id)) == type) id,
];

/// The inputs of the one node of [type] in [g].
Map<String, Object?> _only(TrialGraph g, String type) {
  final ids = _idsOf(g, type);
  expect(ids, hasLength(1), reason: 'one $type');
  return _inputsOf(_node(g, ids.single));
}

/// The node a link (`["<id>", <output>]`) points to.
Map<String, Object?> _from(TrialGraph g, Object? link) {
  final pair = link! as List<Object?>;
  return _node(g, pair.first! as String);
}

/// Whether a value of an input is a link.
bool _isLink(Object? v) =>
    v is List && v.length == 2 && v.first is String && v.last is int;

/// The options of a combo spec, in its two forms; null for any other spec.
List<Object?>? _options(List<Object?> spec) {
  final first = spec.first;
  if (first is List) return first;
  if (first == 'COMBO' && spec.length > 1) {
    final extra = spec[1];
    if (extra is Map && extra['options'] is List) {
      return extra['options'] as List<Object?>;
    }
  }
  return null;
}

/// What ComfyUI 0.46.0 would refuse in [g], by its own `/object_info`:
/// a node it lacks, a required input missing, an input it does not have, a
/// link to nothing or to an output of another type, a value of the wrong
/// type, out of its range or not among its options. A file name is not
/// judged here: that is [trialRefusal]'s, with the names the loaders list.
List<String> _problems(TrialGraph g) {
  final out = <String>[];
  for (final id in g.prompt.keys) {
    final node = _node(g, id);
    final type = _typeOf(node);
    final info = _objectInfo[type] as Map<String, Object?>?;
    if (info == null) {
      out.add('$id: no node $type in ComfyUI 0.46.0');
      continue;
    }
    final input = info['input']! as Map<String, Object?>;
    final required = (input['required'] as Map<String, Object?>?) ?? {};
    final optional = (input['optional'] as Map<String, Object?>?) ?? {};
    final given = _inputsOf(node);
    for (final name in required.keys) {
      if (!given.containsKey(name)) out.add('$id $type: no $name');
    }
    for (final MapEntry(key: name, :value) in given.entries) {
      final spec = (required[name] ?? optional[name]) as List<Object?>?;
      if (spec == null) {
        out.add('$id $type: no input $name');
        continue;
      }
      final kind = spec.first;
      final limits = spec.length > 1 && spec[1] is Map
          ? spec[1]! as Map<String, Object?>
          : const <String, Object?>{};
      if (_isLink(value)) {
        final pair = value! as List<Object?>;
        final source = g.prompt[pair.first];
        if (source == null) {
          out.add('$id $type.$name: a link to no node');
          continue;
        }
        final sourceType = _typeOf(source as Map<String, Object?>);
        final outputs =
            (_objectInfo[sourceType]! as Map<String, Object?>)['output']!
                as List<Object?>;
        final index = pair.last! as int;
        if (index < 0 || index >= outputs.length) {
          out.add('$id $type.$name: $sourceType has no output $index');
        } else if (outputs[index] != kind) {
          out.add('$id $type.$name: ${outputs[index]} where $kind goes');
        }
        continue;
      }
      final options = _options(spec);
      if (options != null) {
        final isFile =
            ComfyUiClient.loaderFields[type]?.contains(name) ?? false;
        if (!isFile && !options.contains(value)) {
          out.add('$id $type.$name: $value is not an option');
        }
        continue;
      }
      final ok = switch (kind) {
        'INT' => value is int,
        'FLOAT' => value is num,
        'STRING' => value is String,
        'BOOLEAN' => value is bool,
        _ => false,
      };
      if (!ok) {
        out.add('$id $type.$name: $value is not a $kind');
        continue;
      }
      if (value is num) {
        final min = limits['min'];
        final max = limits['max'];
        if (min is num && value < min) out.add('$id $type.$name < $min');
        if (max is num && value > max) out.add('$id $type.$name > $max');
      }
    }
  }
  return out;
}

/// The names each loader of [g] lists, as `ComfyLoaders.names` holds them:
/// every file [g] names, and nothing else.
Map<String, Set<String>> _loaderNamesOf(TrialGraph g) {
  final names = <String, Set<String>>{};
  for (final id in g.prompt.keys) {
    final node = _node(g, id);
    final fields = ComfyUiClient.loaderFields[_typeOf(node)];
    if (fields == null) continue;
    for (final field in fields) {
      names
          .putIfAbsent(_typeOf(node), () => <String>{})
          .add(_inputsOf(node)[field]! as String);
    }
  }
  return names;
}

typedef _Row = ({
  String id,
  List<String> nodes,
  Map<String, Map<String, Object?>> inputs,
});

/// One row per recipe: the nodes of its graph and their key inputs, the
/// numbers of ComfyUI's own workflow of that pipeline.
final List<_Row> _rows = [
  (
    id: 'sd15',
    nodes: [
      'CheckpointLoaderSimple',
      'CLIPTextEncode',
      'CLIPTextEncode',
      'EmptyLatentImage',
      'KSampler',
      'VAEDecode',
      'SaveImage',
    ],
    inputs: {
      'CheckpointLoaderSimple': {
        'ckpt_name': 'here/v1-5-pruned-emaonly-fp16.safetensors',
      },
      'EmptyLatentImage': {'width': 512, 'height': 512, 'batch_size': 1},
      'KSampler': {
        'seed': 42,
        'steps': 20,
        'cfg': 8.0,
        'sampler_name': 'euler',
        'scheduler': 'normal',
        'denoise': 1.0,
      },
      'SaveImage': {'filename_prefix': 'brainiac/prova_sd15'},
    },
  ),
  (
    id: 'sdxl-base-1.0',
    nodes: [
      'CheckpointLoaderSimple',
      'CLIPTextEncode',
      'CLIPTextEncode',
      'EmptyLatentImage',
      'KSampler',
      'VAEDecode',
      'SaveImage',
    ],
    inputs: {
      'CheckpointLoaderSimple': {
        'ckpt_name': 'here/sd_xl_base_1.0.safetensors',
      },
      'EmptyLatentImage': {'width': 1024, 'height': 1024, 'batch_size': 1},
      'KSampler': {
        'seed': 42,
        'steps': 25,
        'cfg': 7.0,
        'sampler_name': 'dpmpp_2m',
        'scheduler': 'karras',
        'denoise': 1.0,
      },
      'SaveImage': {'filename_prefix': 'brainiac/prova_sdxl-base-1.0'},
    },
  ),
  (
    id: 'flux1-dev-q6k-gguf',
    nodes: [
      'UnetLoaderGGUF',
      'DualCLIPLoader',
      'VAELoader',
      'CLIPTextEncode',
      'ConditioningZeroOut',
      'EmptySD3LatentImage',
      'KSampler',
      'VAEDecode',
      'SaveImage',
    ],
    inputs: {
      'UnetLoaderGGUF': {'unet_name': 'here/flux1-dev-Q6_K.gguf'},
      'DualCLIPLoader': {
        'clip_name1': 'here/t5xxl_fp16.safetensors',
        'clip_name2': 'here/clip_l.safetensors',
        'type': 'flux',
      },
      'VAELoader': {'vae_name': 'here/ae.safetensors'},
      'EmptySD3LatentImage': {'width': 1024, 'height': 1024, 'batch_size': 1},
      'KSampler': {
        'seed': 42,
        'steps': 20,
        'cfg': 1.0,
        'sampler_name': 'euler',
        'scheduler': 'simple',
        'denoise': 1.0,
      },
      'SaveImage': {'filename_prefix': 'brainiac/prova_flux1-dev-q6k-gguf'},
    },
  ),
  (
    id: 'z-image-turbo',
    nodes: [
      'UNETLoader',
      'CLIPLoader',
      'VAELoader',
      'ModelSamplingAuraFlow',
      'CLIPTextEncode',
      'ConditioningZeroOut',
      'EmptySD3LatentImage',
      'KSampler',
      'VAEDecode',
      'SaveImage',
    ],
    inputs: {
      'UNETLoader': {
        'unet_name': 'here/z_image_turbo_bf16.safetensors',
        'weight_dtype': 'default',
      },
      'CLIPLoader': {
        'clip_name': 'here/qwen_3_4b.safetensors',
        'type': 'lumina2',
      },
      'VAELoader': {'vae_name': 'here/ae.safetensors'},
      'ModelSamplingAuraFlow': {'shift': 3.0},
      'EmptySD3LatentImage': {'width': 1024, 'height': 1024, 'batch_size': 1},
      'KSampler': {
        'seed': 42,
        'steps': 8,
        'cfg': 1.0,
        'sampler_name': 'res_multistep',
        'scheduler': 'simple',
        'denoise': 1.0,
      },
      'SaveImage': {'filename_prefix': 'brainiac/prova_z-image-turbo'},
    },
  ),
  (
    id: 'flux2-klein-4b',
    nodes: [
      'UNETLoader',
      'CLIPLoader',
      'VAELoader',
      'CLIPTextEncode',
      'ConditioningZeroOut',
      'EmptyFlux2LatentImage',
      'RandomNoise',
      'KSamplerSelect',
      'Flux2Scheduler',
      'CFGGuider',
      'SamplerCustomAdvanced',
      'VAEDecode',
      'SaveImage',
    ],
    inputs: {
      'UNETLoader': {
        'unet_name': 'here/flux-2-klein-4b.safetensors',
        'weight_dtype': 'default',
      },
      'CLIPLoader': {
        'clip_name': 'here/qwen_3_4b.safetensors',
        'type': 'flux2',
      },
      'VAELoader': {'vae_name': 'here/flux2-vae.safetensors'},
      'EmptyFlux2LatentImage': {'width': 1024, 'height': 1024, 'batch_size': 1},
      'RandomNoise': {'noise_seed': 42},
      'KSamplerSelect': {'sampler_name': 'euler'},
      'Flux2Scheduler': {'steps': 4, 'width': 1024, 'height': 1024},
      'CFGGuider': {'cfg': 1.0},
      'SaveImage': {'filename_prefix': 'brainiac/prova_flux2-klein-4b'},
    },
  ),
  (
    id: 'qwen-image-2512',
    nodes: [
      'UNETLoader',
      'CLIPLoader',
      'VAELoader',
      'LoraLoaderModelOnly',
      'ModelSamplingAuraFlow',
      'CLIPTextEncode',
      'CLIPTextEncode',
      'EmptySD3LatentImage',
      'KSampler',
      'VAEDecode',
      'SaveImage',
    ],
    inputs: {
      'UNETLoader': {
        'unet_name': 'here/qwen_image_2512_fp8_e4m3fn.safetensors',
        'weight_dtype': 'default',
      },
      'CLIPLoader': {
        'clip_name': 'here/qwen_2.5_vl_7b_fp8_scaled.safetensors',
        'type': 'qwen_image',
      },
      'VAELoader': {'vae_name': 'here/qwen_image_vae.safetensors'},
      'LoraLoaderModelOnly': {
        'lora_name':
            'here/Qwen-Image-2512-Lightning-4steps-V1.0-fp32.safetensors',
        'strength_model': 1.0,
      },
      'ModelSamplingAuraFlow': {'shift': 3.1},
      'EmptySD3LatentImage': {'width': 1024, 'height': 1024, 'batch_size': 1},
      'KSampler': {
        'seed': 42,
        'steps': 4,
        'cfg': 1.0,
        'sampler_name': 'euler',
        'scheduler': 'simple',
        'denoise': 1.0,
      },
      'SaveImage': {'filename_prefix': 'brainiac/prova_qwen-image-2512'},
    },
  ),
  (
    id: 'wan22-ti2v-5b',
    nodes: [
      'UNETLoader',
      'CLIPLoader',
      'VAELoader',
      'ModelSamplingSD3',
      'CLIPTextEncode',
      'CLIPTextEncode',
      'Wan22ImageToVideoLatent',
      'KSampler',
      'VAEDecode',
      'SaveAnimatedWEBP',
    ],
    inputs: {
      'UNETLoader': {
        'unet_name': 'here/wan2.2_ti2v_5B_fp16.safetensors',
        'weight_dtype': 'default',
      },
      'CLIPLoader': {
        'clip_name': 'here/umt5_xxl_fp8_e4m3fn_scaled.safetensors',
        'type': 'wan',
      },
      'VAELoader': {'vae_name': 'here/wan2.2_vae.safetensors'},
      'ModelSamplingSD3': {'shift': 8.0},
      'Wan22ImageToVideoLatent': {
        'width': 640,
        'height': 352,
        'length': 25,
        'batch_size': 1,
      },
      'KSampler': {
        'seed': 42,
        'steps': 20,
        'cfg': 5.0,
        'sampler_name': 'uni_pc',
        'scheduler': 'simple',
        'denoise': 1.0,
      },
      'SaveAnimatedWEBP': {
        'filename_prefix': 'brainiac/prova_wan22-ti2v-5b',
        'fps': 16,
        'lossless': false,
        'quality': 80,
        'method': 'default',
      },
    },
  ),
];

/// What [g]'s sampler takes as its positive conditioning: the KSampler's,
/// or the CFGGuider's.
Map<String, Object?> _positive(TrialGraph g) {
  final sampler = _idsOf(g, 'KSampler').isNotEmpty
      ? _only(g, 'KSampler')
      : _only(g, 'CFGGuider');
  return _from(g, sampler['positive']);
}

Map<String, Object?> _negative(TrialGraph g) {
  final sampler = _idsOf(g, 'KSampler').isNotEmpty
      ? _only(g, 'KSampler')
      : _only(g, 'CFGGuider');
  return _from(g, sampler['negative']);
}

void main() {
  test('the trial prompt and seed, as the card shows them', () {
    expect(kTrialPrompt, 'a red apple on a wooden table, soft morning light');
    expect(kTrialSeed, 42);
    expect(trialPrefix('z-image-turbo'), 'brainiac/prova_z-image-turbo');
  });

  test('every recipe with files has a trial, and only those', () {
    expect(trialSpecs.keys.toSet(), {
      for (final r in recipeEntries)
        if (r.files.isNotEmpty) r.id,
    });
    expect(trialSpecs.keys.toSet(), {for (final row in _rows) row.id});
  });

  group('graph shape, one row per recipe', () {
    for (final row in _rows) {
      test(row.id, () {
        final g = _graph(row.id);
        expect(
          _types(g)..sort(),
          [...row.nodes]..sort(),
          reason: 'the nodes of ${row.id}',
        );
        for (final MapEntry(key: type, value: wanted) in row.inputs.entries) {
          final inputs = _only(g, type);
          for (final MapEntry(key: name, :value) in wanted.entries) {
            expect(inputs[name], value, reason: '${row.id} $type.$name');
          }
        }
        final positive = _positive(g);
        expect(_typeOf(positive), 'CLIPTextEncode');
        expect(_inputsOf(positive)['text'], kTrialPrompt);
        final negative = _negative(g);
        if (_typeOf(negative) == 'CLIPTextEncode') {
          expect(_inputsOf(negative)['text'], '');
        } else {
          expect(_typeOf(negative), 'ConditioningZeroOut');
          expect(
            _from(g, _inputsOf(negative)['conditioning']),
            same(positive),
            reason: 'the zeroed positive',
          );
        }
      });
    }
  });

  group('links and inputs', () {
    for (final row in _rows) {
      test('${row.id}: every link points to a node of the graph', () {
        final g = _graph(row.id);
        for (final id in g.prompt.keys) {
          for (final value in _inputsOf(_node(g, id)).values) {
            if (value is! List) continue;
            expect(_isLink(value), isTrue, reason: '$id: $value');
            expect(g.prompt.keys, contains(value.first), reason: '$id: $value');
          }
        }
        expect(g.prompt.keys, contains(g.outputNode));
      });

      test('${row.id}: ComfyUI 0.46.0 takes every node and input', () {
        final g = _graph(row.id);
        expect(_problems(g), isEmpty);
        expect(() => jsonEncode(g.prompt), returnsNormally);
      });
    }
  });

  group('loaders and outputs', () {
    test('the FLUX.1 GGUF graph loads its model with UnetLoaderGGUF', () {
      final g = _graph('flux1-dev-q6k-gguf');
      expect(_idsOf(g, 'UnetLoaderGGUF'), hasLength(1));
      expect(_idsOf(g, 'UNETLoader'), isEmpty);
      expect(
        _typeOf(_from(g, _only(g, 'KSampler')['model'])),
        'UnetLoaderGGUF',
      );
    });

    test('a .gguf diffusion file takes UnetLoaderGGUF in any pipeline', () {
      final z = _recipe('z-image-turbo');
      final ggufZ = ModelCatalogEntry(
        id: 'z-image-turbo-gguf',
        title: 'Z-Image Turbo (GGUF)',
        job: ImageJob.makeImages,
        runtime: ModelRuntime.comfyui,
        tier: ModelTier.balanced,
        purpose: ModelPurpose.textToImage,
        files: [
          const ModelFile(
            folder: 'diffusion_models',
            path: 'z-image-turbo-Q6_K.gguf',
            repo: 'o/r',
            revision: '0000000000000000000000000000000000000000',
            repoPath: 'z-image-turbo-Q6_K.gguf',
            bytes: 1,
            sha256:
                '0000000000000000000000000000000000000000000000000000000000000000',
          ),
          ...z.files.skip(1),
        ],
        downloadBytes: 1,
        weightsBytes: 1,
        peakVramBytes: 1,
        licence: const ModelLicence('Apache-2.0'),
        sources: const ['https://huggingface.co/o/r'],
        checkedOn: '2026-11-23',
      );
      final g = buildTrialGraph(
        ggufZ,
        trialSpecs['z-image-turbo']!,
        listed: const {},
        prefix: trialPrefix(ggufZ.id),
      );
      expect(_only(g, 'UnetLoaderGGUF'), {
        'unet_name': 'z-image-turbo-Q6_K.gguf',
      });
      expect(_idsOf(g, 'UNETLoader'), isEmpty);
      expect(_problems(g), isEmpty);
    });

    test('Qwen-Image runs with its Lightning LoRA between the model and '
        'the shift', () {
      final g = _graph('qwen-image-2512');
      final sampling = _from(g, _only(g, 'KSampler')['model']);
      expect(_typeOf(sampling), 'ModelSamplingAuraFlow');
      final lora = _from(g, _inputsOf(sampling)['model']);
      expect(_typeOf(lora), 'LoraLoaderModelOnly');
      expect(
        _inputsOf(lora)['lora_name'],
        'here/Qwen-Image-2512-Lightning-4steps-V1.0-fp32.safetensors',
      );
      expect(_typeOf(_from(g, _inputsOf(lora)['model'])), 'UNETLoader');
    });

    test('Wan makes 25 frames into an animated WebP at 16 fps', () {
      final g = _graph('wan22-ti2v-5b');
      expect(g.video, isTrue);
      final latent = _only(g, 'Wan22ImageToVideoLatent');
      expect(latent['length'], 25);
      expect(latent.containsKey('start_image'), isFalse);
      expect(_typeOf(_from(g, latent['vae'])), 'VAELoader');
      final save = _node(g, g.outputNode);
      expect(_typeOf(save), 'SaveAnimatedWEBP');
      expect(_inputsOf(save)['fps'], 16);
      expect(_idsOf(g, 'SaveImage'), isEmpty);
    });

    test('an image ends in SaveImage, and is no video', () {
      for (final row in _rows.where((r) => r.id != 'wan22-ti2v-5b')) {
        final g = _graph(row.id);
        expect(g.video, isFalse, reason: row.id);
        expect(_typeOf(_node(g, g.outputNode)), 'SaveImage', reason: row.id);
        expect(_idsOf(g, 'SaveAnimatedWEBP'), isEmpty, reason: row.id);
      }
    });

    test('a file listed under no name is asked for where the app writes '
        'it', () {
      final wan = _recipe('wan22-ti2v-5b');
      final g = buildTrialGraph(
        wan,
        trialSpecs[wan.id]!,
        listed: const {},
        prefix: trialPrefix(wan.id),
      );
      expect(
        _only(g, 'UNETLoader')['unet_name'],
        'wan22/wan2.2_ti2v_5B_fp16.safetensors',
      );
      expect(
        _only(g, 'CLIPLoader')['clip_name'],
        'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
      );
      expect(_only(g, 'VAELoader')['vae_name'], 'wan2.2_vae.safetensors');
    });

    test('the seed and the prompt can be another', () {
      final g = _graph('sd15', seed: 7, prompt: 'a blue pear');
      expect(_only(g, 'KSampler')['seed'], 7);
      expect(_inputsOf(_positive(g))['text'], 'a blue pear');
      final klein = _graph('flux2-klein-4b', seed: 7);
      expect(_only(klein, 'RandomNoise')['noise_seed'], 7);
    });

    test('a guidance puts FluxGuidance on the positive prompt', () {
      final flux = _recipe('flux1-dev-q6k-gguf');
      final spec = trialSpecs[flux.id]!;
      final g = buildTrialGraph(
        flux,
        TrialSpec(
          kind: spec.kind,
          width: spec.width,
          height: spec.height,
          steps: spec.steps,
          cfg: spec.cfg,
          sampler: spec.sampler,
          scheduler: spec.scheduler,
          guidance: 3.5,
          clipType: spec.clipType,
        ),
        listed: _listedHere(flux),
        prefix: trialPrefix(flux.id),
      );
      final guided = _from(g, _only(g, 'KSampler')['positive']);
      expect(_typeOf(guided), 'FluxGuidance');
      expect(_inputsOf(guided)['guidance'], 3.5);
      expect(
        _inputsOf(_from(g, _inputsOf(guided)['conditioning']))['text'],
        kTrialPrompt,
      );
      expect(_problems(g), isEmpty);
      expect(_idsOf(_graph(flux.id), 'FluxGuidance'), isEmpty);
    });
  });

  test('a spec its recipe cannot run is refused, never guessed', () {
    final sd15 = _recipe('sd15');
    expect(
      () => buildTrialGraph(
        sd15,
        const TrialSpec(
          kind: TrialKind.checkpoint,
          width: 512,
          height: 512,
          steps: 20,
          cfg: 8,
          sampler: 'euler',
          scheduler: 'normal',
          shift: 3,
        ),
        listed: const {},
        prefix: trialPrefix(sd15.id),
      ),
      throwsArgumentError,
    );
    expect(
      () => buildTrialGraph(
        sd15,
        trialSpecs['z-image-turbo']!,
        listed: const {},
        prefix: trialPrefix(sd15.id),
      ),
      throwsArgumentError,
      reason: 'SD 1.5 has no diffusion model of its own',
    );
  });

  group('trialRefusal', () {
    test('null when every node and every file is there', () {
      for (final row in _rows) {
        final g = _graph(row.id);
        expect(
          trialRefusal(g, facts: _facts, loaderNames: _loaderNamesOf(g)),
          isNull,
          reason: row.id,
        );
      }
    });

    test('names a node this ComfyUI lacks', () {
      final g = _graph('flux1-dev-q6k-gguf');
      final noGguf = NodeFacts(
        nodes: _facts.nodes.difference({'UnetLoaderGGUF'}),
        apiNodes: const {},
        customPacks: const {},
      );
      expect(
        trialRefusal(g, facts: noGguf, loaderNames: _loaderNamesOf(g)),
        'Questo ComfyUI non ha il nodo UnetLoaderGGUF',
      );
    });

    test('a missing node comes before a missing file', () {
      final g = _graph('flux1-dev-q6k-gguf');
      final noGguf = NodeFacts(
        nodes: _facts.nodes.difference({'UnetLoaderGGUF'}),
        apiNodes: const {},
        customPacks: const {},
      );
      expect(
        trialRefusal(g, facts: noGguf, loaderNames: const {}),
        'Questo ComfyUI non ha il nodo UnetLoaderGGUF',
      );
    });

    test('names a file its loader does not list', () {
      final g = _graph('z-image-turbo');
      final names = _loaderNamesOf(g);
      names['UNETLoader'] = {'here/other.safetensors'};
      expect(
        trialRefusal(g, facts: _facts, loaderNames: names),
        'ComfyUI non vede il file z_image_turbo_bf16.safetensors',
      );
    });

    test('a loader whose names are not known sees no file', () {
      final g = _graph('z-image-turbo');
      final names = _loaderNamesOf(g)..remove('VAELoader');
      expect(
        trialRefusal(g, facts: _facts, loaderNames: names),
        'ComfyUI non vede il file ae.safetensors',
      );
    });

    test('every file of every recipe is checked', () {
      for (final row in _rows) {
        final g = _graph(row.id);
        for (final file in _recipe(row.id).files) {
          final names = {
            for (final MapEntry(:key, :value) in _loaderNamesOf(g).entries)
              key: value.difference({'here/${file.fileName}'}),
          };
          expect(
            trialRefusal(g, facts: _facts, loaderNames: names),
            'ComfyUI non vede il file ${file.fileName}',
            reason: '${row.id}: ${file.fileName}',
          );
        }
      }
    });
  });

  group('a real video', () {
    TrialGraph wan({String? start, bool mp4 = false, bool tiled = false}) {
      final r = _recipe('wan22-ti2v-5b');
      return buildTrialGraph(
        r,
        trialSpecs[r.id]!,
        listed: _listedHere(r),
        prefix: trialPrefix(r.id),
        startImage: start,
        mp4: mp4,
        tiledDecode: tiled,
      );
    }

    test('is an MP4 every player opens', () {
      final g = wan(mp4: true);
      expect(_types(g), isNot(contains('SaveAnimatedWEBP')));
      final save = _inputsOf(_node(g, _idsOf(g, 'SaveVideo').single));
      expect((save['format'], save['codec']), ('mp4', 'h264'));
      expect((save['video']! as List).first, _idsOf(g, 'CreateVideo').single);
    });

    test('is decoded a tile at a time where ComfyUI can, whole otherwise', () {
      final g = wan(mp4: true, tiled: true);
      expect(_types(g), isNot(contains('VAEDecode')));
      final tiled = _idsOf(g, 'VAEDecodeTiled').single;
      final made = _inputsOf(_node(g, _idsOf(g, 'CreateVideo').single));
      expect((made['images']! as List).first, tiled);
      expect(_types(wan(mp4: true)), contains('VAEDecode'));
      final r = _recipe('sd15');
      final picture = buildTrialGraph(
        r,
        trialSpecs[r.id]!,
        listed: _listedHere(r),
        prefix: trialPrefix(r.id),
        tiledDecode: true,
      );
      expect(_types(picture), contains('VAEDecode'), reason: 'an image');
    });

    test('starts from the image given, and from none otherwise', () {
      final g = wan(start: 'brainiac/x.png');
      final load = _idsOf(g, 'LoadImage').single;
      expect(_inputsOf(_node(g, load))['image'], 'brainiac/x.png');
      final latent = _inputsOf(
        _node(g, _idsOf(g, 'Wan22ImageToVideoLatent').single),
      );
      expect((latent['start_image']! as List).first, load);
      expect(_types(wan()), isNot(contains('LoadImage')));
    });
  });

  group('an image made from another', () {
    TrialGraph klein({String? start, bool sizeOfSource = false}) {
      final r = _recipe('flux2-klein-4b');
      return buildTrialGraph(
        r,
        trialSpecs[r.id]!,
        listed: _listedHere(r),
        prefix: trialPrefix(r.id),
        startImage: start,
        sizeOfSource: sizeOfSource,
      );
    }

    test('both prompts see it, as in ComfyUI\'s own edit workflow', () {
      final g = klein(start: 'brainiac/x.png');
      final load = _idsOf(g, 'LoadImage').single;
      expect(_inputsOf(_node(g, load))['image'], 'brainiac/x.png');
      final seen = _idsOf(g, 'VAEEncode').single;
      final guider = _inputsOf(_node(g, _idsOf(g, 'CFGGuider').single));
      for (final (side, from) in [
        ('positive', 'CLIPTextEncode'),
        ('negative', 'ConditioningZeroOut'),
      ]) {
        final id = (guider[side]! as List).first as String;
        expect(_node(g, id)['class_type'], 'ReferenceLatent');
        final inputs = _inputsOf(_node(g, id));
        expect((inputs['latent']! as List).first, seen);
        final text = (inputs['conditioning']! as List).first as String;
        expect(_node(g, text)['class_type'], from);
      }
      final latent = _inputsOf(
        _node(g, _idsOf(g, 'EmptyFlux2LatentImage').single),
      );
      expect((latent['width'], latent['height']), (1024, 1024));
    });

    test('keeps the shape of the source when none is asked', () {
      final g = klein(start: 'brainiac/x.png', sizeOfSource: true);
      final read = _idsOf(g, 'GetImageSize').single;
      for (final node in ['EmptyFlux2LatentImage', 'Flux2Scheduler']) {
        final inputs = _inputsOf(_node(g, _idsOf(g, node).single));
        expect(inputs['width'], [read, 0]);
        expect(inputs['height'], [read, 1]);
      }
    });

    test('without one nothing changes, and other recipes refuse it', () {
      expect(_types(klein()), isNot(contains('ReferenceLatent')));
      final r = _recipe('sd15');
      expect(
        () => buildTrialGraph(
          r,
          trialSpecs[r.id]!,
          listed: _listedHere(r),
          prefix: 'x',
          startImage: 'brainiac/x.png',
        ),
        throwsArgumentError,
      );
    });
  });
}
