import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/heretic/heretic_job.dart';
import 'package:brainiac_plus/core/heretic/heretic_local_models.dart';
import 'package:brainiac_plus/core/heretic/io/heretic_model_scan.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/features/settings/providers/heretic_controller.dart';
import 'package:brainiac_plus/features/settings/providers/heretic_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/heretic/heretic_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/heretic_fakes.dart';

String _fixture(String name) =>
    File('test/core/heretic/fixtures/$name').readAsStringSync();

const _paths = HereticPaths('/h');

void _installed(FakeHereticLauncher l) {
  l.files[_paths.binary] = '';
  l.files['${_paths.venv}/lib/python3.13/site-packages/'
          'heretic_llm-2.1.0.dist-info/METADATA'] =
      '';
}

Future<HereticController> _pump(
  WidgetTester tester,
  FakeHereticLauncher launcher, {
  GpuNow? gpu,
  bool foldable = false,
  List<HereticLocalModel> models = const [],
  HereticModelRef? remembered,
}) async {
  tester.view.physicalSize = const Size(900, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = HereticController(launcher: launcher, paths: _paths);
  if (remembered != null) await controller.refresh(model: remembered);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        hereticControllerProvider.overrideWith((ref) => controller),
        gpuNowProvider.overrideWith((ref) => gpu),
        hereticLocalModelsProvider.overrideWith((ref) async => models),
        hereticScanRootsProvider.overrideWithValue(
          const HereticScanRoots(
            hfHub: '/h/.cache/huggingface/hub',
            folders: [
              (
                path: '/h/ai/heretic/models',
                source: HereticModelSource.heretic,
              ),
              (path: '/h/ai/models', source: HereticModelSource.folder),
            ],
          ),
        ),
        machineProfileProvider.overrideWith(
          (ref) async => const MachineProfile(
            os: MachineOs.linux,
            accels: {Accel.rocm, Accel.cpu},
            accelLabel: 'ROCm 7.2',
            gpu: MachineGpu(
              maker: GpuMaker.amd,
              name: 'AMD Radeon AI PRO R9700',
              vramBytes: 32 * 1000 * 1000 * 1000,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0B0E1A),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: HereticCard(foldable: foldable),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

/// Step 1's «Da Hugging Face» tab, then [text] in its field.
Future<void> _typeModel(WidgetTester tester, String text) async {
  final tab = find.byKey(const ValueKey('heretic.tab.hub'));
  if (find.byKey(const ValueKey('heretic.model')).evaluate().isEmpty) {
    await tester.tap(tab);
    await tester.pumpAndSettle();
  }
  await tester.enterText(find.byKey(const ValueKey('heretic.model')), text);
}

HereticLocalModel _local(
  String name,
  int gb, {
  HereticModelSource source = HereticModelSource.hfCache,
  HereticModelVerdict verdict = HereticModelVerdict.usable,
}) => HereticLocalModel(
  name: name,
  path: '/h/models/$name',
  source: source,
  verdict: verdict,
  ref: verdict == HereticModelVerdict.usable
      ? HereticModelRef.parse(
          source == HereticModelSource.hfCache ? name : '/h/models/$name',
        )
      : null,
  bytes: gb * 1000 * 1000 * 1000,
  architecture: 'Qwen3ForCausalLM',
  dtype: 'bfloat16',
);

/// With HERETIC_PNG the review PNGs: the app's own fonts (Inter, the icon
/// fonts) instead of the test's boxes.
Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final family = entry['family']! as String;
    final fonts = (entry['fonts']! as List).cast<Map>();
    for (final name in [
      family,
      if (family == 'Inter') ...['Roboto', 'FlutterTest'],
    ]) {
      final loader = FontLoader(name);
      for (final font in fonts) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
  }
}

void main() {
  setUpAll(() async {
    if (Platform.environment['HERETIC_PNG'] != null) await _loadFonts();
  });

  testWidgets('not installed: says what it installs and nothing else', (
    tester,
  ) async {
    await _pump(tester, FakeHereticLauncher());
    expect(find.text('Non installato'), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.install')), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.model')), findsNothing);
    expect(find.byKey(const ValueKey('heretic.tab.local')), findsNothing);
    expect(find.textContaining('archiviato'), findsOneWidget);
  });

  // In the Motore tab the card starts folded to its header and its state
  // (2026-12-14): the chevron opens it, and folds it again.
  testWidgets('foldable: folded to its header, the chevron opens it', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(tester, launcher, foldable: true);
    expect(find.text('Installato · 2.1.0'), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.model')), findsNothing);
    expect(find.textContaining('archiviato'), findsNothing);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('heretic.fold'))),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: false),
    );

    await tester.tap(find.byKey(const ValueKey('heretic.fold')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.tab.local')), findsOneWidget);
    expect(find.textContaining('archiviato'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('heretic.fold')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.tab.local')), findsNothing);
  });

  testWidgets('installed: a model to type, refused when it is not one', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(tester, launcher);
    expect(find.text('Installato · 2.1.0'), findsOneWidget);
    final start = find.byKey(const ValueKey('heretic.start'));
    expect(start, findsOneWidget);

    await _typeModel(tester, 'not a model');
    await tester.pump();
    expect(find.textContaining('Scrivi autore/nome'), findsOneWidget);

    await _typeModel(tester, 'Qwen/Qwen3-4B');
    await tester.pumpAndSettle();
    expect(find.textContaining('Scrivi autore/nome'), findsNothing);
  });

  testWidgets('a GPU held by Qwen: the note that frees it, no start', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(
      tester,
      launcher,
      gpu: const GpuNow(
        totalBytes: 34 << 30,
        usedBytes: 26 << 30,
        holder: GpuHolder(
          kind: HolderKind.qwen,
          label: 'Qwen',
          bytes: 26 << 30,
        ),
      ),
    );
    expect(find.text('Ferma Qwen'), findsOneWidget);
    // In «Prima di partire», red, with what clears it.
    expect(find.byKey(const ValueKey('heretic.ready')), findsOneWidget);
    expect(find.textContaining('La GPU deve essere libera'), findsOneWidget);
    final start = tester.widget<SettingsAction>(
      find.byKey(const ValueKey('heretic.start')),
    );
    expect(start.onPressed, isNull);
  });

  testWidgets('the models on this PC: choose one, the GPU fit says 4 bit', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(
      tester,
      launcher,
      models: [
        _local('Qwen/Qwen3-8B', 16),
        _local('Qwen/Qwen3-32B', 64),
        _local('huge-405b', 800, source: HereticModelSource.folder),
        _local(
          'gemma-gguf',
          9,
          source: HereticModelSource.folder,
          verdict: HereticModelVerdict.gguf,
        ),
      ],
    );
    expect(find.text('Sul PC (3)'), findsOneWidget);
    expect(find.text('Qwen/Qwen3-8B'), findsOneWidget);
    expect(find.text('Ci sta'), findsOneWidget);
    expect(find.text('Solo in 4 bit'), findsOneWidget);
    expect(find.text('Troppo grande'), findsOneWidget);
    // Not for Heretic: folded, counted.
    expect(find.text('Non adatti a Heretic (1)'), findsOneWidget);
    expect(find.textContaining('gemma-gguf'), findsNothing);

    // Nothing chosen: start waits, and says why.
    expect(find.text('Scegli un modello al passo 1'), findsOneWidget);
    SettingsAction start() => tester.widget<SettingsAction>(
      find.byKey(const ValueKey('heretic.start')),
    );
    expect(start().onPressed, isNull);

    // A model that fits only in 4 bits turns the switch on by itself.
    await tester.tap(
      find.byKey(const ValueKey('heretic.local./h/models/Qwen/Qwen3-32B')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Acceso da solo'), findsOneWidget);
    expect(find.text('Modello: Qwen/Qwen3-32B'), findsOneWidget);
    expect(start().onPressed, isNotNull);

    // One that fits switches it off again.
    await tester.tap(
      find.byKey(const ValueKey('heretic.local./h/models/Qwen/Qwen3-8B')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Acceso da solo'), findsNothing);
    expect(find.textContaining('Ci sta nella GPU'), findsOneWidget);
    expect(start().onPressed, isNotNull);

    // Too big even in 4 bits: start waits.
    await tester.tap(
      find.byKey(const ValueKey('heretic.local./h/models/huge-405b')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Troppo grande anche in 4 bit'), findsOneWidget);
    expect(start().onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('heretic.unfit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('gemma-gguf · GGUF'), findsOneWidget);

    final png = Platform.environment['HERETIC_PNG'];
    if (png != null) {
      await tester.tap(
        find.byKey(const ValueKey('heretic.local./h/models/Qwen/Qwen3-8B')),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_local.png'),
      );
    }
  });

  testWidgets('no model on this PC: where it looked and what to do', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(tester, launcher);
    expect(find.byKey(const ValueKey('heretic.noLocal')), findsOneWidget);
    expect(find.textContaining('~/.cache/huggingface/hub'), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.pickFolder')), findsOneWidget);
  });

  testWidgets('the job it remembers is chosen again among the local ones', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(
      tester,
      launcher,
      models: [_local('Qwen/Qwen3-8B', 16)],
      remembered: HereticModelRef.parse('Qwen/Qwen3-8B'),
    );
    expect(find.text('Modello: Qwen/Qwen3-8B'), findsOneWidget);
  });

  testWidgets('a finished search shows its best trials to save', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    final model = HereticModelRef.parse('/tmp/tinymodel')!;
    launcher.files[_paths.journalFile(model)] = _fixture(
      'synthetic_journal.jsonl',
    );
    final controller = await _pump(tester, launcher);
    await _typeModel(tester, '/tmp/tinymodel');
    await tester.pumpAndSettle();
    expect(controller.state.study?.finished, isTrue);
    expect(find.byKey(const ValueKey('heretic.front')), findsOneWidget);
    // Numbered sections, and the first and last trial badged.
    expect(find.text('Scegli e salva'), findsOneWidget);
    expect(find.text('Meno rifiuti'), findsOneWidget);
    expect(find.text('Più fedele'), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.save.0')), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.save.3')), findsOneWidget);
    // Refusals out of 100, with the original model beside them.
    expect(find.textContaining('originale 90/100'), findsNWidgets(4));
    expect(find.byKey(const ValueKey('heretic.restart')), findsOneWidget);
    // Finished: no «Avvia», a new search is «Ricomincia da capo».
    expect(find.byKey(const ValueKey('heretic.start')), findsNothing);

    final png = Platform.environment['HERETIC_PNG'];
    if (png != null) {
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_front.png'),
      );
    }
  });

  testWidgets('a running search: the trial, the time left, Ferma', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    final hold = Completer<void>();
    launcher.scripts.add((
      lines: [
        'Loading model Qwen/Qwen3-4B...',
        'Running trial 12 of 200...',
        'Estimated remaining time: 3h 10m',
      ],
      code: 0,
      effect: null,
      hold: hold,
    ));
    final controller = await _pump(tester, launcher);
    await _typeModel(tester, 'Qwen/Qwen3-4B');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('heretic.start')));
    await tester.tap(find.byKey(const ValueKey('heretic.start')));
    await tester.pump();
    await tester.pump();
    expect(controller.state.activity, HereticActivity.searching);
    expect(find.text('Prova 12 di 200'), findsOneWidget);
    expect(find.text('mancano 3h 10m'), findsOneWidget);
    // The track lights «Cerca»: three stages done, the search under way.
    expect(find.byKey(const ValueKey('heretic.track')), findsOneWidget);
    expect(find.text('Cerca'), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.stop')), findsOneWidget);

    final png = Platform.environment['HERETIC_PNG'];
    if (png != null) {
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_running.png'),
      );
    }
    hold.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('Come si usa and Il progetto: the guide, the facts, back', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(tester, launcher);
    expect(find.byKey(const ValueKey('heretic.guide')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('heretic.view.guide')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.guide')), findsOneWidget);
    expect(find.text('Installa, una volta sola'), findsOneWidget);
    expect(find.textContaining('~/ai/heretic/models'), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.tab.local')), findsNothing);
    final png = Platform.environment['HERETIC_PNG'];
    if (png != null) {
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_guide.png'),
      );
    }

    await tester.tap(find.byKey(const ValueKey('heretic.view.about')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.about')), findsOneWidget);
    expect(find.textContaining('Philipp Emanuel Weidmann'), findsOneWidget);
    expect(find.textContaining('AGPL-3.0'), findsWidgets);
    expect(find.byKey(const ValueKey('heretic.about.repo')), findsOneWidget);
    if (png != null) {
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_about.png'),
      );
    }

    await tester.tap(find.byKey(const ValueKey('heretic.view.work')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.tab.local')), findsOneWidget);
    // «Scopri di più» on the work view opens the project.
    await tester.tap(find.byKey(const ValueKey('heretic.learnMore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.about')), findsOneWidget);
  });

  testWidgets('a suggested model fills the Hugging Face name and its fit', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    await _pump(tester, launcher);
    // Nothing on this PC: the suggestions are right there.
    expect(find.byKey(const ValueKey('heretic.suggest')), findsOneWidget);
    final big = find.byKey(const ValueKey('heretic.suggest.Qwen/Qwen3-14B'));
    await tester.ensureVisible(big);
    await tester.tap(big);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('heretic.model')),
    );
    expect(field.controller!.text, 'Qwen/Qwen3-14B');
    // 29,6 GB in 16 bits does not fit 32 GB with its margin: 4 bits, on
    // by themselves, and the list before starting says so.
    expect(find.textContaining('Ci sta solo in 4 bit'), findsOneWidget);
    expect(find.textContaining('Acceso da solo'), findsOneWidget);
    final png = Platform.environment['HERETIC_PNG'];
    if (png != null) {
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_suggest.png'),
      );
    }

    final small = find.byKey(
      const ValueKey('heretic.suggest.Qwen/Qwen3-4B-Instruct-2507'),
    );
    await tester.ensureVisible(small);
    await tester.tap(small);
    await tester.pumpAndSettle();
    expect(find.textContaining('Ci sta nella GPU'), findsOneWidget);
    expect(find.textContaining('Acceso da solo'), findsNothing);
  });

  testWidgets('a saved model: the folder, its path to copy, what next', (
    tester,
  ) async {
    final launcher = FakeHereticLauncher();
    _installed(launcher);
    final model = HereticModelRef.parse('/tmp/tinymodel')!;
    launcher.files[_paths.journalFile(model)] = _fixture(
      'synthetic_journal.jsonl',
    );
    launcher.files['${_paths.modelDir(model)}/config.json'] = '{}';
    await _pump(tester, launcher);
    await _typeModel(tester, '/tmp/tinymodel');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('heretic.saved')), findsOneWidget);
    expect(find.byKey(const ValueKey('heretic.next')), findsOneWidget);
    expect(find.textContaining('GGUF'), findsWidgets);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final copy = find.byKey(const ValueKey('heretic.copyPath'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, _paths.modelDir(model));
    expect(find.text('Percorso copiato'), findsOneWidget);
    final png = Platform.environment['HERETIC_PNG'];
    if (png != null) {
      await expectLater(
        find.byType(HereticCard),
        matchesGoldenFile('$png/heretic_card_saved.png'),
      );
    }
  });
}
