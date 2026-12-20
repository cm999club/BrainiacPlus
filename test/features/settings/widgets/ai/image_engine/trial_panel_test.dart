// «Prova» (spec 2026-11-23-image-engine-deck, §7.5, §14.1-14.2): the last
// trial as the big card shows it, whatever button started it, and «Prova»
// on the recipe rows. The trial controller is one that shows what the test
// says: no ComfyUI, no gate, no timer. Every door is faked (imagesFakes,
// imageFakes).
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_graphs.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_trial_controller.dart';
import 'package:brainiac_plus/features/settings/screens/pages/comfy_log_page.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/fit_pill.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/trial_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/recipe_rows.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../core/model_catalog/machine_fixtures.dart';
import '../../../images_fakes.dart';
import '../../../settings_screen_fakes.dart' show SeededSettings;

/// A trial controller that shows what the test says ([show]): «Prova» and
/// «Ferma la prova» are only counted, nothing runs.
class _ShownTrial extends ImageTrialController {
  _ShownTrial(TrialState seed)
    : super(
        comfy: () => fakeComfyClient('http://127.0.0.1:8188'),
        gate: InferenceGate(),
        facts: () async => (index: null, loaderNames: null, nodes: null),
        engineActivity: () => null,
        vramUsed: () async => null,
        processVram: () async => null,
        compilesKernels: () async => false,
        measured: (_) async => null,
        record: (_, _) {},
        outputsPath: () async => null,
        home: () => '/home/tester',
      ) {
    state = seed;
  }

  /// The recipes «Prova» asked for, in order.
  final runs = <String>[];
  var stops = 0;

  void show(TrialState next) => state = next;

  @override
  Future<void> run(ModelCatalogEntry recipe) async => runs.add(recipe.id);

  @override
  Future<void> stop() async => stops++;
}

const _comfy = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// What ComfyUI 0.46.0 says of every node the trial graphs use.
final NodeFacts _trialNodes = parseObjectInfo(
  File('test/fixtures/image_engine/object_info_trial.json').readAsStringSync(),
)!;

/// A PNG of one pixel: what `/view` gave.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB'
  '0C8AAAAASUVORK5CYII=',
);

/// Z-Image Turbo at its third step of eight.
const _running = TrialState(
  recipeId: 'z-image-turbo',
  phase: TrialPhase.running,
  step: 3,
  maxStep: 8,
);

/// Z-Image Turbo done: 1024², 8 steps in 6,2 s, 14,1 GB measured, saved in
/// ~/ai/outputs, ComfyUI's models let go.
TrialState _done({
  bool video = false,
  int? measured,
  String savedAs = '~/ai/outputs/brainiac/prova_z-image-turbo_00001_.png',
}) => TrialState(
  recipeId: video ? 'wan22-ti2v-5b' : 'z-image-turbo',
  phase: TrialPhase.done,
  freed: true,
  result: TrialResult(
    bytes: _png,
    video: video,
    width: video ? 640 : 1024,
    height: video ? 352 : 1024,
    steps: video ? 20 : 8,
    elapsed: const Duration(milliseconds: 6200),
    measuredVramBytes: measured,
    savedAs: savedAs,
  ),
);

/// 14,1 GB as [vramGb] writes it.
final _measured14 = (14.1 * gib).round();

Finder _key(String k) => find.byKey(ValueKey(k));

/// What the screen reader is told, in order (engine_deck_test's `hearing`).
List<String> _hearing(WidgetTester t) {
  final heard = <String>[];
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final Object text},
      }) {
        heard.add('$text');
      }
      return null;
    },
  );
  addTearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      null,
    ),
  );
  return heard;
}

/// A few frames: the fakes answer in microtasks. Never pumpAndSettle: a
/// trial under way has a bar that moves for as long as it runs.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 10));
  }
}

/// The overrides of every harness: ComfyUI as the image engine, the
/// machine and the image engine's doors faked, the trial [trial]'s, every
/// «Apri …» in [opened].
List<Override> _overrides(
  _ShownTrial trial, {
  List<Uri>? opened,
  Map<String, int> measures = const {},
  NodeFacts? nodes,
}) => [
  extendedSettingsProvider.overrideWith((ref) => SeededSettings(_comfy)),
  ...imagesFakes(
    comfyStats: comfyOnThisMachine,
    comfyLoaders: loadersOnThisMachine,
  ),
  ...imageFakes(
    opened: opened,
    docker: FakeComfyContainerControl(lookup: ourComfyContainer()),
    recipeVram: measures,
    deck: ImageDeckReads(nodes: nodes ?? _trialNodes),
  ),
  imageTrialProvider.overrideWith((ref) => trial),
  imageModelsFolderProvider.overrideWithValue((
    path: '/home/tester/ai/models/comfyui',
    home: '/home/tester',
  )),
];

/// [child] alone on a page of the settings' dark theme.
Widget _page(Widget child) => MaterialApp(
  theme: AppTheme.lightTheme,
  darkTheme: AppTheme.darkTheme,
  themeMode: ThemeMode.dark,
  home: Scaffold(
    body: SingleChildScrollView(
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  ),
);

/// The panel with the trial as [seed] says.
Future<_ShownTrial> _pumpPanel(
  WidgetTester t,
  TrialState seed, {
  List<Uri>? opened,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(900, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final trial = _ShownTrial(seed);
  await t.pumpWidget(
    ProviderScope(
      overrides: _overrides(trial, opened: opened),
      child: _page(const TrialPanel()),
    ),
  );
  await _settle(t);
  return trial;
}

/// The app's recipes as the page «Funzioni» lists them, on this machine
/// with ComfyUI on: the trial is [seed], the recipes measured [measures],
/// ComfyUI's nodes are [nodes] (every one a trial uses, by default).
Future<_ShownTrial> _pumpRows(
  WidgetTester t, {
  TrialState seed = const TrialState(),
  Map<String, int> measures = const {},
  NodeFacts? nodes,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(1280, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final trial = _ShownTrial(seed);
  await t.pumpWidget(
    ProviderScope(
      overrides: _overrides(trial, measures: measures, nodes: nodes),
      child: _page(const RecipeRows()),
    ),
  );
  await _settle(t);
  return trial;
}

/// The row of recipe [id].
Finder _row(String id) => find.byKey(ValueKey('image.recipe.row.$id'));

/// [text] inside the row of recipe [id].
Finder _rowText(String id, String text) =>
    find.descendant(of: _row(id), matching: find.text(text));

/// The trial's button on the row of recipe [id].
SettingsAction _trialButton(WidgetTester t, String id) =>
    t.widget<SettingsAction>(_key('image.recipe.$id.trial'));

void main() {
  group('the words', () {
    test('the result line: size, steps, time and the VRAM measured', () {
      final done = _done(measured: _measured14).result!;
      expect(
        trialResultLine(done),
        '1024×1024 · 8 passi · 6,2 s · VRAM misurata 14,1 GB',
      );
      // Without a measure, no VRAM at all: never the estimate (ruling R44).
      expect(trialResultLine(_done().result!), '1024×1024 · 8 passi · 6,2 s');
    });

    test('a time under a minute in seconds, then in minutes', () {
      expect(trialDuration(const Duration(milliseconds: 6200)), '6,2 s');
      expect(trialDuration(const Duration(milliseconds: 400)), '0,4 s');
      expect(trialDuration(const Duration(seconds: 125)), '2 min 5 s');
      expect(trialDuration(const Duration(minutes: 3)), '3 min');
      // 59,96 s is a minute, not «60,0 s».
      expect(trialDuration(const Duration(milliseconds: 59960)), '1 min');
    });

    test('the folder of a saved trial on this machine; none for a file '
        'inside ComfyUI\'s own folder', () {
      expect(
        trialFolderOf(
          '~/ai/outputs/brainiac/prova_sd15_00001_.png',
          home: '/home/tester',
        ),
        '/home/tester/ai/outputs/brainiac',
      );
      expect(
        trialFolderOf(
          '/srv/comfy/out/brainiac/prova_sd15_00001_.png',
          home: '/home/tester',
        ),
        '/srv/comfy/out/brainiac',
      );
      expect(
        trialFolderOf(
          'output/brainiac/prova_sd15_00001_.png',
          home: '/home/tester',
        ),
        isNull,
      );
      expect(
        trialFolderOf('~/ai/outputs/brainiac/prova_sd15_00001_.png', home: ''),
        isNull,
      );
    });

    test('Orca hears the start and the end, each once', () {
      const waiting = TrialState(
        recipeId: 'sd15',
        phase: TrialPhase.waitingChat,
      );
      expect(
        trialAnnouncement(const TrialState(), waiting),
        'Prova avviata: SD 1.5',
      );
      expect(trialAnnouncement(waiting, _running), isNull);
      expect(trialAnnouncement(_running, _done()), kTrialImageReady);
      expect(trialAnnouncement(_running, _done(video: true)), kTrialVideoReady);
      const failed = TrialState(
        recipeId: 'sd15',
        phase: TrialPhase.failed,
        error: 'KSampler: HIP out of memory',
      );
      expect(
        trialAnnouncement(_running, failed),
        'KSampler: HIP out of memory',
      );
      // Refused before it started (ComfyUI busy with a start): the end only.
      expect(trialAnnouncement(_done(), failed), 'KSampler: HIP out of memory');
      const stopped = TrialState(recipeId: 'sd15', phase: TrialPhase.stopped);
      expect(trialAnnouncement(_running, stopped), kTrialStopped);
      expect(trialAnnouncement(null, const TrialState()), isNull);
    });

    test('why «Prova» waits: the pill first, then the plan', () {
      final sd15 = catalogEntryById('sd15')!;
      final ready = trialPlanOf(
        sd15,
        index: thisMachineIndex,
        loaderNames: loadersOnThisMachine.names,
        nodes: _trialNodes,
      );
      FitVerdict fit(Fit f, String label, {GpuHolder? holder}) => FitVerdict(
        fit: f,
        label: label,
        reason: f == Fit.tooBig ? label : null,
        holder: holder,
        needBytes: sd15.peakVramBytes,
      );

      expect(
        trialCheckOf(
          fit: fit(Fit.fitsNow, 'Ci sta adesso'),
          plan: ready,
        ).canRun,
        isTrue,
      );
      final big = trialCheckOf(
        fit: fit(Fit.tooBig, 'Troppo grande'),
        plan: ready,
      );
      expect((big.canRun, big.why, big.block), (false, 'Troppo grande', null));
      final atRest = trialCheckOf(
        fit: fit(
          Fit.fitsWhenStopped,
          'Ci sta a motore fermo',
          holder: nowDs4At29.holder,
        ),
        plan: ready,
      );
      expect(atRest.canRun, isFalse);
      expect(atRest.why, isNull);
      expect(atRest.block?.actionLabel, 'Ferma DS4');
      // A program the app does not run holds the GPU: nothing to free, the
      // pill's words.
      final held = trialCheckOf(
        fit: fit(
          Fit.fitsWhenStopped,
          'Ci sta a motore fermo',
          holder: const GpuHolder(
            kind: HolderKind.other,
            label: 'blender',
            bytes: 30 * gib,
          ),
        ),
        plan: ready,
      );
      expect((held.why, held.block), ('Ci sta a motore fermo', null));
      final refused = trialCheckOf(
        fit: fit(Fit.fitsNow, 'Ci sta adesso'),
        plan: trialPlanOf(
          sd15,
          index: thisMachineIndex,
          loaderNames: loadersOnThisMachine.names,
          nodes: null,
        ),
      );
      expect(refused.why, 'ComfyUI non risponde: la prova non parte.');
      // ComfyUI's nodes still being read: it waits, with nothing to say.
      final unknown = trialCheckOf(
        fit: fit(Fit.fitsNow, 'Ci sta adesso'),
        plan: null,
      );
      expect((unknown.canRun, unknown.why, unknown.block), (false, null, null));
    });
  });

  group('during a run', () {
    testWidgets('«Passo 3 di 8» with its bar, and «Ferma la prova»', (t) async {
      final trial = await _pumpPanel(t, _running);
      expect(
        t.widget<Text>(_key('image.engine.trial.title')).data,
        'Prova di Z-Image Turbo',
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Passo 3 di 8',
      );
      expect(
        t
            .widget<LinearProgressIndicator>(
              _key('image.engine.trial.progress'),
            )
            .value,
        closeTo(3 / 8, 1e-9),
      );
      expect(find.text('Ferma la prova'), findsOneWidget);
      await t.tap(_key('image.engine.trial.stop'));
      await t.pump();
      expect(trial.stops, 1);
    });

    testWidgets('the wait for the chat', (t) async {
      await _pumpPanel(
        t,
        const TrialState(recipeId: 'sd15', phase: TrialPhase.waitingChat),
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'La chat sta usando il modello: la prova parte quando ha finito',
      );
      // No step yet: the bar has no length to show.
      expect(
        t
            .widget<LinearProgressIndicator>(
              _key('image.engine.trial.progress'),
            )
            .value,
        isNull,
      );
      expect(find.text('Ferma la prova'), findsOneWidget);
    });

    testWidgets('one job of the browser ahead of it in ComfyUI', (t) async {
      await _pumpPanel(
        t,
        const TrialState(recipeId: 'sd15', phase: TrialPhase.queued, ahead: 1),
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'ComfyUI ha 1 lavoro prima di questo',
      );
    });

    testWidgets('the chat beside it, and a first time on ROCm', (t) async {
      await _pumpPanel(
        t,
        const TrialState(
          recipeId: 'z-image-turbo',
          phase: TrialPhase.running,
          step: 3,
          maxStep: 8,
          chatBusy: true,
          firstTime: true,
        ),
      );
      expect(
        find.text(
          'La chat usa la GPU insieme alla prova: tutte e due vanno più '
          'piano.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'La prima volta ComfyUI compila i kernel: può metterci di più',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a second «Prova» refused while it runs is said', (t) async {
      await _pumpPanel(
        t,
        const TrialState(
          recipeId: 'sd15',
          phase: TrialPhase.running,
          step: 2,
          maxStep: 20,
          error: kTrialAlreadyRunning,
        ),
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.note')).data,
        'C\'è già una prova in corso.',
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Passo 2 di 20',
      );
    });

    testWidgets('nothing before the first trial', (t) async {
      await _pumpPanel(t, const TrialState());
      expect(_key('image.engine.trial.panel'), findsNothing);
    });
  });

  group('after a run', () {
    testWidgets('the image at most 240 px, full size in a dialog on a tap', (
      t,
    ) async {
      await _pumpPanel(t, _done(measured: _measured14));
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Prova finita: immagine pronta',
      );
      final image = _key('image.engine.trial.image');
      expect(t.getSize(image), const Size(240, 240));
      expect(
        find.descendant(of: image, matching: find.byType(Image)),
        findsOneWidget,
      );
      await t.tap(image);
      await _settle(t);
      final full = _key('image.engine.trial.full');
      expect(full, findsOneWidget);
      expect(
        find.descendant(of: full, matching: find.byType(Image)),
        findsOneWidget,
      );
      await t.tap(find.descendant(of: full, matching: find.text('Chiudi')));
      // Nothing moves for ever once a trial is done: the dialog's way out
      // ends.
      await t.pumpAndSettle();
      expect(full, findsNothing);
    });

    testWidgets('the line of what it took, where it is saved, «Apri la '
        'cartella», «VRAM liberata»', (t) async {
      final opened = <Uri>[];
      await _pumpPanel(t, _done(measured: _measured14), opened: opened);
      expect(
        t.widget<Text>(_key('image.engine.trial.result')).data,
        '1024×1024 · 8 passi · 6,2 s · VRAM misurata 14,1 GB',
      );
      expect(
        t.widget<SelectableText>(_key('image.engine.trial.saved')).data,
        '~/ai/outputs/brainiac/prova_z-image-turbo_00001_.png',
      );
      expect(find.text('VRAM liberata'), findsOneWidget);
      await t.tap(_key('image.engine.trial.open'));
      await t.pump();
      expect(opened, [Uri.file('/home/tester/ai/outputs/brainiac')]);
    });

    testWidgets('no measure: no VRAM in the line; a file inside ComfyUI\'s '
        'own folder: no «Apri la cartella»', (t) async {
      await _pumpPanel(
        t,
        _done(savedAs: 'output/brainiac/prova_z-image-turbo_00001_.png'),
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.result')).data,
        '1024×1024 · 8 passi · 6,2 s',
      );
      expect(
        t.widget<SelectableText>(_key('image.engine.trial.saved')).data,
        'output/brainiac/prova_z-image-turbo_00001_.png',
      );
      expect(_key('image.engine.trial.open'), findsNothing);
    });

    testWidgets('a video: «video pronto», in the same image, at most 240 px '
        'wide', (t) async {
      await _pumpPanel(t, _done(video: true));
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Prova finita: video pronto',
      );
      expect(t.getSize(_key('image.engine.trial.image')), const Size(240, 132));
      expect(
        find.descendant(
          of: _key('image.engine.trial.image'),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an error of ComfyUI: the node and the first line, and «Apri '
        'il log»', (t) async {
      await _pumpPanel(
        t,
        TrialState(
          recipeId: 'sd15',
          phase: TrialPhase.failed,
          freed: true,
          error: trialFailureLine(
            'KSampler',
            'HIP out of memory. Tried to allocate 2.00 GiB\nTraceback',
          ),
        ),
      );
      expect(
        t.widget<SelectableText>(_key('image.engine.trial.line')).data,
        'KSampler: HIP out of memory. Tried to allocate 2.00 GiB',
      );
      // Its prompt ran, and /free answered.
      expect(
        t.widget<Text>(_key('image.engine.trial.freed')).data,
        kTrialFreed,
      );
      await t.tap(_key('image.engine.trial.log'));
      await _settle(t);
      expect(find.byType(ComfyLogPage), findsOneWidget);
    });

    testWidgets('stopped with «Ferma la prova»', (t) async {
      await _pumpPanel(
        t,
        const TrialState(recipeId: 'sd15', phase: TrialPhase.stopped),
      );
      expect(
        t.widget<Text>(_key('image.engine.trial.line')).data,
        'Prova fermata.',
      );
      expect(_key('image.engine.trial.log'), findsNothing);
      // Stopped in the queue, it never ran: no /free, so no «VRAM
      // liberata» (review api-5).
      expect(_key('image.engine.trial.freed'), findsNothing);
    });

    testWidgets('Orca hears «Prova avviata» once, then «Prova finita: '
        'immagine pronta»', (t) async {
      final heard = _hearing(t);
      final trial = await _pumpPanel(t, const TrialState());
      trial.show(
        const TrialState(recipeId: 'z-image-turbo', phase: TrialPhase.queued),
      );
      await _settle(t);
      trial.show(_running);
      await _settle(t);
      trial.show(
        const TrialState(
          recipeId: 'z-image-turbo',
          phase: TrialPhase.running,
          step: 4,
          maxStep: 8,
        ),
      );
      await _settle(t);
      trial.show(_done(measured: _measured14));
      await _settle(t);
      expect(heard, [
        'Prova avviata: Z-Image Turbo',
        'Prova finita: immagine pronta',
      ]);
    });
  });

  group('the recipe rows', () {
    testWidgets('«Prova» on a ready row runs that recipe', (t) async {
      final trial = await _pumpRows(t);
      expect(_trialButton(t, 'sdxl-base-1.0').label, 'Prova');
      expect(_trialButton(t, 'sdxl-base-1.0').onPressed, isNotNull);
      await t.tap(_key('image.recipe.sdxl-base-1.0.trial'));
      await t.pump();
      expect(trial.runs, ['sdxl-base-1.0']);
    });

    testWidgets('a video recipe keeps «Prova» and is never «Usa» (ruling '
        'R41)', (t) async {
      await _pumpRows(t);
      expect(_rowText('wan22-ti2v-5b', 'Usa'), findsNothing);
      expect(_trialButton(t, 'wan22-ti2v-5b').onPressed, isNotNull);
      expect(_rowText('sdxl-base-1.0', 'Usa'), findsOneWidget);
    });

    testWidgets('while its trial runs: how it goes, and «Ferma la prova»; '
        'the other rows wait', (t) async {
      final trial = await _pumpRows(
        t,
        seed: const TrialState(
          recipeId: 'sd15',
          phase: TrialPhase.running,
          step: 3,
          maxStep: 20,
        ),
      );
      expect(_trialButton(t, 'sd15').label, 'Ferma la prova');
      expect(
        t.widget<Text>(_key('image.recipe.sd15.trial.line')).data,
        'Passo 3 di 20',
      );
      expect(_trialButton(t, 'sdxl-base-1.0').label, 'Prova');
      expect(_trialButton(t, 'sdxl-base-1.0').onPressed, isNull);
      await t.tap(_key('image.recipe.sd15.trial'));
      await t.pump();
      expect(trial.stops, 1);
    });

    testWidgets('after its trial, the row says how it ended', (t) async {
      await _pumpRows(
        t,
        seed: const TrialState(recipeId: 'sd15', phase: TrialPhase.stopped),
      );
      expect(_trialButton(t, 'sd15').label, 'Prova');
      expect(
        t.widget<Text>(_key('image.recipe.sd15.trial.line')).data,
        'Prova fermata.',
      );
      expect(_key('image.recipe.sdxl-base-1.0.trial.line'), findsNothing);
    });

    testWidgets('a failed trial says why under its row, and «Prova» can try '
        'again', (t) async {
      await _pumpRows(
        t,
        seed: const TrialState(
          recipeId: 'sdxl-base-1.0',
          phase: TrialPhase.failed,
          error: 'KSampler: HIP out of memory',
        ),
      );
      expect(
        t.widget<Text>(_key('image.recipe.sdxl-base-1.0.trial.line')).data,
        'KSampler: HIP out of memory',
      );
      expect(_trialButton(t, 'sdxl-base-1.0').onPressed, isNotNull);
    });

    testWidgets('a node this ComfyUI lacks: «Prova» waits and says why, '
        '«Usa» does not', (t) async {
      await _pumpRows(
        t,
        nodes: NodeFacts(
          nodes: {..._trialNodes.nodes}..remove('CLIPTextEncode'),
          apiNodes: const {},
          customPacks: _trialNodes.customPacks,
        ),
      );
      expect(_trialButton(t, 'sdxl-base-1.0').onPressed, isNull);
      expect(
        t.widget<Text>(_key('image.recipe.sdxl-base-1.0.trial.why')).data,
        'Questo ComfyUI non ha il nodo CLIPTextEncode',
      );
      expect(_rowText('sdxl-base-1.0', 'Usa'), findsOneWidget);
      final usa = t.widget<SettingsAction>(
        find.descendant(
          of: _row('sdxl-base-1.0'),
          matching: find.widgetWithText(SettingsAction, 'Usa'),
        ),
      );
      expect(usa.onPressed, isNotNull);
    });

    testWidgets('a trial\'s measure takes the place of the estimate', (
      t,
    ) async {
      await _pumpRows(t, measures: {'sd15': 5 * gib});
      final pill = t.widget<FitPill>(
        find.descendant(of: _row('sd15'), matching: find.byType(FitPill)),
      );
      expect(pill.verdict.measured, isTrue);
      expect(pill.verdict.needBytes, 5 * gib);
      expect(pill.tooltip, 'Nella GPU 5,0 GB (misurato su questa R9700)');
      final other = t.widget<FitPill>(
        find.descendant(
          of: _row('sdxl-base-1.0'),
          matching: find.byType(FitPill),
        ),
      );
      expect(other.tooltip, endsWith('(stima)'));
    });
  });

  test('the prompt under «Prova» is the trial\'s', () {
    expect(kTrialPromptLine, contains(kTrialPrompt));
  });
}
