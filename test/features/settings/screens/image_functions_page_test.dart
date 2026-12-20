// «Funzioni di ComfyUI» (spec 2026-11-23-image-engine-deck, §10.3 and
// §10.4): ComfyUI's workflows on this machine, grouped by function, each
// with its preview, title, maker, state, pill, licence and actions; the
// app's recipes; the user's own workflows. ComfyUI, Hugging Face, the
// downloader and the disk are fakes: nothing leaves the test, nothing is
// written, and the templates and suggestions are given as they are (their
// real builds run on another isolate, which `pump` does not wait for).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/image_engine/image_suggestions.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/io/hf_file_download.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/services/image_models_catalog.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_functions_page.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/capability_chip.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/catalog_row.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/fit_pill.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/gpu_block_note.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/row_download.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/recipe_rows.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/model_catalog/machine_fixtures.dart';
import '../../../support/find_tooltip.dart';
import '../images_fakes.dart';
import '../settings_screen_fakes.dart' show SeededSettings;

/// ComfyUI as the image engine, at its default address.
const _comfyui = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// ComfyUI 0.46.0, as it says of itself on this machine.
const _stats = ComfySystemStats(
  version: '0.46.0',
  pytorch: '2.10.0+rocm7.2.2',
  devices: [
    ComfyDevice(
      name: 'AMD Radeon Graphics',
      type: 'cuda',
      index: 0,
      vramTotal: 34208743424,
      vramFree: 33000000000,
    ),
  ],
);

/// A 1×1 PNG: the preview the fake ComfyUI serves for Z-Image Turbo.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// A file a workflow declares, from [repo] on huggingface.co (`resolve` at
/// `main`), or from [url] when given; [bytes] once Hugging Face said them.
TemplateFile _file(
  String directory,
  String name, {
  String repo = 'Comfy-Org/z_image_turbo',
  String? url,
  int? bytes,
}) => TemplateFile(
  name: name,
  directory: directory,
  url:
      url ??
      'https://huggingface.co/$repo/resolve/main/split_files/$directory/$name',
  bytes: bytes,
);

/// A workflow of ComfyUI's index, read in with [files] and [nodes].
ComfyTemplate _workflow(
  String name, {
  required String title,
  required String category,
  required List<String> tags,
  required List<String> models,
  required List<TemplateFile> files,
  Set<String> nodes = const {'UNETLoader', 'CLIPLoader', 'VAELoader'},
  int? size,
  String? minComfy,
  bool openSource = true,
  int usage = 0,
}) => ComfyTemplate(
  name: name,
  title: title,
  category: category,
  tags: tags,
  models: models,
  sizeBytes: size,
  minComfy: minComfy,
  openSource: openSource,
  usage: usage,
).copyWithWorkflow(files: files, nodeTypes: nodes);

// Z-Image Turbo's files as Hugging Face sizes them (the bf16 and the
// encoder together are the 19,4 GB of its index).
const _bf16 = 12309866400;
const _qwen = 8520724986;
const _ae = 335304388;

List<TemplateFile> _zImageFiles({bool sized = false}) => [
  _file(
    'diffusion_models',
    'z_image_turbo_bf16.safetensors',
    bytes: sized ? _bf16 : null,
  ),
  _file('text_encoders', 'qwen_3_4b.safetensors', bytes: sized ? _qwen : null),
  _file('vae', 'ae.safetensors', bytes: sized ? _ae : null),
];

List<TemplateFile> _kleinFiles({bool sized = false}) => [
  _file(
    'diffusion_models',
    'flux-2-klein-4b.safetensors',
    repo: 'Comfy-Org/flux2-klein',
    bytes: sized ? 7751105712 : null,
  ),
  _file(
    'vae',
    'flux2-vae.safetensors',
    repo: 'Comfy-Org/flux2-klein',
    bytes: sized ? 336211292 : null,
  ),
];

List<TemplateFile> _wanFiles() => [
  _file(
    'diffusion_models',
    'wan2.2_ti2v_5B_fp16.safetensors',
    repo: 'Comfy-Org/Wan_2.2_ComfyUI_Repackaged',
  ),
  _file('vae', 'wan2.2_vae.safetensors', repo: 'Comfy-Org/Wan_2.2_Repackaged'),
  _file(
    'text_encoders',
    'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
    repo: 'Comfy-Org/Wan_2.1_ComfyUI_repackaged',
  ),
];

/// Z-Image Turbo: two of its three files missing.
ComfyTemplate _zImage({bool sized = false}) => _workflow(
  'image_z_image_turbo',
  title: 'Z-Image-Turbo: Text to Image',
  category: 'Image',
  tags: const ['Image', 'Text to Image'],
  models: const ['Z-Image-Turbo'],
  size: 20830591386,
  minComfy: '0.11.0',
  usage: 14088,
  files: _zImageFiles(sized: sized),
);

/// FLUX.2 Klein: its VAE's place holds another file of the same name.
ComfyTemplate _klein({bool sized = false}) => _workflow(
  'image_flux2_klein_4b_edit',
  title: 'Flux.2 Klein 4B: Image Edit',
  category: 'Image',
  tags: const ['Image', 'Image Edit'],
  models: const ['Flux.2 Klein'],
  size: 8087317004,
  files: _kleinFiles(sized: sized),
);

/// ComfyUI's templates, as `comfyTemplatesProvider` gives them: one of a
/// kind for every line of §10.3, and a partner one that never shows.
List<ComfyTemplate> _templates() => [
  _zImage(),
  _workflow(
    'image_z_image_turbo_int8',
    title: 'Z-Image-Turbo Int8: Text to Image',
    category: 'Image',
    tags: const ['Text to Image', 'Int8'],
    models: const ['Z-Image-Turbo'],
    size: 12133282611,
    usage: 141,
    files: [
      _file('diffusion_models', 'z_image_turbo_int8.safetensors'),
      _file('vae', 'ae.safetensors'),
    ],
  ),
  _klein(),
  _workflow(
    'video_wan2_2_5B_ti2v_gguf',
    title: 'Wan 2.2 5B GGUF: Text to Video',
    category: 'Video',
    tags: const ['Text to Video', 'Video'],
    models: const ['Wan2.2', 'Wan'],
    nodes: const {'UnetLoaderGGUF', 'CLIPLoader', 'VAELoader'},
    files: [
      _file(
        'unet',
        'Wan2.2-TI2V-5B-Q8_0.gguf',
        url:
            'https://huggingface.co/QuantStack/Wan2.2-TI2V-5B-GGUF/resolve/'
            'main/Wan2.2-TI2V-5B-Q8_0.gguf',
      ),
      _file('vae', 'wan2.2_vae.safetensors'),
    ],
  ),
  _workflow(
    'video_wan2_2_5B_ti2v',
    title: 'Wan 2.2 5B: Text to Video',
    category: 'Video',
    tags: const ['Text to Video', 'Video'],
    models: const ['Wan2.2', 'Wan'],
    files: _wanFiles(),
  ),
  _workflow(
    'video_wan2_2_next_i2v',
    title: 'Wan 2.2 Next: Image to Video',
    category: 'Video',
    tags: const ['Image to Video', 'Video'],
    models: const ['Wan2.2', 'Wan'],
    minComfy: '0.99.0',
    files: _wanFiles(),
  ),
  _workflow(
    '3d_hunyuan3d-v2.1',
    title: 'HY 3D 2.1: Single View to Model',
    category: '3D Model',
    tags: const ['Image to 3D', '3D'],
    models: const ['Hunyuan3D', 'Tencent'],
    files: [
      _file(
        'checkpoints',
        'hunyuan3d-dit-v2-1.ckpt',
        url:
            'https://huggingface.co/tencent/Hunyuan3D-2.1/resolve/main/'
            'hunyuan3d-dit-v2-1/model.fp16.ckpt',
      ),
    ],
  ),
  _workflow(
    'llm_qwen3_5_text_gen',
    title: 'Qwen3.5: Text Generation',
    category: 'LLM',
    tags: const ['Text Generation'],
    models: const ['Qwen3.5'],
    size: 9341553869,
    files: [
      _file(
        'text_encoders',
        'qwen_3.5_9b.safetensors',
        repo: 'Comfy-Org/Qwen3.5',
      ),
    ],
  ),
  _workflow(
    'api_ideogram_v4_6_t2i',
    title: 'Ideogram 4.6: Text to Image',
    category: 'Image',
    tags: const ['API', 'Text to Image'],
    models: const ['Ideogram'],
    openSource: false,
    files: const [],
  ),
];

IndexedFile _f(String folder, String rel, int bytes) =>
    IndexedFile(folder: folder, relPath: rel, bytes: bytes);

/// The models folder: Z-Image's VAE, the Int8 model, a FLUX.2 VAE of
/// another size where Klein's would go, and every file of the two Wan 2.2
/// workflows.
final _index = ModelFolderIndex(
  rootExists: true,
  files: [
    _f('vae', 'ae.safetensors', _ae),
    _f('diffusion_models', 'z_image_turbo_int8.safetensors', 6442450944),
    _f('vae', 'flux2-vae.safetensors', 168118206),
    _f('unet', 'Wan2.2-TI2V-5B-Q8_0.gguf', 5400000000),
    _f('vae', 'wan2.2_vae.safetensors', 1409400960),
    _f('diffusion_models', 'wan22/wan2.2_ti2v_5B_fp16.safetensors', 9999658848),
    _f('text_encoders', 'umt5_xxl_fp8_e4m3fn_scaled.safetensors', 6735906897),
  ],
);

/// What the nodes of this ComfyUI are: no ComfyUI-GGUF.
const _facts = NodeFacts(
  nodes: {'UNETLoader', 'CLIPLoader', 'VAELoader'},
  apiNodes: {},
  customPacks: {},
);

/// A row of «Modelli consigliati» for [t], sized: where the Functions page
/// reads its files' sizes and its licence.
(ImageSuggestion, FitVerdict) _suggested(ComfyTemplate t, String licence) => (
  ImageSuggestion(
    id: 'comfy:${t.name}',
    kind: SuggestionKind.pipeline,
    function: functionOf(t.category, t.tags),
    title: t.title,
    maker: t.models.first,
    sources: const {SuggestionSource.comfy, SuggestionSource.huggingFace},
    template: t,
    downloadBytes: t.files.fold<int>(0, (s, f) => s + f.bytes!),
    peakVramBytes: 14255783524,
    licence: licenceOf(licence),
  ),
  const FitVerdict(
    fit: Fit.fitsNow,
    label: 'Ci sta adesso',
    needBytes: 14255783524,
  ),
);

/// The suggestions once Hugging Face said the sizes (`paths-info`).
SuggestionsSnapshot _sized() => SuggestionsSnapshot(
  ranked: [
    _suggested(_zImage(sized: true), 'cc-by-nc-4.0'),
    _suggested(_klein(sized: true), 'apache-2.0'),
  ],
  lookOnly: const [],
  sources: const [],
);

/// The suggestions before Hugging Face answered: no size known.
const _unsized = SuggestionsSnapshot(ranked: [], lookOnly: [], sources: []);

/// What the fake ComfyUI was asked and what it opened.
class _Opened {
  final opened = <Uri>[];
  final bytesAsked = <String>[];
}

Future<_Opened> _open(
  WidgetTester tester, {
  SuggestionsSnapshot suggestions = _unsized,
  bool fromCache = false,
  List<String>? userWorkflows,
  bool realRecipes = false,
  ImageFunction? only,
  FakeHfHubClient? hub,
  FakeHfFileDownloader? downloader,
  Set<String> cut = const {},
  List<IndexedFile> more = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1280, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final seen = _Opened();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => SeededSettings(_comfyui),
        ),
        ...imagesFakes(
          comfyStats: _stats,
          folderIndex: cut.isEmpty && more.isEmpty
              ? _index
              : ModelFolderIndex(
                  rootExists: true,
                  files: [..._index.files, ...more],
                  cutFolders: cut,
                ),
          hfDownloader: downloader ?? FakeHfFileDownloader(),
        ),
        ...imageFakes(
          hub: hub,
          opened: seen.opened,
          comfy: (endpoint) => fakeComfyClient(
            endpoint,
            get: (url, timeout) async => url.path == '/api/userdata'
                ? ComfyHttpReply(200, jsonEncode(userWorkflows ?? const []))
                : const ComfyHttpReply(404, ''),
            getBytes: (url, timeout, maxBytes) async {
              seen.bytesAsked.add(url.path);
              return url.path == '/templates/image_z_image_turbo-1.webp'
                  ? _png
                  : null;
            },
          ),
        ),
        comfyTemplatesProvider.overrideWith(
          (ref) async => TemplatesSnapshot(
            version: '0.11.114',
            readAt: DateTime(2026, 11, 23, 18, 5),
            fromCache: fromCache,
            templates: _templates(),
            skipped: 0,
          ),
        ),
        comfyNodeFactsProvider.overrideWith((ref) async => _facts),
        imageSuggestionsProvider.overrideWith((ref) async => suggestions),
        imageModelsFolderProvider.overrideWithValue((
          path: '/home/tester/ai/models/comfyui',
          home: '/home/tester',
        )),
        if (!realRecipes)
          recipeStatesProvider.overrideWithValue(const AsyncValue.data([])),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: only == null
            ? const ImageFunctionsPage()
            : const Scaffold(body: Text('la scheda')),
      ),
    ),
  );
  if (only != null) {
    unawaited(
      ImageFunctionsPage.open(
        tester.element(find.text('la scheda')),
        only: only,
      ),
    );
  }
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return seen;
}

Finder _row(String name) =>
    find.byKey(ValueKey('image.template.row.$name'), skipOffstage: false);

Finder _inRow(String name, Finder what) =>
    find.descendant(of: _row(name), matching: what);

Finder _chip(String key) => find.byKey(ValueKey('image.functions.$key'));

void main() {
  group('the top', () {
    testWidgets('a chip per function, with ready over total', (tester) async {
      await _open(tester);
      // Wan 2.2 5B's model sits in diffusion_models/wan22/: not ready
      // (ruling R58).
      expect(find.text('Tutte 1 / 8'), findsOneWidget);
      expect(find.text('Da testo a immagine 1 / 2'), findsOneWidget);
      expect(find.text('Modificare immagini 0 / 1'), findsOneWidget);
      expect(find.text('Video da testo 0 / 2'), findsOneWidget);
      expect(find.text('Video da immagine 0 / 1'), findsOneWidget);
      expect(find.text('3D 0 / 1'), findsOneWidget);
      expect(find.text('Altro 0 / 1'), findsOneWidget);
      // A function with nothing has no chip; a partner workflow never shows.
      expect(find.textContaining('Audio e musica'), findsNothing);
      expect(find.textContaining('Ideogram'), findsNothing);
    });

    testWidgets('a function chip keeps only its rows', (tester) async {
      await _open(tester);
      await tester.tap(find.text('Video da testo 0 / 2'));
      await tester.pump();
      expect(_row('video_wan2_2_5B_ti2v'), findsOneWidget);
      expect(_row('video_wan2_2_5B_ti2v_gguf'), findsOneWidget);
      expect(_row('image_z_image_turbo'), findsNothing);
      expect(_row('video_wan2_2_next_i2v'), findsNothing);
    });

    testWidgets('«Solo pronte» hides the rows that are not ready', (
      tester,
    ) async {
      await _open(tester);
      expect(_row('image_z_image_turbo'), findsOneWidget);
      await tester.tap(_chip('readyOnly'));
      await tester.pump();
      expect(_row('image_z_image_turbo_int8'), findsOneWidget);
      for (final name in [
        // Its model only in a subfolder (ruling R58).
        'video_wan2_2_5B_ti2v',
        'image_z_image_turbo',
        'image_flux2_klein_4b_edit',
        'video_wan2_2_5B_ti2v_gguf',
        'video_wan2_2_next_i2v',
        '3d_hunyuan3d-v2.1',
        'llm_qwen3_5_text_gen',
      ]) {
        expect(_row(name), findsNothing, reason: name);
      }
    });

    testWidgets('«Ci stanno adesso» keeps the rows whose pill says so; a '
        'size not known yet has no pill, and goes', (tester) async {
      await _open(tester);
      await tester.tap(_chip('fitsNow'));
      await tester.pump();
      for (final name in [
        'image_z_image_turbo_int8',
        'video_wan2_2_5B_ti2v_gguf',
        'video_wan2_2_5B_ti2v',
        'video_wan2_2_next_i2v',
      ]) {
        expect(_row(name), findsOneWidget, reason: name);
      }
      for (final name in [
        'image_z_image_turbo',
        'image_flux2_klein_4b_edit',
        '3d_hunyuan3d-v2.1',
        'llm_qwen3_5_text_gen',
      ]) {
        expect(_row(name), findsNothing, reason: name);
      }
    });

    testWidgets('a search for «wan» keeps only the Wan rows', (tester) async {
      await _open(tester);
      await tester.enterText(_chip('search'), 'wan');
      await tester.pump();
      expect(_row('video_wan2_2_5B_ti2v'), findsOneWidget);
      expect(_row('video_wan2_2_5B_ti2v_gguf'), findsOneWidget);
      expect(_row('video_wan2_2_next_i2v'), findsOneWidget);
      for (final name in [
        'image_z_image_turbo',
        'image_z_image_turbo_int8',
        'image_flux2_klein_4b_edit',
        '3d_hunyuan3d-v2.1',
        'llm_qwen3_5_text_gen',
      ]) {
        expect(_row(name), findsNothing, reason: name);
      }
    });

    testWidgets('open(only: textToVideo) opens with that chip chosen', (
      tester,
    ) async {
      await _open(tester, only: ImageFunction.textToVideo);
      expect(find.text(ImageFunctionsPage.title), findsOneWidget);
      expect(
        find.text(
          'Cosa sa fare il ComfyUI di questa macchina, cosa è pronto e cosa '
          'manca.',
        ),
        findsOneWidget,
      );
      final chip = tester.widget<ChoiceChip>(_chip('chip.textToVideo'));
      expect(chip.selected, isTrue);
      expect(tester.widget<ChoiceChip>(_chip('chip.all')).selected, isFalse);
      expect(_row('video_wan2_2_5B_ti2v'), findsOneWidget);
      expect(_row('image_z_image_turbo'), findsNothing);
    });
  });

  group('the rows', () {
    testWidgets('preview from ComfyUI, title, maker, state, pill, licence', (
      tester,
    ) async {
      final seen = await _open(tester, suggestions: _sized());
      expect(
        seen.bytesAsked,
        contains('/templates/image_z_image_turbo-1.webp'),
      );
      final thumb = tester.widget<Image>(
        find.byKey(const ValueKey('image.template.thumb.image_z_image_turbo')),
      );
      // Kept small in memory: the preview is decoded at the row's size.
      final image = thumb.image;
      final memory =
          (image is ResizeImage ? image.imageProvider : image) as MemoryImage;
      expect(memory.bytes, _png);
      expect(
        _inRow(
          'image_z_image_turbo',
          find.text('Z-Image-Turbo: Text to Image'),
        ),
        findsOneWidget,
      );
      expect(
        _inRow('image_z_image_turbo', find.byType(ModelMark)),
        findsOneWidget,
      );
      expect(
        _inRow('image_z_image_turbo', find.text('Mancano 2 file · 19,4 GB')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FitPill>(
              _inRow('image_z_image_turbo', find.byType(FitPill)),
            )
            .verdict
            .label,
        'Ci sta adesso',
      );
      // The licence Hugging Face says, as a chip.
      expect(
        _inRow('image_z_image_turbo', find.text('non commerciale')),
        findsOneWidget,
      );
      // A maker the app knows has its logo.
      final qwen = tester.widget<ModelMark>(
        _inRow('llm_qwen3_5_text_gen', find.byType(ModelMark)),
      );
      expect(qwen.brand?.maker, ModelMaker.qwen);
    });

    // A ready workflow is never ranked among the suggestions: its licence
    // is its recipe's when the app has one with its files, else nobody's
    // (final review F4).
    testWidgets('the licence of the recipe with the same files; one nobody '
        'read is «licenza non letta», never «con condizioni»', (tester) async {
      await _open(tester);
      // Wan 2.2 5B is the app's Wan 2.2 TI2V 5B by its files: Apache 2.0,
      // no chip, as the recipe's own row on this page.
      const wan = 'video_wan2_2_5B_ti2v';
      expect(_inRow(wan, find.byType(CapabilityChip)), findsNothing);
      final licence = tester.widget<CatalogRow>(_row(wan)).entry.licence;
      expect((licence.name, licence.use), ('Apache-2.0', LicenceUse.free));
      // Int8 has no recipe and no suggestion: nobody said its licence.
      const int8 = 'image_z_image_turbo_int8';
      expect(_inRow(int8, find.text('licenza non letta')), findsOneWidget);
      expect(_inRow(int8, findTooltip('sconosciuta')), findsOneWidget);
      expect(find.text('licenza con condizioni'), findsNothing);
    });

    testWidgets('a ready workflow reads «Pronta»; Int8 adds its note', (
      tester,
    ) async {
      await _open(tester);
      expect(
        _inRow('image_z_image_turbo_int8', find.text('Pronta')),
        findsOneWidget,
      );
      expect(
        _inRow(
          'image_z_image_turbo_int8',
          find.text('Int8: da provare su ROCm'),
        ),
        findsOneWidget,
      );
      expect(
        _inRow('image_z_image_turbo_int8', find.byType(FitPill)),
        findsOneWidget,
      );
      // No Int8 note where the tag is not.
      expect(
        _inRow('video_wan2_2_5B_ti2v', find.text('Int8: da provare su ROCm')),
        findsNothing,
      );
    });

    // Ruling R58: ComfyUI's Wan 2.2 5B workflow asks its loader for the
    // bare wan2.2_ti2v_5B_fp16.safetensors; the app's own Wan recipe puts
    // it in diffusion_models/wan22/, which ComfyUI lists as
    // wan22/wan2.2_ti2v_5B_fp16.safetensors: «Value not in list».
    testWidgets('a file only in a subfolder: where it is and how to pick it '
        'in ComfyUI; no «Scarica», and not ready', (tester) async {
      await _open(tester);
      const wan = 'video_wan2_2_5B_ti2v';
      expect(
        _inRow(
          wan,
          find.text(
            "Il file c'è in diffusion_models/wan22/: in ComfyUI sceglilo nel "
            'caricatore',
          ),
        ),
        findsOneWidget,
      );
      expect(_inRow(wan, find.text('Pronta')), findsNothing);
      expect(_inRow(wan, find.textContaining('Scarica')), findsNothing);
      expect(_inRow(wan, find.textContaining('Manca')), findsNothing);
      expect(find.text('Video da testo 0 / 2'), findsOneWidget);
    });

    // Fix A's carry A1: the app's own Wan recipe, whose graph names that
    // very path, runs: its function counts as ready by the recipe's own
    // state, while the workflow's row still says where its file is.
    testWidgets('…while the app\'s Wan recipe, ready, makes its function '
        'ready in the chips', (tester) async {
      await _open(tester, realRecipes: true);
      expect(find.text('Video da testo 1 / 2'), findsOneWidget);
      expect(_inRow('video_wan2_2_5B_ti2v', find.text('Pronta')), findsNothing);
    });

    // C2 (re-review of fix A, ruling R58): ComfyUI reads unet before
    // diffusion_models, so another file of the name there is what its
    // loader loads; the row named only the declared folder.
    testWidgets('another file of the name where ComfyUI reads first: the '
        'row and its file line say in which folder', (tester) async {
      await _open(
        tester,
        suggestions: _sized(),
        more: [_f('unet', 'z_image_turbo_bf16.safetensors', 11000000000)],
      );
      const z = 'image_z_image_turbo';
      expect(
        _inRow(
          z,
          find.text(
            'Esiste già un z_image_turbo_bf16.safetensors diverso in unet: '
            'spostalo o rinominalo, poi controlla di nuovo.',
          ),
        ),
        findsOneWidget,
      );
      expect(_inRow(z, find.textContaining('Scarica')), findsNothing);
      await tester.tap(_inRow(z, find.text('File (3)')));
      await tester.pumpAndSettle();
      expect(
        _inRow(
          z,
          find.textContaining(
            'diffusion_models/z_image_turbo_bf16.safetensors · 11,5 GB · '
            'esiste già un z_image_turbo_bf16.safetensors diverso in unet',
          ),
        ),
        findsOneWidget,
      );
    });

    // Ruling R61 (review ORD-1): a folder the app read only in part may
    // hold the file beyond what it read.
    testWidgets('a file in a folder read in part is «non letto»: never '
        '«Manca», never downloaded', (tester) async {
      await _open(tester, cut: {'text_encoders'});
      const z = 'image_z_image_turbo';
      // Its encoder is not read; only its model is missing.
      expect(
        _inRow(z, find.text('Manca 1 file · fino a 19,4 GB')),
        findsOneWidget,
      );
      expect(
        _inRow(
          z,
          find.text(
            '1 file non letto: la cartella text_encoders ha più di 400 file, '
            'la app ne legge 400',
          ),
        ),
        findsOneWidget,
      );
      // Only the qwen encoder of this LLM workflow: not read, nothing to
      // download.
      const llm = 'llm_qwen3_5_text_gen';
      expect(
        _inRow(
          llm,
          find.text(
            '1 file non letto: la cartella text_encoders ha più di 400 file, '
            'la app ne legge 400',
          ),
        ),
        findsOneWidget,
      );
      expect(_inRow(llm, find.textContaining('Scarica')), findsNothing);
      expect(_inRow(llm, find.textContaining('Manca')), findsNothing);
    });

    testWidgets('before Hugging Face answers: «fino a» the size of the index, '
        'and no pill', (tester) async {
      await _open(tester);
      expect(
        _inRow(
          'image_z_image_turbo',
          find.text('Mancano 2 file · fino a 19,4 GB'),
        ),
        findsOneWidget,
      );
      expect(_inRow('image_z_image_turbo', find.byType(FitPill)), findsNothing);
      expect(
        _inRow(
          'image_z_image_turbo',
          find.widgetWithText(
            SettingsAction,
            'Scarica i mancanti · fino a 19,4 GB',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _inRow(
          'llm_qwen3_5_text_gen',
          find.text('Manca 1 file · fino a 8,7 GB'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a missing node, a ComfyUI too old', (tester) async {
      await _open(tester);
      expect(
        _inRow(
          'video_wan2_2_5B_ti2v_gguf',
          find.text('Serve il nodo UnetLoaderGGUF'),
        ),
        findsOneWidget,
      );
      expect(
        _inRow(
          'video_wan2_2_next_i2v',
          find.text('Serve ComfyUI 0.99.0 o più nuovo (hai 0.46.0)'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a file the app does not download: no «Scarica»', (
      tester,
    ) async {
      await _open(tester);
      expect(
        _inRow(
          '3d_hunyuan3d-v2.1',
          find.text('Questo file la app non lo scarica: aprilo in ComfyUI.'),
        ),
        findsOneWidget,
      );
      expect(
        _inRow('3d_hunyuan3d-v2.1', find.textContaining('Scarica')),
        findsNothing,
      );
      expect(
        _inRow(
          '3d_hunyuan3d-v2.1',
          find.widgetWithText(SettingsAction, 'Apri in ComfyUI'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('another file of the same name in the way: said, and no '
        '«Scarica» (Review Focus 4)', (tester) async {
      await _open(tester, suggestions: _sized());
      expect(
        _inRow(
          'image_flux2_klein_4b_edit',
          find.text(
            'Esiste già un flux2-vae.safetensors diverso in vae: spostalo o '
            'rinominalo, poi controlla di nuovo.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _inRow('image_flux2_klein_4b_edit', find.textContaining('Scarica')),
        findsNothing,
      );
    });
  });

  group('the actions', () {
    testWidgets('«Scarica i mancanti · 19,4 GB» pins and fetches the missing '
        'files, by folder and name', (tester) async {
      final hub = FakeHfHubClient();
      final downloader = FakeHfFileDownloader();
      await _open(
        tester,
        suggestions: _sized(),
        hub: hub,
        downloader: downloader,
      );
      await tester.tap(
        _inRow(
          'image_z_image_turbo',
          find.widgetWithText(SettingsAction, 'Scarica i mancanti · 19,4 GB'),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(hub.pinned, [
        (
          'Comfy-Org/z_image_turbo',
          'main',
          'split_files/diffusion_models/z_image_turbo_bf16.safetensors',
        ),
        (
          'Comfy-Org/z_image_turbo',
          'main',
          'split_files/text_encoders/qwen_3_4b.safetensors',
        ),
      ]);
      expect(
        [for (final f in downloader.fetches) '${f.file.folder}/${f.file.path}'],
        [
          'diffusion_models/z_image_turbo_bf16.safetensors',
          'text_encoders/qwen_3_4b.safetensors',
        ],
      );
      expect(downloader.fetches.first.root, '/home/tester/ai/models/comfyui');
    });

    testWidgets('«Apri in ComfyUI» opens the workflow by its name', (
      tester,
    ) async {
      final seen = await _open(tester);
      await tester.tap(
        _inRow(
          'image_z_image_turbo',
          find.widgetWithText(SettingsAction, 'Apri in ComfyUI'),
        ),
      );
      await tester.pump();
      expect(seen.opened, [
        Uri.parse('http://127.0.0.1:8188/?template=image_z_image_turbo'),
      ]);
    });

    testWidgets('ComfyUI off, the snapshot from the cache: the head says when, '
        'and no preview is asked', (tester) async {
      final seen = await _open(tester, fromCache: true);
      expect(
        find.text("Dall'ultima volta che ComfyUI era acceso, il 23 novembre."),
        findsOneWidget,
      );
      expect(seen.bytesAsked, isEmpty);
      expect(_row('image_z_image_turbo'), findsOneWidget);
    });
  });

  group('the other sections', () {
    testWidgets('«I tuoi workflow»: the names, and «Apri ComfyUI» at its '
        'address', (tester) async {
      final seen = await _open(tester, userWorkflows: ['ritratto.json']);
      expect(find.text('I tuoi workflow'), findsOneWidget);
      final section = find.byKey(
        const ValueKey('image.functions.userWorkflows'),
      );
      expect(
        find.descendant(of: section, matching: find.text('ritratto')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: section, matching: find.byType(SettingsAction)),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: section,
          matching: find.widgetWithText(SettingsAction, 'Apri ComfyUI'),
        ),
      );
      await tester.pump();
      expect(seen.opened, [Uri.parse('http://127.0.0.1:8188/')]);
    });

    testWidgets('no workflow of the user: no section', (tester) async {
      await _open(tester);
      expect(find.text('I tuoi workflow'), findsNothing);
    });

    testWidgets('the app\'s recipes, as they are', (tester) async {
      await _open(tester, realRecipes: true);
      expect(find.text('Ricette della app'), findsOneWidget);
      expect(find.byType(RecipeRows), findsOneWidget);
    });
  });

  // The recipe rows came here from «Creare immagini», the section of the
  // Motore tab that the image engine's deck replaced: their cases came with
  // them, from image_models_section_test.dart.
  group('the app\'s recipes', () {
    testWidgets("today's recipes", (t) async {
      await _openRecipes(
        t,
        stats: comfyOnThisMachine,
        loaders: loadersOnThisMachine,
      );

      expect(find.text('Ricette'), findsOneWidget);
      expect(_recipeText('sdxl-base-1.0', 'Pronta · 6,5 GB'), findsOneWidget);
      expect(
        _recipeText('flux1-dev-q6k-gguf', 'Pronta · 19 GB'),
        findsOneWidget,
      );
      expect(_recipeText('sd15', 'Pronta · 2,0 GB'), findsOneWidget);
      expect(_recipeText('wan22-ti2v-5b', 'Pronta · 17 GB'), findsOneWidget);
      expect(
        _recipeText('z-image-turbo', "Mancano 2 file · 19 GB (il VAE c'è già)"),
        findsOneWidget,
      );
      expect(
        _recipeText('flux2-klein-4b', '7,5 GB in più dopo Z-Image Turbo'),
        findsOneWidget,
      );
      expect(
        _recipeText('z-image-turbo', 'Scarica i mancanti · 19 GB'),
        findsOneWidget,
      );
      expect(find.text('Scarica i mancanti · 19 GB'), findsOneWidget);
      // Ready first, then up to three more; the gated one under «Mostra
      // tutti», with the date the list was checked.
      final names = [
        for (final row in t.widgetList<CatalogRow>(find.byType(CatalogRow)))
          row.name,
      ];
      expect(names.take(4).toSet(), {
        'SD 1.5',
        'SDXL 1.0',
        'FLUX.1 dev (GGUF Q6_K)',
        'Wan 2.2 TI2V 5B',
      });
      expect(names, hasLength(7));
      expect(find.text('Mostra tutti (8)'), findsOneWidget);
      await t.tap(find.text('Mostra tutti (8)'));
      await _settleRecipes(t);
      expect(find.text('Non adatti'), findsOneWidget);
      expect(
        _recipeText(
          'flux3-image-klein',
          'Serve un account Hugging Face: la app non ne usa',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Elenco controllato il 20 novembre 2026'),
        findsOneWidget,
      );
    });

    testWidgets('the saved legacy file reads as SD 1.5, in use', (t) async {
      await _openRecipes(
        t,
        settings: _comfyui.copyWith(
          imageModel: 'sd15/v1-5-pruned-emaonly-fp16.safetensors',
        ),
        stats: comfyOnThisMachine,
        loaders: loadersOnThisMachine,
      );
      expect(_recipeText('sd15', 'In uso'), findsOneWidget);
      expect(_recipeText('sdxl-base-1.0', 'In uso'), findsNothing);
    });

    testWidgets('Usa stores recipe:<id>', (t) async {
      final saved = <ExtendedAppSettings>[];
      await _openRecipes(
        t,
        saved: saved,
        stats: comfyOnThisMachine,
        loaders: loadersOnThisMachine,
      );
      expect(_recipeText('sdxl-base-1.0', 'In uso'), findsNothing);

      await t.tap(_recipeText('sdxl-base-1.0', 'Usa'));
      await _settleRecipes(t);

      expect(saved.last.imageModel, 'recipe:sdxl-base-1.0');
      expect(_recipeText('sdxl-base-1.0', 'In uso'), findsOneWidget);
    });

    testWidgets('ComfyUI off: downloads allowed, Usa says why', (t) async {
      await _openRecipes(t);

      expect(_recipeAction(t, 'sdxl-base-1.0').label, 'Usa');
      expect(_recipeAction(t, 'sdxl-base-1.0').onPressed, isNull);
      expect(_recipeText('sdxl-base-1.0', 'ComfyUI è spento'), findsOneWidget);
      expect(
        _recipeAction(t, 'z-image-turbo').label,
        'Scarica i mancanti · 19 GB',
      );
      expect(_recipeAction(t, 'z-image-turbo').onPressed, isNotNull);
    });

    testWidgets('a file ComfyUI does not list keeps the recipe from Usa', (
      t,
    ) async {
      await _openRecipes(
        t,
        stats: comfyOnThisMachine,
        loaders: const ComfyLoaders(
          names: {
            'CheckpointLoaderSimple': {
              'sd15/v1-5-pruned-emaonly-fp16.safetensors',
            },
          },
        ),
      );
      expect(
        _recipeText(
          'sdxl-base-1.0',
          'Sul disco, ma ComfyUI non lo vede ancora',
        ),
        findsOneWidget,
      );
      expect(_recipeText('sdxl-base-1.0', 'Usa'), findsNothing);
      expect(_recipeText('sd15', 'Pronta · 2,0 GB'), findsOneWidget);
    });

    testWidgets('a .part left for a file in place says so, and Elimina '
        'removes it', (t) async {
      final hf = FakeHfFileDownloader();
      final sd15 = catalogEntryById('sd15')!.files.single;
      await _openRecipes(
        t,
        hf: hf,
        index: ModelFolderIndex(
          rootExists: true,
          files: thisMachineIndex.files,
          partials: {sd15.sha256: 1073741824},
        ),
      );
      expect(
        _recipeText('sd15', 'Resta un file parziale di 1,0 GB'),
        findsOneWidget,
      );
      expect(find.textContaining('Resta un file parziale'), findsOneWidget);

      await t.tap(_recipeText('sd15', 'Elimina'));
      await _settleRecipes(t);
      expect(hf.deletedParts, ['v1-5-pruned-emaonly-fp16.safetensors']);
    });

    testWidgets('a file in the way stops the download, and says what to '
        'do', (t) async {
      final hf = FakeHfFileDownloader();
      final vae = catalogEntryById(
        'flux2-klein-4b',
      )!.files.singleWhere((f) => f.folder == 'vae');
      await _openRecipes(
        t,
        hf: hf,
        index: ModelFolderIndex(
          rootExists: true,
          files: [
            ...thisMachineIndex.files,
            // FLUX.2 dev's VAE, from ComfyUI's own template: same name.
            IndexedFile(
              folder: 'vae',
              relPath: 'flux2-vae.safetensors',
              bytes: vae.bytes + 1,
            ),
          ],
        ),
      );
      expect(
        _recipeText(
          'flux2-klein-4b',
          'Esiste già un flux2-vae.safetensors diverso in vae: spostalo o '
              'rinominalo, poi controlla di nuovo.',
        ),
        findsOneWidget,
      );
      expect(_recipeAction(t, 'flux2-klein-4b').onPressed, isNull);
      expect(hf.fetches, isEmpty);
    });

    // C5 (re-review of fix A, ruling R58): ComfyUI reads unet before
    // diffusion_models, so Z-Image Turbo's bare-named model there is what
    // its trial would load; the row said «Pronta».
    testWidgets('another file of its name where ComfyUI reads first: the row '
        'says where, and is not ready', (t) async {
      final hf = FakeHfFileDownloader();
      final z = catalogEntryById('z-image-turbo')!;
      final model = z.files.singleWhere((f) => f.folder == 'diffusion_models');
      await _openRecipes(
        t,
        hf: hf,
        index: ModelFolderIndex(
          rootExists: true,
          files: [
            ...thisMachineIndex.files,
            for (final f in z.files)
              IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes),
            IndexedFile(
              folder: 'unet',
              relPath: model.path,
              bytes: model.bytes - 1,
            ),
          ],
        ),
      );
      expect(
        _recipeText(
          'z-image-turbo',
          'Esiste già un ${model.fileName} diverso in unet: spostalo o '
              'rinominalo, poi controlla di nuovo.',
        ),
        findsOneWidget,
      );
      expect(
        _recipeText('z-image-turbo', 'Pronta · ${sizeGb(z.weightsBytes)} GB'),
        findsNothing,
      );
      expect(hf.fetches, isEmpty);
    });

    // Light check of 8e1c008e (conv-recipe-copy-elsewhere), ruling R71:
    // ComfyUI's Wan 2.2 5B workflow, downloaded with its «Scarica i
    // mancanti», puts its model at the top of diffusion_models; the app's
    // Wan recipe, whose catalog path is diffusion_models/wan22/, then read
    // «Mancano 1 file · 9,3 GB» and offered a second copy of 9,3 GB.
    testWidgets('after the Wan 2.2 5B workflow\'s «Scarica i mancanti», the '
        'Wan recipe reads «Pronta» with «Prova», and downloads nothing '
        'more', (t) async {
      final wan = catalogEntryById('wan22-ti2v-5b')!;
      final workflow = parseTemplateWorkflow(
        File(
          'test/fixtures/image_engine/template_wan22_5b.json',
        ).readAsStringSync(),
      )!;
      // Where the workflow's «Scarica i mancanti» writes its files.
      final pins = [
        for (final f in workflow.files)
          if (f.downloadable) pinOfTemplateFile(f),
      ];
      expect(
        [for (final p in pins) '${p.folder}/${p.destPath}'],
        [
          'diffusion_models/wan2.2_ti2v_5B_fp16.safetensors',
          'text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors',
          'vae/wan2.2_vae.safetensors',
        ],
      );
      // They land there, the very files of the recipe.
      final landed = ModelFolderIndex(
        rootExists: true,
        files: [
          for (final p in pins)
            IndexedFile(
              folder: p.folder,
              relPath: p.destPath,
              bytes: wan.files
                  .singleWhere((f) => f.fileName == p.destPath)
                  .bytes,
            ),
        ],
      );
      final hf = FakeHfFileDownloader();
      await _openRecipes(
        t,
        hf: hf,
        index: landed,
        stats: comfyOnThisMachine,
        // ComfyUI's loaders list them by their bare names.
        loaders: const ComfyLoaders(
          names: {
            'UNETLoader': {'wan2.2_ti2v_5B_fp16.safetensors'},
            'CLIPLoader': {'umt5_xxl_fp8_e4m3fn_scaled.safetensors'},
            'VAELoader': {'wan2.2_vae.safetensors'},
          },
        ),
        nodes: deckNodes(),
      );
      const id = 'wan22-ti2v-5b';
      expect(_recipeText(id, 'Pronta · 17 GB'), findsOneWidget);
      final prova = t.widget<SettingsAction>(
        find.byKey(const ValueKey('image.recipe.$id.trial')),
      );
      expect(prova.label, 'Prova');
      expect(prova.onPressed, isNotNull);
      expect(
        find.descendant(
          of: _recipeRow(id),
          matching: find.textContaining('Scarica'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _recipeRow(id),
          matching: find.textContaining('Manca'),
        ),
        findsNothing,
      );
      expect(hf.fetches, isEmpty);
    });

    testWidgets('Scarica i mancanti starts one job with only what is missing', (
      t,
    ) async {
      final hf = FakeHfFileDownloader();
      await _openRecipes(t, hf: hf);

      await t.tap(find.text('Scarica i mancanti · 19 GB'));
      await _settleRecipes(t);

      expect(hf.fileNames, [
        'z_image_turbo_bf16.safetensors',
        'qwen_3_4b.safetensors',
      ]);
      expect(hf.fetches.map((f) => f.root).toSet(), {
        ImageModelsCatalog.defaultRoot(),
      });
    });

    testWidgets('a download shows its progress and Annulla stops it', (
      t,
    ) async {
      final hf = FakeHfFileDownloader(hold: true);
      await _openRecipes(t, hf: hf);

      await t.tap(find.text('Scarica i mancanti · 19 GB'));
      await t.pump();
      hf.fetches.single.onProgress!(gib, 12309866400);
      await t.pump();

      expect(
        _recipeText('z-image-turbo', '1,0 di 19 GB · 5 %'),
        findsOneWidget,
      );
      // Every other row waits, and says why.
      expect(
        _recipeText(
          'flux2-klein-4b',
          'Un altro scaricamento è in corso: Z-Image Turbo',
        ),
        findsOneWidget,
      );
      await t.tap(_recipeText('z-image-turbo', 'Annulla'));
      await t.pump();
      expect(hf.fetches.single.cancel!.cancelled, isTrue);
      hf.fetches.single.done.completeError(
        const HfDownloadFailure(
          HfFailureKind.cancelled,
          'Scaricamento annullato',
        ),
      );
      await _settleRecipes(t);
      expect(
        _recipeAction(t, 'z-image-turbo').label,
        'Scarica i mancanti · 19 GB',
      );
    });

    testWidgets('an interrupted recipe offers Riprova', (t) async {
      final hf = FakeHfFileDownloader(
        answer: (f) => f.fileName == 'qwen_3_4b.safetensors'
            ? const HfDownloadFailure(
                HfFailureKind.network,
                'huggingface.co non raggiungibile',
              )
            : null,
      );
      await _openRecipes(t, hf: hf);

      await t.tap(find.text('Scarica i mancanti · 19 GB'));
      await _settleRecipes(t);

      expect(_recipeText('z-image-turbo', 'Riprova · 19 GB'), findsOneWidget);
      expect(
        _recipeText(
          'z-image-turbo',
          'Scaricamento interrotto: huggingface.co non raggiungibile. Riprova '
              'riparte da dove si era fermato.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a missing models folder disables downloads', (t) async {
      await _openRecipes(t, index: const ModelFolderIndex(rootExists: false));

      expect(
        _recipeText(
          'z-image-turbo',
          'Manca la cartella dei modelli di ComfyUI: '
              '${ImageModelsCatalog.defaultRoot()}',
        ),
        findsOneWidget,
      );
      expect(_recipeAction(t, 'z-image-turbo').onPressed, isNull);
      // FLUX.1 dev too: nothing of it is on a disk that is not there. Wan
      // 2.2 TI2V 5B needs more, so FLUX.1 waits under «Mostra tutti».
      await t.tap(find.text('Mostra tutti (8)'));
      await _settleRecipes(t);
      expect(
        _recipeAction(t, 'flux1-dev-q6k-gguf').label,
        'Scarica i mancanti · ${sizeGb(20226290300)} GB',
      );
      expect(_recipeAction(t, 'flux1-dev-q6k-gguf').onPressed, isNull);
      // Nothing was read: no «Mancano N file» for files that may be there.
      expect(find.textContaining('Mancano'), findsNothing);
    });

    testWidgets('a models folder that is a link says so, not «manca»', (
      t,
    ) async {
      await _openRecipes(
        t,
        index: const ModelFolderIndex(rootExists: false, rootIsLink: true),
      );
      expect(
        _recipeText(
          'z-image-turbo',
          'La cartella ${ImageModelsCatalog.defaultRoot()} è un link '
              'simbolico: la app non lo segue',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Manca la cartella'), findsNothing);
      expect(find.textContaining('Mancano'), findsNothing);
      expect(_recipeAction(t, 'z-image-turbo').onPressed, isNull);
    });

    testWidgets('a non-commercial licence wears its chip', (t) async {
      await _openRecipes(t);
      expect(
        _recipeText('flux1-dev-q6k-gguf', 'non commerciale'),
        findsOneWidget,
      );
      expect(_recipeText('z-image-turbo', 'non commerciale'), findsNothing);
    });

    testWidgets("a recipe's files say which are there", (t) async {
      await _openRecipes(t);
      await t.tap(_recipeText('z-image-turbo', 'File (3)'));
      await _settleRecipes(t);

      for (final line in [
        "vae/ae.safetensors · 0,3 GB · c'è",
        'diffusion_models/z_image_turbo_bf16.safetensors · 11 GB · manca',
        'text_encoders/qwen_3_4b.safetensors · 7,5 GB · manca',
      ]) {
        expect(
          _recipeText('z-image-turbo', line),
          findsOneWidget,
          reason: line,
        );
      }
    });

    testWidgets('the VLM encoder note under Qwen-Image', (t) async {
      await _openRecipes(t);
      expect(_recipeText('qwen-image-2512', vlmEncoderNote), findsOneWidget);
      expect(_recipeText('z-image-turbo', vlmEncoderNote), findsNothing);
    });

    testWidgets('no video or 3D file of the disk is offered as the model: '
        "the catalog's recipes only, Wan 2.2 TI2V 5B among them", (t) async {
      await _openRecipes(
        t,
        stats: comfyOnThisMachine,
        loaders: loadersOnThisMachine,
      );
      await t.tap(find.text('Mostra tutti (8)'));
      await _settleRecipes(t);

      final rows = t.widgetList<CatalogRow>(find.byType(CatalogRow)).toList();
      for (final row in rows) {
        expect(recipeEntries, contains(row.entry), reason: row.name);
        for (final word in ['A14B', 'TRELLIS', 'TripoSR', 'Hunyuan']) {
          expect(row.name, isNot(contains(word)));
        }
      }
      expect(
        [
          for (final row in rows)
            if (row.name.contains('Wan')) row.name,
        ],
        ['Wan 2.2 TI2V 5B'],
      );
    });

    testWidgets('DS4 holding the GPU: one note frees it', (t) async {
      await _openRecipes(t, now: nowDs4At29);
      expect(find.text('Ci sta a motore fermo'), findsWidgets);
      expect(find.byType(GpuBlockNote), findsOneWidget);
      expect(find.text('Ferma DS4'), findsOneWidget);
    });

    testWidgets('a ComfyUI holder brings the button that frees its VRAM', (
      t,
    ) async {
      await _openRecipes(
        t,
        now: const GpuNow(
          totalBytes: 34208743424,
          usedBytes: 32212254720,
          holder: GpuHolder(
            kind: HolderKind.comfyui,
            label: 'ComfyUI',
            bytes: 31138512896,
          ),
        ),
      );
      expect(find.text('Ci sta a motore fermo'), findsWidgets);
      expect(find.byType(GpuBlockNote), findsOneWidget);
      expect(find.text('Libera la VRAM di ComfyUI'), findsOneWidget);
      expect(find.textContaining('Ferma'), findsNothing);
    });
  });
}

/// The settings held in memory: every save lands in [saved].
class _Recording extends ExtendedSettingsController {
  _Recording(ExtendedAppSettings s, this.saved) : super(_NullStorage()) {
    state = s;
  }

  final List<ExtendedAppSettings> saved;

  @override
  Future<void> setSettings(ExtendedAppSettings settings) async {
    saved.add(settings);
    state = settings;
  }
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// The page with the app's recipes and no workflow of ComfyUI's, as the
/// recipes' cases want it: ComfyUI says [stats] (null: off), [loaders]
/// and its [nodes] (null: not known), the models folder holds [index]
/// (this machine's files by default), the GPU is as [now], recipe files
/// come from [hf], and every save of the settings lands in [saved].
Future<void> _openRecipes(
  WidgetTester tester, {
  ExtendedAppSettings settings = _comfyui,
  List<ExtendedAppSettings>? saved,
  ComfySystemStats? stats,
  ComfyLoaders? loaders,
  NodeFacts? nodes,
  ModelFolderIndex? index,
  GpuNow? now = nowFree,
  FakeHfFileDownloader? hf,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1280, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Recording(settings, saved ?? []),
        ),
        downloadClockProvider.overrideWithValue(
          () => DateTime(2026, 11, 20, 18),
        ),
        ...imagesFakes(
          now: now,
          comfyStats: stats,
          comfyLoaders: loaders,
          folderIndex: index,
          hfDownloader: hf,
        ),
        // No workflow of ComfyUI's: the page holds the recipes alone.
        ...imageFakes(deck: ImageDeckReads(nodes: nodes)),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const ImageFunctionsPage(),
      ),
    ),
  );
  await _settleRecipes(tester);
}

/// The recipes' frames: no animation runs for ever on this page.
Future<void> _settleRecipes(WidgetTester tester) => tester.pumpAndSettle();

/// The row of recipe [id].
Finder _recipeRow(String id) => find.byKey(ValueKey('image.recipe.row.$id'));

/// [text] inside the row of recipe [id].
Finder _recipeText(String id, String text) =>
    find.descendant(of: _recipeRow(id), matching: find.text(text));

/// The action button of recipe [id].
SettingsAction _recipeAction(WidgetTester t, String id) =>
    t.widget<SettingsAction>(
      find
          .descendant(of: _recipeRow(id), matching: find.byType(SettingsAction))
          .first,
    );
