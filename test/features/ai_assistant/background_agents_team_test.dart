import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/team_roles.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeededStore implements BackgroundTaskStore {
  final List<BackgroundTask> tasks;
  _SeededStore(this.tasks);
  @override
  Future<List<BackgroundTask>> load() async => tasks;
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// The background agents panel as the project's team (2026-12-17): who is
/// on it, what each one does, and the tasks seen by member and by filter.
void main() {
  late Directory project;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('team_panel');
    const ProjectAgentsService().save(
      project.path,
      kTeamRoles.firstWhere((r) => r.id == 'tester').toProjectAgent(),
    );
  });
  tearDown(() => project.deleteSync(recursive: true));

  BackgroundTask task(
    String id, {
    TaskStatus status = TaskStatus.completed,
    String? agentId,
  }) => BackgroundTask(
    id: id,
    prompt: 'compito $id',
    projectPath: project.path,
    planMode: false,
    status: status,
    createdAt: DateTime.now(),
    agent: agentId == null
        ? null
        : AgentRef(
            kind: AgentRefKind.project,
            projectPath: project.path,
            agentId: agentId,
          ),
  );

  Future<BackgroundAgentQueue> pump(
    WidgetTester t,
    List<BackgroundTask> tasks, {
    bool fromProject = true,
  }) async {
    t.view.physicalSize = const Size(900, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final queue = BackgroundAgentQueue(
      store: _SeededStore(tasks),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async =>
              AgentRunResult(steps: const [], completed: true, iterations: 0),
    );
    unawaited(queue.restore());
    await t.pumpWidget(
      ProviderScope(
        overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
        child: MaterialApp(
          home: Scaffold(
            body: BackgroundAgentsPanel(
              projectPath: fromProject ? project.path : null,
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    return queue;
  }

  Finder member(String recordId) => find.byKey(ValueKey('bg-member-$recordId'));

  testWidgets('the project\'s team sits above its tasks, each member with '
      'what it is doing; tasks say who works on them', (t) async {
    await pump(t, [
      task('a', status: TaskStatus.needsInput, agentId: 'tester'),
      task('b'),
    ]);
    expect(find.text('SQUADRA'), findsOneWidget);
    expect(member('project'), findsOneWidget);
    expect(member('project:tester'), findsOneWidget);
    expect(
      find.descendant(
        of: member('project:tester'),
        matching: find.text('Tester'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('bg-task-assignee-a')), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('bg-task-assignee-b'))).data,
      'Generalista',
    );
    expect(find.text('adesso'), findsNWidgets(2));
  });

  testWidgets('a click on a member shows only its tasks; again, everyone\'s', (
    t,
  ) async {
    await pump(t, [task('a', agentId: 'tester'), task('b')]);
    await t.tap(member('project:tester'));
    await t.pump();
    expect(find.text('compito a'), findsOneWidget);
    expect(find.text('compito b'), findsNothing);
    await t.tap(member('project:tester'));
    await t.pump();
    expect(find.text('compito b'), findsOneWidget);
  });

  testWidgets('the project opened with no tasks still shows its team, with '
      'the way to grow it', (t) async {
    await pump(t, const []);
    expect(member('project:tester'), findsOneWidget);
    expect(find.byKey(const ValueKey('bg-team-manage')), findsOneWidget);
  });

  testWidgets('a project with nobody gets its squad with one tap, there and '
      'then', (t) async {
    const service = ProjectAgentsService();
    service.delete(project.path, 'tester');
    File('${project.path}/go.mod').writeAsStringSync('module x\n');
    await pump(t, const []);
    expect(find.byKey(const ValueKey('bg-team-hint')), findsOneWidget);
    expect(find.text('Go Plus · Revisore · Tester'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('bg-team-add')));
    await t.pump();
    await t.pump();
    expect(member('project:go-plus'), findsOneWidget);
    expect(member('project:revisore'), findsOneWidget);
    expect(find.byKey(const ValueKey('bg-team-add')), findsNothing);
  });

  test('a project whose folder is gone is offered no squad', () {
    const service = ProjectAgentsService();
    expect(service.missingSquad('${project.path}/tolta'), isEmpty);
  });

  testWidgets('filters count and narrow the tasks; «Togli i finiti» clears '
      'only the finished', (t) async {
    final queue = await pump(t, [
      task('fatto'),
      task('rotto', status: TaskStatus.failed),
      task('chiede', status: TaskStatus.needsInput),
    ], fromProject: false);
    await t.tap(find.byKey(const ValueKey('bg-filter-toReview')));
    await t.pump();
    expect(find.text('compito fatto'), findsNothing);
    expect(find.text('compito rotto'), findsOneWidget);
    expect(find.text('compito chiede'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('bg-filter-all')));
    await t.tap(find.byKey(const ValueKey('bg-clear-finished')));
    await t.pump();
    expect(
      queue.state.tasks.map((x) => x.id),
      unorderedEquals(['rotto', 'chiede']),
    );
    expect(find.byKey(const ValueKey('bg-clear-finished')), findsNothing);
  });
}
