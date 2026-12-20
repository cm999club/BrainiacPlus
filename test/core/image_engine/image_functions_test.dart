import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// A workflow of [category] with [tags], read in with [files].
ComfyTemplate _read(
  String name,
  String category,
  List<String> tags, {
  List<TemplateFile> files = const [],
}) => ComfyTemplate(
  name: name,
  title: name,
  category: category,
  tags: tags,
).copyWithWorkflow(files: files, nodeTypes: const {});

TemplateState _state(ComfyTemplate t, TemplateReadiness readiness) =>
    TemplateState(template: t, readiness: readiness);

ModelCatalogEntry _recipe(String id) =>
    recipeEntries.singleWhere((r) => r.id == id);

/// [recipe] with every file on the disk ([onDisk]) or none.
RecipeState _recipeState(ModelCatalogEntry recipe, {required bool onDisk}) =>
    RecipeState(
      recipe: recipe,
      files: [
        for (final f in recipe.files)
          RecipeFileState(
            file: f,
            found: onDisk
                ? IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes)
                : null,
          ),
      ],
    );

void main() {
  test('the functions speak Italian', () {
    const labels = {
      ImageFunction.textToImage: 'Da testo a immagine',
      ImageFunction.editImage: 'Modificare immagini',
      ImageFunction.upscaleImage: 'Ingrandire immagini',
      ImageFunction.imageTools: 'Strumenti per immagini',
      ImageFunction.textToVideo: 'Video da testo',
      ImageFunction.imageToVideo: 'Video da immagine',
      ImageFunction.videoTools: 'Strumenti per video',
      ImageFunction.audio: 'Audio e musica',
      ImageFunction.threeD: '3D',
      ImageFunction.other: 'Altro',
    };
    expect(ImageFunction.values, hasLength(labels.length));
    for (final f in ImageFunction.values) {
      expect(f.label, labels[f], reason: f.name);
    }
  });

  group('functionOf follows §10.2: the first rule that holds', () {
    test('the table of the plan', () {
      const cases = [
        ('Image', ['Text to Image'], ImageFunction.textToImage),
        ('Image', ['Image Edit'], ImageFunction.editImage),
        ('Image Tools', ['Image Upscale'], ImageFunction.upscaleImage),
        ('Image Tools', ['Remove Background'], ImageFunction.imageTools),
        ('Video', ['Image to Video'], ImageFunction.imageToVideo),
        ('Video', ['FLF2V'], ImageFunction.imageToVideo),
        ('Video', ['Text to Video'], ImageFunction.textToVideo),
        ('Video', ['Lip Sync'], ImageFunction.videoTools),
        ('Audio', <String>[], ImageFunction.audio),
        ('3D Model', <String>[], ImageFunction.threeD),
        ('LLM', <String>[], ImageFunction.other),
        ('Product & Ads', ['Image Edit'], ImageFunction.other),
      ];
      for (final (category, tags, function) in cases) {
        expect(functionOf(category, tags), function, reason: '$category $tags');
      }
    });

    test('every editing tag of Image', () {
      for (final tag in [
        'Image Edit',
        'Inpainting',
        'Outpainting',
        'Style Reference',
        'Style Transfer',
        'Relight',
        'ControlNet',
        'Layout',
        'Depth',
      ]) {
        expect(
          functionOf('Image', ['Image', tag]),
          ImageFunction.editImage,
          reason: tag,
        );
      }
    });

    test('the first rule wins', () {
      expect(
        functionOf('Image', ['Image Edit', 'Text to Image']),
        ImageFunction.textToImage,
      );
      expect(
        functionOf('Video', ['Image to Video', 'Text to Video']),
        ImageFunction.textToVideo,
      );
      expect(
        functionOf('Image Tools', ['Remove Background', 'Image Upscale']),
        ImageFunction.upscaleImage,
      );
    });

    test('the rest of each category', () {
      expect(
        functionOf('Video', ['Reference to Video']),
        ImageFunction.imageToVideo,
      );
      expect(functionOf('Video', const []), ImageFunction.videoTools);
      expect(
        functionOf('Video Tools', ['Text to Video']),
        ImageFunction.videoTools,
      );
      expect(functionOf('Image Tools', const []), ImageFunction.imageTools);
      // An image template whose tags explain nothing is no known function.
      expect(functionOf('Image', ['Anime']), ImageFunction.other);
      for (final category in [
        'Vector',
        'LLM',
        'Node Basics',
        'Product & Ads',
        'Character & Fashion',
        'Brand & Design',
        'A category of tomorrow',
      ]) {
        expect(
          functionOf(category, [
            'Text to Image',
            'Image Edit',
            'Image to Video',
          ]),
          ImageFunction.other,
          reason: category,
        );
      }
    });

    test('the templates of the fixture', () {
      final index = parseTemplatesIndex(
        File(
          'test/fixtures/image_engine/templates_index_min.json',
        ).readAsStringSync(),
      );
      ImageFunction of(String name) {
        final t = index.templates.singleWhere((t) => t.name == name);
        return functionOf(t.category, t.tags);
      }

      expect(of('image_z_image_turbo'), ImageFunction.textToImage);
      expect(
        of('utility_z_image_turbo_2k_upscaler.app'),
        ImageFunction.upscaleImage,
      );
      expect(of('image_qwen_image_layered_control'), ImageFunction.imageTools);
      expect(of('video_wan2_2_5B_ti2v'), ImageFunction.textToVideo);
      expect(of('video_wan2_2_14B_flf2v'), ImageFunction.imageToVideo);
      expect(of('utility_relayvsr_video_x2_upscale'), ImageFunction.videoTools);
      expect(of('audio_minimax_music_3'), ImageFunction.audio);
      expect(of('3d_hunyuan3d-v2.1'), ImageFunction.threeD);
      expect(of('llm_qwen3_5_text_gen'), ImageFunction.other);
      expect(of('utility_image_stitch'), ImageFunction.other);
      expect(
        of('templates-1_click_multiple_character_angles-v1.0'),
        ImageFunction.other,
      );
    });
  });

  test('a recipe goes to the function of its purpose', () {
    const functions = {
      ModelPurpose.textToImage: ImageFunction.textToImage,
      ModelPurpose.editing: ImageFunction.editImage,
      ModelPurpose.textToVideo: ImageFunction.textToVideo,
      // A reader's purposes make nothing.
      ModelPurpose.general: ImageFunction.other,
      ModelPurpose.documents: ImageFunction.other,
    };
    expect(ModelPurpose.values, hasLength(functions.length));
    for (final p in ModelPurpose.values) {
      expect(functionOfPurpose(p), functions[p], reason: p.name);
    }
  });

  group('functionsSummaryOf', () {
    // Z-Image Turbo's workflow declares the recipe's three files, by folder
    // and name: one function, counted once, ready when either is (here the
    // workflow).
    final zImage = _recipe('z-image-turbo');
    final zWorkflow = _read(
      'image_z_image_turbo',
      'Image',
      const ['Text to Image'],
      files: [
        for (final f in zImage.files)
          TemplateFile(name: f.fileName, directory: f.folder),
      ],
    );
    final states = [
      _state(zWorkflow, TemplateReadiness.ready),
      _state(
        _read('image_qwen', 'Image', const ['Text to Image']),
        TemplateReadiness.missingFiles,
      ),
      _state(
        _read('video_wan', 'Video', const ['Text to Video']),
        TemplateReadiness.ready,
      ),
      _state(
        const ComfyTemplate(
          name: 'video_wan_i2v',
          title: 'video_wan_i2v',
          category: 'Video',
          tags: ['Image to Video'],
        ),
        TemplateReadiness.unread,
      ),
      _state(_read('audio_x', 'Audio', const []), TemplateReadiness.ready),
      _state(
        _read('audio_y', 'Audio', const []),
        TemplateReadiness.missingNode,
      ),
    ];
    final recipes = [
      // Not on the disk, but one with its workflow, which is ready.
      _recipeState(zImage, onDisk: false),
      _recipeState(_recipe('sd15'), onDisk: true),
      _recipeState(_recipe('flux2-klein-4b'), onDisk: false),
    ];

    test('ready over total, in all and per function, in the order of the '
        'functions', () {
      final summary = functionsSummaryOf(states, recipes);
      expect(summary.ready, 4);
      expect(summary.total, 8);
      expect(summary.functions, [
        (ImageFunction.textToImage, 2, 3),
        (ImageFunction.editImage, 0, 1),
        (ImageFunction.textToVideo, 1, 1),
        (ImageFunction.imageToVideo, 0, 1),
        (ImageFunction.audio, 1, 2),
      ]);
    });

    test('the top: the three with the most ready, then the most in all', () {
      expect(functionsSummaryOf(states, recipes).top, [
        (ImageFunction.textToImage, 2, 3),
        (ImageFunction.audio, 1, 2),
        (ImageFunction.textToVideo, 1, 1),
      ]);
    });

    test('a recipe counts on its own when no workflow read has its files', () {
      final unread = [
        _state(
          const ComfyTemplate(
            name: 'image_z_image_turbo',
            title: 'Z',
            category: 'Image',
            tags: ['Text to Image'],
          ),
          TemplateReadiness.unread,
        ),
      ];
      final summary = functionsSummaryOf(unread, [
        _recipeState(zImage, onDisk: true),
      ]);
      expect(summary.functions, [(ImageFunction.textToImage, 1, 2)]);
      expect((summary.ready, summary.total), (1, 2));
    });

    // Fix A's carry A1: since ruling R58 ComfyUI's Wan 2.2 5B workflow is
    // not ready where the app's recipe puts the model
    // (diffusion_models/wan22/), although the recipe, whose graph names
    // that path, runs: the two were counted as the workflow is.
    group('a recipe and the workflow with its files', () {
      final wan = _recipe('wan22-ti2v-5b');
      final files = [
        for (final f in wan.files)
          TemplateFile(name: f.fileName, directory: f.folder),
      ];
      final t2v = _read('video_wan2_2_5B_ti2v', 'Video', const [
        'Text to Video',
      ], files: files);

      test('one entry, ready when either is, each by its own state', () {
        for (final (workflow, recipeReady, ready) in [
          (TemplateReadiness.inSubfolder, true, 1),
          (TemplateReadiness.ready, false, 1),
          (TemplateReadiness.ready, true, 1),
          (TemplateReadiness.inSubfolder, false, 0),
          (TemplateReadiness.missingFiles, false, 0),
        ]) {
          final summary = functionsSummaryOf(
            [_state(t2v, workflow)],
            [_recipeState(wan, onDisk: recipeReady)],
          );
          expect(summary.functions, [
            (ImageFunction.textToVideo, ready, 1),
          ], reason: '$workflow, recipe ready: $recipeReady');
          expect((summary.ready, summary.total), (ready, 1));
        }
      });

      test('the recipe is the workflow of its own function: another with '
          'the same files counts by its own state', () {
        final i2v = _read('video_wan2_2_next_i2v', 'Video', const [
          'Image to Video',
        ], files: files);
        final summary = functionsSummaryOf(
          [
            _state(i2v, TemplateReadiness.tooOld),
            _state(t2v, TemplateReadiness.inSubfolder),
          ],
          [_recipeState(wan, onDisk: true)],
        );
        expect(summary.functions, [
          (ImageFunction.textToVideo, 1, 1),
          (ImageFunction.imageToVideo, 0, 1),
        ]);
        expect((summary.ready, summary.total), (1, 2));
      });
    });

    test('nothing at all: nothing ready, no function', () {
      final summary = functionsSummaryOf(const [], const []);
      expect((summary.ready, summary.total), (0, 0));
      expect(summary.functions, isEmpty);
      expect(summary.top, isEmpty);
    });
  });

  // The recipe a workflow is, by the rule the summary counts by: where the
  // page «Funzioni» reads a workflow's licence when no suggestion said it
  // (final review F4).
  group('recipeOfTemplate', () {
    final wan = _recipe('wan22-ti2v-5b');

    /// ComfyUI's «Wan 2.2 5B» workflow: the recipe's files by folder and
    /// name, in another order, the model at the root of its folder.
    final wanWorkflow = _read(
      'video_wan2_2_5B_ti2v',
      'Video',
      const ['Text to Video'],
      files: [
        TemplateFile(name: 'wan2.2_vae.safetensors', directory: 'vae'),
        TemplateFile(
          name: 'wan2.2_ti2v_5B_fp16.safetensors',
          directory: 'diffusion_models',
        ),
        TemplateFile(
          name: 'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
          directory: 'text_encoders',
        ),
      ],
    );

    test('the recipe with the same files, by folder pair and name', () {
      expect(recipeOfTemplate(wanWorkflow, recipeEntries), same(wan));
      // `unet` and `diffusion_models` are one pair, `clip` and
      // `text_encoders` another.
      final paired = _read(
        'video_wan_paired',
        'Video',
        const ['Text to Video'],
        files: [
          TemplateFile(name: 'wan2.2_vae.safetensors', directory: 'vae'),
          TemplateFile(
            name: 'wan2.2_ti2v_5B_fp16.safetensors',
            directory: 'unet',
          ),
          TemplateFile(
            name: 'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
            directory: 'clip',
          ),
        ],
      );
      expect(recipeOfTemplate(paired, recipeEntries), same(wan));
    });

    test('none for other files, one file less, an unread workflow, or one '
        'without files', () {
      final fewer = _read(
        'video_wan_vae',
        'Video',
        const ['Text to Video'],
        files: [TemplateFile(name: 'wan2.2_vae.safetensors', directory: 'vae')],
      );
      expect(recipeOfTemplate(fewer, recipeEntries), isNull);
      const unread = ComfyTemplate(
        name: 'video_wan2_2_5B_ti2v',
        title: 'Wan',
        category: 'Video',
        tags: ['Text to Video'],
      );
      expect(recipeOfTemplate(unread, recipeEntries), isNull);
      expect(
        recipeOfTemplate(
          _read('llm', 'LLM', const ['Text Generation']),
          recipeEntries,
        ),
        isNull,
      );
      // The gated recipe has no files: no workflow is it.
      expect(
        recipeOfTemplate(_read('image_flux3', 'Image', const ['Image Edit']), [
          _recipe('flux3-image-klein'),
        ]),
        isNull,
      );
    });
  });
}
