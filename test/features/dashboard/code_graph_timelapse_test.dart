import 'dart:async';

import 'package:brainiac_plus/core/graph/graph_timeline.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_timeline_strip.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/file_births.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import 'run_overlay_fixtures.dart';

import '../../support/find_tooltip.dart';

// F4 spec §6, commit 31: the code graph's time-lapse. 🌱 «Crescita» reads
// git's births the first time it is pressed («Leggo la storia di git…»),
// then plays the map: with a history the files appear as git added them,
// keys only appearing and the folders cut as in the final view; the files
// runs wrote light up when their run ended. rete7 has no commits and
// three runs; lumenbistro a history and no runs; meteolab_app neither.

final _open = find.byKey(const ValueKey('timeline.open'));

/// 🌱 can be pressed: on a narrow bar it is a sign alone, on a wide one it
/// has its name.
bool _isOn(WidgetTester tester) => switch (tester.widget(_open)) {
  IconButton(:final onPressed) => onPressed != null,
  ButtonStyleButton(:final enabled) => enabled,
  final other => fail('$other'),
};
final _strip = find.byKey(const ValueKey('timeline.strip'));
final _reading = find.byKey(const ValueKey('codeGraph.readingGit'));
final _bar = find.byKey(const ValueKey('graph.infoBar'));

final _t0 = DateTime.utc(2026, 9, 1, 8);

const _menoRoot = '/home/u/sviluppo/lumenbistro';
const _arcoRoot = '/home/u/BrainiacPlus/agent_workspace/meteolab_app';
const _bigRoot = '/home/u/sviluppo/big';

/// lumenbistro: twelve Dart files in three folders, each importing the one
/// before; git added them one a day, in path order.
SourceGraph _meno() {
  final files = [
    for (final d in ['lib/core', 'lib/game', 'lib/ui'])
      for (var i = 0; i < 4; i++) '$d/f$i.dart',
  ];
  return SourceGraph.build(
    root: _menoRoot,
    files: files,
    packageName: 'meno',
    readDart: (f) {
      final i = files.indexOf(f);
      return i == 0
          ? ''
          : "import 'package:meno/${files[i - 1].substring(4)}';";
    },
  );
}

FileBirths _menoBirths() {
  final source = _meno();
  return FileBirths(
    headSha: 'h',
    bornAt: {
      for (var i = 0; i < source.fileCount; i++)
        source.files[i]: _t0.add(Duration(days: i)),
    },
  );
}

SourceGraph _arco() => SourceGraph.build(
  root: _arcoRoot,
  files: const ['lib/arcobaleno_animation.dart', 'lib/main.dart'],
  packageName: 'arcobaleno',
  readDart: (_) => '',
);

const _fewRoot = '/home/u/sviluppo/few';

/// Three files of code and nine tests, each added on a day of its own.
SourceGraph _few() => SourceGraph.build(
  root: _fewRoot,
  files: [
    for (var i = 0; i < 3; i++) 'lib/f$i.dart',
    for (var i = 0; i < 9; i++) 'test/f${i}_test.dart',
  ],
  packageName: 'few',
  readDart: (_) => '',
);

/// 520 files in lib/: past 500 units at the Files level.
SourceGraph _big() => SourceGraph.build(
  root: _bigRoot,
  files: [for (var i = 0; i < 520; i++) 'lib/f${'$i'.padLeft(3, '0')}.dart'],
  packageName: 'big',
  readDart: (_) => '',
);

FileBirths _bigBirths() {
  final source = _big();
  return FileBirths(
    headSha: 'h',
    bornAt: {
      for (var i = 0; i < source.fileCount; i++)
        source.files[i]: _t0.add(Duration(hours: i)),
    },
  );
}

class _Store implements GraphViewSettingsStore {
  Map<String, Object?>? saved;

  @override
  Future<Map<String, Object?>?> read() async => saved;

  @override
  Future<void> write(Map<String, Object?> json) async => saved = json;
}

class _Scanner extends FixedScanner {
  _Scanner(this.byRoot) : super(byRoot.values.first);
  final Map<String, SourceGraph> byRoot;

  @override
  DoneScan start(String projectRoot, {int maxFiles = 5000}) =>
      DoneScan(Future.value(byRoot[projectRoot] ?? graph));
}

final _now = DateTime.utc(2026, 10, 12, 20);

Widget _screen(
  String path,
  String name, {
  required FutureOr<FileBirths?> Function() births,
  FakeLayoutRunners? runners,
  bool reducedMotion = false,
}) => ProviderScope(
  overrides: [
    workspaceProjectsProvider.overrideWith(
      (ref) async => const [
        WorkspaceProject(name: 'rete7', path: rete7Root, hasLib: true),
        WorkspaceProject(name: 'lumenbistro', path: _menoRoot, hasLib: true),
      ],
    ),
    sourceGraphScannerProvider.overrideWithValue(
      _Scanner({
        rete7Root: rete7Sources(),
        _menoRoot: _meno(),
        _arcoRoot: _arco(),
        _bigRoot: _big(),
        _fewRoot: _few(),
      }),
    ),
    graphViewSettingsStoreProvider.overrideWith((ref, scope) => _Store()),
    layoutRunnerFactoryProvider.overrideWithValue(
      (runners ?? FakeLayoutRunners()).call,
    ),
    knowledgeGraphProvider.overrideWith((ref) => HeldMemory(installedMemory())),
    runClockProvider.overrideWith((ref) => Stream.value(_now)),
    fileBirthsProvider.overrideWith((ref, path) async => births()),
  ],
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
      child: child!,
    ),
    home: CodeGraphScreen(projectPath: path, projectName: name),
  ),
);

GraphViewModel _model(WidgetTester tester) =>
    tester.widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas)).model;

KeyedGraphCanvas _canvas(WidgetTester tester) =>
    tester.widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas));

GraphTimelinePlayback _playback(WidgetTester tester) =>
    tester.widget<GraphTimelineStrip>(_strip).playback;

/// «importa 1, importato da 1» in a file's spoken label.
String? _imports(String spoken) =>
    RegExp(r'importa \d+, importato da \d+').stringMatch(spoken);

Set<String> _marked(GraphViewModel model) => {
  for (var i = 0; i < model.nodeCount; i++)
    if ((model.marks?[i] ?? 0) != 0) model.keys[i],
};

void main() {
  for (final size in const [Size(800, 600), Size(1366, 768)]) {
    group('at ${size.width.toInt()}×${size.height.toInt()}', () {
      Future<FakeLayoutRunners> open(
        WidgetTester tester,
        String path,
        String name, {
        required FutureOr<FileBirths?> Function() births,
        bool reducedMotion = false,
      }) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final runners = FakeLayoutRunners();
        await tester.pumpWidget(
          _screen(
            path,
            name,
            births: births,
            runners: runners,
            reducedMotion: reducedMotion,
          ),
        );
        await tester.pump();
        await tester.pump();
        return runners;
      }

      /// 🌱, git read (a frame), the strip open (the next one).
      Future<GraphTimelinePlayback> grow(WidgetTester tester) async {
        await tester.tap(_open);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(_strip, findsOne);
        return _playback(tester);
      }

      testWidgets('rete7 (no commits, three runs that wrote): 🌱 is on, the '
          'strip says «3 esecuzioni: niente storia git», and every step '
          'lights up only what runs had written by then', (tester) async {
        final runners = await open(
          tester,
          rete7Root,
          'rete7',
          births: () => null,
        );
        expect(_isOn(tester), isTrue);
        expect(findTooltip('Riproduci la crescita'), findsOne);
        final normal = _model(tester);
        final starts = runners.last.inputs.length;

        final p = await grow(tester);
        expect(find.text('· 3 esecuzioni: niente storia git'), findsOne);
        expect(p.stepCount, 3);
        expect(tester.takeException(), isNull);

        final touches = RunTouches.of(installedMemory()).within(rete7Root);
        for (var s = 0; s < p.stepCount; s++) {
          p.seek(s);
          await tester.pump();
          final t = p.timeline.stepTimes[s];
          final expected = {
            for (final touch in touches)
              if (touch.endedAt != null &&
                  !touch.endedAt!.isAfter(t) &&
                  // I test sono nascosti dai filtri di default.
                  !touch.absolutePath!.contains('/test/'))
                'file:${touch.absolutePath!.substring(rete7Root.length + 1)}',
          };
          final model = _model(tester);
          expect(_marked(model), expected, reason: 'step $s');
          // Senza storia git i file ci sono dall'inizio: niente di nuovo da
          // disporre, solo i segni.
          expect(model.keys, normal.keys, reason: 'step $s');
        }
        expect(runners.last.inputs.length, starts);

        // The game screen: fallita per il motore al secondo passo, passata
        // al terzo.
        int tone() {
          final model = _model(tester);
          return model.marks![model.indexOf('file:lib/game/game_screen.dart')!];
        }

        p.seek(1);
        await tester.pump();
        expect(tone(), RunTone.external.index + 1);
        p.seek(2);
        await tester.pump();
        expect(tone(), RunTone.passed.index + 1);
        expect(identical(_model(tester), normal), isTrue, reason: 'the end');
      });

      testWidgets('lumenbistro (a history, no runs): «solo git»; the keys '
          'of each step are in the next one, and a carried unit starts '
          'where it was, warm', (tester) async {
        final runners = await open(
          tester,
          _menoRoot,
          'lumenbistro',
          births: _menoBirths,
        );
        final normal = _model(tester);
        final p = await grow(tester);
        expect(
          find.text('· solo git: nessuna esecuzione ha scritto qui'),
          findsOne,
        );
        expect(p.mode, GraphTimelineMode.growth);
        expect(p.stepCount, 12);
        p.pause();

        var before = <String>{};
        for (var s = 0; s < p.stepCount; s++) {
          p.seek(s);
          await tester.pump();
          final model = _model(tester);
          final keys = model.keys.toSet();
          expect(keys, hasLength(s + 1), reason: 'step $s');
          expect(keys.containsAll(before), isTrue, reason: 'step $s');
          expect(normal.keys.toSet().containsAll(keys), isTrue);
          // «importa X, importato da Y» resta quello della vista finale (il
          // nome può allungarsi: due f0.dart si distinguono per cartella).
          for (final key in keys) {
            expect(
              _imports(model.semanticLabels![model.indexOf(key)!]),
              _imports(normal.semanticLabels![normal.indexOf(key)!]),
              reason: '$key at step $s',
            );
          }
          if (s >= 2) {
            final input = runners.last.inputs.last;
            expect(input.initialAlpha, warmLayoutAlpha, reason: 'step $s');
          }
          // Il layout del passo arriva: il prossimo parte da qui.
          final placed = [
            for (var i = 0; i < model.nodeCount; i++) ...[
              100.0 * i + s,
              -7.0 * i,
            ],
          ];
          runners.last.emit(placed);
          await tester.pump();
          if (s + 1 < p.stepCount) {
            p.seek(s + 1);
            await tester.pump();
            final next = _model(tester);
            final start = runners.last.inputs.last.initialPositions!;
            for (var i = 0; i < model.nodeCount; i++) {
              final j = next.indexOf(model.keys[i])!;
              expect(
                (start[2 * j], start[2 * j + 1]),
                (placed[2 * i], placed[2 * i + 1]),
                reason: '${model.keys[i]} from step $s to ${s + 1}',
              );
            }
          }
          before = keys;
        }
        expect(identical(_model(tester), normal), isTrue, reason: 'the end');
      });

      testWidgets('at the Folders level the cut stays the final one: a '
          'folder appears with its first file and only grows', (tester) async {
        await open(tester, _menoRoot, 'lumenbistro', births: _menoBirths);
        await tester.tap(find.byKey(const ValueKey('codeGraph.level.folders')));
        await tester.pump();
        final normal = _model(tester);
        expect(normal.keys, ['dir:lib/core', 'dir:lib/game', 'dir:lib/ui']);
        final p = await grow(tester);
        p.pause();
        for (final (step, keys) in [
          (0, ['dir:lib/core']),
          (3, ['dir:lib/core']),
          (4, ['dir:lib/core', 'dir:lib/game']),
          (11, ['dir:lib/core', 'dir:lib/game', 'dir:lib/ui']),
        ]) {
          p.seek(step);
          await tester.pump();
          expect(_model(tester).keys, keys, reason: 'step $step');
        }
      });

      testWidgets('git is read at the first 🌱, with «Leggo la storia di '
          'git…» until it answers', (tester) async {
        final births = Completer<FileBirths?>();
        await open(
          tester,
          _menoRoot,
          'lumenbistro',
          births: () => births.future,
        );
        expect(_reading, findsNothing);
        await tester.tap(_open);
        await tester.pump();
        expect(_reading, findsOne);
        expect(find.text('Leggo la storia di git…'), findsOne);
        expect(_strip, findsNothing);

        births.complete(_menoBirths());
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(_reading, findsNothing);
        expect(_strip, findsOne);
      });

      testWidgets('🌱 while git is read cancels; pressed again it starts '
          'when git answers; once open, 🌱 closes it', (tester) async {
        final births = Completer<FileBirths?>();
        await open(
          tester,
          _menoRoot,
          'lumenbistro',
          births: () => births.future,
        );
        await tester.tap(_open);
        await tester.pump();
        expect(_reading, findsOne);
        await tester.tap(_open);
        await tester.pump();
        expect(_reading, findsNothing);
        await tester.tap(_open);
        await tester.pump();
        expect(_reading, findsOne);
        births.complete(_menoBirths());
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(_strip, findsOne);

        await tester.tap(_open);
        await tester.pump();
        expect(_strip, findsNothing);
        // Git è già letto: si riapre senza avviso.
        await tester.tap(_open);
        await tester.pump();
        expect(_reading, findsNothing);
        await tester.pump();
        expect(_strip, findsOne);
      });

      testWidgets('meteolab_app (no runs, a folder its repository '
          'ignores): once git answers, 🌱 is off and says why', (tester) async {
        await open(
          tester,
          _arcoRoot,
          'meteolab_app',
          births: () => const FileBirths(headSha: 'h', bornAt: {}),
        );
        await tester.tap(_open);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(_strip, findsNothing);
        expect(_isOn(tester), isFalse);
        const why =
            'Servono almeno 3 esecuzioni con una data o 10 momenti di git '
            '(qui: 0 esecuzioni, 0 momenti di git)';
        expect(findTooltip(why), findsOne);
        expect(find.text(why), findsOne, reason: 'said once, on the press');
        expect(tester.takeException(), isNull);
      });

      testWidgets('a project with 10 moments of git plays even when the '
          'map shows the files of fewer (as lumenbistro: its code came in '
          '8): one step per moment of the map', (tester) async {
        await open(
          tester,
          _fewRoot,
          'few',
          births: () => FileBirths(
            headSha: 'h',
            bornAt: {
              for (var i = 0; i < _few().fileCount; i++)
                _few().files[i]: _t0.add(Duration(days: i)),
            },
          ),
        );
        final p = await grow(tester);
        // I test, nascosti, hanno i loro 9 momenti; la mappa ne ha 3.
        expect(p.stepCount, 3);
        expect(
          find.text('· solo git: nessuna esecuzione ha scritto qui'),
          findsOne,
        );
      });

      testWidgets('over 500 units it is a reveal: the whole map, laid out '
          'once, the unborn hidden', (tester) async {
        final runners = await open(tester, _bigRoot, 'big', births: _bigBirths);
        await tester.tap(find.byKey(const ValueKey('codeGraph.level.files')));
        await tester.pump();
        final normal = _model(tester);
        expect(normal.nodeCount, 520);
        final starts = runners.last.inputs.length;
        final created = runners.created.length;

        final p = await grow(tester);
        expect(p.mode, GraphTimelineMode.reveal);
        expect(_model(tester).keys, normal.keys);
        expect(runners.created.length, created);
        expect(runners.last.inputs.length, starts, reason: 'no new layout');
        final hidden = _canvas(tester).hidden!;
        expect(hidden.where((h) => h == 0).length, lessThan(10));
        expect(hidden[normal.indexOf('file:lib/f000.dart')!], 0);
        expect(hidden[normal.indexOf('file:lib/f519.dart')!], 1);
        // No run wrote here: a step changes the hidden mask and nothing
        // else, so it shows the final model itself, never a copy rebuilt
        // and compared at every tick (F4-PERF-1).
        for (final s in [0, 1, p.lastStep ~/ 2, p.lastStep - 1]) {
          p.seek(s);
          await tester.pump();
          expect(identical(_model(tester), normal), isTrue, reason: 'step $s');
          expect(_canvas(tester).hidden, isNotNull, reason: 'step $s');
        }

        p.seek(p.lastStep);
        await tester.pump();
        expect(_canvas(tester).hidden, isNull, reason: "the map itself");
        expect(runners.last.inputs.length, starts);
      });

      testWidgets('a filter changed stops the time-lapse: the whole map '
          'again', (tester) async {
        await open(tester, _menoRoot, 'lumenbistro', births: _menoBirths);
        final p = await grow(tester);
        p.seek(2);
        await tester.pump();
        expect(_model(tester).nodeCount, 3);

        await tester.tap(findTooltip('Impostazioni del grafo'));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('graph.filter')),
          '-path:lib/ui',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.pump();
        expect(_strip, findsNothing);
        expect(_model(tester).nodeCount, 8);
        expect(tester.takeException(), isNull);
      });

      testWidgets('reduced motion opens paused on the first step, as a '
          'reveal', (tester) async {
        await open(
          tester,
          _menoRoot,
          'lumenbistro',
          births: _menoBirths,
          reducedMotion: true,
        );
        final normal = _model(tester);
        final p = await grow(tester);
        expect(
          (p.playing, p.step, p.mode),
          (false, 0, GraphTimelineMode.reveal),
        );
        expect(_model(tester).keys, normal.keys);
        expect(_canvas(tester).hidden!.where((h) => h == 0), hasLength(1));
        // Git alone, a reveal: the final model, only the mask moves.
        expect(identical(_model(tester), normal), isTrue);
        p.seek(1);
        await tester.pump();
        expect(identical(_model(tester), normal), isTrue);
      });

      testWidgets('Esc stops the time-lapse before it deselects', (
        tester,
      ) async {
        await open(tester, rete7Root, 'rete7', births: () => null);
        tester.semantics.tap(find.semantics.byLabel(RegExp('levels.dart')));
        await tester.pump();
        expect(_bar, findsOne);
        await grow(tester);
        FocusManager.instance.primaryFocus!.unfocus(
          disposition: UnfocusDisposition.previouslyFocusedChild,
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_strip, findsNothing);
        expect(_bar, findsOne, reason: 'the selection stays');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_bar, findsNothing);
      });
    });
  }

  test('the lumenbistro fixture plays from git alone', () {
    final t = codeTimeline(_meno(), _menoBirths(), const []);
    expect((t.bornMoments, t.touchMoments), (12, 0));
    expect(codePlayable(t), isTrue);
  });
}
