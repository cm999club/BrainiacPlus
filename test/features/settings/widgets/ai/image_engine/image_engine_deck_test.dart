// The image engine's deck (spec 2026-11-23-image-engine-deck, §6, §10.4,
// §11, §12.5, §17): ComfyUI's big card and, with ComfyUI as the image
// engine, three small cards beside it — «Funzioni», «Modelli»,
// «Consigliati» — each with its summary and a door to its page. Every door
// of the image engine is faked (imagesFakes, imageFakes): no docker, no
// ComfyUI, no Hugging Face, nothing of ~/ai or of the disk.
import 'dart:async';

import 'package:brainiac_plus/core/image_engine/comfy_graphs.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_setup_reader.dart';
import 'package:brainiac_plus/core/image_engine/image_suggestions.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_functions_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_models_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_suggestions_page.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck_wide_layout.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_watermark.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/fit_pill.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/comfy_big_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/icon_watermark.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_small_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../core/model_catalog/machine_fixtures.dart';
import '../../../../../support/find_service_mark.dart';
import '../../../images_fakes.dart';
import '../../../settings_screen_fakes.dart' show SeededSettings;

const _comfy = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// ComfyUI answering, with nothing in its queue.
const _on = ComfyLive(
  answers: true,
  stats: comfyOnThisMachine,
  queue: (running: 0, pending: 0),
);

/// The deck [width] wide on a page of [size], in the dark theme unless
/// [dark] is false: the settings are [settings] (ComfyUI in use by
/// default), the small cards read [deck] (when null, [extra] overrides
/// what they read), ComfyUI answers, the container is ours, ~/ai is
/// [setup], the models folder is [index], the app's recipes are none
/// (unless [recipes]), so the numbers are only the workflows', and
/// ComfyUI's loaders are [comfyLoaders] (this machine's by default).
Future<ProviderContainer> _pump(
  WidgetTester t, {
  bool wide = true,
  double width = 1200,
  Size size = const Size(1280, 1600),
  ExtendedAppSettings settings = _comfy,
  ImageDeckReads? deck,
  bool defaultDeck = true,
  ModelFolderIndex? index,
  ComfySetup setup = comfySetupOnThisMachine,
  bool dark = true,
  double textScale = 1,
  bool recipes = false,
  ComfyLoaders comfyLoaders = loadersOnThisMachine,
  List<Override> extra = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final c = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => SeededSettings(settings)),
      ...imagesFakes(
        folderIndex: index ?? deckIndex,
        comfyStats: comfyOnThisMachine,
        comfyLoaders: comfyLoaders,
      ),
      ...imageFakes(
        live: _on,
        docker: FakeComfyContainerControl(lookup: ourComfyContainer()),
        setup: setup,
        deck: deck ?? (defaultDeck ? deckReads() : null),
      ),
      if (!recipes)
        recipeStatesProvider.overrideWithValue(const AsyncValue.data([])),
      suggestionsClockProvider.overrideWithValue(() => deckNow),
      imageModelsFolderProvider.overrideWithValue((
        path: '/home/tester/ai/models/comfyui',
        home: '/home/tester',
      )),
      ...extra,
    ],
  );
  addTearDown(c.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      key: ObjectKey(c),
      container: c,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: width,
                      child: ImageEngineDeck(wide: wide),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(t);
  return c;
}

/// A few frames: the fakes answer in microtasks. Never pumpAndSettle: a
/// busy pill spins for as long as it is shown.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 10));
  }
}

/// A page pushed over the deck, its transition done.
Future<void> _settlePage(WidgetTester t) async {
  await t.pump();
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// The tappable part of [door]'s small card.
Finder _door(ImageDeckDoor door) =>
    find.byKey(ValueKey('image.deck.${door.name}'));

/// The whole small card of [door].
Finder _card(ImageDeckDoor door) => find.byWidgetPredicate(
  (w) => w is ImageEngineSmallCard && w.door == door,
  description: 'ImageEngineSmallCard(${door.name})',
);

/// [what] inside [door]'s small card.
Finder _in(ImageDeckDoor door, Finder what) =>
    find.descendant(of: _card(door), matching: what);

/// Whether an ancestor of [element] (or itself) has [key].
bool _inside(BuildContext element, Key key) {
  if (element.widget.key == key) return true;
  var found = false;
  element.visitAncestorElements((a) {
    if (a.widget.key == key) found = true;
    return !found;
  });
  return found;
}

void main() {
  group('the deck', () {
    testWidgets('wide: the big card and the three small cards in the engine '
        'deck\'s wide layout, the column about a third', (t) async {
      await _pump(t);
      final layout = find.byType(EngineDeckWideLayout);
      expect(layout, findsOneWidget);
      expect(
        find.descendant(of: layout, matching: find.byType(ComfyBigCard)),
        findsOneWidget,
      );
      final cards = t
          .widgetList<ImageEngineSmallCard>(
            find.descendant(
              of: layout,
              matching: find.byType(ImageEngineSmallCard),
            ),
          )
          .map((c) => c.door)
          .toList();
      expect(cards, ImageDeckDoor.values);
      final big = t.getSize(find.byType(ComfyBigCard)).width;
      final small = t.getSize(_card(ImageDeckDoor.models)).width;
      expect(big / (big + small), closeTo(2 / 3, 0.03));
      // The column fills the big card's height, as the engines' does.
      final bigRect = t.getRect(find.byType(ComfyBigCard));
      expect(
        t.getRect(_card(ImageDeckDoor.functions)).top,
        closeTo(bigRect.top, 1),
      );
      expect(
        t.getRect(_card(ImageDeckDoor.suggestions)).bottom,
        closeTo(bigRect.bottom, 1),
      );
      expect(t.takeException(), isNull);
    });

    for (final (door, page) in [
      (ImageDeckDoor.functions, ImageFunctionsPage),
      (ImageDeckDoor.models, ImageModelsPage),
      (ImageDeckDoor.suggestions, ImageSuggestionsPage),
    ]) {
      testWidgets('a tap on «${door.label}» opens its page', (t) async {
        await _pump(t);
        await t.tap(_door(door));
        await _settlePage(t);
        expect(find.byType(page), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('a small card opens its page from the keyboard too', (t) async {
      await _pump(t);
      Focus.of(
        t.element(
          find.descendant(
            of: _door(ImageDeckDoor.models),
            matching: find.text('Modelli'),
          ),
        ),
      ).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settlePage(t);
      expect(find.byType(ImageModelsPage), findsOneWidget);
    });

    testWidgets('narrow: the big card across, then the three in a row at '
        '600 px; one per row at 500 px', (t) async {
      double top(ImageDeckDoor d) => t.getTopLeft(_card(d)).dy;
      await _pump(t, wide: false, width: 600, size: const Size(1280, 2600));
      expect(find.byType(EngineDeckWideLayout), findsNothing);
      expect({for (final d in ImageDeckDoor.values) top(d)}, hasLength(1));
      expect(
        top(ImageDeckDoor.functions),
        greaterThan(t.getBottomLeft(find.byType(ComfyBigCard)).dy),
      );
      expect(t.takeException(), isNull);

      await _pump(t, wide: false, width: 500, size: const Size(1280, 3200));
      expect({for (final d in ImageDeckDoor.values) top(d)}, hasLength(3));
      expect(top(ImageDeckDoor.functions), lessThan(top(ImageDeckDoor.models)));
      expect(
        top(ImageDeckDoor.models),
        lessThan(top(ImageDeckDoor.suggestions)),
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('«Nessuno»: only the compact big card; no small card, and '
        'nothing asked or read', (t) async {
      final c = await _pump(t, settings: const ExtendedAppSettings());
      expect(find.byType(ComfyBigCard), findsOneWidget);
      expect(find.text('Usa ComfyUI'), findsOneWidget);
      expect(find.byType(ImageEngineSmallCard), findsNothing);
      expect(find.byType(EngineDeckWideLayout), findsNothing);
      for (final p in <ProviderBase<Object?>>[
        comfyTemplatesProvider,
        comfyNodeFactsProvider,
        imageSuggestionsProvider,
        imageFunctionRowsProvider,
        modelFolderIndexProvider,
        comfyLiveProvider,
        comfySetupProvider,
        diskFreeProvider('/home/tester/ai/models/comfyui'),
      ]) {
        expect(c.exists(p), isFalse, reason: '$p');
      }
    });

    testWidgets('ComfyUI\'s logo on the big card, at 40 px', (t) async {
      await _pump(t);
      expect(
        find.descendant(
          of: find.byType(ComfyBigCard),
          matching: findServiceMark([ServiceLogo.comfyUi], size: 40),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Tab: the big card\'s controls first, then the three small '
        'cards', (t) async {
      await _pump(t);
      final where = StringBuffer();
      for (var i = 0; i < 40; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final e = FocusManager.instance.primaryFocus?.context;
        if (e == null) continue;
        where.write(
          _inside(e, const ValueKey('image.engine.card'))
              ? 'B'
              : ImageDeckDoor.values.any(
                  (d) => _inside(e, ValueKey('image.deck.${d.name}')),
                )
              ? 'S'
              : '-',
        );
      }
      expect(where.toString(), matches(RegExp(r'^B+S{3}')));
    });

    for (final wide in [true, false]) {
      testWidgets('text at 2x, ${wide ? 'wide' : 'narrow at 600 px'}: '
          'nothing overflows', (t) async {
        await _pump(
          t,
          wide: wide,
          width: wide ? 1200 : 600,
          size: const Size(1280, 4000),
          textScale: 2,
        );
        expect(t.takeException(), isNull);
      });
    }
  });

  group('«Funzioni»', () {
    testWidgets('how many are ready, of how many, and the three functions '
        'with the most ready', (t) async {
      await _pump(t);
      const d = ImageDeckDoor.functions;
      expect(_in(d, find.text('Funzioni')), findsOneWidget);
      expect(_in(d, find.text('12 pronte')), findsOneWidget);
      expect(_in(d, find.text('su 219 in ComfyUI')), findsOneWidget);
      final lines = [
        ('textToImage', 'Da testo a immagine', '4 / 31'),
        ('editImage', 'Modificare immagini', '3 / 40'),
        ('textToVideo', 'Video da testo', '3 / 20'),
      ];
      double? last;
      for (final (key, label, count) in lines) {
        final line = find.byKey(ValueKey('image.deck.functions.line.$key'));
        expect(line, findsOneWidget, reason: label);
        expect(
          find.descendant(of: line, matching: find.text(label)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: line, matching: find.text(count)),
          findsOneWidget,
        );
        final top = t.getTopLeft(line).dy;
        if (last != null) expect(top, greaterThan(last), reason: label);
        last = top;
      }
      expect(_in(d, find.text('Altro')), findsNothing);
      expect(_in(d, find.text('ComfyUI-GGUF non si carica')), findsNothing);
    });

    testWidgets('Orca hears one button: «Funzioni, 12 pronte su 219»', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await _pump(t);
      expect(
        find.bySemanticsLabel('Funzioni, 12 pronte su 219'),
        findsOneWidget,
      );
      expect(
        t.getSemantics(find.bySemanticsLabel('Funzioni, 12 pronte su 219')),
        isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('ComfyUI-GGUF on the disk without its loader: the urgent '
        'line, said to Orca too', (t) async {
      final semantics = t.ensureSemantics();
      await _pump(t, deck: deckReads(gguf: false));
      expect(
        _in(ImageDeckDoor.functions, find.text('ComfyUI-GGUF non si carica')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Funzioni, 12 pronte su 219, ComfyUI-GGUF non si carica',
        ),
        findsOneWidget,
      );
      // Not when the pack is not on the disk: nothing failed to load.
      await _pump(
        t,
        deck: deckReads(gguf: false),
        setup: const ComfySetup(customNodeFolders: ['ComfyUI-Manager']),
      );
      expect(find.text('ComfyUI-GGUF non si carica'), findsNothing);
      semantics.dispose();
    });

    testWidgets('the page it opens says the same numbers', (t) async {
      await _pump(t);
      await t.tap(_door(ImageDeckDoor.functions));
      await _settlePage(t);
      expect(find.text('Tutte 12 / 219'), findsOneWidget);
      expect(find.text('Da testo a immagine 4 / 31'), findsOneWidget);
    });

    testWidgets('the app\'s recipes count too, as on the page', (t) async {
      await _pump(t, recipes: true, index: thisMachineIndex);
      final ready = t
          .widget<Text>(
            find.byKey(const ValueKey('image.deck.functions.ready')),
          )
          .data!;
      final total = t
          .widget<Text>(
            find.byKey(const ValueKey('image.deck.functions.total')),
          )
          .data!;
      await t.tap(_door(ImageDeckDoor.functions));
      await _settlePage(t);
      final r = int.parse(ready.split(' ').first);
      final n = int.parse(total.split(' ')[1]);
      expect(n, greaterThan(219));
      expect(find.text('Tutte $r / $n'), findsOneWidget);
    });

    testWidgets('no workflow read yet: says so, with no number', (t) async {
      await _pump(
        t,
        deck: ImageDeckReads(
          nodes: deckNodes(),
          suggestions: deckSuggestions(),
        ),
      );
      expect(
        _in(
          ImageDeckDoor.functions,
          find.text('ComfyUI non ha ancora dato i suoi workflow.'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('pronte'), findsNothing);
    });

    testWidgets('while the workflows are read: «Leggo i workflow di '
        'ComfyUI…»', (t) async {
      await _pump(
        t,
        defaultDeck: false,
        extra: [
          comfyTemplatesProvider.overrideWith(
            (ref) => Completer<TemplatesSnapshot?>().future,
          ),
          comfyNodeFactsProvider.overrideWith((ref) async => deckNodes()),
          imageSuggestionsProvider.overrideWith(
            (ref) async => deckSuggestions(),
          ),
        ],
      );
      expect(
        _in(ImageDeckDoor.functions, find.text('Leggo i workflow di ComfyUI…')),
        findsOneWidget,
      );
    });
  });

  group('«Modelli»', () {
    testWidgets('what the folder holds, the three heaviest types, and what '
        'is free', (t) async {
      await _pump(t);
      const d = ImageDeckDoor.models;
      expect(_in(d, find.text('Modelli')), findsOneWidget);
      expect(_in(d, find.text('100,0 GB sul disco · 25 file')), findsOneWidget);
      double? last;
      for (final (key, label, size) in [
        ('checkpoint', 'Modelli completi', '40,0 GB'),
        ('diffusion', 'Modelli di diffusione', '32,0 GB'),
        ('textEncoder', 'Encoder del testo', '16,0 GB'),
      ]) {
        final line = find.byKey(ValueKey('image.deck.models.line.$key'));
        expect(line, findsOneWidget, reason: label);
        expect(
          find.descendant(of: line, matching: find.text(label)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: line, matching: find.text(size)),
          findsOneWidget,
        );
        final top = t.getTopLeft(line).dy;
        if (last != null) expect(top, greaterThan(last), reason: label);
        last = top;
      }
      expect(_in(d, find.text('VAE')), findsNothing);
      expect(_in(d, find.text('Liberi 1,8 TB')), findsOneWidget);
    });

    // Ruling R61 (review ORD-1): a folder read only in part.
    testWidgets('a folder read in part: what was read is the least', (t) async {
      await _pump(
        t,
        index: ModelFolderIndex(
          rootExists: true,
          files: deckIndex.files,
          cutFolders: const {'loras'},
        ),
      );
      expect(
        _in(
          ImageDeckDoor.models,
          find.text('oltre 100,0 GB sul disco · oltre 25 file'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Orca hears «Modelli, 100,0 GB sul disco»', (t) async {
      final semantics = t.ensureSemantics();
      await _pump(t);
      expect(
        t.getSemantics(find.bySemanticsLabel('Modelli, 100,0 GB sul disco')),
        isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('a folder that is not there, or a link, says so', (t) async {
      await _pump(t, index: const ModelFolderIndex(rootExists: false));
      expect(
        _in(
          ImageDeckDoor.models,
          find.text('Manca la cartella dei modelli di ComfyUI'),
        ),
        findsOneWidget,
      );
      await _pump(
        t,
        index: const ModelFolderIndex(rootExists: false, rootIsLink: true),
      );
      expect(
        _in(
          ImageDeckDoor.models,
          find.text(
            'La cartella dei modelli è un link simbolico: la app non lo '
            'segue',
          ),
        ),
        findsOneWidget,
      );
    });
  });

  group('«Consigliati»', () {
    testWidgets('the first three that suit this machine, each with its logo, '
        'name, size and pill; the short line of the sources', (t) async {
      await _pump(t);
      const d = ImageDeckDoor.suggestions;
      expect(_in(d, find.text('Consigliati')), findsOneWidget);
      double? last;
      for (final (id, title, size, pill) in [
        (
          'image_flux2_klein_4b',
          'Flux.2 Klein 4B: Text to Image',
          '7,5 GB',
          'Ci sta adesso',
        ),
        (
          'image_z_image_turbo',
          'Z-Image-Turbo: Text to Image',
          '19 GB',
          'Ci sta adesso',
        ),
        (
          'video_wan2_2_5B_ti2v',
          'Wan 2.2 5B: Text to Video',
          '16 GB',
          'Adesso lento: in parte sulla CPU',
        ),
      ]) {
        final row = find.byKey(
          ValueKey('image.deck.suggestions.row.comfy:$id'),
        );
        expect(row, findsOneWidget, reason: title);
        for (final text in [title, size, pill]) {
          expect(
            find.descendant(of: row, matching: find.text(text)),
            findsOneWidget,
            reason: text,
          );
        }
        expect(
          find.descendant(of: row, matching: find.byType(ModelMark)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.byType(FitPill)),
          findsOneWidget,
        );
        final top = t.getTopLeft(row).dy;
        if (last != null) expect(top, greaterThan(last), reason: title);
        last = top;
      }
      // The one that does not suit is not among them.
      expect(_in(d, find.textContaining('Qwen-Image')), findsNothing);
      expect(
        _in(d, find.text('Hugging Face e Hugging Bay: alle 10:32')),
        findsOneWidget,
      );
    });

    testWidgets('Orca hears «Consigliati, 3 per questa macchina»', (t) async {
      final semantics = t.ensureSemantics();
      await _pump(t);
      expect(
        t.getSemantics(
          find.bySemanticsLabel('Consigliati, 3 per questa macchina'),
        ),
        isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('none that suits: says so', (t) async {
      final semantics = t.ensureSemantics();
      final all = deckSuggestions();
      await _pump(
        t,
        deck: ImageDeckReads(
          templates: deckTemplates(),
          nodes: deckNodes(),
          suggestions: SuggestionsSnapshot(
            ranked: [
              for (final r in all.ranked)
                if (!r.$2.suitable) r,
            ],
            lookOnly: const [],
            sources: all.sources,
          ),
        ),
      );
      expect(
        _in(
          ImageDeckDoor.suggestions,
          find.text('Per ora nessun consiglio per questa macchina.'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Consigliati, nessuno per questa macchina'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    // A GGUF version that would come first (the smallest download), which
    // this ComfyUI cannot run: its ComfyUI-GGUF does not load (final
    // review F6).
    (ImageSuggestion, FitVerdict) ggufFirst(String why) => (
      ImageSuggestion(
        id: 'gguf:comfy:image_z_image_turbo',
        kind: SuggestionKind.variant,
        function: ImageFunction.textToImage,
        title: 'Z-Image-Turbo: Text to Image (GGUF)',
        maker: 'unsloth/Z-Image-Turbo-GGUF',
        sources: const {SuggestionSource.comfy, SuggestionSource.unsloth},
        downloadBytes: 5 * gib,
        peakVramBytes: 8 * gib,
        licence: licenceOf('apache-2.0'),
      ),
      FitVerdict(
        fit: Fit.fitsNow,
        label: 'Ci sta adesso',
        useBlocker: why,
        needBytes: 8 * gib,
      ),
    );
    ImageDeckReads withGgufFirst(String why) {
      final all = deckSuggestions();
      return ImageDeckReads(
        templates: deckTemplates(),
        nodes: deckNodes(gguf: false),
        suggestions: SuggestionsSnapshot(
          ranked: [ggufFirst(why), ...all.ranked],
          lookOnly: const [],
          sources: all.sources,
        ),
      );
    }

    const ggufRow = ValueKey(
      'image.deck.suggestions.row.gguf:comfy:image_z_image_turbo',
    );

    // ComfyUI read, ComfyUI-GGUF's loader not among its nodes.
    final noGguf = ComfyLoaders(
      names: {
        for (final MapEntry(:key, :value) in loadersOnThisMachine.names.entries)
          if (key != 'UnetLoaderGGUF') key: value,
      },
    );

    testWidgets('one this ComfyUI cannot run yet is left out of the three, '
        'once its facts are read', (t) async {
      await _pump(
        t,
        deck: withGgufFirst('Serve il nodo ComfyUI-GGUF'),
        comfyLoaders: noGguf,
      );
      expect(find.byKey(ggufRow), findsNothing);
      for (final id in [
        'image_flux2_klein_4b',
        'image_z_image_turbo',
        'video_wan2_2_5B_ti2v',
      ]) {
        expect(
          find.byKey(ValueKey('image.deck.suggestions.row.comfy:$id')),
          findsOneWidget,
          reason: id,
        );
      }
    });

    // Judged by ComfyUI's facts of now: the snapshot's verdict may be from
    // before they were read.
    testWidgets('a verdict rated before ComfyUI\'s facts were read leaves '
        'nothing out: ComfyUI answers, with ComfyUI-GGUF', (t) async {
      await _pump(t, deck: withGgufFirst('ComfyUI è spento'));
      expect(find.byKey(ggufRow), findsOneWidget);
    });

    testWidgets('…while ComfyUI\'s facts are not read, «ComfyUI è spento» '
        'leaves nothing out', (t) async {
      await _pump(
        t,
        deck: withGgufFirst('ComfyUI è spento'),
        extra: [comfyFactsProvider.overrideWith((ref) => null)],
      );
      expect(find.byKey(ggufRow), findsOneWidget);
    });

    testWidgets('while the sources are asked: the page\'s words', (t) async {
      await _pump(
        t,
        defaultDeck: false,
        extra: [
          comfyTemplatesProvider.overrideWith((ref) async => deckTemplates()),
          comfyNodeFactsProvider.overrideWith((ref) async => deckNodes()),
          imageSuggestionsProvider.overrideWith(
            (ref) => Completer<SuggestionsSnapshot>().future,
          ),
        ],
      );
      expect(
        _in(
          ImageDeckDoor.suggestions,
          find.text('Chiedo a Hugging Face, Hugging Bay e unsloth…'),
        ),
        findsOneWidget,
      );
    });
  });

  group('the watermarks', () {
    for (final dark in [true, false]) {
      testWidgets('each small card wears its glyph as ink, cut by the card\'s '
          'edge — ${dark ? 'dark' : 'light'} theme', (t) async {
        await _pump(t, dark: dark);
        for (final (door, icon) in [
          (ImageDeckDoor.functions, AppIcons.sparkles),
          (ImageDeckDoor.models, AppIcons.library),
          (ImageDeckDoor.suggestions, AppIcons.star),
        ]) {
          final mark = _in(door, find.byType(IconWatermark));
          expect(mark, findsOneWidget, reason: door.name);
          expect(t.widget<IconWatermark>(mark).icon, icon);
          // The engine deck's rule: black ink, 0,6 dark and 0,45 light.
          final filter = t
              .widget<ColorFiltered>(
                find.descendant(of: mark, matching: find.byType(ColorFiltered)),
              )
              .colorFilter;
          expect(filter, inkOf(dark ? 0.6 : 0.45), reason: door.name);
          expect(
            EngineWatermark.strengthOf(
              dark ? Brightness.dark : Brightness.light,
            ),
            dark ? 0.6 : 0.45,
          );
          // Big, on the right, past the card's edge, which cuts it.
          final card = t.getRect(_card(door));
          final glyph = t.getRect(
            find.descendant(of: mark, matching: find.byType(Icon)),
          );
          expect(glyph.height, greaterThanOrEqualTo(80), reason: door.name);
          expect(glyph.center.dx, greaterThan(card.center.dx));
          expect(glyph.right, greaterThan(card.right));
          expect(
            t
                .widget<SettingsCard>(
                  find.descendant(
                    of: _card(door),
                    matching: find.byType(SettingsCard),
                  ),
                )
                .clipBehavior,
            Clip.antiAlias,
          );
          // Decorative: no node for Orca, and a tap goes through it. (The
          // glyph's own Icon excludes its semantics too.)
          expect(
            find.descendant(
              of: mark,
              matching: find.byWidgetPredicate(
                (w) => w is ExcludeSemantics && w.child is LayoutBuilder,
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: mark, matching: find.byType(IgnorePointer)),
            findsOneWidget,
          );
        }
      });
    }
  });

  group('shortSourcesLine', () {
    final now = DateTime(2026, 11, 24, 10, 40);
    SourceStatus s(
      SuggestionSource source,
      DateTime? at, {
      bool failed = false,
    }) => SourceStatus(source: source, readAt: at, failed: failed);
    const hf = SuggestionSource.huggingFace;
    const unsloth = SuggestionSource.unsloth;
    const hb = SuggestionSource.huggingBay;

    test('both answered: one line, as old as the older', () {
      expect(
        shortSourcesLine([
          s(hf, DateTime(2026, 11, 24, 10, 35)),
          s(unsloth, DateTime(2026, 11, 24, 10, 32)),
          s(hb, DateTime(2026, 11, 24, 10, 34)),
        ], now),
        'Hugging Face e Hugging Bay: alle 10:32',
      );
      expect(
        shortSourcesLine([
          s(hf, DateTime(2026, 11, 23, 9, 5)),
          s(hb, DateTime(2026, 11, 23, 9, 7)),
        ], now),
        'Hugging Face e Hugging Bay: ieri alle 9:05',
      );
      expect(
        shortSourcesLine([
          s(hf, DateTime(2026, 11, 21, 18)),
          s(hb, DateTime(2026, 11, 21, 18)),
        ], now),
        'Hugging Face e Hugging Bay: il 21 novembre',
      );
    });

    test('one that did not answer: each its own', () {
      expect(
        shortSourcesLine([
          s(hf, DateTime(2026, 11, 24, 10, 32)),
          s(hb, DateTime(2026, 11, 23, 9), failed: true),
        ], now),
        'Hugging Face: alle 10:32 · Hugging Bay: non risponde',
      );
      expect(
        shortSourcesLine([
          s(hf, null, failed: true),
          s(hb, null, failed: true),
        ], now),
        'Hugging Face: non risponde · Hugging Bay: non risponde',
      );
    });

    test('only one asked, or none', () {
      expect(
        shortSourcesLine([s(hf, DateTime(2026, 11, 24, 8, 5))], now),
        'Hugging Face: alle 8:05',
      );
      expect(shortSourcesLine(const [], now), '');
    });
  });

  // Review ORD-8: the review PNGs drew a ComfyUI that cannot be: without
  // CLIPTextEncode among its nodes, «Prova» said «Questo ComfyUI non ha il
  // nodo CLIPTextEncode» under the ordinary «Acceso».
  group('the deck\'s fixtures are a ComfyUI that can be', () {
    test('its nodes hold every node of every trial graph', () {
      final nodes = deckNodes().nodes;
      for (final id in trialSpecs.keys) {
        final graph = buildTrialGraph(
          catalogEntryById(id)!,
          trialSpecs[id]!,
          listed: const {},
          prefix: trialPrefix(id),
          seed: kTrialSeed,
          prompt: kTrialPrompt,
        );
        for (final node in graph.prompt.values) {
          final type = (node! as Map)['class_type'];
          expect(nodes, contains(type), reason: '$id: $type');
        }
      }
    });

    // ComfyUI answers {} for a node it lacks, and the client drops the key
    // (comfyui_client.dart): a ComfyUI-GGUF that does not load lists no
    // GGUF file.
    test('ComfyUI-GGUF not loading: neither its node, nor its pack, nor its '
        'loader\'s files', () {
      final broken = deckNodes(gguf: false);
      expect(broken.nodes, isNot(contains('UnetLoaderGGUF')));
      expect(broken.customPacks, isNot(contains('ComfyUI-GGUF')));
      expect(
        broken.nodes,
        containsAll(deckNodes().nodes.difference({'UnetLoaderGGUF'})),
      );
      expect(loadersWithoutGguf.names.keys, isNot(contains('UnetLoaderGGUF')));
      expect(
        loadersWithoutGguf.names.keys,
        containsAll(
          loadersOnThisMachine.names.keys.toSet().difference({
            'UnetLoaderGGUF',
          }),
        ),
      );
    });
  });
}
