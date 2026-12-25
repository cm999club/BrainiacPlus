// The whole dashboard shell drawn to PNG, one file per scenario and window
// size, so a reviewer can look at what the tests assert.
//
//   mkdir -p /abs/folder && DASHBOARD_PNG=/abs/folder \
//     flutter test test/features/dashboard/dashboard_png_test.dart
//
// Without DASHBOARD_PNG the group is skipped, as the vault PNG groups are.
// Files are named `dashboard-<scenario>-<w>x<h>.png`.
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_grid.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/quick_actions.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_cover_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_fakes.dart';
import 'dashboard_png.dart';
import '../../support/git_runner_fakes.dart';

/// What the project cards of the pictures read: a size for every project
/// (rete7 5 MB, arborurbano 1 MB, the forty growing by 0.7 MB each)
/// and a git state (rete7 two changes and two commits to push,
/// arborurbano clean, one in three of the forty with changes).
Future<String> _projectsRunner(String command) async {
  final forty = RegExp(r'/ws/p(\d+)').firstMatch(command);
  final n = forty == null ? null : int.parse(forty.group(1)!);
  if (command.contains(' du ')) {
    if (command.contains('/ws/rete7')) return '5242880\t/ws/rete7';
    if (command.contains('/ws/arborurbano')) {
      return '1048576\t/ws/arborurbano';
    }
    return n == null ? '' : '${(n + 1) * 734003}\t/ws/p';
  }
  if (command.contains('status --porcelain --branch')) {
    if (command.contains('/ws/rete7')) {
      return '## main...origin/main [ahead 2]\n M a\n?? b';
    }
    if (command.contains('/ws/arborurbano')) {
      return '## main...origin/main\n';
    }
    if (n != null && n % 3 == 0) {
      return '## main...origin/main\n M a\n';
    }
    return '';
  }
  return '';
}

/// The agent's last runs: passed on rete7 last night, failed on
/// arborurbano this morning.
final List<AgentRunInfo> _projectRuns = [
  AgentRunInfo(
    nodeId: 'run-rete7',
    prompt: 'M9 gamepad',
    root: '/ws/rete7',
    startedAt: DateTime(2026, 10, 25, 23, 30),
    durationMs: 600000,
    verdict: RunVerdict.passed,
  ),
  AgentRunInfo(
    nodeId: 'run-arborurbano',
    prompt: 'Aggiorna le dipendenze',
    root: '/ws/arborurbano',
    startedAt: DateTime(2026, 10, 26, 8),
    durationMs: 120000,
    verdict: RunVerdict.failed,
  ),
];

/// Projects of files and projects of code, side by side.
final List<WorkspaceProject> _mixedProjects = [
  for (final (name, id, files) in const [
    ('reel-colazione', 'reel', true),
    ('logo-panificio', 'logo', true),
    ('bot-prenotazioni', 'telegram-bot', false),
    ('sito-panificio', 'site', false),
    ('listino-estate', 'quote', true),
    ('idea-libera', 'free', true),
  ])
    WorkspaceProject(
      name: name,
      path: '/ws/$name',
      hasLib: false,
      kind: files ? ProjectKind.generic : ProjectKind.python,
      outcome: outcomeById(id),
      madeOfFiles: files,
    ),
];

/// Forty projects of every kind, half with a description.
final List<WorkspaceProject> _fortyProjects = [
  for (var i = 0; i < 40; i++)
    WorkspaceProject(
      name: 'progetto-${i.toString().padLeft(2, '0')}',
      path: '/ws/p${i.toString().padLeft(2, '0')}',
      description: i.isEven ? 'Prova numero $i del widget Progetti' : null,
      hasLib: true,
      kind: ProjectKind.values[i % 9],
    ),
];

/// The «Progetti» widget scrolled into view, in [view] (`grid` or `list`).
Future<void> Function(WidgetTester, ProviderContainer) _showProjects(
  String view,
) => (tester, container) async {
  container.read(boardControllerProvider.notifier).setConfig('projects', {
    'view': view,
  });
  await tester.pump();
  await tester.ensureVisible(find.byKey(const ValueKey('tile.projects')));
};

/// One entry per picture to look at; a scenario that changes the shell adds
/// its provider overrides, and `prepare` drives it once the shell is up.
final List<PngScenario> _scenarios = [
  (name: 'predefinito', overrides: [], prepare: null),
  // The Core in overlay, at work, then down: Brainiac's state over the
  // board, then dragged to the upper left, where she lands and stays.
  (
    name: 'core-overlay-lavoro',
    overrides: [
      jarvisPresenceProvider.overrideWithValue(
        const JarvisPresence(
          mood: JarvisMood.thinking,
          line: 'Sto lavorando: 1 agente attivo · 2 in coda',
          queued: 2,
          running: 1,
        ),
      ),
    ],
    prepare: null,
  ),
  (
    name: 'core-overlay-allarme',
    overrides: [
      jarvisPresenceProvider.overrideWithValue(
        const JarvisPresence(
          mood: JarvisMood.alert,
          line: 'Qwen non risponde — controlla il server',
          queued: 0,
          running: 0,
        ),
      ),
    ],
    prepare: null,
  ),
  (
    name: 'core-overlay-spostata',
    overrides: [],
    prepare: (tester, container) async {
      final her = find.byKey(const ValueKey('core-overlay'));
      if (her.evaluate().isEmpty) return;
      await tester.drag(her, const Offset(-900, -380));
      await tester.pump(const Duration(seconds: 1));
    },
  ),
  // «Ultimo progetto» with a project on it: rete7, where the agent
  // finished last night (the light off), then with the agent at work there
  // now (the light on, the line in violetSoft).
  (
    name: 'ultimo-progetto',
    overrides: [lastProjectProvider.overrideWithValue(kLastRete7)],
    prepare: null,
  ),
  (
    name: 'ultimo-progetto-acceso',
    overrides: [
      lastProjectProvider.overrideWithValue(
        LastProject(
          project: kFakeProjects.first,
          activity: ProjectActivity(
            path: '/ws/rete7',
            at: kBoardNow,
            kind: ActivityKind.agentTask,
            title: 'M9 gamepad',
            working: true,
            taskStatus: TaskStatus.running,
          ),
          working: true,
          lit: true,
          recents: [kFakeProjects.last],
        ),
      ),
    ],
    prepare: null,
  ),
  // The ear open with a heard phrase: the strip and «Invia al Core» under
  // the sphere.
  (
    name: 'orecchio-aperto',
    overrides: [
      ambientListeningProvider.overrideWith(
        (ref) => FixedAmbient(ref, AmbientState.listening),
      ),
      ambientHeardProvider.overrideWith(
        (ref) => HeardEntry(
          transcript: 'apri rete7 e lancia i test',
          addressed: true,
          at: kBoardNow,
        ),
      ),
    ],
    prepare: null,
  ),
  // The board scrolled to its end: the tiles below the fold (Autonomia,
  // Riepilogo) whole.
  (
    name: 'in-fondo',
    overrides: [],
    prepare: (tester, container) async {
      final board = find
          .descendant(
            of: find.byType(BoardGrid),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(board).position;
      position.jumpTo(position.maxScrollExtent);
    },
  ),
  // «Azioni rapide» with every action on offer chosen and two agents at
  // work: the count chip, the keys, and the tile in its own lane or
  // stretched, scrolled into view.
  (
    name: 'azioni-rapide',
    overrides: [
      backgroundAgentQueueProvider.overrideWith(
        (ref) => memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) => Completer<AgentRunResult>().future,
        ),
      ),
    ],
    prepare: (tester, container) async {
      final queue = container.read(backgroundAgentQueueProvider.notifier);
      await agentQueueRestored(queue);
      queue.enqueue('Aggiorna le dipendenze');
      queue.enqueue('Scrivi i test del parser');
      container.read(boardControllerProvider.notifier).setConfig(
        'quickActions',
        {
          'actions': [for (final a in availableQuickActions()) a.id],
        },
      );
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tile.quickActions')),
      );
    },
  ),
  // «Progetti» (spec §6.2): cards with their facts in the grid, the same
  // facts in the list's columns, forty projects, and none at all.
  (
    name: 'progetti-griglia',
    overrides: [
      projectCommandRunnerProvider.overrideWithValue(_projectsRunner),
      projectGitRunnerProvider.overrideWithValue(gitAnswering(_projectsRunner)),
      agentRunsProvider.overrideWithValue(_projectRuns),
    ],
    prepare: _showProjects('grid'),
  ),
  (
    name: 'progetti-lista',
    overrides: [
      projectCommandRunnerProvider.overrideWithValue(_projectsRunner),
      projectGitRunnerProvider.overrideWithValue(gitAnswering(_projectsRunner)),
      agentRunsProvider.overrideWithValue(_projectRuns),
    ],
    prepare: _showProjects('list'),
  ),
  // Projects of files among those of code: their drawing in place of a
  // letter, and what they make in place of the stack.
  (
    name: 'progetti-misti',
    overrides: [
      workspaceProjectsProvider.overrideWith((ref) async => _mixedProjects),
      projectCoverProvider.overrideWith((ref, path) async => null),
      projectCommandRunnerProvider.overrideWithValue(_projectsRunner),
      projectGitRunnerProvider.overrideWithValue(gitAnswering(_projectsRunner)),
    ],
    prepare: _showProjects('grid'),
  ),
  (
    name: 'progetti-tanti',
    overrides: [
      workspaceProjectsProvider.overrideWith((ref) async => _fortyProjects),
      projectCommandRunnerProvider.overrideWithValue(_projectsRunner),
      projectGitRunnerProvider.overrideWithValue(gitAnswering(_projectsRunner)),
    ],
    prepare: _showProjects('grid'),
  ),
  (
    name: 'progetti-nessuno',
    overrides: [
      workspaceProjectsProvider.overrideWith(
        (ref) async => const <WorkspaceProject>[],
      ),
    ],
    prepare: _showProjects('grid'),
  ),
  // The office outside the room (workspace dialogs plan, task 7): two
  // agents wait for the person and one is at work; the chip in the header
  // names the first who waits and counts the other.
  (
    name: 'presenza',
    overrides: [
      officePresenceProvider.overrideWithValue({
        _office('revisore'): const AgentPresence(
          PresenceKind.needsYou,
          taskId: 'a',
          line: 'Quale database?',
        ),
        _office('grafico'): const AgentPresence(
          PresenceKind.needsYou,
          taskId: 'b',
        ),
        _office('tester'): const AgentPresence(
          PresenceKind.working,
          step: 4,
          phase: 'pensa',
          taskId: 'c',
        ),
      }),
      projectAgentsProvider.overrideWith(
        (ref, path) async => ProjectAgentListing(
          projectExists: true,
          agents: const [
            ProjectAgent(id: 'revisore', name: 'Revisore'),
            ProjectAgent(id: 'grafico', name: 'Grafico'),
            ProjectAgent(id: 'tester', name: 'Tester'),
          ],
        ),
      ),
    ],
    prepare: null,
  ),
  // «Macchina» added from the catalogue: CPU, RAM, GPU and disk with bars.
  (
    name: 'macchina',
    overrides: [],
    prepare: (tester, container) async {
      container
          .read(boardControllerProvider.notifier)
          .add('machine', span: const TileSpan(1, 4));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('tile.machine')));
    },
  ),
  // The catalogue in edit mode: every entry says what the widget does.
  (
    name: 'catalogo',
    overrides: [],
    prepare: (tester, container) async {
      container.read(boardEditModeProvider.notifier).state = true;
      await tester.pump();
      await tester.tap(find.text('Aggiungi widget'));
    },
  ),
  // Edit mode: the bar, a grip, a corner and a ⋯ on every tile, and
  // «+ Aggiungi» in the holes and after the last row.
  (
    name: 'modifica',
    overrides: [],
    prepare: (tester, container) async =>
        container.read(boardEditModeProvider.notifier).state = true,
  ),
];

/// A subagent of rete7, for the office scenario.
AgentRef _office(String id) =>
    AgentRef(kind: AgentRefKind.project, projectPath: '/ws/rete7', agentId: id);

void main() {
  final pngDir = Platform.environment['DASHBOARD_PNG'];

  group('PNG of the dashboard', () {
    // Inside the group on purpose: a skipped group never swaps the
    // test font for the real ones, so the gate keeps the box glyphs.
    setUpAll(loadDashboardPngFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    for (final scenario in _scenarios) {
      for (final size in dashboardPngSizes) {
        testWidgets(
          '${scenario.name} at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) => drawDashboardPng(
            tester,
            scenario: scenario,
            size: size,
            dir: pngDir!,
          ),
          variant: TargetPlatformVariant.only(TargetPlatform.linux),
        );
      }
    }
  }, skip: pngDir == null ? 'set DASHBOARD_PNG=<folder> to draw them' : null);
}
