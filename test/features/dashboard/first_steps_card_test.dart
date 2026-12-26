import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/first_steps_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A shell whose command runs until stopped.
class _HangingShell extends ShellService {
  final _done = Completer<int?>();

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) =>
      _done.future;

  @override
  void killProcess() {
    if (!_done.isCompleted) _done.complete(143);
  }

  @override
  void dispose() {}
}

class _Created extends ProjectCreationController {
  _Created(CreationState created)
    : super(probe: ToolchainProbe(env: const {})) {
    state = created;
  }
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;

  late Directory dir;
  late List<String> opened;
  late bool listening;
  late List<String> panels;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('first_steps');
    opened = [];
    listening = false;
    panels = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void manifest({RunShape shape = RunShape.server, bool onboarded = false}) =>
      ProjectManifest(
        type: 'api',
        recipe: 'api.fastapi',
        kind: ProjectKind.python,
        shape: shape,
        port: shape == RunShape.server ? 5101 : null,
        run: 'uv run fastapi dev',
        open: 'http://127.0.0.1:5101/docs',
        onboarded: onboarded,
      ).save(dir.path);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    BackgroundTask? task,
    bool withPanels = false,
    bool? verifyOk,
  }) async {
    tester.view.physicalSize = const Size(1400, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          projectCreationProvider.overrideWith(
            (ref) => _Created(
              CreationState(projectPath: dir.path, verifyOk: verifyOk),
            ),
          ),
          latestProjectTaskProvider.overrideWith((ref, path) => task),
          portListeningProvider.overrideWithValue((port) async => listening),
          openUrlProvider.overrideWithValue((url) async => opened.add(url)),
          projectRunProvider.overrideWith(
            (ref, path) => ProjectRunController(shell: _HangingShell()),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return FirstStepsCard(
                  projectPath: dir.path,
                  onRun: () => ref
                      .read(projectRunProvider(dir.path).notifier)
                      .start('run'),
                  onOpenPanel: withPanels ? panels.add : null,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('nothing for a project without a manifest, or onboarded', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('firstSteps')), findsNothing);
    manifest(onboarded: true);
    await pump(tester);
    expect(find.byKey(const ValueKey('firstSteps')), findsNothing);
  });

  testWidgets('a project with a known thing to make names it', (tester) async {
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      outcome: 'reel',
    ).save(dir.path);
    await pump(tester, verifyOk: true);
    expect(find.text('Progetto creato: Reel o storia'), findsOneWidget);
    expect(find.byKey(const ValueKey('firstSteps.run')), findsNothing);
    // Files have no check to pass; one that failed is said.
    expect(find.text(italianL10n.fsVerifyOk), findsNothing);
    await pump(tester, verifyOk: false);
    expect(find.text(italianL10n.fsVerifyFail), findsOneWidget);
    // What to ask is on the empty chat, not twice.
    expect(find.byType(ActionChip), findsNothing);
  });

  testWidgets('a server: start it, see it listening, open it', (tester) async {
    manifest();
    await pump(tester);
    expect(find.text('Creato con FastAPI (Python, uv)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('firstSteps.run')));
    await tester.pump();
    expect(find.text('Sta partendo…'), findsOneWidget);

    listening = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('In ascolto su http://127.0.0.1:5101'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('firstSteps.open')));
    expect(opened, ['http://127.0.0.1:5101/docs']);
  });

  testWidgets('the agent line tells the real task status', (tester) async {
    manifest(shape: RunShape.none);
    await pump(
      tester,
      task: BackgroundTask(
        id: 't',
        prompt: 'p',
        projectPath: dir.path,
        planMode: false,
        status: TaskStatus.failed,
        createdAt: DateTime(2026),
        error: 'percorso protetto',
      ),
    );
    expect(find.byKey(const ValueKey('firstSteps.run')), findsNothing);
    expect(find.text('Agente non partito: percorso protetto'), findsOneWidget);
  });

  testWidgets('a suggestion fills the composer; dismissing remembers', (
    tester,
  ) async {
    // Made before the projects said what they make: its recipe has the
    // suggestions.
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
    ).save(dir.path);
    final c = await pump(tester);
    expect(find.text('Creato con Video'), findsOneWidget);
    await tester.tap(find.byType(ActionChip).first);
    expect(c.read(composerPrefillProvider), isNotNull);

    await tester.tap(find.byKey(const ValueKey('firstSteps.dismiss')));
    await tester.pump();
    expect(find.byKey(const ValueKey('firstSteps')), findsNothing);
    expect(ProjectManifest.load(dir.path)!.onboarded, isTrue);
  });

  testWidgets('dismissing tells the app the manifest changed, so a panel '
      'showing it re-reads', (tester) async {
    manifest(shape: RunShape.none);
    final c = await pump(tester);
    final told = <SourceChange>[];
    // What a reader finds in the file at the moment it is told.
    final found = <bool?>[];
    final stop = c.read(sourceChangesProvider).listen((change) {
      told.add(change);
      found.add(ProjectManifest.load(dir.path)?.onboarded);
    });
    addTearDown(stop);

    await tester.tap(find.byKey(const ValueKey('firstSteps.dismiss')));
    await tester.pump();

    expect(told, [SourceChange.file(ProjectManifest.fileFor(dir.path).path)]);
    expect(found, [true]);
  });

  group('«Dai un\'identità al progetto»', () {
    const row = ValueKey('firstSteps.identity');

    ProjectIdentity identity() =>
        ProjectIdentity.defaults(name: 'Gym', primary: BrandColor('#6366F1'));

    testWidgets('a project without identity.json offers it, and the tap '
        'opens the identity panel', (tester) async {
      manifest();
      await pump(tester, withPanels: true);
      expect(find.text('Dai un\'identità al progetto →'), findsOneWidget);
      await tester.tap(find.byKey(row));
      expect(panels, ['identity']);
      // Opening a panel is not dismissing the card.
      expect(find.byKey(const ValueKey('firstSteps')), findsOneWidget);
    });

    testWidgets('a project with an identity does not', (tester) async {
      manifest();
      const ProjectIdentityService().save(dir.path, identity());
      await pump(tester, withPanels: true);
      expect(find.byKey(const ValueKey('firstSteps')), findsOneWidget);
      expect(find.byKey(row), findsNothing);
      expect(find.textContaining('Dai un\'identità'), findsNothing);
    });

    testWidgets('the row goes away as soon as the identity is saved', (
      tester,
    ) async {
      manifest();
      final c = await pump(tester, withPanels: true);
      expect(find.byKey(row), findsOneWidget);
      await c.read(projectIdentityProvider(dir.path).notifier).save(identity());
      await tester.pump();
      expect(find.byKey(row), findsNothing);
    });

    testWidgets('without a way to open panels there is no dead row', (
      tester,
    ) async {
      manifest();
      await pump(tester);
      expect(find.byKey(row), findsNothing);
    });
  });

  testWidgets('a video that can also render does not start from there', (
    tester,
  ) async {
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      shape: RunShape.oneShot,
      run: 'node flusso3d.mjs video',
      outcome: 'reel',
    ).save(dir.path);
    await pump(tester);
    expect(find.text('Progetto creato: Reel o storia'), findsOneWidget);
    expect(find.byKey(const ValueKey('firstSteps.run')), findsNothing);
  });
}
