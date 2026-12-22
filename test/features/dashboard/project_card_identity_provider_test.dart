import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/project_actions.dart'
    show projectPageOpenerProvider;
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart'
    show
        projectCommandRunnerProvider,
        projectGitRunnerProvider,
        sourceGraphScannerProvider;
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_card_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/projects_panel.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart';

import '../../support/find_tooltip.dart';
import '../../support/git_runner_fakes.dart';

/// An identity service that counts the reads, with the path of each, and
/// answers from [identities] (no identity for any other path): nothing is
/// read from a real project folder.
class _CountingIdentity extends ProjectIdentityService {
  _CountingIdentity([this.identities = const {}]);

  final Map<String, ProjectIdentity> identities;
  final List<String> paths = [];

  int get loads => paths.length;

  @override
  ProjectIdentity? load(String projectPath) {
    paths.add(projectPath);
    return identities[projectPath];
  }
}

/// A probe that finds nothing and looks at nothing: the project page asks it
/// for the tools a project needs.
class _NoTools extends ToolchainProbe {
  _NoTools() : super(env: const {}, jdkCandidates: const <String>[]);

  @override
  Future<ToolCheck> check(String id, {String? min}) async =>
      ToolCheck(id, ToolState.missing, need: min);
}

ProviderContainer _containerWith(_CountingIdentity identity) {
  final container = ProviderContainer(
    overrides: [projectIdentityServiceProvider.overrideWithValue(identity)],
  );
  addTearDown(container.dispose);
  return container;
}

/// The projects panel over [projects] (the two fake ones by default), with
/// [identity] behind its cards and [more] overrides after, opened, and the
/// reads the cards start (one Timer event each) landed.
Future<void> _pumpPanel(
  WidgetTester tester,
  _CountingIdentity identity, {
  List<WorkspaceProject> projects = kFakeProjects,
  List<Override> more = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...boardOverrides(projects: projects),
        projectIdentityServiceProvider.overrideWithValue(identity),
        ...more,
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: ProjectsPanel())),
      ),
    ),
  );
  await tester.pump();
  // The panel starts closed with no active project: open it, then give the
  // project list and the cards' reads a chance to land.
  await tester.tap(find.text('Progetti'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// The logo on the card of the project at [path]: the panel's own, also while
/// a project page covers it (that page shows a logo of its own).
ProjectLogo _logoOf(WidgetTester tester, String path) => tester
    .widgetList<ProjectLogo>(
      find.descendant(
        of: find.byType(ProjectsPanel, skipOffstage: false),
        matching: find.byType(ProjectLogo, skipOffstage: false),
      ),
    )
    .singleWhere((l) => l.projectPath == path);

void main() {
  group('projectCardIdentityProvider', () {
    test('reads off the build: no load during the read, one after', () async {
      final identity = _CountingIdentity();
      final container = _containerWith(identity);

      // A read, as a build does it: the identity is not there yet, and the
      // disk was not touched.
      final first = container.read(projectCardIdentityProvider('/a'));
      expect(first.isLoading, isTrue);
      expect(first.valueOrNull, isNull);
      expect(identity.loads, 0);

      // The read happens in a Timer event, not in the provider's build.
      await container.read(projectCardIdentityProvider('/a').future);
      expect(identity.loads, 1);
      expect(identity.paths, ['/a']);
    });

    test('cached per path', () async {
      final identity = _CountingIdentity();
      final container = _containerWith(identity);

      await container.read(projectCardIdentityProvider('/a').future);
      await container.read(projectCardIdentityProvider('/a').future);
      await container.read(projectCardIdentityProvider('/b').future);

      expect(identity.loads, 2);
      expect(identity.paths, ['/a', '/b']);
    });

    test('hands back the identity of that path, null for a project without '
        'one', () async {
      final rete7 = ProjectIdentity.defaults(
        name: 'rete7',
        primary: BrandColor('#F4634E'),
      );
      final container = _containerWith(_CountingIdentity({'/ws/rete7': rete7}));

      expect(
        await container.read(projectCardIdentityProvider('/ws/rete7').future),
        same(rete7),
      );
      expect(
        await container.read(projectCardIdentityProvider('/ws/other').future),
        isNull,
      );
    });

    test('stays cached with no listener: it does not autoDispose', () async {
      final identity = _CountingIdentity();
      final container = _containerWith(identity);

      final sub = container.listen(
        projectCardIdentityProvider('/a'),
        (_, _) {},
      );
      await container.read(projectCardIdentityProvider('/a').future);
      sub.close();
      await Future<void>.delayed(Duration.zero);

      await container.read(projectCardIdentityProvider('/a').future);
      expect(identity.loads, 1);
    });

    test('invalidating one path reads that path again and no other', () async {
      final identity = _CountingIdentity();
      final container = _containerWith(identity);

      await container.read(projectCardIdentityProvider('/a').future);
      await container.read(projectCardIdentityProvider('/b').future);
      expect(identity.loads, 2);

      // What closing the project page does: the one card.
      container.invalidate(projectCardIdentityProvider('/a'));
      await container.read(projectCardIdentityProvider('/a').future);
      await container.read(projectCardIdentityProvider('/b').future);
      expect(identity.paths, ['/a', '/b', '/a']);
    });
  });

  group('a project card', () {
    testWidgets('every card shows a ProjectLogo, none shows flutter_dash', (
      tester,
    ) async {
      await _pumpPanel(tester, _CountingIdentity());

      expect(find.text('rete7'), findsOneWidget);
      expect(find.text('arborurbano'), findsOneWidget);
      expect(find.byType(ProjectLogo), findsNWidgets(2));
      expect(find.byIcon(Icons.flutter_dash), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a project identity reaches its card', (tester) async {
      final identity = _CountingIdentity({
        '/ws/rete7': ProjectIdentity.defaults(
          name: 'rete7',
          primary: BrandColor('#F4634E'),
        ),
      });
      await _pumpPanel(tester, identity);

      expect(_logoOf(tester, '/ws/rete7').identity?.name, 'rete7');
      // The card of a project with no identity still shows its mark.
      expect(_logoOf(tester, '/ws/arborurbano').identity, isNull);
      expect(_logoOf(tester, '/ws/arborurbano').size, 34);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the identities are read once per card, not on every build', (
      tester,
    ) async {
      final identity = _CountingIdentity();
      await _pumpPanel(tester, identity);
      expect(identity.paths, unorderedEquals(['/ws/rete7', '/ws/arborurbano']));

      // Rebuilds of the panel (a pump with nothing new) read nothing.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(identity.loads, 2);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Rileggi» reads the identities again; returning to the '
        'window does not', (tester) async {
      final identity = _CountingIdentity();
      await _pumpPanel(tester, identity);
      expect(identity.loads, 2);

      // Back to the window: the list is read again (rescanProjects), the
      // identities are not.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(ProjectLogo), findsNWidgets(2));
      expect(identity.loads, 2, reason: 'the identities were not');

      // «Rileggi le cartelle dei progetti» (refreshProjects) reads them all.
      await tester.tap(findTooltip('Rileggi le cartelle dei progetti'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(ProjectLogo), findsNWidgets(2));
      expect(identity.loads, 4);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('closing the project page reads that card\'s identity, git '
        'state and «Avvia» check again, and no other', (tester) async {
      // The page of a project that exists on disk (a folder of its own), the
      // way the project page's own tests have it.
      final proj = Directory.systemTemp.createTempSync('card_identity');
      addTearDown(() => proj.deleteSync(recursive: true));
      Directory('${proj.path}/lib').createSync(recursive: true);
      File('${proj.path}/lib/main.dart').writeAsStringSync('void main() {}');

      ProjectIdentity named(String name) =>
          ProjectIdentity.defaults(name: name, primary: BrandColor('#F4634E'));
      final identity = _CountingIdentity({proj.path: named('rete7')});
      // The page is where one commits and pushes: the card's git state and
      // its «Avvia» check are counted per path.
      final commands = <String>[];
      final checks = <String>[];
      // One read of a card's git state is its `rev-parse --show-prefix`.
      int gitReads(String path) => commands
          .where((c) => c.contains('-C $path ') && c.contains('--show-prefix'))
          .length;
      int runChecks(String path) => checks.where((c) => c == path).length;
      await _pumpPanel(
        tester,
        identity,
        projects: [
          WorkspaceProject(name: 'rete7', path: proj.path, hasLib: true),
          const WorkspaceProject(
            name: 'other',
            path: '/ws/other',
            hasLib: true,
          ),
        ],
        more: [
          // The card's tap goes through ProjectActions.open to the real
          // project page, which boardOverrides replaces.
          projectPageOpenerProvider.overrideWithValue(openProjectDetail),
          projectCommandRunnerProvider.overrideWithValue((command) async {
            commands.add(command);
            return '';
          }),
          projectGitRunnerProvider.overrideWithValue(
            gitAnswering((command) async {
              commands.add(command);
              return '';
            }),
          ),
          projectCanRunCheckProvider.overrideWithValue((path) {
            checks.add(path);
            return true;
          }),
          toolchainProbeProvider.overrideWithValue(_NoTools()),
          ollamaAvailabilityProvider.overrideWith((ref) => false),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: false, fallback: false),
          ),
          inferenceTelemetryProvider.overrideWith(
            (ref) => InferenceTelemetryNotifier(
              ref.watch(inferenceTelemetryServiceProvider),
              pollInterval: null,
            ),
          ),
          sourceGraphScannerProvider.overrideWithValue(
            const SourceGraphScanner(inIsolate: false),
          ),
        ],
      );
      expect(_logoOf(tester, proj.path).identity?.name, 'rete7');
      expect(gitReads(proj.path), 1);
      expect(runChecks(proj.path), 1);

      await tester.tap(find.text('rete7'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ProjectDetailScreen), findsOneWidget);

      // The Kit saves another identity while the page is open: the card under
      // it has not read anything yet.
      identity.identities[proj.path] = named('renamed');
      await tester.pump(const Duration(milliseconds: 50));
      expect(_logoOf(tester, proj.path).identity?.name, 'rete7');

      // «Indietro»: nothing unsaved, so the page closes at once.
      await tester.tap(findTooltip('Indietro (Esc)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      // The page is gone; the read the pop asked for is one Timer event away.
      expect(find.byType(ProjectDetailScreen), findsNothing);
      await tester.pump(const Duration(milliseconds: 50));

      expect(_logoOf(tester, proj.path).identity?.name, 'renamed');
      expect(
        identity.paths.where((p) => p == '/ws/other'),
        hasLength(1),
        reason: 'the card of the other project was not read again',
      );
      expect(gitReads(proj.path), 2, reason: 'one more git read for rete7');
      expect(gitReads('/ws/other'), 1, reason: 'none for the other card');
      expect(runChecks(proj.path), 2, reason: 'one more check for rete7');
      expect(runChecks('/ws/other'), 1, reason: 'none for the other card');

      await tester.pumpWidget(const SizedBox());
    });
  });
}
