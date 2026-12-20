import 'dart:async';

import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view_config.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_size_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart';

import '../../support/find_tooltip.dart';

/// A runner that spawns nothing: it records each command and answers with
/// [output], or with a [Completer] the test completes by hand when [hold].
class _Runner {
  _Runner({this.output = '', this.hold = false});

  final String output;
  final bool hold;
  final List<String> calls = [];
  final List<Completer<String>> held = [];

  Future<String> call(String command) {
    calls.add(command);
    if (!hold) return Future.value(output);
    final completer = Completer<String>();
    held.add(completer);
    return completer.future;
  }
}

ProviderContainer _containerWith(_Runner runner) {
  final container = ProviderContainer(
    overrides: [projectCommandRunnerProvider.overrideWithValue(runner.call)],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _pumpSize(WidgetTester tester, _Runner runner) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...projectOverrides(),
        projectCommandRunnerProvider.overrideWithValue(runner.call),
      ],
      child: const MaterialApp(
        home: Scaffold(body: ProjectSizeText(path: '/x')),
      ),
    ),
  );
}

void main() {
  group('projectSizeCommand', () {
    test(
      'the command is niced, ioniced, time-limited, and quotes the path',
      () {
        expect(
          projectSizeCommand("/ws/a'b \$(x)"),
          "timeout -k 2 20 nice -n 19 ionice -c3 du -sb -- '/ws/a'\\''b \$(x)'",
        );
      },
    );
  });

  group('parseDuBytes', () {
    test('parses the byte count', () {
      expect(parseDuBytes('123456\t/ws/a\n'), 123456);
      expect(
        parseDuBytes(
          'du: cannot read directory /ws/a/x: Permission denied\n98765\t/ws/a',
        ),
        98765,
      );
      expect(parseDuBytes(''), isNull);
      expect(parseDuBytes('timeout: sending signal TERM'), isNull);
    });

    test('takes the first line that is a size, not a digit-led message', () {
      expect(parseDuBytes('12 files skipped\n4096\t/ws/a\n'), 4096);
    });
  });

  group('projectSizeProvider', () {
    test('asks du for the path it was given', () async {
      final runner = _Runner(output: '2048\t/ws/a');
      final container = _containerWith(runner);

      expect(await container.read(projectSizeProvider('/ws/a').future), 2048);
      expect(runner.calls, [projectSizeCommand('/ws/a')]);
    });

    test('cached until Rileggi', () async {
      final runner = _Runner(output: '10\t/x');
      final container = _containerWith(runner);

      await container.read(projectSizeProvider('/x').future);
      await container.read(projectSizeProvider('/x').future);
      expect(runner.calls, hasLength(1));

      // What refreshProjects does: every path at once.
      container.invalidate(projectSizeProvider);
      await container.read(projectSizeProvider('/x').future);
      expect(runner.calls, hasLength(2));
    });

    test('repeated «Rileggi» while du runs starts no second du', () async {
      final runner = _Runner(hold: true);
      final container = _containerWith(runner);

      container.read(projectSizeProvider('/x'));
      await pumpEventQueue();
      expect(runner.calls, hasLength(1), reason: 'du is running');

      for (var i = 0; i < 2; i++) {
        container.invalidate(projectSizeProvider);
        container.read(projectSizeProvider('/x'));
        await pumpEventQueue();
      }
      expect(runner.calls, hasLength(1), reason: 'no second du');

      runner.held.single.complete('4096\t/x');
      expect(await container.read(projectSizeProvider('/x').future), 4096);
      expect(runner.calls, hasLength(1));
    });

    test('no probe starts inside a read', () async {
      final runner = _Runner(output: '10\t/x');
      final container = _containerWith(runner);

      final first = container.read(projectSizeProvider('/x'));
      expect(first.isLoading, isTrue);
      expect(runner.calls, isEmpty);

      await pumpEventQueue();
      expect(runner.calls, hasLength(1));
    });

    test('two paths are measured one after the other', () async {
      final runner = _Runner(hold: true);
      final container = _containerWith(runner);

      container.read(projectSizeProvider('/x'));
      container.read(projectSizeProvider('/y'));
      await pumpEventQueue();
      expect(runner.calls, [projectSizeCommand('/x')]);

      runner.held.first.complete('1\t/x');
      await pumpEventQueue();
      expect(runner.calls, [
        projectSizeCommand('/x'),
        projectSizeCommand('/y'),
      ]);
      runner.held.last.complete('2\t/y');
      expect(await container.read(projectSizeProvider('/y').future), 2);
    });

    test('a runner that fails reads as null, and raises nothing', () async {
      final container = ProviderContainer(
        overrides: [
          projectCommandRunnerProvider.overrideWithValue(
            (_) async => throw StateError('no shell'),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(await container.read(projectSizeProvider('/x').future), isNull);
    });

    test('output only on stderr, or a timeout, reads as null', () async {
      final noPermission = _containerWith(
        _Runner(output: 'du: cannot read directory /x: Permission denied\n'),
      );
      expect(await noPermission.read(projectSizeProvider('/x').future), isNull);

      final timedOut = _containerWith(_Runner(output: ''));
      expect(await timedOut.read(projectSizeProvider('/x').future), isNull);
    });
  });

  group('ProjectSizeText', () {
    testWidgets('the text says «…», then the size', (tester) async {
      await _pumpSize(tester, _Runner(output: '1048576\t/x'));
      expect(find.text('…'), findsOneWidget);

      await tester.pump();
      await tester.pump();
      expect(find.text('1.0 MB'), findsOneWidget);
      expect(find.text('…'), findsNothing);
    });

    testWidgets('the text says «—» when there is no size', (tester) async {
      await _pumpSize(tester, _Runner(output: ''));
      expect(find.text('…'), findsOneWidget);

      await tester.pump();
      await tester.pump();
      expect(find.text('—'), findsOneWidget);
    });

    testWidgets('numbers are monospace, tabular, 12 and readable', (
      tester,
    ) async {
      await _pumpSize(tester, _Runner(output: '1024\t/x'));
      await tester.pump();
      await tester.pump();

      final style = tester.widget<Text>(find.text('1.0 KB')).style!;
      expect(style.fontFamily, 'monospace');
      expect(style.fontSize, 12);
      expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(style.color!.a, 0.75);
    });
  });

  group('on the dashboard', () {
    testWidgets('«Rileggi» measures again; returning to the window does not', (
      tester,
    ) async {
      final runner = _Runner(output: '1048576\t/x');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            // No project, so no card measures anything: the one du is '/x'.
            ...projectOverrides(projects: const []),
            projectCommandRunnerProvider.overrideWithValue(runner.call),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 800,
                    height: 200,
                    child: ProjectsView(
                      config: ProjectsViewConfig.defaults,
                      onConfig: (_) {},
                      detachable: false,
                    ),
                  ),
                  const ProjectSizeText(path: '/x'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('1.0 MB'), findsOneWidget);
      expect(runner.calls, hasLength(1));

      // Back to the window: the project list is read again, du is not.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(runner.calls, hasLength(1));

      // «Rileggi» is the one that measures again.
      await tester.tap(findTooltip('Rileggi le cartelle dei progetti'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(runner.calls, hasLength(2));
      expect(find.text('1.0 MB'), findsOneWidget);
    });
  });
}
