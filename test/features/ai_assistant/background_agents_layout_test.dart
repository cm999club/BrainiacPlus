import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_layout.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

BackgroundTask _task(
  String id,
  String? project, {
  TaskStatus status = TaskStatus.completed,
  int minute = 0,
}) => BackgroundTask(
  id: id,
  prompt: 'compito $id',
  projectPath: project,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 12, 3, 10, minute),
);

class _SeededStore implements BackgroundTaskStore {
  final List<BackgroundTask> tasks;
  _SeededStore(this.tasks);
  @override
  Future<List<BackgroundTask>> load() async => tasks;
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

BackgroundAgentQueue _queue(List<BackgroundTask> tasks) => BackgroundAgentQueue(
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
)..restore();

void main() {
  group('groupTasksByProject', () {
    test('one group per project, newest task first inside it', () {
      final groups = groupTasksByProject([
        _task('a', '/ws/alfa', minute: 1),
        _task('b', '/ws/beta', minute: 2),
        _task('c', '/ws/alfa/', minute: 3),
      ]);
      expect(groups.map((g) => g.label), ['alfa', 'beta']);
      expect(groups.first.tasks.map((t) => t.id), ['c', 'a']);
    });

    test('the open project first, then waiting or active, then recent; '
        'no project last', () {
      final groups = groupTasksByProject([
        _task('n', null, minute: 9),
        _task('e', '', minute: 8),
        _task('r', '/ws/recente', minute: 7),
        _task('w', '/ws/aspetta', status: TaskStatus.needsInput, minute: 1),
        _task('f', '/ws/aperto', minute: 0),
      ], focusProject: '/ws/aperto');
      expect(groups.map((g) => g.key), [
        '/ws/aperto',
        '/ws/aspetta',
        '/ws/recente',
        '',
      ]);
      expect(groups.last.isNoProject, isTrue);
      expect(groups.last.tasks, hasLength(2));
      expect(groups[1].waitingCount, 1);
    });

    test('two projects with the same folder name show the parent', () {
      final groups = groupTasksByProject([
        _task('a', '/home/a/app'),
        _task('b', '/home/b/app'),
        _task('c', '/home/b/solo'),
      ]);
      expect(groups.map((g) => g.label).toSet(), {'a/app', 'b/app', 'solo'});
    });
  });

  group('panel', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> pump(
      WidgetTester t,
      BackgroundAgentQueue queue, {
      String? projectPath,
      Size size = const Size(900, 800),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            backgroundAgentQueueProvider.overrideWith((ref) => queue),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: BackgroundAgentsPanel(projectPath: projectPath),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
    }

    testWidgets('tasks sit under their project; a title folds them', (t) async {
      await pump(
        t,
        _queue([
          _task('a', '/ws/alfa'),
          _task('b', '/ws/beta', minute: 1),
          _task('c', null, minute: 2),
        ]),
      );
      expect(find.text('alfa'), findsOneWidget);
      expect(find.text('beta'), findsOneWidget);
      expect(find.text('Senza progetto'), findsOneWidget);
      expect(find.text('compito a'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('bg-group-/ws/alfa')));
      await t.pump();
      expect(find.text('compito a'), findsNothing);
      expect(find.text('compito b'), findsOneWidget);
    });

    testWidgets('opened from a project: it comes first, the others closed', (
      t,
    ) async {
      await pump(
        t,
        _queue([_task('a', '/ws/alfa', minute: 5), _task('b', '/ws/beta')]),
        projectPath: '/ws/beta',
      );
      final beta = t.getTopLeft(find.text('beta'));
      final alfa = t.getTopLeft(find.text('alfa'));
      expect(beta.dy, lessThan(alfa.dy));
      expect(find.text('compito b'), findsOneWidget);
      expect(find.text('compito a'), findsNothing);
    });

    testWidgets('«Griglia» puts cards side by side and is remembered', (
      t,
    ) async {
      await pump(
        t,
        _queue([_task('a', '/ws/alfa'), _task('b', '/ws/alfa', minute: 1)]),
      );
      Offset at(String id) => t.getTopLeft(find.text('compito $id'));
      expect(at('a').dy, greaterThan(at('b').dy));

      await t.tap(findTooltip('Griglia'));
      await t.pump();
      expect(at('a').dy, at('b').dy);
      expect(at('a').dx, greaterThan(at('b').dx));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(backgroundAgentsLayoutPrefsKey), 'grid');
    });

    testWidgets('a saved «Griglia» comes back; narrow, one column', (t) async {
      SharedPreferences.setMockInitialValues({
        backgroundAgentsLayoutPrefsKey: 'grid',
      });
      await pump(
        t,
        _queue([_task('a', '/ws/alfa'), _task('b', '/ws/alfa', minute: 1)]),
        size: const Size(420, 800),
      );
      Offset at(String id) => t.getTopLeft(find.text('compito $id'));
      expect(at('a').dx, at('b').dx);
      expect(at('a').dy, greaterThan(at('b').dy));
      // Il pulsante della scelta in corso è spento: dice dove sei.
      final grid = t.widget<IconButton>(
        find.byKey(const ValueKey('bg-layout-grid')),
      );
      expect(grid.onPressed, isNull);
    });
  });
}
