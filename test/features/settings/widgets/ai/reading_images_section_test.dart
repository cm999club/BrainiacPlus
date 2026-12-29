// «Leggere le immagini» (spec 2026-11-20-images-settings): who reads an
// attached image now, what the chat engine says of itself, a picker that
// offers only the models Ollama declares able to read, a name written by
// hand, and the facts of what leaves with a message. Nothing downloads on
// a pick or on a key.
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_jobs_provider.dart';
import 'package:brainiac_plus/features/settings/providers/reader_vram_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/capability_chip.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/reading_images_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/model_catalog/machine_fixtures.dart';
import '../../../../support/engine_control_fakes.dart';
import '../../../../support/find_tooltip.dart';
import '../../images_fakes.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(_NullStorage()) {
    state = s;
  }
}

/// Ollama being installed or updated, for as long as the test runs.
class _Installing extends OllamaJobs {
  @override
  OllamaJobsState build() => const OllamaJobsState(installing: true);
}

/// A text-only model, as Ollama lists it on this machine.
const _qwen3 = OllamaInstalledModel(
  name: 'qwen3:32b',
  sizeBytes: 20201253829,
  capabilities: ['completion', 'tools'],
);

/// A model that reads images.
const _gemma = OllamaInstalledModel(
  name: 'gemma4:12b',
  sizeBytes: 7700000000,
  capabilities: ['completion', 'vision'],
);

/// The section on its own, on this machine with the GPU free and Ollama
/// 0.40.15 up, DS4 the chat engine; Ollama has [models] (null: it does not
/// answer). [unit]: whether `ollama.service` is there (as on this machine),
/// masked or missing; null leaves it unanswered. No systemctl.
Future<(ProviderContainer, FakeOllamaPullClient)> _pump(
  WidgetTester t, {
  ExtendedAppSettings settings = const ExtendedAppSettings(
    aiBackendPreset: 'ds4',
  ),
  List<OllamaInstalledModel>? models = const [_qwen3, _gemma],
  EngineVision chatVision = EngineVision.unknown,
  bool chatEngineUp = false,
  Map<String, ReaderMeasure>? readerVram = const {},
  int? diskFree = 1870 * gib,
  bool installing = false,
  OllamaUnit? unit = OllamaUnit.present,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(900, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final pulls = FakeOllamaPullClient(answer: null);
  final container = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
      ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: models)),
      ollamaInventoryRefreshProvider.overrideWithValue(null),
      enginesLiveProvider.overrideWith(
        (ref) async => EngineLive(up: {LocalAiBackend.ds4: chatEngineUp}),
      ),
      if (installing) ollamaJobsProvider.overrideWith(_Installing.new),
      ...imagesFakes(
        now: nowFree,
        ollamaVersion: '0.40.15',
        software: ollamaOn,
        chatVision: chatVision,
        pullClient: pulls,
        readerVram: readerVram,
        diskFree: diskFree,
      ),
      // The image engine: no docker process, no ComfyUI.
      ...imageFakes(),
      ...engineMachineFakes(unit: unit),
    ],
  );
  addTearDown(container.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ReadingImagesSection()),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump();
  return (container, pulls);
}

/// The picker's button.
Finder _picker() => find.descendant(
  of: find.byKey(const ValueKey('reading.picker')),
  matching: find.byType(PopupMenuButton<String>),
);

/// [f] inside an open menu item.
Finder _inMenu(Finder f) =>
    find.descendant(of: find.byType(PopupMenuItem<String>), matching: f);

void main() {
  testWidgets('no reader: the status says so in amber', (t) async {
    await _pump(t);
    final status = find.byKey(const ValueKey('reading.status'));
    expect(
      find.descendant(
        of: status,
        matching: find.text(
          "Adesso nessuno: un'immagine allegata arriva al modello solo come "
          'percorso.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: status, matching: find.byIcon(AppIcons.warning)),
      findsOneWidget,
    );
  });

  testWidgets('a reader in use reads in the colour of what works', (t) async {
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'gemma4:12b',
      ),
    );
    final status = find.byKey(const ValueKey('reading.status'));
    expect(
      find.descendant(
        of: status,
        matching: find.text(
          "Le legge gemma4:12b in Ollama. Con un'immagine allegata risponde "
          'lui, non DeepSeek V4 Flash.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: status, matching: find.byIcon(AppIcons.visibilityOn)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: status, matching: find.byIcon(AppIcons.warning)),
      findsNothing,
    );
  });

  testWidgets('the picker offers only the models that read', (t) async {
    await _pump(t);
    expect(findTooltip('Scegli chi legge le immagini'), findsOneWidget);
    expect(find.text('Lettore in Ollama'), findsOneWidget);

    await t.tap(_picker());
    await t.pumpAndSettle();

    expect(
      _inMenu(find.text('gemma4:12b · 7,2 GB · ci sta adesso')),
      findsOneWidget,
    );
    expect(_inMenu(find.text('Nessuno')), findsOneWidget);
    expect(_inMenu(find.textContaining('qwen3:32b')), findsNothing);
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(2));
  });

  testWidgets('the picker rates a measured reader on its measure, as its '
      'row does', (t) async {
    // gemma4:12b measured at 32 GB once (a long context): more than the
    // GPU, whatever the catalog's estimate says.
    await _pump(
      t,
      readerVram: const {
        'gemma4:12b': ReaderMeasure(
          totalBytes: 34359738368,
          gpuBytes: 30000000000,
        ),
      },
    );
    await t.tap(_picker());
    await t.pumpAndSettle();
    expect(
      _inMenu(find.text('gemma4:12b · 7,2 GB · lento: in parte sulla CPU')),
      findsOneWidget,
    );
  });

  testWidgets('picking a reader saves it, nothing downloads', (t) async {
    final (container, pulls) = await _pump(t);
    await t.tap(_picker());
    await t.pumpAndSettle();
    await t.tap(_inMenu(find.text('gemma4:12b · 7,2 GB · ci sta adesso')));
    await t.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).ollamaVisionModel,
      'gemma4:12b',
    );
    expect(pulls.calls, isEmpty);

    // And «Nessuno» takes it away.
    await t.tap(_picker());
    await t.pumpAndSettle();
    await t.tap(_inMenu(find.text('Nessuno')));
    await t.pumpAndSettle();
    expect(container.read(extendedSettingsProvider).ollamaVisionModel, '');
    expect(pulls.calls, isEmpty);
  });

  // «Installazione di Ollama» no longer starts a stopped ollama.service:
  // the card of Ollama does, and a masked or missing unit says its own way.
  // One test per unit: a container swapped under a mounted scope never gets
  // Flutter's vsync, and its refreshes would stay pending as timers.
  group('Ollama off: the picker says why, and how it starts on this '
      'machine', () {
    for (final (unit, text) in [
      (
        OllamaUnit.present,
        'Ollama è spento: non so quali modelli ha. Lo avvii con «Avvia '
            'Ollama» nella card di Ollama.',
      ),
      (
        OllamaUnit.masked,
        'Ollama è spento: non so quali modelli ha. '
            '${OllamaServiceControl.maskedNote}',
      ),
      (
        OllamaUnit.missing,
        'Ollama non risponde: non so quali modelli ha. Avvialo come l\'hai '
            'installato, o installalo da «Installazione di Ollama».',
      ),
    ]) {
      testWidgets(unit.name, (t) async {
        await _pump(t, models: null, unit: unit);
        expect(find.text(text), findsOneWidget);
        expect(t.widget<PopupMenuButton<String>>(_picker()).enabled, isFalse);
      });
    }
  });

  testWidgets('Ollama off and its unit not read yet: the sentence of this '
      'machine, never «non c\'è»', (t) async {
    await _pump(t, models: null, unit: null);
    expect(
      find.text(
        'Ollama è spento: non so quali modelli ha. Lo avvii con «Avvia '
        'Ollama» nella card di Ollama.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('no reader installed: it says so, and where to look', (t) async {
    await _pump(t, models: const [_qwen3]);
    expect(
      find.text(
        'Nessun modello di Ollama legge le immagini. Quelli adatti a '
        'questa macchina sono fra i consigliati.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a saved reader gone from Ollama offers its download, with the '
      'size', (t) async {
    final (container, pulls) = await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'gemma4:12b',
      ),
      models: const [],
    );
    final entry = catalogEntryById('gemma4-12b')!;
    expect(find.text("gemma4:12b non c'è più in Ollama."), findsOneWidget);
    // In the status line: the suggestions below have their own buttons.
    final download = find.descendant(
      of: find.byKey(const ValueKey('reading.status')),
      matching: find.text('Scarica · ${sizeGb(entry.downloadBytes)} GB'),
    );
    expect(download, findsOneWidget);
    expect(find.text('Scegline un altro'), findsOneWidget);

    await t.tap(download);
    await t.pump();
    expect(pulls.calls, ['gemma4:12b']);
    // Its progress and «Annulla» in the status line itself: the row of a
    // reader may be out of sight, or not there at all.
    pulls.pulls.single.emit(
      PullProgress(
        status: 'pulling',
        doneBytes: entry.downloadBytes ~/ 2,
        totalBytes: entry.downloadBytes,
      ),
    );
    await t.pump();
    await t.pump();
    final status = find.byKey(const ValueKey('reading.status'));
    expect(
      find.descendant(
        of: status,
        matching: find.textContaining(
          ' di ${sizeGb(entry.downloadBytes)} GB · ',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: status,
        matching: find.byType(LinearProgressIndicator),
      ),
      findsOneWidget,
    );
    await t.tap(find.descendant(of: status, matching: find.text('Annulla')));
    await t.pump();
    expect(pulls.pulls.single.cancelled, isTrue);
    expect(container.read(modelDownloadsProvider).busy, isFalse);
    expect(
      container.read(extendedSettingsProvider).ollamaVisionModel,
      'gemma4:12b',
    );
  });

  group('the status line waits as the rows do, and says why', () {
    const gone = ExtendedAppSettings(
      aiBackendPreset: 'ds4',
      ollamaVisionModel: 'gemma4:12b',
    );
    Finder inStatus(Finder f) => find.descendant(
      of: find.byKey(const ValueKey('reading.status')),
      matching: f,
    );
    ButtonStyleButton downloadButton(WidgetTester t) {
      final size = sizeGb(catalogEntryById('gemma4-12b')!.downloadBytes);
      return t.widget<ButtonStyleButton>(
        find.ancestor(
          of: inStatus(find.text('Scarica · $size GB')),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
    }

    testWidgets('while Ollama installs', (t) async {
      final (_, pulls) = await _pump(
        t,
        settings: gone,
        models: const [],
        installing: true,
      );
      expect(downloadButton(t).onPressed, isNull);
      expect(
        inStatus(
          find.text(
            'Un altro scaricamento è in corso: installazione di Ollama',
          ),
        ),
        findsOneWidget,
      );
      expect(pulls.calls, isEmpty);
    });

    testWidgets('with no room on the disk', (t) async {
      await _pump(t, settings: gone, models: const [], diskFree: gib);
      expect(downloadButton(t).onPressed, isNull);
      expect(inStatus(find.textContaining("Non c'è spazio")), findsOneWidget);
    });

    for (final tag in ['qwen2.5vl:7b', 'llama3.2-vision:11b']) {
      testWidgets('$tag, not suggested or not for here, offers no '
          'download', (t) async {
        await _pump(
          t,
          settings: ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            ollamaVisionModel: tag,
          ),
          models: const [],
        );
        expect(find.text("$tag non c'è più in Ollama."), findsOneWidget);
        expect(inStatus(find.textContaining('Scarica')), findsNothing);
        expect(inStatus(find.text('Scegline un altro')), findsOneWidget);
      });
    }
  });

  testWidgets('«Scegline un altro» opens the picker', (t) async {
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'foo:7b',
      ),
      models: const [_gemma],
    );
    // A name the catalog does not know: no size to promise, no download.
    expect(find.text("foo:7b non c'è più in Ollama."), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reading.status')),
        matching: find.textContaining('Scarica'),
      ),
      findsNothing,
    );
    expect(find.text('Scegline un altro'), findsOneWidget);

    await t.tap(find.text('Scegline un altro'));
    await t.pumpAndSettle();
    expect(
      _inMenu(find.text('gemma4:12b · 7,2 GB · ci sta adesso')),
      findsOneWidget,
    );
  });

  // Filled, the hint fades out of the semantics: the field must still be
  // announced by name.
  testWidgets('the manual name, filled, is still announced by its label', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'gemma4:12b',
      ),
    );
    await t.tap(find.text('Scrivi un nome a mano'));
    await t.pumpAndSettle();
    expect(find.text('Nome del lettore'), findsOneWidget);
    final node = t.getSemantics(
      find.descendant(
        of: find.byKey(const ValueKey('reading.manual.field')),
        matching: find.byType(EditableText),
      ),
    );
    expect(node.label, contains('Nome del lettore'));
    expect(node.getSemanticsData().flagsCollection.isTextField, isTrue);
    handle.dispose();
  });

  testWidgets('the manual name saves on Enter or blur, not on each key', (
    t,
  ) async {
    final (container, _) = await _pump(t);
    await t.tap(find.text('Scrivi un nome a mano'));
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('reading.manual.field'));
    expect(
      t.widget<TextField>(field).decoration!.hintText,
      'Un nome di Ollama, es. gemma4:12b',
    );

    await t.enterText(field, 'qwen3-vl:4b');
    await t.pump();
    expect(container.read(extendedSettingsProvider).ollamaVisionModel, '');

    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(
      container.read(extendedSettingsProvider).ollamaVisionModel,
      'qwen3-vl:4b',
    );

    // Leaving the field saves what it holds.
    await t.tap(field);
    await t.pump();
    await t.enterText(field, 'gemma4:12b');
    await t.pump();
    expect(
      container.read(extendedSettingsProvider).ollamaVisionModel,
      'qwen3-vl:4b',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    expect(
      container.read(extendedSettingsProvider).ollamaVisionModel,
      'gemma4:12b',
    );
  });

  testWidgets('the chat engine says what it reads, from its own signal', (
    t,
  ) async {
    await _pump(
      t,
      chatVision: const EngineVision(false, VisionEvidence.inputModalities),
      chatEngineUp: true,
    );
    final line = find.byKey(const ValueKey('reading.chatEngine'));
    expect(
      find.descendant(
        of: line,
        matching: find.text('DeepSeek V4 Flash: solo testo (lo dichiara DS4)'),
      ),
      findsOneWidget,
    );
    final chip = t.widget<CapabilityChip>(
      find.descendant(of: line, matching: find.byType(CapabilityChip)),
    );
    expect(chip.text, 'Solo testo');
  });

  testWidgets('a chat engine that says nothing counts as text only', (t) async {
    await _pump(t, chatEngineUp: true);
    expect(
      find.text(
        'DeepSeek V4 Flash: non dice se legge le immagini, quindi solo testo',
      ),
      findsOneWidget,
    );
  });

  // Phase 3: an engine that declares vision reads attached images itself,
  // unless the person sends them to the reader. The switch is there only
  // when both exist: otherwise there is nothing to choose.
  testWidgets('a chat engine that reads, with a reader: the switch, on', (
    t,
  ) async {
    final (container, _) = await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'gemma4:12b',
      ),
      chatVision: const EngineVision(true, VisionEvidence.inputModalities),
      chatEngineUp: true,
    );
    final row = find.byKey(const ValueKey('reading.useChatEngine'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.text('Leggi con il modello di chat'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.text('Spento: le immagini vanno a gemma4:12b in Ollama'),
      ),
      findsOneWidget,
    );
    expect(
      t
          .widget<Switch>(
            find.descendant(of: row, matching: find.byType(Switch)),
          )
          .value,
      isTrue,
    );
    // The status says who reads now: the chat model.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reading.status')),
        matching: find.text(
          'Le legge DeepSeek V4 Flash, il modello di chat: nessun secondo '
          'modello nella GPU.',
        ),
      ),
      findsOneWidget,
    );

    await t.tap(row);
    await t.pump();
    expect(
      container.read(extendedSettingsProvider).visionUseChatEngine,
      isFalse,
    );
    await t.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reading.status')),
        matching: find.text(
          "Le legge gemma4:12b in Ollama. Con un'immagine allegata risponde "
          'lui, non DeepSeek V4 Flash.',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('no switch without a reader, or with a text-only engine', (
    t,
  ) async {
    await _pump(
      t,
      chatVision: const EngineVision(true, VisionEvidence.inputModalities),
      chatEngineUp: true,
    );
    expect(find.byKey(const ValueKey('reading.useChatEngine')), findsNothing);
    await t.pumpWidget(const SizedBox());

    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'gemma4:12b',
      ),
      chatVision: const EngineVision(false, VisionEvidence.inputModalities),
      chatEngineUp: true,
    );
    expect(find.byKey(const ValueKey('reading.useChatEngine')), findsNothing);
  });

  testWidgets('a chat engine that is off: no guess', (t) async {
    await _pump(t);
    final line = find.byKey(const ValueKey('reading.chatEngine'));
    expect(
      find.descendant(
        of: line,
        matching: find.text(
          'DeepSeek V4 Flash: spento, non so se legge le immagini',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: line, matching: find.byType(CapabilityChip)),
      findsNothing,
    );
  });

  // What a reader really takes is read from Ollama while it holds it
  // loaded: the section passes each inventory to the measures.
  testWidgets('a reader Ollama holds loaded is measured', (t) async {
    final (container, _) = await _pump(
      t,
      models: const [
        _qwen3,
        OllamaInstalledModel(
          name: 'gemma4:12b',
          sizeBytes: 7700000000,
          capabilities: ['completion', 'vision'],
          loadedVramBytes: 8589934592,
          loadedTotalBytes: 10737418240,
        ),
      ],
      readerVram: null,
    );
    await t.pump();
    expect(container.read(readerVramProvider), {
      'gemma4:12b': const ReaderMeasure(
        totalBytes: 10737418240,
        gpuBytes: 8589934592,
      ),
    });
  });

  testWidgets('footer facts', (t) async {
    await _pump(t);
    expect(
      find.text('Partono PNG, JPEG, WebP e GIF, fino a 3 per messaggio.'),
      findsOneWidget,
    );
    // A photo over 4 MB is shrunk before it leaves (phase 3), not skipped;
    // a 50 MP or a 35 MB one is not sent at all, and the line says so.
    expect(
      find.text(
        'Le foto oltre 4 MB si rimpiccioliscono prima di partire; oltre 40 '
        'milioni di pixel o 32 MB non partono.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'In modalità Agente e dal telefono le immagini non arrivano ancora a '
        'un modello.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('no qwen2.5vl anywhere', (t) async {
    await _pump(t);
    await t.tap(find.text('Scrivi un nome a mano'));
    await t.pumpAndSettle();
    expect(find.textContaining('qwen2.5vl'), findsNothing);
  });
}
