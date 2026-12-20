// «Modelli consigliati» (spec 2026-11-23-image-engine-deck, §12 and §13):
// one section per function, the rows as the snapshot ranks them, each with
// its sources, facts, licence, size and pill; the GGUF versions of unsloth
// with their quant menu; the unsuitable under «Non adatti»; the rows only
// to look at; the line of the sources and «Aggiorna». The snapshot is
// given as it is (its real build asks Hugging Face and Hugging Bay); the
// downloads go through the real slot to a fake hub and downloader.
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/image_engine/image_suggestions.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/io/hf_file_download.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_suggestions_page.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/fit_pill.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/template_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/model_catalog/machine_fixtures.dart';
import '../images_fakes.dart';
import '../settings_screen_fakes.dart' show SeededSettings;

/// ComfyUI as the image engine, at its default address.
const _comfyui = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// The page's now: 10:40 of the day the sources were last asked.
final _now = DateTime(2026, 11, 24, 10, 40);

TemplateFile _file(String repo, String directory, String name, int bytes) =>
    TemplateFile(
      name: name,
      directory: directory,
      url:
          'https://huggingface.co/$repo/resolve/main/split_files/$directory/'
          '$name',
      bytes: bytes,
    );

const _bf16 = 12309866400;
const _qwen = 8520724986;
const _ae = 335304388;

/// Z-Image Turbo, sized: its encoder and model are not on the disk.
final _zImage =
    const ComfyTemplate(
      name: 'image_z_image_turbo',
      title: 'Z-Image-Turbo: Text to Image',
      category: 'Image',
      tags: ['Image', 'Text to Image'],
      models: ['Z-Image-Turbo'],
      sizeBytes: 20830591386,
      usage: 14088,
    ).copyWithWorkflow(
      files: [
        _file(
          'Comfy-Org/z_image_turbo',
          'diffusion_models',
          'z_image_turbo_bf16.safetensors',
          _bf16,
        ),
        _file(
          'Comfy-Org/z_image_turbo',
          'text_encoders',
          'qwen_3_4b.safetensors',
          _qwen,
        ),
        _file('Comfy-Org/z_image_turbo', 'vae', 'ae.safetensors', _ae),
      ],
      nodeTypes: const {'UNETLoader', 'CLIPLoader', 'VAELoader'},
    );

/// The GGUF versions of unsloth for Z-Image Turbo. The sizes are the
/// plan's words («6,9 GB invece di 11,5»), not Hugging Face's.
GgufVariant _quant(String quant, int bytes) => GgufVariant(
  repo: 'unsloth/Z-Image-Turbo-GGUF',
  path: 'z-image-turbo-$quant.gguf',
  quant: quant,
  bytes: bytes,
  baseModel: 'Tongyi-MAI/Z-Image-Turbo',
);

final _q8 = _quant('Q8_0', 9019431321);
final _q6 = _quant('Q6_K', 7408779264);
final _q5 = _quant('Q5_K_M', 6335076761);
final _q4 = _quant('Q4_K_M', 5261334938);

const _fitsNow = FitVerdict(
  fit: Fit.fitsNow,
  label: 'Ci sta adesso',
  needBytes: 14255783524,
);

/// Z-Image Turbo's full pipeline, carrying its GGUF version (ruling R32).
ImageSuggestion _zPipeline() => ImageSuggestion(
  id: 'comfy:image_z_image_turbo',
  kind: SuggestionKind.pipeline,
  function: ImageFunction.textToImage,
  title: 'Z-Image-Turbo: Text to Image',
  maker: 'Z-Image-Turbo',
  sources: const {
    SuggestionSource.comfy,
    SuggestionSource.huggingFace,
    SuggestionSource.unsloth,
  },
  template: _zImage,
  variant: _q8,
  otherQuants: [_q6, _q5, _q4],
  hf: const HfRepoSummary(
    id: 'Comfy-Org/z_image_turbo',
    downloads: 1023456,
    likes: 1050,
    license: 'other',
  ),
  downloadBytes: _bf16 + _qwen + _ae,
  peakVramBytes: 14255783524,
  licence: licenceOf('other'),
  date: DateTime(2026, 10, 23),
  isNew: true,
);

/// Z-Image Turbo's GGUF version, the row its family shows when it fits
/// better.
ImageSuggestion _zVariant() => ImageSuggestion(
  id: 'gguf:comfy:image_z_image_turbo',
  kind: SuggestionKind.variant,
  function: ImageFunction.textToImage,
  title: 'Z-Image-Turbo: Text to Image',
  maker: 'unsloth/Z-Image-Turbo-GGUF',
  sources: const {
    SuggestionSource.comfy,
    SuggestionSource.huggingFace,
    SuggestionSource.unsloth,
  },
  template: _zImage,
  variant: _q6,
  otherQuants: [_q8, _q5, _q4],
  hf: const HfRepoSummary(
    id: 'unsloth/Z-Image-Turbo-GGUF',
    downloads: 37210,
    likes: 120,
  ),
  downloadBytes: _q6.bytes + _qwen + _ae,
  peakVramBytes: 10500000000,
  licence: licenceOf('other'),
);

/// SDXL, from the app's catalog: fits once the GPU is free.
(ImageSuggestion, FitVerdict) _sdxl() {
  final recipe = recipeEntries.singleWhere((r) => r.id == 'sdxl-base-1.0');
  return (
    ImageSuggestion(
      id: 'recipe:sdxl-base-1.0',
      kind: SuggestionKind.pipeline,
      function: ImageFunction.textToImage,
      title: recipe.title,
      maker: recipe.maker,
      sources: const {SuggestionSource.catalog, SuggestionSource.huggingFace},
      recipe: recipe,
      downloadBytes: recipe.downloadBytes,
      peakVramBytes: recipe.peakVramBytes,
      licence: recipe.licence,
    ),
    FitVerdict(
      fit: Fit.fitsWhenStopped,
      label: 'Ci sta a motore fermo',
      needBytes: recipe.peakVramBytes,
    ),
  );
}

/// FLUX.1 dev, behind a Hugging Face account.
(ImageSuggestion, FitVerdict) _gated() => (
  ImageSuggestion(
    id: 'comfy:flux1_dev_t2i',
    kind: SuggestionKind.pipeline,
    function: ImageFunction.textToImage,
    title: 'FLUX.1 [dev]: Text to Image',
    maker: 'FLUX.1',
    sources: const {SuggestionSource.comfy, SuggestionSource.huggingFace},
    template:
        const ComfyTemplate(
          name: 'flux1_dev_t2i',
          title: 'FLUX.1 [dev]: Text to Image',
          category: 'Image',
          tags: ['Text to Image'],
          models: ['FLUX.1'],
        ).copyWithWorkflow(
          files: [
            _file(
              'black-forest-labs/FLUX.1-dev',
              'diffusion_models',
              'flux1-dev.safetensors',
              23802932552,
            ),
          ],
          nodeTypes: const {'UNETLoader'},
        ),
    hf: const HfRepoSummary(
      id: 'black-forest-labs/FLUX.1-dev',
      downloads: 2000000,
      likes: 12000,
      gated: true,
    ),
    downloadBytes: 23802932552,
    peakVramBytes: 25413545288,
    licence: const ModelLicence('other', use: LicenceUse.conditional),
  ),
  const FitVerdict(
    fit: Fit.notFor,
    label: 'Serve un account Hugging Face: la app non ne usa',
    reason: 'Serve un account Hugging Face: la app non ne usa',
    needBytes: 25413545288,
  ),
);

/// Wan 2.2 5B, a video: its encoder is not on the disk.
(ImageSuggestion, FitVerdict) _wan() {
  final template =
      const ComfyTemplate(
        name: 'video_wan2_2_5B_ti2v',
        title: 'Wan 2.2 5B: Text to Video',
        category: 'Video',
        tags: ['Text to Video', 'Video'],
        models: ['Wan2.2', 'Wan'],
      ).copyWithWorkflow(
        files: [
          _file(
            'Comfy-Org/Wan_2.2_ComfyUI_Repackaged',
            'text_encoders',
            'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
            6735906897,
          ),
        ],
        nodeTypes: const {'CLIPLoader'},
      );
  return (
    ImageSuggestion(
      id: 'comfy:video_wan2_2_5B_ti2v',
      kind: SuggestionKind.pipeline,
      function: ImageFunction.textToVideo,
      title: template.title,
      maker: 'Wan2.2',
      sources: const {SuggestionSource.comfy, SuggestionSource.huggingFace},
      template: template,
      downloadBytes: 6735906897,
      peakVramBytes: 12000000000,
      licence: licenceOf('apache-2.0'),
    ),
    const FitVerdict(
      fit: Fit.fitsNow,
      label: 'Ci sta adesso',
      needBytes: 12000000000,
    ),
  );
}

/// A repository only to look at.
final _look = ImageSuggestion(
  id: 'hf:unsloth/Qwen-Image-Edit-GGUF',
  kind: SuggestionKind.lookOnly,
  function: ImageFunction.editImage,
  title: 'unsloth/Qwen-Image-Edit-GGUF',
  maker: 'unsloth/Qwen-Image-Edit-GGUF',
  sources: const {SuggestionSource.huggingFace, SuggestionSource.unsloth},
  hf: const HfRepoSummary(
    id: 'unsloth/Qwen-Image-Edit-GGUF',
    downloads: 52310,
    likes: 111,
    license: 'apache-2.0',
  ),
  peakVramBytes: 0,
  licence: licenceOf('apache-2.0'),
);

/// What each source said: Hugging Face at 10:32 today, Hugging Bay silent
/// with yesterday's data, ComfyUI's templates at 9.
final _sources = [
  SourceStatus(
    source: SuggestionSource.catalog,
    readAt: DateTime(2026, 11, 20),
  ),
  SourceStatus(
    source: SuggestionSource.comfy,
    readAt: DateTime(2026, 11, 24, 9),
  ),
  SourceStatus(
    source: SuggestionSource.huggingFace,
    readAt: DateTime(2026, 11, 24, 10, 32),
  ),
  SourceStatus(
    source: SuggestionSource.unsloth,
    readAt: DateTime(2026, 11, 24, 10, 32),
  ),
  SourceStatus(
    source: SuggestionSource.huggingBay,
    readAt: DateTime(2026, 11, 23, 18, 5),
    failed: true,
    fromCache: true,
  ),
];

/// The page's snapshot with the full Z-Image Turbo winning its family.
SuggestionsSnapshot _withPipeline() => SuggestionsSnapshot(
  ranked: [(_zPipeline(), _fitsNow), _sdxl(), _gated(), _wan()],
  lookOnly: [_look],
  sources: _sources,
);

/// The page's snapshot with Z-Image Turbo's GGUF version winning instead.
SuggestionsSnapshot _withVariant() => SuggestionsSnapshot(
  ranked: [
    (
      _zVariant(),
      const FitVerdict(
        fit: Fit.fitsNow,
        label: 'Ci sta adesso',
        needBytes: 10500000000,
      ),
    ),
  ],
  lookOnly: const [],
  sources: _sources,
);

/// The models folder: Z-Image's VAE, nothing else.
const _index = ModelFolderIndex(
  rootExists: true,
  files: [IndexedFile(folder: 'vae', relPath: 'ae.safetensors', bytes: _ae)],
);

/// A quant this machine cannot hold, even partly on the CPU: «Troppo
/// grande».
final _qHuge = _quant('Q8_0', 107374182400);

/// Z-Image Turbo with its GGUF version Q6_K picked and a Q8_0 too big for
/// this machine in the menu: as the full model's row ([variant] false,
/// ruling R32) or as the GGUF version's own row.
SuggestionsSnapshot _withHugeQuant({required bool variant}) {
  final base = variant ? _zVariant() : _zPipeline();
  return SuggestionsSnapshot(
    ranked: [
      (
        ImageSuggestion(
          id: base.id,
          kind: base.kind,
          function: base.function,
          title: base.title,
          maker: base.maker,
          sources: base.sources,
          template: base.template,
          variant: _q6,
          otherQuants: [_qHuge, _q5, _q4],
          hf: base.hf,
          downloadBytes: variant ? _q6.bytes + _qwen + _ae : base.downloadBytes,
          peakVramBytes: base.peakVramBytes,
          licence: base.licence,
        ),
        _fitsNow,
      ),
    ],
    lookOnly: const [],
    sources: _sources,
  );
}

/// A workflow of ComfyUI whose files the app does not download (a `.ckpt`
/// each). The snapshot never offers one (its rows are downloadable by
/// construction); the row still says why, as a workflow's row does.
(ImageSuggestion, FitVerdict) _notOurs(String name, int files) {
  final template =
      ComfyTemplate(
        name: name,
        title: name,
        category: '3D Model',
        tags: const ['3D'],
        models: const ['Hunyuan3D'],
      ).copyWithWorkflow(
        files: [
          for (var i = 1; i <= files; i++)
            TemplateFile(
              name: 'part$i.ckpt',
              directory: 'checkpoints',
              url:
                  'https://huggingface.co/tencent/Hunyuan3D-2.1/resolve/main/'
                  'part$i.ckpt',
              bytes: 1000000000,
            ),
        ],
        nodeTypes: const {'CheckpointLoaderSimple'},
      );
  return (
    ImageSuggestion(
      id: 'comfy:$name',
      kind: SuggestionKind.pipeline,
      function: ImageFunction.threeD,
      title: name,
      maker: 'Hunyuan3D',
      sources: const {SuggestionSource.comfy, SuggestionSource.huggingFace},
      template: template,
      downloadBytes: files * 1000000000,
      peakVramBytes: 4000000000,
      licence: licenceOf('other'),
    ),
    const FitVerdict(
      fit: Fit.fitsNow,
      label: 'Ci sta adesso',
      needBytes: 4000000000,
    ),
  );
}

class _Page {
  _Page(this.container, this.opened);

  final ProviderContainer container;
  final List<Uri> opened;
}

/// The page on [snapshot]. ComfyUI says nothing of itself unless
/// [comfyStats] (and its loaders [comfyLoaders]): its facts unread.
Future<_Page> _open(
  WidgetTester tester,
  SuggestionsSnapshot snapshot, {
  FakeHfHubClient? hub,
  FakeHfFileDownloader? downloader,
  ModelFolderIndex index = _index,
  ComfySystemStats? comfyStats,
  ComfyLoaders? comfyLoaders,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1280, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final opened = <Uri>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => SeededSettings(_comfyui),
        ),
        ...imagesFakes(
          folderIndex: index,
          hfDownloader: downloader ?? FakeHfFileDownloader(),
          comfyStats: comfyStats,
          comfyLoaders: comfyLoaders,
        ),
        ...imageFakes(hub: hub, opened: opened),
        imageSuggestionsProvider.overrideWith((ref) async => snapshot),
        comfyTemplatesProvider.overrideWith(
          (ref) async => TemplatesSnapshot(
            version: '0.11.114',
            readAt: DateTime(2026, 11, 24, 9),
            fromCache: false,
            templates: [_zImage],
            skipped: 0,
          ),
        ),
        comfyNodeFactsProvider.overrideWith((ref) async => null),
        suggestionsClockProvider.overrideWithValue(() => _now),
        imageModelsFolderProvider.overrideWithValue((
          path: '/home/tester/ai/models/comfyui',
          home: '/home/tester',
        )),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const ImageSuggestionsPage(),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return _Page(
    ProviderScope.containerOf(
      tester.element(find.byType(ImageSuggestionsPage)),
    ),
    opened,
  );
}

Finder _row(String id) =>
    find.byKey(ValueKey('image.suggestion.row.$id'), skipOffstage: false);

Finder _inRow(String id, Finder what) =>
    find.descendant(of: _row(id), matching: what);

Finder _section(ImageFunction f) =>
    find.byKey(ValueKey('image.suggestions.group.${f.name}'));

/// Where [f] starts on the page; -1 when it is not there.
double _top(WidgetTester tester, Finder f) =>
    f.evaluate().isEmpty ? -1 : tester.getTopLeft(f).dy;

void main() {
  testWidgets('the title, the subtitle and one section per function', (
    tester,
  ) async {
    await _open(tester, _withPipeline());
    expect(find.text(ImageSuggestionsPage.title), findsOneWidget);
    expect(
      find.text(
        'Per immagini, video e gli altri tipi: come ci stanno su questa '
        'macchina adesso, con i dati di Hugging Face, Hugging Bay e unsloth.',
      ),
      findsOneWidget,
    );
    expect(_section(ImageFunction.textToImage), findsOneWidget);
    expect(_section(ImageFunction.textToVideo), findsOneWidget);
    expect(_section(ImageFunction.audio), findsNothing);
    expect(
      find.descendant(
        of: _section(ImageFunction.textToVideo),
        matching: find.text('Video da testo'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _section(ImageFunction.textToVideo),
        matching: _row('comfy:video_wan2_2_5B_ti2v'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the rows as ranked; the unsuitable under «Non adatti», with '
      'their reason and nothing to download', (tester) async {
    await _open(tester, _withPipeline());
    final first = _top(tester, _row('comfy:image_z_image_turbo'));
    // Side by side on a desktop (the grid, user 2026-12-15): reading order.
    final second = _top(tester, _row('recipe:sdxl-base-1.0'));
    expect(second, greaterThanOrEqualTo(first));
    expect(
      tester.getTopLeft(_row('recipe:sdxl-base-1.0')).dx,
      greaterThan(tester.getTopLeft(_row('comfy:image_z_image_turbo')).dx),
    );
    final notSuited = _top(
      tester,
      find.descendant(
        of: _section(ImageFunction.textToImage),
        matching: find.text('Non adatti'),
      ),
    );
    final gated = _top(tester, _row('comfy:flux1_dev_t2i'));
    expect(first, greaterThan(0));
    expect(notSuited, greaterThan(second));
    expect(gated, greaterThan(notSuited));
    expect(
      tester
          .widget<FitPill>(_inRow('comfy:flux1_dev_t2i', find.byType(FitPill)))
          .verdict
          .label,
      'Serve un account Hugging Face: la app non ne usa',
    );
    expect(
      _inRow('comfy:flux1_dev_t2i', find.textContaining('Scarica')),
      findsNothing,
    );
  });

  // The grid of a desktop (user, 2026-12-15): a tile opens with an example,
  // else its maker's logo over the sources that suggested it.
  testWidgets('a tile without a ComfyUI example shows its sources on top', (
    tester,
  ) async {
    await _open(tester, _withPipeline());
    final cover = find.byKey(
      const ValueKey('image.suggestion.cover.recipe:sdxl-base-1.0'),
    );
    expect(cover, findsOneWidget);
    expect(
      find.descendant(of: cover, matching: find.byType(CoverBadge)),
      findsWidgets,
    );
    final row = tester.getRect(_row('recipe:sdxl-base-1.0'));
    expect(tester.getRect(cover).top, lessThan(row.top + 20));
  });

  testWidgets('a row: its sources, its facts, licence, size and pill', (
    tester,
  ) async {
    await _open(tester, _withPipeline());
    const id = 'comfy:image_z_image_turbo';
    expect(
      _inRow(id, find.text('ComfyUI · Hugging Face · unsloth')),
      findsOneWidget,
    );
    expect(
      _inRow(
        id,
        find.textContaining('1,0 M download · 1050 like su Hugging Face'),
      ),
      findsOneWidget,
    );
    expect(
      _inRow(id, find.textContaining('Nuovo: 23 ottobre')),
      findsOneWidget,
    );
    expect(_inRow(id, find.text('licenza con condizioni')), findsOneWidget);
    expect(_inRow(id, find.text('19,7 GB')), findsOneWidget);
    // The row's own pill first; its GGUF version (ruling R32) has its own.
    final pills = tester.widgetList<FitPill>(_inRow(id, find.byType(FitPill)));
    expect(
      [for (final p in pills) p.verdict.label],
      ['Ci sta adesso', 'Ci sta adesso'],
    );
    expect(
      tester
          .widget<FitPill>(_inRow('recipe:sdxl-base-1.0', find.byType(FitPill)))
          .verdict
          .label,
      'Ci sta a motore fermo',
    );
    expect(
      _inRow(
        'recipe:sdxl-base-1.0',
        find.text('Catalogo della app · Hugging Face'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the full model\'s row also offers its GGUF version, with its '
      'quant menu and its own download (ruling R32)', (tester) async {
    final hub = FakeHfHubClient();
    final downloader = FakeHfFileDownloader();
    await _open(tester, _withPipeline(), hub: hub, downloader: downloader);
    const id = 'comfy:image_z_image_turbo';
    expect(
      _inRow(id, find.text('Anche in GGUF di unsloth · Q8_0 · 8,4 GB')),
      findsOneWidget,
    );
    expect(
      _inRow(id, find.byKey(const ValueKey('image.suggestion.quant.$id'))),
      findsOneWidget,
    );
    expect(
      _inRow(
        id,
        find.widgetWithText(SettingsAction, 'Scarica i mancanti · 19,4 GB'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      _inRow(
        id,
        find.widgetWithText(
          SettingsAction,
          'Scarica questa versione · 16,3 GB',
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(hub.pinned, [
      ('unsloth/Z-Image-Turbo-GGUF', 'main', 'z-image-turbo-Q8_0.gguf'),
      (
        'Comfy-Org/z_image_turbo',
        'main',
        'split_files/text_encoders/qwen_3_4b.safetensors',
      ),
    ]);
    expect(
      [for (final f in downloader.fetches) '${f.file.folder}/${f.file.path}'],
      [
        'unet/Z-Image-Turbo-GGUF/z-image-turbo-Q8_0.gguf',
        'text_encoders/qwen_3_4b.safetensors',
      ],
    );
  });

  testWidgets('a GGUF version\'s row: its quant, what it replaces, its menu', (
    tester,
  ) async {
    final hub = FakeHfHubClient();
    await _open(tester, _withVariant(), hub: hub);
    const id = 'gguf:comfy:image_z_image_turbo';
    expect(
      _inRow(
        id,
        find.text('Versione GGUF di unsloth · Q6_K · 6,9 GB invece di 11,5'),
      ),
      findsOneWidget,
    );
    expect(
      _inRow(
        id,
        find.text('In ComfyUI cambia il caricatore in Unet Loader (GGUF)'),
      ),
      findsOneWidget,
    );
    expect(
      _inRow(
        id,
        find.widgetWithText(
          SettingsAction,
          'Scarica questa versione · 14,8 GB',
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(
      _inRow(id, find.byKey(const ValueKey('image.suggestion.quant.$id'))),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Q8_0 · 8,4 GB'), findsOneWidget);
    expect(find.textContaining('Q5_K_M · 5,9 GB'), findsOneWidget);
    expect(find.textContaining('Q4_K_M · 4,9 GB'), findsOneWidget);
    await tester.tap(find.textContaining('Q8_0 · 8,4 GB'));
    await tester.pumpAndSettle();
    expect(
      _inRow(
        id,
        find.text('Versione GGUF di unsloth · Q8_0 · 8,4 GB invece di 11,5'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      _inRow(
        id,
        find.widgetWithText(
          SettingsAction,
          'Scarica questa versione · 16,3 GB',
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(hub.pinned.first, (
      'unsloth/Z-Image-Turbo-GGUF',
      'main',
      'z-image-turbo-Q8_0.gguf',
    ));
  });

  // Review files-orphan-part: a GGUF version's download was keyed by the
  // row, not the quant, so after a broken Q8_0 a Q6_K never started read
  // «Riprova».
  testWidgets('a GGUF version\'s download is its quant\'s: after a broken '
      'Q8_0, «Riprova» is on Q8_0 only', (tester) async {
    final downloader = FakeHfFileDownloader(
      answer: (f) => f.fileName.contains('Q8_0')
          ? const HfDownloadFailure(HfFailureKind.network, 'la rete è caduta')
          : null,
    );
    await _open(tester, _withVariant(), downloader: downloader);
    const id = 'gguf:comfy:image_z_image_turbo';
    Future<void> pick(String quantWords) async {
      await tester.tap(
        _inRow(id, find.byKey(const ValueKey('image.suggestion.quant.$id'))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(quantWords));
      await tester.pumpAndSettle();
    }

    Finder action(String label) =>
        _inRow(id, find.widgetWithText(SettingsAction, label));

    await pick('Q8_0 · 8,4 GB');
    await tester.tap(action('Scarica questa versione · 16,3 GB'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(action('Riprova · 16,3 GB'), findsOneWidget);

    await pick('Q6_K · 6,9 GB');
    expect(action('Scarica questa versione · 14,8 GB'), findsOneWidget);
    expect(_inRow(id, find.textContaining('Riprova')), findsNothing);

    await pick('Q8_0 · 8,4 GB');
    expect(action('Riprova · 16,3 GB'), findsOneWidget);
  });

  testWidgets('«Da guardare»: the facts, no size nor pill, and only «Apri su '
      'Hugging Face»', (tester) async {
    final page = await _open(tester, _withPipeline());
    const id = 'hf:unsloth/Qwen-Image-Edit-GGUF';
    expect(find.text('Da guardare'), findsOneWidget);
    expect(
      _inRow(
        id,
        find.textContaining('52 mila download · 111 like su Hugging Face'),
      ),
      findsOneWidget,
    );
    expect(_inRow(id, find.byType(FitPill)), findsNothing);
    expect(_inRow(id, find.textContaining('GB')), findsNothing);
    expect(_inRow(id, find.byType(SettingsAction)), findsOneWidget);
    await tester.tap(
      _inRow(id, find.widgetWithText(SettingsAction, 'Apri su Hugging Face')),
    );
    await tester.pump();
    expect(page.opened, [
      Uri.parse('https://huggingface.co/unsloth/Qwen-Image-Edit-GGUF'),
    ]);
  });

  testWidgets('the line of the sources, and «Aggiorna»', (tester) async {
    final page = await _open(tester, _withPipeline());
    expect(
      find.textContaining(
        'Hugging Face: aggiornato alle 10:32 · Hugging Bay: non risponde '
        '(restano i dati di ieri)',
      ),
      findsOneWidget,
    );
    // The workflows' version, not ComfyUI's own (0.46.0): said as such
    // (final review F5).
    expect(find.textContaining('ComfyUI: workflow 0.11.114'), findsOneWidget);
    expect(page.container.read(imageSuggestionsRefresh), 0);
    await tester.tap(find.widgetWithText(SettingsAction, 'Aggiorna'));
    await tester.pump();
    expect(page.container.read(imageSuggestionsRefresh), 1);
  });

  group('a quant that does not suit (fix round 1)', () {
    Finder menu(String id) =>
        _inRow(id, find.byKey(ValueKey('image.suggestion.quant.$id')));

    Future<void> pick(WidgetTester tester, String id, String words) async {
      await tester.tap(menu(id));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(words).last);
      await tester.pumpAndSettle();
    }

    testWidgets('the GGUF version\'s row: the pill says why, no download, '
        'and the menu stays to pick back', (tester) async {
      await _open(tester, _withHugeQuant(variant: true));
      const id = 'gguf:comfy:image_z_image_turbo';
      expect(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 14,8 GB',
          ),
        ),
        findsOneWidget,
      );
      await pick(tester, id, 'Q8_0 · 100,0 GB');
      expect(
        _inRow(
          id,
          find.text(
            'Versione GGUF di unsloth · Q8_0 · 100,0 GB invece di 11,5',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<FitPill>(_inRow(id, find.byType(FitPill))).verdict.label,
        'Troppo grande',
      );
      expect(
        _inRow(id, find.textContaining('Scarica questa versione')),
        findsNothing,
      );
      expect(menu(id), findsOneWidget);
      expect(
        _inRow(id, find.widgetWithText(SettingsAction, 'Apri in ComfyUI')),
        findsOneWidget,
      );
      await pick(tester, id, 'Q6_K · 6,9 GB');
      expect(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 14,8 GB',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the full model\'s GGUF option (ruling R32): its pill says '
        'why, no download of it, the menu and the full model\'s download '
        'stay', (tester) async {
      await _open(tester, _withHugeQuant(variant: false));
      const id = 'comfy:image_z_image_turbo';
      expect(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 14,8 GB',
          ),
        ),
        findsOneWidget,
      );
      await pick(tester, id, 'Q8_0 · 100,0 GB');
      expect(
        _inRow(id, find.text('Anche in GGUF di unsloth · Q8_0 · 100,0 GB')),
        findsOneWidget,
      );
      expect(
        [
          for (final p in tester.widgetList<FitPill>(
            _inRow(id, find.byType(FitPill)),
          ))
            p.verdict.label,
        ],
        ['Ci sta adesso', 'Troppo grande'],
      );
      expect(
        _inRow(id, find.textContaining('Scarica questa versione')),
        findsNothing,
      );
      expect(menu(id), findsOneWidget);
      expect(
        _inRow(
          id,
          find.widgetWithText(SettingsAction, 'Scarica i mancanti · 19,4 GB'),
        ),
        findsOneWidget,
      );
    });
  });

  group('the download of a suggestion, decided as a workflow\'s row decides '
      '(fix round 1)', () {
    testWidgets('another file where one of the pipeline\'s would go: said, '
        'no «Scarica», nor for its GGUF version', (tester) async {
      await _open(
        tester,
        _withPipeline(),
        index: const ModelFolderIndex(
          rootExists: true,
          files: [
            IndexedFile(folder: 'vae', relPath: 'ae.safetensors', bytes: _ae),
            IndexedFile(
              folder: 'text_encoders',
              relPath: 'qwen_3_4b.safetensors',
              bytes: 1234,
            ),
          ],
        ),
      );
      const id = 'comfy:image_z_image_turbo';
      // Where it sits, as the recipe rows say it (C2).
      expect(
        _inRow(
          id,
          find.text(
            'Esiste già un qwen_3_4b.safetensors diverso in text_encoders: '
            'spostalo o rinominalo, poi controlla di nuovo.',
          ),
        ),
        findsNWidgets(2),
      );
      expect(_inRow(id, find.textContaining('Scarica')), findsNothing);
    });

    testWidgets('files the app does not download: said, one or more, no '
        '«Scarica»', (tester) async {
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [_notOurs('3d_one', 1), _notOurs('3d_two', 2)],
          lookOnly: const [],
          sources: _sources,
        ),
      );
      expect(
        _inRow(
          'comfy:3d_one',
          find.text('Questo file la app non lo scarica: aprilo in ComfyUI.'),
        ),
        findsOneWidget,
      );
      expect(
        _inRow(
          'comfy:3d_two',
          find.text('Questi file la app non li scarica: aprili in ComfyUI.'),
        ),
        findsOneWidget,
      );
      for (final id in ['comfy:3d_one', 'comfy:3d_two']) {
        expect(
          _inRow(id, find.textContaining('Scarica')),
          findsNothing,
          reason: id,
        );
        expect(
          _inRow(id, find.widgetWithText(SettingsAction, 'Apri in ComfyUI')),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets('a GGUF version goes to unet/<repository>/: a file of the '
        'same name elsewhere is not in its way', (tester) async {
      await _open(
        tester,
        _withVariant(),
        index: const ModelFolderIndex(
          rootExists: true,
          files: [
            IndexedFile(folder: 'vae', relPath: 'ae.safetensors', bytes: _ae),
            IndexedFile(
              folder: 'unet',
              relPath: 'z-image-turbo-Q6_K.gguf',
              bytes: 5,
            ),
          ],
        ),
      );
      const id = 'gguf:comfy:image_z_image_turbo';
      expect(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 14,8 GB',
          ),
        ),
        findsOneWidget,
      );
      expect(_inRow(id, find.textContaining('Esiste già')), findsNothing);
    });

    testWidgets('…and one of another size at its own place is', (tester) async {
      await _open(
        tester,
        _withVariant(),
        index: const ModelFolderIndex(
          rootExists: true,
          files: [
            IndexedFile(folder: 'vae', relPath: 'ae.safetensors', bytes: _ae),
            IndexedFile(
              folder: 'unet',
              relPath: 'Z-Image-Turbo-GGUF/z-image-turbo-Q6_K.gguf',
              bytes: 5,
            ),
          ],
        ),
      );
      const id = 'gguf:comfy:image_z_image_turbo';
      expect(
        _inRow(
          id,
          find.text(
            'Esiste già un z-image-turbo-Q6_K.gguf diverso in '
            'unet/Z-Image-Turbo-GGUF: spostalo o rinominalo, poi controlla di '
            'nuovo.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _inRow(id, find.textContaining('Scarica questa versione')),
        findsNothing,
      );
    });
  });

  // C1 (re-review of fix A, ruling R61): a recipe's file not found in a
  // folder read only in part is not read, never missing, on «Consigliati»
  // too: its pipeline said «I file ci sono tutti», and its GGUF version
  // pinned it.
  group('a recipe whose file is in a folder read only in part', () {
    final qwen = recipeEntries.singleWhere((r) => r.id == 'qwen-image-2512');

    /// Qwen-Image's files on the disk but its LoRA, in loras, read only in
    /// part.
    final cut = ModelFolderIndex(
      rootExists: true,
      cutFolders: const {'loras'},
      files: [
        for (final f in qwen.files)
          if (f.folder != 'loras')
            IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes),
      ],
    );

    SuggestionsSnapshot qwenRow({GgufVariant? variant}) => SuggestionsSnapshot(
      ranked: [
        (
          ImageSuggestion(
            id: 'recipe:qwen-image-2512',
            kind: SuggestionKind.pipeline,
            function: ImageFunction.textToImage,
            title: qwen.title,
            maker: qwen.maker,
            sources: {
              SuggestionSource.catalog,
              SuggestionSource.huggingFace,
              if (variant != null) SuggestionSource.unsloth,
            },
            recipe: qwen,
            variant: variant,
            downloadBytes: qwen.downloadBytes,
            peakVramBytes: qwen.peakVramBytes,
            licence: qwen.licence,
          ),
          _fitsNow,
        ),
      ],
      lookOnly: const [],
      sources: _sources,
    );

    const id = 'recipe:qwen-image-2512';
    const notRead =
        '1 file non letto: la cartella loras ha più di 400 file, la app ne '
        'legge 400';

    testWidgets('its pipeline: «1 file non letto…», never «I file ci sono '
        'tutti», and nothing to download', (tester) async {
      await _open(tester, qwenRow(), index: cut);
      expect(_inRow(id, find.text(notRead)), findsOneWidget);
      expect(_inRow(id, find.text('I file ci sono tutti')), findsNothing);
      expect(
        _inRow(id, find.textContaining('Scarica i mancanti')),
        findsNothing,
      );
    });

    testWidgets('its GGUF version: the file not read is never pinned', (
      tester,
    ) async {
      final hub = FakeHfHubClient();
      await _open(
        tester,
        qwenRow(
          variant: const GgufVariant(
            repo: 'unsloth/Qwen-Image-2512-GGUF',
            path: 'qwen-image-2512-Q4_K_M.gguf',
            quant: 'Q4_K_M',
            bytes: 7000000000,
            baseModel: 'Qwen/Qwen-Image-2512',
          ),
        ),
        index: cut,
        hub: hub,
      );
      await tester.tap(_inRow(id, find.textContaining('Scarica questa')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(hub.pinned, [
        ('unsloth/Qwen-Image-2512-GGUF', 'main', 'qwen-image-2512-Q4_K_M.gguf'),
      ]);
    });
  });

  // A ready pipeline is never suggested (it belongs to «Funzioni»): what a
  // row says of its files is a fact, never «Pronta».
  group('what a suggestion says of its files (final review F1)', () {
    testWidgets('a gated recipe without files says nothing of them', (
      tester,
    ) async {
      final recipe = catalogEntryById('flux3-image-klein')!;
      const reason = 'Serve un account Hugging Face: la app non ne usa';
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [
            (
              ImageSuggestion(
                id: 'recipe:flux3-image-klein',
                kind: SuggestionKind.pipeline,
                function: ImageFunction.editImage,
                title: recipe.title,
                maker: recipe.maker,
                sources: const {SuggestionSource.catalog},
                recipe: recipe,
                downloadBytes: recipe.downloadBytes,
                peakVramBytes: recipe.peakVramBytes,
                licence: recipe.licence,
              ),
              FitVerdict(
                fit: Fit.notFor,
                label: reason,
                reason: reason,
                needBytes: recipe.peakVramBytes,
              ),
            ),
          ],
          lookOnly: const [],
          sources: _sources,
        ),
      );
      const id = 'recipe:flux3-image-klein';
      expect(_row(id), findsOneWidget);
      expect(_inRow(id, find.text('Pronta')), findsNothing);
      expect(_inRow(id, find.text('I file ci sono tutti')), findsNothing);
    });

    testWidgets('a pipeline whose files are all on the disk: «I file ci sono '
        'tutti»', (tester) async {
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [_sdxl()],
          lookOnly: const [],
          sources: _sources,
        ),
        index: const ModelFolderIndex(
          rootExists: true,
          files: [
            IndexedFile(
              folder: 'checkpoints',
              relPath: 'sdxl/sd_xl_base_1.0.safetensors',
              bytes: 6938078334,
            ),
          ],
        ),
      );
      const id = 'recipe:sdxl-base-1.0';
      expect(_inRow(id, find.text('I file ci sono tutti')), findsOneWidget);
      expect(_inRow(id, find.text('Pronta')), findsNothing);
    });
  });

  // ComfyUI read, its ComfyUI-GGUF not loading (no `UnetLoaderGGUF` among
  // its nodes), as on this machine on 2026-11-24: a GGUF version suits and
  // downloads, and the row says what keeps it from running.
  group('what keeps a suggestion from running here (final review F6)', () {
    final noGguf = ComfyLoaders(
      names: {
        for (final MapEntry(:key, :value) in loadersOnThisMachine.names.entries)
          if (key != 'UnetLoaderGGUF') key: value,
      },
    );

    /// [s] as the snapshot rates it with ComfyUI's facts: those of
    /// [comfyOnThisMachine] without ComfyUI-GGUF, or none ([read] false).
    FitVerdict rated(ImageSuggestion s, {bool read = true}) => fitOf(
      entryOf(s),
      r9700,
      nowFree,
      software: SoftwareFacts(
        comfy: read
            ? ComfyFacts(
                version: comfyOnThisMachine.version,
                torchRocm: comfyOnThisMachine.torchRocm,
                nodes: noGguf.nodes,
              )
            : null,
      ),
    );

    testWidgets('a GGUF version: «Serve il nodo ComfyUI-GGUF», and its '
        'download still offered', (tester) async {
      final v = _zVariant();
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [(v, rated(v))],
          lookOnly: const [],
          sources: _sources,
        ),
        comfyStats: comfyOnThisMachine,
        comfyLoaders: noGguf,
      );
      const id = 'gguf:comfy:image_z_image_turbo';
      expect(
        _inRow(id, find.text('Serve il nodo ComfyUI-GGUF')),
        findsOneWidget,
      );
      final download = tester.widget<SettingsAction>(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 14,8 GB',
          ),
        ),
      );
      expect(download.onPressed, isNotNull);
    });

    testWidgets('the full model\'s GGUF option says it under its own pill; '
        'the full model runs', (tester) async {
      final p = _zPipeline();
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [(p, rated(p))],
          lookOnly: const [],
          sources: _sources,
        ),
        comfyStats: comfyOnThisMachine,
        comfyLoaders: noGguf,
      );
      const id = 'comfy:image_z_image_turbo';
      expect(
        _inRow(id, find.text('Serve il nodo ComfyUI-GGUF')),
        findsOneWidget,
      );
      expect(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 16,3 GB',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('before ComfyUI\'s facts are read: nothing said', (
      tester,
    ) async {
      final v = _zVariant();
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [(v, rated(v, read: false))],
          lookOnly: const [],
          sources: _sources,
        ),
      );
      const id = 'gguf:comfy:image_z_image_turbo';
      expect(_inRow(id, find.text('ComfyUI è spento')), findsNothing);
      expect(
        _inRow(
          id,
          find.widgetWithText(
            SettingsAction,
            'Scarica questa versione · 14,8 GB',
          ),
        ),
        findsOneWidget,
      );
    });

    // The snapshot is rated now and then (its sources may take a while):
    // its verdict can be from before ComfyUI's facts were read, or from
    // before ComfyUI-GGUF was repaired. What a row says of running is
    // judged by ComfyUI's facts of now.
    testWidgets('a verdict rated before ComfyUI\'s facts were read says '
        'nothing stale: ComfyUI answers, with ComfyUI-GGUF', (tester) async {
      final v = _zVariant();
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [(v, rated(v, read: false))],
          lookOnly: const [],
          sources: _sources,
        ),
        comfyStats: comfyOnThisMachine,
        comfyLoaders: loadersOnThisMachine,
      );
      const id = 'gguf:comfy:image_z_image_turbo';
      expect(_inRow(id, find.text('ComfyUI è spento')), findsNothing);
      expect(_inRow(id, find.text('Serve il nodo ComfyUI-GGUF')), findsNothing);
    });

    testWidgets('…and a verdict rated while ComfyUI-GGUF loaded does not '
        'hide that it no longer does', (tester) async {
      final v = _zVariant();
      final before = fitOf(
        entryOf(v),
        r9700,
        nowFree,
        software: SoftwareFacts(
          comfy: ComfyFacts(
            version: comfyOnThisMachine.version,
            torchRocm: comfyOnThisMachine.torchRocm,
            nodes: loadersOnThisMachine.nodes,
          ),
        ),
      );
      expect(before.useBlocker, isNull);
      await _open(
        tester,
        SuggestionsSnapshot(
          ranked: [(v, before)],
          lookOnly: const [],
          sources: _sources,
        ),
        comfyStats: comfyOnThisMachine,
        comfyLoaders: noGguf,
      );
      expect(
        _inRow(
          'gguf:comfy:image_z_image_turbo',
          find.text('Serve il nodo ComfyUI-GGUF'),
        ),
        findsOneWidget,
      );
    });
  });
}
