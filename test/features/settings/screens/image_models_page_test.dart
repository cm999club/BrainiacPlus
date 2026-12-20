import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_models_page.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../images_fakes.dart';

const _sd15Sha =
    'e9476a13728cd75d8279f6ec8bad753a66a1957ca375a1464dc63b37db6e3916';

IndexedFile _f(String folder, String rel, int bytes) =>
    IndexedFile(folder: folder, relPath: rel, bytes: bytes);

/// Three whole models (15,3 GB), one file in each of the other folders
/// except loras, upscalers and guides.
ModelFolderIndex _index({
  Map<String, int> partials = const {},
  Set<String> cut = const {},
}) => ModelFolderIndex(
  rootExists: true,
  partials: partials,
  cutFolders: cut,
  files: [
    _f('checkpoints', 'sd15/v1-5-pruned-emaonly-fp16.safetensors', 2132696762),
    _f('checkpoints', 'sdxl/sd_xl_base_1.0.safetensors', 6938078334),
    _f('checkpoints', '3d/hunyuan_3d_v2.1.safetensors', 7365943290),
    _f('unet', 'flux/flux1-dev-Q6_K.gguf', 9800000000),
    _f('clip', 't5xxl_fp16.safetensors', 9800000000),
    _f('vae', 'wan_2.1_vae.safetensors', 254000000),
    _f('clip_vision', 'sigclip.safetensors', 900000000),
    _f('audio_encoders', 'wav2vec.safetensors', 600000000),
    _f('detection', 'yolo.pt', 100000000),
  ],
);

class _Running extends ModelDownloads {
  @override
  ModelDownloadsState build() => ModelDownloadsState(
    running: DownloadJob(
      key: 'recipe:x',
      kind: DownloadKind.files,
      label: 'x',
      startedAt: DateTime(2026, 11, 23),
    ),
  );
}

TemplatesSnapshot _snapshot() => TemplatesSnapshot(
  version: '0.1',
  readAt: DateTime(2026, 11, 23),
  fromCache: false,
  skipped: 0,
  templates: [
    ComfyTemplate(
      name: 'sd15_t2i',
      title: 'Stable Diffusion 1.5: Text to Image',
      category: 'Image',
      workflowRead: true,
      files: [
        TemplateFile(
          name: 'v1-5-pruned-emaonly-fp16.safetensors',
          directory: 'checkpoints',
        ),
      ],
    ),
  ],
);

Future<({FakeHfFileDownloader downloader, List<Uri> opened})> _open(
  WidgetTester tester, {
  Map<String, int> partials = const {},
  Set<String> cut = const {},
  bool running = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1280, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final downloader = FakeHfFileDownloader();
  final opened = <Uri>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...imagesFakes(
          hfDownloader: downloader,
          diskFree: 1870 * 1024 * 1024 * 1024,
        ),
        ...imageFakes(opened: opened),
        modelFolderIndexProvider.overrideWith(
          (ref) async => _index(partials: partials, cut: cut),
        ),
        comfyTemplatesProvider.overrideWith((ref) async => _snapshot()),
        imageModelsFolderProvider.overrideWithValue((
          path: '/home/tester/ai/models/comfyui',
          home: '/home/tester',
        )),
        if (running) modelDownloadsProvider.overrideWith(_Running.new),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const ImageModelsPage(),
      ),
    ),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return (downloader: downloader, opened: opened);
}

void main() {
  testWidgets('one card per type with files, the empty ones in one line', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('Modelli completi · 3 file · 15,3 GB'), findsOneWidget);
    expect(
      find.text('Modelli di diffusione · 1 file · 9,1 GB'),
      findsOneWidget,
    );
    // The whole list, not a cut one: no «…».
    expect(
      find.text('Vuote: LoRA, Upscaler, ControlNet e guide'),
      findsOneWidget,
    );
    expect(find.textContaining('Modelli completi · 0'), findsNothing);
  });

  // Ruling R61 (review ORD-1).
  testWidgets('a folder read in part is said, in one line', (tester) async {
    await _open(tester, cut: {'checkpoints'});
    expect(
      find.text(
        'La cartella checkpoints ha più di 400 file, la app ne legge 400.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('every folder read whole: no such line', (tester) async {
    await _open(tester);
    expect(find.textContaining('più di 400 file'), findsNothing);
  });

  // As on the pages «Funzioni» and «Consigliati» (final review F3); side
  // by side on a desktop (the grid, user 2026-12-15).
  testWidgets('the cards and the «Vuote» line are a card gap apart', (
    tester,
  ) async {
    await _open(tester);
    final types = find.byWidgetPredicate(
      (w) =>
          w is SettingsCard &&
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('image.models.type.'),
    );
    final rects = [
      for (var i = 0; i < types.evaluate().length; i++)
        tester.getRect(types.at(i)),
    ];
    expect(rects.length, 7);
    // 1280 wide: three to a row, a card gap across and down.
    expect(rects[1].left - rects[0].right, SettingsSpacing.cardGap);
    expect(rects[2].left - rects[1].right, SettingsSpacing.cardGap);
    expect(rects[0].top, rects[2].top);
    final firstRowBottom = [
      for (final r in rects.take(3)) r.bottom,
    ].reduce((a, b) => a > b ? a : b);
    expect(rects[3].top - firstRowBottom, SettingsSpacing.cardGap);
    expect(rects[3].left, rects[0].left);
    final bottom = [
      for (final r in rects) r.bottom,
    ].reduce((a, b) => a > b ? a : b);
    final empty = tester.getRect(
      find.text('Vuote: LoRA, Upscaler, ControlNet e guide'),
    );
    expect(empty.top - bottom, SettingsSpacing.cardGap);
    final foot = tester.getRect(
      find.ancestor(
        of: find.widgetWithText(SettingsAction, 'Apri la cartella'),
        matching: find.byType(SettingsCard),
      ),
    );
    expect(foot.top - empty.bottom, SettingsSpacing.cardGap);
  });

  testWidgets('a card\'s menus: only the files in use, by weight', (
    tester,
  ) async {
    await _open(tester);
    // Modelli completi: three files, two in use (SD 1.5 and SDXL).
    expect(
      find.byKey(const ValueKey('image.models.show.diffusion')),
      findsNothing,
      reason: 'one file: no menus',
    );
    await tester.tap(
      find.byKey(const ValueKey('image.models.show.checkpoint')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('in uso (2)').last);
    await tester.pumpAndSettle();
    expect(find.text('Mostra: in uso (2)'), findsOneWidget);
    expect(
      find.text('sd15/v1-5-pruned-emaonly-fp16.safetensors · 2,0 GB'),
      findsOneWidget,
    );
    expect(find.textContaining('hunyuan_3d'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('image.models.show.checkpoint')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('tutti (3)').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('image.models.order.checkpoint')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per peso').last);
    await tester.pumpAndSettle();
    final hunyuan = tester.getTopLeft(find.textContaining('hunyuan_3d')).dy;
    final sdxl = tester.getTopLeft(find.textContaining('sd_xl_base')).dy;
    final sd15 = tester.getTopLeft(find.textContaining('v1-5-pruned')).dy;
    expect(hunyuan, lessThan(sdxl));
    expect(sdxl, lessThan(sd15));
  });

  testWidgets('a row says its path, its size and who uses it', (tester) async {
    await _open(tester);
    expect(
      find.text('sd15/v1-5-pruned-emaonly-fp16.safetensors · 2,0 GB'),
      findsOneWidget,
    );
    expect(
      find.text('Usato da: Stable Diffusion 1.5: Text to Image, SD 1.5'),
      findsOneWidget,
    );
    expect(find.text('Nessuna funzione nota lo usa'), findsWidgets);
  });

  testWidgets('a known family is named after the file, others are not', (
    tester,
  ) async {
    await _open(tester);
    expect(
      find.text('wan_2.1_vae.safetensors · Video (Wan 2.1) · 0,2 GB'),
      findsOneWidget,
    );
    expect(
      find.text('3d/hunyuan_3d_v2.1.safetensors · 3D (Hunyuan3D) · 6,9 GB'),
      findsOneWidget,
    );
    expect(
      find.text('sd15/v1-5-pruned-emaonly-fp16.safetensors · 2,0 GB'),
      findsOneWidget,
    );
  });

  // From «Altri file nella cartella dei modelli», in «Creare immagini»
  // (image_models_section_test.dart): the files are only read here, and
  // none is offered as the model.
  testWidgets('read-only: no file is offered as the model', (tester) async {
    await _open(tester);
    expect(find.text('Usa'), findsNothing);
    expect(find.textContaining('Scarica'), findsNothing);
  });

  testWidgets('the foot: folder, free space, a leftover .part', (tester) async {
    final r = await _open(tester, partials: {_sd15Sha: 1073741824});
    expect(
      find.text('Cartella: ~/ai/models/comfyui · liberi 1,8 TB'),
      findsOneWidget,
    );
    expect(
      find.textContaining('v1-5-pruned-emaonly-fp16.safetensors · parziale'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(SettingsAction, 'Elimina'));
    await tester.pump();
    expect(r.downloader.deletedParts, ['v1-5-pruned-emaonly-fp16.safetensors']);
  });

  testWidgets('«Elimina» waits while a download runs', (tester) async {
    await _open(tester, partials: {_sd15Sha: 1073741824}, running: true);
    final action = tester.widget<SettingsAction>(
      find.widgetWithText(SettingsAction, 'Elimina'),
    );
    expect(action.onPressed, isNull);
  });

  testWidgets('«Apri la cartella» goes through the launcher', (tester) async {
    final r = await _open(tester);
    await tester.tap(find.widgetWithText(SettingsAction, 'Apri la cartella'));
    await tester.pump();
    expect(r.opened.map((u) => u.toString()), [
      'file:///home/tester/ai/models/comfyui',
    ]);
  });
}
