/// The graphs the app writes for «Prova»: one small image, or a short
/// video, with a curated recipe (spec 2026-11-23-image-engine-deck,
/// §14.3).
///
/// Pure Dart. A graph is ComfyUI's API format, what `POST /prompt` sends:
/// `{"<node id>": {"class_type": "...", "inputs": {...}}}`, a link
/// `["<node id>", <output index>]`. The numbers of each pipeline come from
/// ComfyUI's own workflow of it (0.46.0, read on 2026-11-24), at the
/// smallest size that makes sense.
library;

import '../model_catalog/model_catalog_entry.dart';
import '../model_catalog/recipe_state.dart' show loaderFor;
import 'comfy_templates.dart' show NodeFacts;

/// The prompt of every trial: fixed, in English, shown under «Prova».
const kTrialPrompt = 'a red apple on a wooden table, soft morning light';

/// The seed of every trial: fixed, so two trials of a recipe compare.
const kTrialSeed = 42;

/// The pipelines a trial knows how to build.
enum TrialKind {
  checkpoint,
  fluxGguf,
  zImage,
  flux2Klein,
  qwenImage,
  wanTi2v;

  /// It can start from a picture: the one an image is made from
  /// (FLUX.2 klein edits it), or the first frame of a video (Wan).
  bool get takesSource => this == flux2Klein || this == wanTi2v;
}

/// The numbers of a recipe's trial.
class TrialSpec {
  const TrialSpec({
    required this.kind,
    required this.width,
    required this.height,
    required this.steps,
    required this.cfg,
    required this.sampler,
    required this.scheduler,
    this.shift,
    this.guidance,
    this.clipType,
    this.frames,
    this.fps,
  });

  final TrialKind kind;
  final int width;
  final int height;
  final int steps;
  final double cfg;

  /// The sampler's name, as KSampler and KSamplerSelect list it.
  final String sampler;

  /// KSampler's scheduler; for FLUX.2 klein the node that makes its sigmas,
  /// `Flux2Scheduler`, as its workflow has no named one.
  final String scheduler;

  /// The shift of the model's sampling (ModelSamplingAuraFlow, Wan's
  /// ModelSamplingSD3); none when the workflow sets none.
  final double? shift;

  /// A FluxGuidance on the positive prompt; none when the workflow has none.
  final double? guidance;

  /// The `type` of CLIPLoader or DualCLIPLoader; none for a checkpoint,
  /// which brings its own CLIP.
  final String? clipType;

  /// A video's length in frames, and its frames per second.
  final int? frames;
  final int? fps;

  /// These numbers at another size, or another length of the video.
  TrialSpec copyWith({int? width, int? height, int? frames, int? fps}) =>
      TrialSpec(
        kind: kind,
        width: width ?? this.width,
        height: height ?? this.height,
        steps: steps,
        cfg: cfg,
        sampler: sampler,
        scheduler: scheduler,
        shift: shift,
        guidance: guidance,
        clipType: clipType,
        frames: frames ?? this.frames,
        fps: fps ?? this.fps,
      );
}

/// The trial of each recipe with files, by recipe id, and the ComfyUI
/// workflow its numbers come from.
const Map<String, TrialSpec> trialSpecs = {
  // ComfyUI 0.46.0 has no SD 1.5 workflow: its own API example,
  // script_examples/basic_api_example.py.
  'sd15': TrialSpec(
    kind: TrialKind.checkpoint,
    width: 512,
    height: 512,
    steps: 20,
    cfg: 8,
    sampler: 'euler',
    scheduler: 'normal',
  ),
  // image_sdxl_simple («SDXL1.0: Text to Image (Simple)»).
  'sdxl-base-1.0': TrialSpec(
    kind: TrialKind.checkpoint,
    width: 1024,
    height: 1024,
    steps: 25,
    cfg: 7,
    sampler: 'dpmpp_2m',
    scheduler: 'karras',
  ),
  // flux_dev_full_text_to_image («Flux.1 Dev: Text to Image»). No
  // FluxGuidance there: FLUX.1's own 3.5 holds.
  'flux1-dev-q6k-gguf': TrialSpec(
    kind: TrialKind.fluxGguf,
    width: 1024,
    height: 1024,
    steps: 20,
    cfg: 1,
    sampler: 'euler',
    scheduler: 'simple',
    clipType: 'flux',
  ),
  // image_z_image_turbo («Z-Image-Turbo: Text to Image»).
  'z-image-turbo': TrialSpec(
    kind: TrialKind.zImage,
    width: 1024,
    height: 1024,
    steps: 8,
    cfg: 1,
    sampler: 'res_multistep',
    scheduler: 'simple',
    shift: 3,
    clipType: 'lumina2',
  ),
  // image_flux2_klein_text_to_image («FLUX.2 [Klein] 4B: Text to
  // Image»), its «Distilled» subgraph: the recipe's flux-2-klein-4b.
  'flux2-klein-4b': TrialSpec(
    kind: TrialKind.flux2Klein,
    width: 1024,
    height: 1024,
    steps: 4,
    cfg: 1,
    sampler: 'euler',
    scheduler: 'Flux2Scheduler',
    clipType: 'flux2',
  ),
  // image_qwen_Image_2512 («Qwen Image 2512»), its 4-step LoRA on.
  'qwen-image-2512': TrialSpec(
    kind: TrialKind.qwenImage,
    width: 1024,
    height: 1024,
    steps: 4,
    cfg: 1,
    sampler: 'euler',
    scheduler: 'simple',
    shift: 3.1,
    clipType: 'qwen_image',
  ),
  // video_wan2_2_5B_ti2v («Wan 2.2 5B Video Generation»), text to video.
  'wan22-ti2v-5b': TrialSpec(
    kind: TrialKind.wanTi2v,
    width: 640,
    height: 352,
    steps: 20,
    cfg: 5,
    sampler: 'uni_pc',
    scheduler: 'simple',
    shift: 8,
    clipType: 'wan',
    frames: 25,
    fps: 16,
  ),
};

/// A graph ready for `POST /prompt`.
class TrialGraph {
  const TrialGraph({
    required this.prompt,
    required this.outputNode,
    required this.video,
  });

  /// The graph in ComfyUI's API format, what `/prompt` takes as `prompt`.
  final Map<String, Object?> prompt;

  /// The id of the node that saves the image or the video: the one
  /// `/history` names the file under.
  final String outputNode;

  /// It makes a short video, saved as an animated WebP, not an image.
  final bool video;
}

/// Where a trial of [recipeId] is saved, inside ComfyUI's output folder:
/// a folder of their own for the trials.
String trialPrefix(String recipeId) => 'brainiac/prova_$recipeId';

/// The graph of a trial of [recipe] with [spec].
///
/// [listed] maps each file of [recipe], as `folder/path`, to the name its
/// loader lists; a file it does not name is asked for where the app
/// writes it (its path). A `.gguf` diffusion model is loaded with
/// ComfyUI-GGUF's `UnetLoaderGGUF`. An image ends in `SaveImage`, a video
/// in `SaveAnimatedWEBP` (Flutter shows an animated WebP as it is). The
/// negative prompt is empty, or the positive one zeroed where ComfyUI's
/// workflow zeroes it.
///
/// [startImage]: an image already in ComfyUI's input folder, as `LoadImage`
/// names it: the first frame of a video, or the picture FLUX.2 klein edits
/// (the chain of ComfyUI's image_flux2_klein_image_edit_4b_distilled, read
/// on 2026-12-27). With [sizeOfSource] the edited picture keeps the shape of
/// that one, else it takes the spec's.
///
/// [mp4]: a video ends in `SaveVideo` (H.264) instead of the animated WebP.
///
/// [tiledDecode]: a video is decoded a tile at a time. Whole, two seconds at
/// 960×544 asked Wan's VAE for 6.75 GB beside the 25 it already held, and the
/// job died on a 32 GB card after all its steps (measured 2026-12-22).
///
/// Throws an [ArgumentError] when [recipe] lacks a file [spec]'s pipeline
/// loads, or [spec] lacks a number it needs or sets a shift its pipeline
/// has no node for, or a [startImage] is given to a pipeline that takes none
/// ([TrialKind.takesSource]): never for a recipe of [trialSpecs] with its own spec.
TrialGraph buildTrialGraph(
  ModelCatalogEntry recipe,
  TrialSpec spec, {
  required Map<String, String> listed,
  required String prefix,
  int seed = kTrialSeed,
  String prompt = kTrialPrompt,
  String? startImage,
  bool sizeOfSource = false,
  bool mp4 = false,
  bool tiledDecode = false,
}) {
  if (startImage != null && !spec.kind.takesSource) {
    throw ArgumentError('${recipe.id}: takes no start image');
  }
  final g = _Graph();
  String nameOf(ModelFile f) => listed['${f.folder}/${f.path}'] ?? f.path;

  // The model, the text encoder and the VAE.
  final List<Object> model;
  final List<Object> clip;
  final List<Object> vae;
  if (spec.kind == TrialKind.checkpoint) {
    final ckpt = g.add('CheckpointLoaderSimple', {
      'ckpt_name': nameOf(_fileIn(recipe, const {'checkpoints'}, 'checkpoint')),
    });
    model = _link(ckpt, 0);
    clip = _link(ckpt, 1);
    vae = _link(ckpt, 2);
  } else {
    final diffusion = _fileIn(recipe, const {
      'diffusion_models',
      'unet',
    }, 'diffusion model');
    final loader = loaderFor(diffusion.folder, diffusion.fileName);
    model = _link(
      g.add(loader, {
        'unet_name': nameOf(diffusion),
        if (loader == 'UNETLoader') 'weight_dtype': 'default',
      }),
    );
    final clipType =
        spec.clipType ??
        (throw ArgumentError('${recipe.id}: no CLIP type for ${spec.kind}'));
    final encoders = [
      for (final f in recipe.files)
        if (f.folder == 'text_encoders' || f.folder == 'clip') f,
    ];
    clip = _link(switch (encoders) {
      [final one] => g.add('CLIPLoader', {
        'clip_name': nameOf(one),
        'type': clipType,
      }),
      // ComfyUI tells CLIP-L from T5 by their weights: the order is free.
      [final first, final second] => g.add('DualCLIPLoader', {
        'clip_name1': nameOf(first),
        'clip_name2': nameOf(second),
        'type': clipType,
      }),
      _ => throw ArgumentError(
        '${recipe.id}: ${encoders.length} text encoders',
      ),
    });
    vae = _link(
      g.add('VAELoader', {
        'vae_name': nameOf(_fileIn(recipe, const {'vae'}, 'VAE')),
      }),
    );
  }

  // The model as the sampler takes it: Qwen-Image's Lightning LoRA, then
  // the shift of its sampling.
  var sampled = model;
  for (final lora in recipe.files.where((f) => f.folder == 'loras')) {
    sampled = _link(
      g.add('LoraLoaderModelOnly', {
        'model': sampled,
        'lora_name': nameOf(lora),
        'strength_model': 1.0,
      }),
    );
  }
  final shift = spec.shift;
  if (shift != null) {
    final node = switch (spec.kind) {
      TrialKind.wanTi2v => 'ModelSamplingSD3',
      TrialKind.zImage || TrialKind.qwenImage => 'ModelSamplingAuraFlow',
      _ => throw ArgumentError('${recipe.id}: ${spec.kind} takes no shift'),
    };
    sampled = _link(g.add(node, {'model': sampled, 'shift': shift}));
  }

  // The prompts.
  final text = _link(g.add('CLIPTextEncode', {'text': prompt, 'clip': clip}));
  final guidance = spec.guidance;
  var positive = guidance == null
      ? text
      : _link(
          g.add('FluxGuidance', {'conditioning': text, 'guidance': guidance}),
        );
  var negative = switch (spec.kind) {
    TrialKind.fluxGguf || TrialKind.zImage || TrialKind.flux2Klein => _link(
      g.add('ConditioningZeroOut', {'conditioning': text}),
    ),
    TrialKind.checkpoint || TrialKind.qwenImage || TrialKind.wanTi2v => _link(
      g.add('CLIPTextEncode', {'text': '', 'clip': clip}),
    ),
  };

  var size = <String, Object>{'width': spec.width, 'height': spec.height};

  // The picture to edit: at the pixels the model works with, seen by both
  // prompts.
  if (startImage != null && spec.kind == TrialKind.flux2Klein) {
    final source = _link(
      g.add('ImageScaleToTotalPixels', {
        'image': _link(g.add('LoadImage', {'image': startImage})),
        'upscale_method': 'lanczos',
        'megapixels': 1.0,
        'resolution_steps': 1,
      }),
    );
    final seen = _link(g.add('VAEEncode', {'pixels': source, 'vae': vae}));
    positive = _link(
      g.add('ReferenceLatent', {'conditioning': positive, 'latent': seen}),
    );
    negative = _link(
      g.add('ReferenceLatent', {'conditioning': negative, 'latent': seen}),
    );
    if (sizeOfSource) {
      final read = g.add('GetImageSize', {'image': source});
      size = {'width': _link(read), 'height': _link(read, 1)};
    }
  }

  // The empty latent: an image, or the frames of a video.
  final latent = _link(switch (spec.kind) {
    TrialKind.checkpoint => g.add('EmptyLatentImage', {
      ...size,
      'batch_size': 1,
    }),
    TrialKind.fluxGguf || TrialKind.zImage || TrialKind.qwenImage => g.add(
      'EmptySD3LatentImage',
      {...size, 'batch_size': 1},
    ),
    TrialKind.flux2Klein => g.add('EmptyFlux2LatentImage', {
      ...size,
      'batch_size': 1,
    }),
    TrialKind.wanTi2v => g.add('Wan22ImageToVideoLatent', {
      'vae': vae,
      ...size,
      'length':
          spec.frames ??
          (throw ArgumentError('${recipe.id}: a video without frames')),
      'batch_size': 1,
      if (startImage != null)
        'start_image': _link(g.add('LoadImage', {'image': startImage})),
    }),
  });

  // The sampler: KSampler, or the custom chain of FLUX.2 klein.
  final List<Object> samples;
  if (spec.kind == TrialKind.flux2Klein) {
    final noise = g.add('RandomNoise', {'noise_seed': seed});
    final sampler = g.add('KSamplerSelect', {'sampler_name': spec.sampler});
    final sigmas = g.add('Flux2Scheduler', {'steps': spec.steps, ...size});
    final guider = g.add('CFGGuider', {
      'model': sampled,
      'positive': positive,
      'negative': negative,
      'cfg': spec.cfg,
    });
    samples = _link(
      g.add('SamplerCustomAdvanced', {
        'noise': _link(noise),
        'guider': _link(guider),
        'sampler': _link(sampler),
        'sigmas': _link(sigmas),
        'latent_image': latent,
      }),
    );
  } else {
    samples = _link(
      g.add('KSampler', {
        'model': sampled,
        'seed': seed,
        'steps': spec.steps,
        'cfg': spec.cfg,
        'sampler_name': spec.sampler,
        'scheduler': spec.scheduler,
        'positive': positive,
        'negative': negative,
        'latent_image': latent,
        'denoise': 1.0,
      }),
    );
  }

  final video = spec.kind == TrialKind.wanTi2v;
  final images = _link(
    video && tiledDecode
        ? g.add('VAEDecodeTiled', {
            'samples': samples,
            'vae': vae,
            'tile_size': 256,
            'overlap': 64,
            'temporal_size': 64,
            'temporal_overlap': 8,
          })
        : g.add('VAEDecode', {'samples': samples, 'vae': vae}),
  );
  final String output;
  if (video) {
    final fps =
        spec.fps ?? (throw ArgumentError('${recipe.id}: a video without fps'));
    output = mp4
        ? g.add('SaveVideo', {
            'video': _link(
              g.add('CreateVideo', {'images': images, 'fps': fps.toDouble()}),
            ),
            'filename_prefix': prefix,
            'format': 'mp4',
            'codec': 'h264',
          })
        : g.add('SaveAnimatedWEBP', {
            'images': images,
            'filename_prefix': prefix,
            'fps': fps.toDouble(),
            'lossless': false,
            'quality': 80,
            'method': 'default',
          });
  } else {
    output = g.add('SaveImage', {'images': images, 'filename_prefix': prefix});
  }
  return TrialGraph(prompt: g.nodes, outputNode: output, video: video);
}

/// Why the trial [g] cannot start on this ComfyUI, or null when it can:
/// a node [facts] does not have («Questo ComfyUI non ha il nodo X»), then
/// a file its loader does not list in [loaderNames], node → names, as
/// `ComfyLoaders.names` holds them («ComfyUI non vede il file Y»). A
/// loader whose names are not known sees no file.
String? trialRefusal(
  TrialGraph g, {
  required NodeFacts facts,
  required Map<String, Set<String>> loaderNames,
}) {
  final nodes = [
    for (final node in g.prompt.values)
      if (node is Map) node,
  ];
  for (final node in nodes) {
    final type = node['class_type'];
    if (type is! String || !facts.nodes.contains(type)) {
      return 'Questo ComfyUI non ha il nodo $type';
    }
  }
  for (final node in nodes) {
    final type = node['class_type'] as String;
    final inputs = node['inputs'];
    if (inputs is! Map) continue;
    for (final field in _fileInputs[type] ?? const <String>[]) {
      final name = inputs[field];
      if (name is! String) continue;
      if (!(loaderNames[type]?.contains(name) ?? false)) {
        return 'ComfyUI non vede il file ${name.split('/').last}';
      }
    }
  }
  return null;
}

/// The inputs of each loader that name a file: the fields whose names
/// `ComfyUiClient.loaderFields` reads (that file does IO: not imported
/// here). Every file a trial graph names is one of them; the tests take
/// each one away in turn.
const _fileInputs = <String, List<String>>{
  'CheckpointLoaderSimple': ['ckpt_name'],
  'UnetLoaderGGUF': ['unet_name'],
  'UNETLoader': ['unet_name'],
  'CLIPLoader': ['clip_name'],
  'DualCLIPLoader': ['clip_name1', 'clip_name2'],
  'VAELoader': ['vae_name'],
  'LoraLoaderModelOnly': ['lora_name'],
};

/// A graph being written: its nodes, numbered from 1 in the order added.
class _Graph {
  final nodes = <String, Object?>{};

  /// Adds a node of [type] with [inputs], and gives its id.
  String add(String type, Map<String, Object?> inputs) {
    final id = '${nodes.length + 1}';
    nodes[id] = <String, Object?>{'class_type': type, 'inputs': inputs};
    return id;
  }
}

/// The output [index] of the node [id], as an input takes it.
List<Object> _link(String id, [int index = 0]) => [id, index];

/// The first file of [recipe] in [folders]; an [ArgumentError] naming
/// [what] when it has none.
ModelFile _fileIn(ModelCatalogEntry recipe, Set<String> folders, String what) {
  for (final f in recipe.files) {
    if (folders.contains(f.folder)) return f;
  }
  throw ArgumentError('${recipe.id}: no $what');
}
