// «Consigliati per questa macchina» (spec 2026-11-20-images-settings): the
// readers of the catalog rated on this machine now, three first and the
// rest under «Mostra tutti», each with its size, its fit and one action
// whose label names the size. One download at a time for the whole app,
// with its progress and «Annulla»; a failure stays on its row.
import 'dart:async';

import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/local_ai_installer.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_service_providers.dart';
import 'package:brainiac_plus/features/settings/providers/reader_vram_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/catalog_row.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/fit_pill.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/reader_suggestions.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/model_catalog/machine_fixtures.dart';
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

/// Installs nothing: records the method asked.
class _FakeInstaller extends LocalAiInstaller {
  _FakeInstaller();

  final asked = <LocalAiInstallMethod>[];

  @override
  Future<LocalAiCommandResult> installOllama({
    required LocalAiInstallMethod method,
  }) async {
    asked.add(method);
    return const LocalAiCommandResult(exitCode: 0, output: 'aggiornato');
  }
}

/// The text model Ollama has on this machine.
const _qwen3 = OllamaInstalledModel(
  name: 'qwen3:32b',
  sizeBytes: 20201253829,
  capabilities: ['completion', 'tools', 'thinking'],
);

/// A catalog reader as Ollama lists it once pulled.
OllamaInstalledModel _pulled(String id) {
  final entry = catalogEntryById(id)!;
  return OllamaInstalledModel(
    name: entry.ollamaTag!,
    sizeBytes: entry.downloadBytes,
    capabilities: const ['completion', 'vision'],
  );
}

/// The size of a catalog entry in GB, from its own numbers.
String _size(String id) => sizeGb(catalogEntryById(id)!.downloadBytes);

final _start = DateTime(2026, 11, 20, 12);

/// The suggestions on this machine (the R9700, Ollama 0.40.15 up, DS4 the
/// chat engine), the GPU as [now]; Ollama has [models]. The downloads'
/// clock reads [clock].
Future<(ProviderContainer, FakeOllamaPullClient)> _pump(
  WidgetTester t, {
  ExtendedAppSettings settings = const ExtendedAppSettings(
    aiBackendPreset: 'ds4',
  ),
  List<OllamaInstalledModel>? models = const [_qwen3],
  GpuNow? now = nowDs4At22,
  SoftwareFacts software = ollamaOn,
  Map<String, ReaderMeasure> readerVram = const {},
  DateTime Function()? clock,
  LocalAiInstaller? installer,
  EngineVision chatVision = EngineVision.unknown,
  OllamaUnit? unit = OllamaUnit.present,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(900, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final pulls = FakeOllamaPullClient(answer: null);
  final container = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
      ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: models)),
      ollamaInventoryRefreshProvider.overrideWithValue(null),
      downloadClockProvider.overrideWithValue(clock ?? () => _start),
      localAiInstallerProvider.overrideWithValue(installer ?? _FakeInstaller()),
      // «Aggiorna Ollama» asks again whether Ollama answers: never the real
      // 127.0.0.1:11434 from a test.
      ollamaProbeProvider.overrideWithValue(() async => software.ollamaUp),
      ollamaReachableRefreshProvider.overrideWithValue(
        const Duration(hours: 1),
      ),
      // `ollama.service` as the test says: no systemctl of this machine.
      ollamaUnitProvider.overrideWith((ref) {
        final known = unit;
        if (known == null) return Completer<OllamaUnit>().future;
        return known;
      }),
      ...imagesFakes(
        now: now,
        ollamaVersion: software.ollamaVersion,
        software: software,
        pullClient: pulls,
        readerVram: readerVram,
        chatVision: chatVision,
      ),
      // The image engine: no docker process, no ComfyUI.
      ...imageFakes(),
    ],
  );
  addTearDown(container.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: ReaderSuggestions())),
      ),
    ),
  );
  await t.pump();
  await t.pump();
  return (container, pulls);
}

/// The row of the reader Ollama calls [tag].
Finder _row(String tag) => find.byKey(ValueKey('reading.row.$tag'));

Finder _inRow(String tag, Finder f) =>
    find.descendant(of: _row(tag), matching: f);

/// The button of [tag]'s row whose label is [label].
Finder _button(String tag, String label) => find.ancestor(
  of: _inRow(tag, find.text(label)),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// The names of the rows built, in order.
List<String> _names(WidgetTester t) => [
  for (final r in t.widgetList<CatalogRow>(find.byType(CatalogRow))) r.name,
];

void main() {
  String? clipboard;

  setUp(() {
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('three rows for this machine, fit words only', (t) async {
    await _pump(t);

    expect(find.text('Consigliati per questa macchina'), findsOneWidget);
    expect(_names(t), ['qwen3-vl:4b', 'glm-ocr:q8_0', 'gemma4:12b']);
    expect(
      [
        for (final p in t.widgetList<FitPill>(find.byType(FitPill)))
          p.verdict.label,
      ],
      [
        'Ci sta adesso accanto a DS4',
        'Ci sta adesso accanto a DS4',
        'Adesso lento: in parte sulla CPU',
      ],
    );
    // Each row says what it is for and how heavy it is.
    expect(
      _inRow('glm-ocr:q8_0', find.text('Documenti e schermate · Leggero')),
      findsOneWidget,
    );
    expect(find.textContaining('Ideale'), findsNothing);
    expect(find.textContaining('migliore'), findsNothing);
  });

  testWidgets('no reader: the button downloads and uses, naming the size', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    await _pump(t);
    final label = 'Scarica e usa · ${_size('qwen3-vl-4b')} GB';
    expect(_inRow('qwen3-vl:4b', find.text(label)), findsOneWidget);
    // Read with the model it is for.
    expect(
      find.bySemanticsLabel(
        'Scarica e usa qwen3-vl:4b · ${_size('qwen3-vl-4b')} GB',
      ),
      findsOneWidget,
    );
    // The size, and the source's own figure in its tooltip.
    expect(
      findTooltip(
        'Su ollama.com: '
        '${decimalGb(catalogEntryById('qwen3-vl-4b')!.downloadBytes)} GB '
        '(là un GB è un miliardo di byte)',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('a reader already set: the button only downloads', (t) async {
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'gemma4:12b',
      ),
    );
    expect(
      _inRow('qwen3-vl:4b', find.text('Scarica · ${_size('qwen3-vl-4b')} GB')),
      findsOneWidget,
    );
    expect(find.textContaining('Scarica e usa'), findsNothing);
  });

  testWidgets('installed reads Usa, the reader in use reads In uso', (t) async {
    final (container, pulls) = await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'qwen3-vl:4b',
      ),
      models: [_qwen3, _pulled('qwen3-vl-4b'), _pulled('glm-ocr-q8')],
    );
    expect(_inRow('qwen3-vl:4b', find.text('In uso')), findsOneWidget);
    expect(_inRow('glm-ocr:q8_0', find.text('Usa')), findsOneWidget);
    // Installed: nothing to say about the archive.
    expect(
      _inRow('glm-ocr:q8_0', find.textContaining("Nell'archivio")),
      findsNothing,
    );

    await t.tap(_inRow('glm-ocr:q8_0', find.text('Usa')));
    await t.pump();
    expect(
      container.read(extendedSettingsProvider).ollamaVisionModel,
      'glm-ocr:q8_0',
    );
    expect(pulls.calls, isEmpty);
  });

  testWidgets('a chosen reader the chat model stands in for is not «In '
      'uso»', (t) async {
    // DS4 declares vision and keeps the images (the default): the status
    // line says DS4 reads them, and so must the row.
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'qwen3-vl:4b',
      ),
      models: [_qwen3, _pulled('qwen3-vl-4b')],
      chatVision: const EngineVision(true, VisionEvidence.inputModalities),
    );
    expect(_inRow('qwen3-vl:4b', find.text('In uso')), findsNothing);
    expect(
      _inRow('qwen3-vl:4b', find.text('Scelto: ora legge il modello di chat')),
      findsOneWidget,
    );
  });

  testWidgets('the disk line under the button', (t) async {
    await _pump(t);
    expect(
      _inRow(
        'qwen3-vl:4b',
        find.text(
          "Nell'archivio di Ollama · servono ${_size('qwen3-vl-4b')} GB, "
          'liberi 1,8 TB',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Copia comando copies the pull command', (t) async {
    await _pump(t);
    await t.tap(findTooltip('Copia comando').first);
    await t.pump();
    expect(clipboard, 'ollama pull qwen3-vl:4b');
    expect(find.text('Comando copiato'), findsOneWidget);
  });

  group('one download at a time', () {
    late DateTime clock;

    Future<(ProviderContainer, FakeOllamaPullClient)> startPull(
      WidgetTester t,
    ) async {
      clock = _start;
      final pumped = await _pump(t, now: nowFree, clock: () => clock);
      final label = 'Scarica e usa · ${_size('qwen3-vl-8b')} GB';
      await t.tap(_inRow('qwen3-vl:8b', find.text(label)));
      await t.pump();
      await t.pump();
      return pumped;
    }

    testWidgets('one click starts one download, with progress and Annulla', (
      t,
    ) async {
      final (container, pulls) = await startPull(t);
      expect(_names(t), ['gemma4:26b', 'qwen3-vl:8b', 'glm-ocr:q8_0']);
      expect(pulls.calls, ['qwen3-vl:8b']);

      clock = _start.add(const Duration(seconds: 40));
      pulls.pulls.single.emit(
        const PullProgress(
          status: 'pulling',
          doneBytes: 2254857830,
          totalBytes: 6227702579,
        ),
      );
      await t.pump();
      await t.pump();

      expect(
        _inRow('qwen3-vl:8b', find.text('2,1 di 5,8 GB · 36 % · circa 1 min')),
        findsOneWidget,
      );
      expect(_inRow('qwen3-vl:8b', find.text('Annulla')), findsOneWidget);
      final bar = t.widget<LinearProgressIndicator>(
        _inRow('qwen3-vl:8b', find.byType(LinearProgressIndicator)),
      );
      expect(bar.value, closeTo(2254857830 / 6227702579, 1e-9));
      // The other rows wait, and say why.
      for (final (tag, id) in [
        ('gemma4:26b', 'gemma4-26b'),
        ('glm-ocr:q8_0', 'glm-ocr-q8'),
      ]) {
        expect(
          _inRow(
            tag,
            find.text('Un altro scaricamento è in corso: qwen3-vl:8b'),
          ),
          findsOneWidget,
          reason: tag,
        );
        final button = t.widget<ButtonStyleButton>(
          _button(tag, 'Scarica e usa · ${_size(id)} GB'),
        );
        expect(button.onPressed, isNull, reason: tag);
      }
      // A second click asks nothing of Ollama.
      expect(pulls.calls, ['qwen3-vl:8b']);
      expect(
        container.read(modelDownloadsProvider).running?.label,
        'qwen3-vl:8b',
      );

      pulls.pulls.single.cancel();
      await t.pump();
    });

    testWidgets('Annulla brings the row back', (t) async {
      final (container, pulls) = await startPull(t);
      final label = 'Scarica e usa · ${_size('qwen3-vl-8b')} GB';
      expect(_inRow('qwen3-vl:8b', find.text(label)), findsNothing);

      await t.tap(_inRow('qwen3-vl:8b', find.text('Annulla')));
      await t.pump();
      await t.pump();

      expect(pulls.pulls.single.cancelled, isTrue);
      expect(container.read(modelDownloadsProvider).busy, isFalse);
      expect(_inRow('qwen3-vl:8b', find.text(label)), findsOneWidget);
      expect(find.textContaining('Un altro scaricamento'), findsNothing);
      expect(find.textContaining('Scaricamento interrotto'), findsNothing);
    });

    testWidgets('a failure stays on its row', (t) async {
      final (_, pulls) = await startPull(t);
      pulls.pulls.single.finish(
        const PullFailed('Ollama non risponde su 127.0.0.1:11434'),
      );
      await t.pump();
      await t.pump();
      expect(
        _inRow(
          'qwen3-vl:8b',
          find.text(
            'Scaricamento interrotto: Ollama non risponde su 127.0.0.1:11434.',
          ),
        ),
        findsOneWidget,
      );
      // And the row can try again.
      expect(
        _inRow(
          'qwen3-vl:8b',
          find.text('Scarica e usa · ${_size('qwen3-vl-8b')} GB'),
        ),
        findsOneWidget,
      );
      // Ollama may keep what arrived: the size is at most what it needs.
      expect(
        _inRow(
          'qwen3-vl:8b',
          find.text(
            "Nell'archivio di Ollama · servono fino a "
            '${_size('qwen3-vl-8b')} GB, liberi 1,8 TB',
          ),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('Ollama too old: the row says which one it needs, and offers '
      'the update', (t) async {
    final installer = _FakeInstaller();
    final (_, pulls) = await _pump(
      t,
      software: const SoftwareFacts(ollamaUp: true, ollamaVersion: '0.11.4'),
      installer: installer,
    );
    expect(
      _inRow(
        'qwen3-vl:4b',
        find.text('Serve Ollama 0.12.7 o più nuovo (hai 0.11.4)'),
      ),
      findsOneWidget,
    );
    final download = t.widget<ButtonStyleButton>(
      _button('qwen3-vl:4b', 'Scarica e usa · ${_size('qwen3-vl-4b')} GB'),
    );
    expect(download.onPressed, isNull);
    // gemma4 needs no particular Ollama.
    expect(
      _inRow('gemma4:12b', find.textContaining('Serve Ollama')),
      findsNothing,
    );

    await t.tap(_inRow('qwen3-vl:4b', find.text('Aggiorna Ollama')));
    await t.pump();
    await t.pump();
    expect(installer.asked, [LocalAiInstallMethod.script]);
    expect(pulls.calls, isEmpty);
  });

  testWidgets('Aggiorna Ollama waits for a download, and says so beside '
      'it', (t) async {
    final installer = _FakeInstaller();
    final (_, pulls) = await _pump(
      t,
      software: const SoftwareFacts(ollamaUp: true, ollamaVersion: '0.11.4'),
      installer: installer,
    );
    // GLM-OCR needs no particular Ollama: its download runs.
    await t.tap(
      _inRow(
        'glm-ocr:q8_0',
        find.text('Scarica e usa · ${_size('glm-ocr-q8')} GB'),
      ),
    );
    await t.pump();
    await t.pump();
    expect(pulls.calls, ['glm-ocr:q8_0']);

    final update = t.widget<ButtonStyleButton>(
      _button('qwen3-vl:4b', 'Aggiorna Ollama'),
    );
    expect(update.onPressed, isNull);
    expect(
      _inRow(
        'qwen3-vl:4b',
        find.text('Un altro scaricamento è in corso: glm-ocr:q8_0'),
      ),
      findsOneWidget,
    );
    expect(installer.asked, isEmpty);
    pulls.pulls.single.cancel();
    await t.pump();
  });

  // Review F1 / K2: «Installazione di Ollama» does not start a stopped
  // ollama.service; the row says what the picker above it says.
  for (final (unit, why) in [
    (
      OllamaUnit.present,
      'Ollama è spento. Lo avvii con «Avvia Ollama» nella card di Ollama.',
    ),
    // Not read yet: this machine's case.
    (
      null,
      'Ollama è spento. Lo avvii con «Avvia Ollama» nella card di Ollama.',
    ),
    (
      OllamaUnit.missing,
      'Ollama non risponde. Avvialo come l\'hai installato, o installalo da '
          '«Installazione di Ollama».',
    ),
    (OllamaUnit.masked, 'Ollama è spento. ${OllamaServiceControl.maskedNote}'),
  ]) {
    testWidgets('Ollama off, unit $unit: no download, and how Ollama starts '
        'here, once over the rows', (t) async {
      await _pump(
        t,
        software: const SoftwareFacts(ollamaUp: false),
        models: null,
        unit: unit,
      );
      expect(find.text(why), findsOneWidget);
      expect(_inRow('qwen3-vl:4b', find.text(why)), findsNothing);
      expect(
        t
            .widget<SettingsAction>(
              _inRow('qwen3-vl:4b', find.byType(SettingsAction)),
            )
            .onPressed,
        isNull,
      );
    });
  }

  testWidgets('a wide row has its action at its end, a narrow one under the '
      'facts', (t) async {
    await _pump(t);
    final row = find.byKey(const ValueKey('reading.row.qwen3-vl:4b'));
    final action = _inRow('qwen3-vl:4b', find.byType(SettingsAction));
    t.view.physicalSize = const Size(900, 2000);
    await t.pumpAndSettle();
    expect(t.getRect(action).left, greaterThan(t.getCenter(row).dx));
    t.view.physicalSize = const Size(420, 2400);
    await t.pumpAndSettle();
    expect(t.getRect(action).left, lessThan(t.getRect(row).left + 60));
    expect(t.takeException(), isNull);
  });

  testWidgets('Mostra tutti counts every row and lists the rest with the '
      'unsuitable and their reason', (t) async {
    await _pump(t);
    expect(find.text('qwen3-vl:4b'), findsOneWidget);

    await t.tap(find.text('Mostra tutti (7)'));
    await t.pumpAndSettle();

    expect(
      find.text("La licenza non vale per chi vive nell'UE"),
      findsOneWidget,
    );
    expect(
      find.text(
        'È lo stesso Qwen di llama.cpp: due copie degli stessi pesi non servono',
      ),
      findsOneWidget,
    );
    expect(find.text('Non adatti'), findsOneWidget);
    expect(find.text('Elenco controllato il 20 novembre 2026'), findsOneWidget);
    // Every row once: the three above are not repeated.
    expect(find.text('qwen3-vl:4b'), findsOneWidget);
    expect(_names(t)..sort(), [
      'gemma4:12b',
      'gemma4:26b',
      'glm-ocr:q8_0',
      'llama3.2-vision:11b',
      'qwen3-vl:4b',
      'qwen3-vl:8b',
      'qwen3.8:27b',
    ]);
    // The unsuitable ones have no action.
    expect(
      _inRow('llama3.2-vision:11b', find.bySubtype<ButtonStyleButton>()),
      findsNothing,
    );
    // Superseded: only once installed.
    expect(find.textContaining('qwen2.5vl'), findsNothing);
  });

  testWidgets('a superseded reader shows once installed', (t) async {
    await _pump(t, models: [_qwen3, _pulled('qwen2.5vl-7b')]);
    await t.tap(find.text('Mostra tutti (8)'));
    await t.pumpAndSettle();
    expect(find.text('qwen2.5vl:7b'), findsOneWidget);
  });

  testWidgets('a model that fits only at rest brings one GpuBlockNote', (
    t,
  ) async {
    await _pump(t);
    await t.tap(find.text('Mostra tutti (7)'));
    await t.pumpAndSettle();

    expect(
      _inRow('gemma4:26b', find.text('Ci sta a motore fermo')),
      findsOneWidget,
    );
    expect(
      find.text('Ci sta, ma non adesso: DS4 tiene 22,2 GB della GPU.'),
      findsOneWidget,
    );
    expect(find.text('Ferma DS4'), findsOneWidget);
  });

  testWidgets('no holder: no note to free the GPU', (t) async {
    await _pump(t, now: nowFree);
    await t.tap(find.textContaining('Mostra tutti ('));
    await t.pumpAndSettle();
    expect(find.textContaining('Ci sta, ma non adesso'), findsNothing);
  });

  group('measured memory replaces the estimate', () {
    testWidgets('all of it on the GPU', (t) async {
      await _pump(
        t,
        readerVram: const {
          'qwen3-vl:4b': ReaderMeasure(
            totalBytes: 7516192768,
            gpuBytes: 7516192768,
          ),
        },
      );
      final pill = t.widget<FitPill>(
        _inRow('qwen3-vl:4b', find.byType(FitPill)),
      );
      expect(pill.verdict.label, 'Adesso lento: in parte sulla CPU');
      expect(pill.verdict.measured, isTrue);
      expect(
        findTooltip('Nella GPU 7,0 GB (misurato su questa R9700)'),
        findsOneWidget,
      );
    });

    testWidgets('part of it on the CPU', (t) async {
      await _pump(
        t,
        readerVram: const {
          'qwen3-vl:4b': ReaderMeasure(
            totalBytes: 7516192768,
            gpuBytes: 5368709120,
          ),
        },
      );
      expect(
        findTooltip(
          'Nella GPU 5,0 di 7,0 GB (misurato su questa R9700): il resto '
          'sulla CPU',
        ),
        findsOneWidget,
      );
    });

    testWidgets('not measured: the estimate says so', (t) async {
      await _pump(t);
      expect(
        findTooltip(
          'Nella GPU ~${vramGb(catalogEntryById('qwen3-vl-4b')!.peakVramBytes)} '
          'GB (stima)',
        ),
        findsOneWidget,
      );
    });
  });
}
