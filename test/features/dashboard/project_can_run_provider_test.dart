import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/projects_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart';

import '../../support/find_tooltip.dart';

/// A check that counts how often it runs, with the path of each call, and says
/// yes.
class _CountingCheck {
  final List<String> paths = [];

  int get calls => paths.length;

  bool call(String path) {
    paths.add(path);
    return true;
  }
}

ProviderContainer _containerWith(_CountingCheck check) {
  final container = ProviderContainer(
    overrides: [projectCanRunCheckProvider.overrideWithValue(check.call)],
  );
  addTearDown(container.dispose);
  return container;
}

/// How many times the project list was read.
class _Scans {
  int count = 0;
}

/// The panel over [projects], with a check that says yes only for the paths in
/// [runnable] (every path when null). The checks it makes land in [check], the
/// reads of the project list in [scans].
Future<void> _pumpPanel(
  WidgetTester tester, {
  required List<WorkspaceProject> projects,
  required _CountingCheck check,
  Set<String>? runnable,
  _Scans? scans,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...boardOverrides(projects: projects),
        if (scans != null)
          workspaceProjectsProvider.overrideWith((ref) async {
            scans.count++;
            return projects;
          }),
        projectCanRunCheckProvider.overrideWithValue((path) {
          check.call(path);
          return runnable == null || runnable.contains(path);
        }),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: ProjectsPanel())),
      ),
    ),
  );
  await tester.pump();
  // The panel starts closed with no active project: open it, then give the
  // project list and the checks (one Timer event each) a chance to land.
  await tester.tap(find.text('Progetti'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  group('projectCanRunProvider', () {
    test('the check never runs inside the read', () async {
      final check = _CountingCheck();
      final container = _containerWith(check);

      // A read, as a build does it: the answer is not there yet, and the
      // disk was not touched.
      final first = container.read(projectCanRunProvider('/p'));
      expect(first.isLoading, isTrue);
      expect(first.valueOrNull, isNull);
      expect(check.calls, 0);

      // The check runs in a Timer event, not in the read.
      expect(await container.read(projectCanRunProvider('/p').future), isTrue);
      expect(check.calls, 1);
      expect(check.paths, ['/p']);
    });

    test('the answer is whatever the check says, per path', () async {
      final container = ProviderContainer(
        overrides: [
          projectCanRunCheckProvider.overrideWithValue((p) => p == '/yes'),
        ],
      );
      addTearDown(container.dispose);

      expect(await container.read(projectCanRunProvider('/yes').future), true);
      expect(await container.read(projectCanRunProvider('/no').future), false);
    });

    test('cached: two reads, one check', () async {
      final check = _CountingCheck();
      final container = _containerWith(check);

      await container.read(projectCanRunProvider('/p').future);
      await container.read(projectCanRunProvider('/p').future);
      expect(check.calls, 1);

      // Another path is another answer.
      await container.read(projectCanRunProvider('/q').future);
      expect(check.calls, 2);
    });

    test('stays cached with no listener: it does not autoDispose', () async {
      final check = _CountingCheck();
      final container = _containerWith(check);

      final sub = container.listen(projectCanRunProvider('/p'), (_, _) {});
      await container.read(projectCanRunProvider('/p').future);
      sub.close();
      await Future<void>.delayed(Duration.zero);

      await container.read(projectCanRunProvider('/p').future);
      expect(check.calls, 1);
    });

    test('Rileggi clears it', () async {
      final check = _CountingCheck();
      final container = _containerWith(check);

      await container.read(projectCanRunProvider('/p').future);
      await container.read(projectCanRunProvider('/q').future);
      expect(check.calls, 2);

      // What refreshProjects does: every path at once.
      container.invalidate(projectCanRunProvider);
      await container.read(projectCanRunProvider('/p').future);
      expect(check.calls, 3);
      await container.read(projectCanRunProvider('/q').future);
      expect(check.calls, 4);
    });

    test('the real check is ProjectRunner.canRun', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Not called: only its identity is pinned, so this test reads no disk.
      expect(
        container.read(projectCanRunCheckProvider),
        same(ProjectRunner.canRun),
      );
    });
  });

  group('a project card', () {
    testWidgets('offers Avvia only when the project can run', (tester) async {
      final check = _CountingCheck();
      await _pumpPanel(
        tester,
        projects: const [
          WorkspaceProject(
            name: 'runs',
            path: '/ws/runs',
            hasLib: true,
            kind: ProjectKind.flutter,
          ),
          WorkspaceProject(
            name: 'static',
            path: '/ws/static',
            hasLib: false,
            kind: ProjectKind.unknown,
          ),
        ],
        check: check,
        runnable: {'/ws/runs'},
      );

      expect(find.text('runs'), findsOneWidget);
      expect(find.text('static'), findsOneWidget);
      expect(findTooltip('Avvia'), findsOneWidget);

      // The one «Avvia» belongs to the card of «runs».
      final card = find.ancestor(
        of: find.text('runs'),
        matching: find.byType(InkWell),
      );
      expect(
        find.descendant(of: card, matching: findTooltip('Avvia')),
        findsOneWidget,
      );
      final other = find.ancestor(
        of: find.text('static'),
        matching: find.byType(InkWell),
      );
      expect(
        find.descendant(of: other, matching: findTooltip('Avvia')),
        findsNothing,
      );
    });

    testWidgets('has no Avvia while the answer is still on its way', (
      tester,
    ) async {
      final check = _CountingCheck();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...boardOverrides(),
            projectCanRunCheckProvider.overrideWithValue(check.call),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: ProjectsPanel())),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Progetti'));
      // The list landed (one pump); the checks have not run yet.
      await tester.pump();
      expect(find.text('rete7'), findsOneWidget);
      expect(findTooltip('Avvia'), findsNothing);
      expect(check.calls, 0);

      await tester.pump(const Duration(milliseconds: 50));
      expect(findTooltip('Avvia'), findsNWidgets(2));
      expect(check.calls, 2);
    });

    testWidgets('«Rileggi» asks again; returning to the window does not', (
      tester,
    ) async {
      final check = _CountingCheck();
      final scans = _Scans();
      await _pumpPanel(
        tester,
        projects: const [
          WorkspaceProject(name: 'runs', path: '/ws/runs', hasLib: true),
        ],
        check: check,
        scans: scans,
      );
      expect(findTooltip('Avvia'), findsOneWidget);
      expect(check.calls, 1);
      expect(scans.count, 1);

      // Back to the window: the list is read again (rescanProjects), the
      // answers are not: no disk read on every focus.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(scans.count, 2, reason: 'the list was read again');
      expect(findTooltip('Avvia'), findsOneWidget);
      expect(check.calls, 1, reason: 'the answers were not');

      // «Rileggi le cartelle dei progetti» (refreshProjects) does both.
      await tester.tap(findTooltip('Rileggi le cartelle dei progetti'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(scans.count, 3);
      expect(findTooltip('Avvia'), findsOneWidget);
      expect(check.calls, 2);
    });
  });
}
