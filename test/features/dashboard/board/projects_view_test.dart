// «Progetti» (spec 2026-10-26-dashboard-board §6.2): grid and list, sorting,
// density and search; each card says what is known about its project,
// loaded only for the cards on screen, and the choices live in the tile
// config (the detached window starts from the defaults and saves nothing).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart' show RunShape;
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_art.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/project_card.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects_tile.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_cover_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/recent_projects.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/projects_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_button.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_wizard.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view_config.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/first_project_invite.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';
import '../dashboard_png.dart';

import '../../../support/find_tooltip.dart';
import '../../../support/git_runner_fakes.dart';

/// The runner behind the cards: it spawns nothing, records every command and
/// answers by command. `du` measures rete7 at 5 MB and arborurbano at
/// 1 MB; `git status` finds two changes and two commits to push in rete7,
/// and nothing anywhere else.
class _Runner {
  final List<String> calls = [];

  int get du => calls.where((c) => c.contains(' du ')).length;
  int get status =>
      calls.where((c) => c.contains('status --porcelain --branch')).length;

  Future<String> call(String command) async {
    calls.add(command);
    if (command.contains(' du ')) {
      if (command.contains('/ws/rete7')) return '5242880\t/ws/rete7';
      if (command.contains('/ws/arborurbano')) {
        return '1048576\t/ws/arborurbano';
      }
      return '';
    }
    if (command.contains('status --porcelain --branch') &&
        command.contains('/ws/rete7')) {
      return '## main...origin/main [ahead 2]\n M a\n?? b';
    }
    return '';
  }
}

/// The last agent run on rete7: passed, with no date, so the card's
/// activity stays the visit.
const _passedRun = AgentRunInfo(
  nodeId: 'run-rete7',
  prompt: 'M9 gamepad',
  root: '/ws/rete7',
  verdict: RunVerdict.passed,
);

/// Forty projects, `/ws/p00` … `/ws/p39`.
final List<WorkspaceProject> _forty = [
  for (var i = 0; i < 40; i++)
    WorkspaceProject(
      name: 'p${i.toString().padLeft(2, '0')}',
      path: '/ws/p${i.toString().padLeft(2, '0')}',
      hasLib: true,
    ),
];

/// The board's projects tile, as the grid builds it: from the tile in the
/// board controller, so a config it writes comes back to it.
class _BoardProjectsTile extends ConsumerWidget {
  const _BoardProjectsTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tile = ref.watch(boardControllerProvider).byId('projects');
    return tile == null ? const SizedBox.shrink() : ProjectsTile(tile: tile);
  }
}

/// [child] in a [width]×[height] box, over the board's fakes, [runner] and
/// the passed run on rete7, then [more]. The cards' reads are landed.
Future<void> _pump(
  WidgetTester tester,
  _Runner runner, {
  Widget child = const _BoardProjectsTile(),
  List<WorkspaceProject> projects = kFakeProjects,
  double width = 1400,
  double height = 560,
  List<Override> more = const [],
}) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...boardOverrides(projects: projects),
        projectCommandRunnerProvider.overrideWithValue(runner.call),
        projectGitRunnerProvider.overrideWithValue(gitAnswering(runner.call)),
        agentRunsProvider.overrideWithValue(const [_passedRun]),
        ...more,
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: height, child: child),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

/// Lets the reads the cards started (the queues' commands, the checks and
/// the identities, one Timer event each) land.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Takes the tree down and lets what it left running end.
Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 1));
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Scaffold)));

Map<String, Object?> _tileConfig(WidgetTester tester) =>
    _container(tester).read(boardControllerProvider).byId('projects')!.config;

/// Whether [first] comes before [second]: left of it in the grid, above it
/// in the list.
bool _before(
  WidgetTester tester,
  String first,
  String second, {
  bool list = false,
}) {
  final a = tester.getTopLeft(find.text(first));
  final b = tester.getTopLeft(find.text(second));
  return list ? a.dy < b.dy : a.dx < b.dx;
}

Future<void> _sortBy(WidgetTester tester, String current, String label) async {
  await tester.tap(find.text('Ordina: $current'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
  await _settle(tester);
}

/// Whether the fonts [loadDashboardPngFonts] reads are on this machine.
final bool _realFonts = [
  for (final w in ['L', 'R', 'M', 'B'])
    '/usr/share/fonts/truetype/ubuntu/Ubuntu-$w.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
].every((f) => File(f).existsSync());

/// The card of the project at [path].
Finder _cardOf(String path) =>
    find.byWidgetPredicate((w) => w is ProjectCard && w.project.path == path);

/// The text [text] inside [card].
Finder _textIn(Finder card, String text) =>
    find.descendant(of: card, matching: find.text(text));

/// [text] is on [card] once, and all of it lies inside the card: a fact
/// pushed past the card's edge, or wrapped out of its line, fails here.
void _expectInside(WidgetTester tester, Finder card, String text) {
  final item = _textIn(card, text);
  expect(item, findsOneWidget, reason: text);
  final box = tester.getRect(card);
  final rect = tester.getRect(item);
  const e = 0.01;
  expect(
    rect.left >= box.left - e &&
        rect.top >= box.top - e &&
        rect.right <= box.right + e &&
        rect.bottom <= box.bottom + e,
    isTrue,
    reason: '«$text» at $rect is not inside its card at $box',
  );
}

/// The whole dashboard at [size], as the PNG harness draws it (theme, no
/// animations), over the shell's fakes, [_Runner] and the passed run on
/// rete7, with the «Progetti» widget in [density] scrolled into view.
Future<ProviderContainer> _pumpDashboard(
  WidgetTester tester,
  Size size, {
  String density = 'comfortable',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      ...dashboardShellOverrides(),
      projectCommandRunnerProvider.overrideWithValue(_Runner().call),
      projectGitRunnerProvider.overrideWithValue(gitAnswering(_Runner().call)),
      agentRunsProvider.overrideWithValue(const [_passedRun]),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const DashboardScreen(),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
  container.read(boardControllerProvider.notifier).setConfig('projects', {
    'density': density,
  });
  await tester.pump();
  await tester.ensureVisible(find.byKey(const ValueKey('tile.projects')));
  await _settle(tester);
  return container;
}

/// Takes the dashboard down and drains what the shell left running.
Future<void> _drainDashboard(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      RecentProjectsController.storageKey: jsonEncode([
        RecentProject(
          path: '/ws/rete7',
          at: DateTime(2026, 10, 25, 9),
          why: RecentWhy.opened,
        ).toJson(),
      ]),
    });
  });

  testWidgets('Griglia | Lista switch, and the choice lands in the tile '
      'config', (tester) async {
    await _pump(tester, _Runner());
    expect(find.byType(ProjectCard), findsNWidgets(2));
    expect(find.byType(ProjectRow), findsNothing);

    await tester.tap(find.text('Lista'));
    await tester.pump();
    expect(_tileConfig(tester)['view'], 'list');
    // Written at once, not after the drag debounce.
    final prefs = await SharedPreferences.getInstance();
    final saved = BoardLayout.tryFromJson(
      jsonDecode(prefs.getString(BoardController.storageKey)!),
    );
    expect(saved!.byId('projects')!.config['view'], 'list');

    await _settle(tester);
    expect(find.byType(ProjectRow), findsNWidgets(2));
    expect(find.byType(ProjectCard), findsNothing);

    await tester.tap(find.text('Griglia'));
    await _settle(tester);
    expect(_tileConfig(tester)['view'], 'grid');
    expect(find.byType(ProjectCard), findsNWidgets(2));
    await _drain(tester);
  });

  testWidgets('Ordina: Nome and Dimensione reorder the cards', (tester) async {
    await _pump(tester, _Runner());
    // «Recenti»: rete7 was opened yesterday, arborurbano never.
    expect(find.text('Ordina: Recenti'), findsOneWidget);
    expect(_before(tester, 'rete7', 'arborurbano'), isTrue);

    await _sortBy(tester, 'Recenti', 'Nome');
    expect(_tileConfig(tester)['sort'], 'name');
    expect(_before(tester, 'arborurbano', 'rete7'), isTrue);

    await _sortBy(tester, 'Nome', 'Dimensione');
    expect(_tileConfig(tester)['sort'], 'size');
    expect(_before(tester, 'rete7', 'arborurbano'), isTrue);
    await _drain(tester);
  });

  testWidgets('Compatta makes cards shorter', (tester) async {
    await _pump(tester, _Runner());
    expect(tester.getSize(find.byType(ProjectCard).first).height, 148);

    await tester.tap(find.text('Compatta'));
    await _settle(tester);
    expect(_tileConfig(tester)['density'], 'compact');
    expect(tester.getSize(find.byType(ProjectCard).first).height, 88);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Comoda'));
    await _settle(tester);
    expect(tester.getSize(find.byType(ProjectCard).first).height, 148);
    await _drain(tester);
  });

  testWidgets('while «Avvia» is on its way its place is kept, so the card '
      'text never moves when it lands', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...boardOverrides(projects: [kFakeProjects.first]),
          projectCommandRunnerProvider.overrideWithValue(_Runner().call),
          projectGitRunnerProvider.overrideWithValue(
            gitAnswering(_Runner().call),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1400,
              height: 560,
              child: _BoardProjectsTile(),
            ),
          ),
        ),
      ),
    );
    // The list has landed and the card is built; the check is one Timer
    // event away.
    await tester.pump();
    final play = find.byIcon(AppIcons.play);
    expect(find.text('rete7'), findsOneWidget);
    expect(play, findsOneWidget, reason: 'the place is kept');
    expect(findTooltip('Avvia'), findsNothing);
    final placeholder = tester.widget<IconButton>(
      find.ancestor(of: play, matching: find.byType(IconButton)),
    );
    expect(placeholder.onPressed, isNull, reason: 'not tappable');
    final kept = tester.getRect(play);

    await _settle(tester);
    expect(findTooltip('Avvia'), findsOneWidget);
    expect(tester.getRect(play), kept);
    await _drain(tester);
  });

  testWidgets('Cerca filters as you type; no match says so', (tester) async {
    await _pump(tester, _Runner());

    await tester.enterText(find.widgetWithText(TextField, 'Cerca'), 'GIOCO');
    await _settle(tester);
    expect(find.text('rete7'), findsOneWidget);
    expect(find.text('arborurbano'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await _settle(tester);
    expect(find.byType(ProjectCard), findsNothing);
    expect(find.text('Nessun progetto per «zzz»'), findsOneWidget);
    // The search is the view's own: it never reaches the tile config.
    expect(_tileConfig(tester).containsKey('query'), isFalse);
    await _drain(tester);
  });

  testWidgets('folders that cannot be read say so and offer Riprova', (
    tester,
  ) async {
    var reads = 0;
    await _pump(
      tester,
      _Runner(),
      more: [
        workspaceProjectsProvider.overrideWith((ref) async {
          reads++;
          throw StateError('no disk');
        }),
      ],
    );
    expect(
      find.text('Non riesco a leggere le cartelle dei progetti.'),
      findsOneWidget,
    );
    expect(reads, 1);

    await tester.tap(find.text('Riprova'));
    await _settle(tester);
    expect(reads, 2);
    await _drain(tester);
  });

  testWidgets('while the list is read it says what «Ultimo progetto» says', (
    tester,
  ) async {
    final never = Completer<List<WorkspaceProject>>();
    await _pump(
      tester,
      _Runner(),
      more: [workspaceProjectsProvider.overrideWith((ref) => never.future)],
    );
    expect(find.text('Leggo i progetti…'), findsOneWidget);
    await _drain(tester);
  });

  testWidgets('only visible cards ask for their size', (tester) async {
    final runner = _Runner();
    await _pump(tester, runner, projects: _forty);

    expect(find.text('Ordina: Recenti'), findsOneWidget);
    expect(runner.du, greaterThan(0));
    expect(runner.du, lessThan(40));
    expect(runner.status, lessThan(40));
    await _drain(tester);
  });

  testWidgets('the list header sorts by the tapped column', (tester) async {
    await _pump(tester, _Runner());
    await tester.tap(find.text('Lista'));
    await _settle(tester);

    await tester.tap(find.text('Dimensione'));
    await _settle(tester);
    expect(_tileConfig(tester)['sort'], 'size');
    expect(_before(tester, 'rete7', 'arborurbano', list: true), isTrue);

    await tester.tap(find.text('Nome'));
    await _settle(tester);
    expect(_tileConfig(tester)['sort'], 'name');
    expect(_before(tester, 'arborurbano', 'rete7', list: true), isTrue);
    await _drain(tester);
  });

  testWidgets('Rileggi clears sizes, git state and canRun', (tester) async {
    final runner = _Runner();
    var checks = 0;
    await _pump(
      tester,
      runner,
      more: [
        projectCanRunCheckProvider.overrideWithValue((_) {
          checks++;
          return true;
        }),
      ],
    );
    final du = runner.du;
    final status = runner.status;
    final canRun = checks;
    expect(du, 2);
    expect(status, 2);
    expect(canRun, 2);

    await tester.tap(findTooltip('Rileggi le cartelle dei progetti'));
    await _settle(tester);
    expect(runner.du, greaterThan(du));
    expect(runner.status, greaterThan(status));
    expect(checks, greaterThan(canRun));
    await _drain(tester);
  });

  testWidgets('a return to the window re-reads the list, never du or git', (
    tester,
  ) async {
    final runner = _Runner();
    var listReads = 0;
    await _pump(
      tester,
      runner,
      more: [
        workspaceProjectsProvider.overrideWith((ref) async {
          listReads++;
          return kFakeProjects;
        }),
      ],
    );
    final reads = listReads;
    final du = runner.du;
    final status = runner.status;
    expect(du, greaterThan(0));
    expect(status, greaterThan(0));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await _settle(tester);

    expect(listReads, reads + 1, reason: 'the list was read again');
    expect(runner.du, du, reason: 'no du on a return to the window');
    expect(runner.status, status, reason: 'no git on a return to the window');

    // «Rileggi» is the one that measures and reads git again.
    await tester.tap(findTooltip('Rileggi le cartelle dei progetti'));
    await _settle(tester);
    expect(runner.du, greaterThan(du));
    expect(runner.status, greaterThan(status));
    await _drain(tester);
  });

  testWidgets('below 400 px the toolbar keeps search and the count; the rest '
      'is under ⋯', (tester) async {
    await _pump(tester, _Runner(), width: 360);

    expect(find.widgetWithText(TextField, 'Cerca'), findsOneWidget);
    expect(find.text('2 progetti'), findsOneWidget);
    expect(findTooltip('Rileggi le cartelle dei progetti'), findsNothing);
    expect(find.text('Lista'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(findTooltip('Altre azioni sui progetti'));
    await tester.pumpAndSettle();
    for (final item in [
      'Griglia',
      'Ordina: Nome',
      'Compatta',
      'Rileggi le cartelle dei progetti',
      'Nuovo progetto',
      'Cartelle dei progetti',
    ]) {
      expect(find.text(item), findsOneWidget, reason: item);
    }
    await tester.tap(find.text('Lista'));
    await tester.pumpAndSettle();
    expect(_tileConfig(tester)['view'], 'list');
    expect(find.byType(ProjectRow), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await _drain(tester);
  });

  testWidgets('the detached window: defaults, saves nothing, no create or '
      'folder buttons, no activity', (tester) async {
    var queueBuilt = 0;
    // Any read or write of the board's layout builds its controller first:
    // the window keeps its choices to itself, so this stays at zero.
    var boardBuilt = 0;
    await _pump(
      tester,
      _Runner(),
      child: const SingleChildScrollView(
        child: ProjectsPanel(detachable: false),
      ),
      more: [
        backgroundAgentQueueProvider.overrideWith((ref) {
          queueBuilt++;
          return memAgentQueue();
        }),
        boardControllerProvider.overrideWith((ref) {
          boardBuilt++;
          return BoardController(available: ref.read(boardTileTypeIdsProvider));
        }),
      ],
    );

    expect(find.text('rete7'), findsOneWidget);
    expect(find.byType(ProjectCard), findsNWidgets(2));
    expect(findTooltip('Nuovo progetto'), findsNothing);
    expect(findTooltip('Cartelle dei progetti'), findsNothing);
    expect(find.text('aperto ieri'), findsNothing);
    expect(find.text('passata'), findsNothing);
    expect(find.text('5.0 MB'), findsOneWidget);
    expect(find.text('2 modifiche'), findsOneWidget);
    expect(queueBuilt, 0);

    await tester.tap(find.text('Lista'));
    await _settle(tester);
    // The window switched to rows on its own state …
    expect(find.byType(ProjectRow), findsNWidgets(2));
    expect(find.byType(ProjectCard), findsNothing);
    // … and the board's layout was never read nor written.
    expect(boardBuilt, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(BoardController.storageKey), isNull);
    expect(queueBuilt, 0);
    await _drain(tester);
  });

  // Real text metrics (the fonts the PNG harness draws with): whether a fact
  // fits on a card is a question of glyph widths, which the box glyphs of
  // the test font do not answer.
  group('with the fonts the app draws with', () {
    setUpAll(loadDashboardPngFonts);

    testWidgets('a card says logo, name, kind, description, activity, '
        'changes, ahead, size and verdict', (tester) async {
      await _pump(tester, _Runner());

      final card = _cardOf('/ws/rete7');
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.byType(ProjectLogo)),
        findsOneWidget,
      );
      for (final text in [
        'rete7',
        'Flutter',
        'Gioco 2D in Flutter',
        'aperto ieri',
        '2 modifiche',
        '↑ 2',
        '5.0 MB',
        'passata',
      ]) {
        _expectInside(tester, card, text);
      }

      // The other card: no changes known, nothing to push, no run, no visit.
      final other = _cardOf('/ws/arborurbano');
      _expectInside(tester, other, '1.0 MB');
      _expectInside(tester, other, 'Dart');
      expect(
        find.descendant(of: other, matching: find.textContaining('↑')),
        findsNothing,
      );
      expect(
        find.descendant(of: other, matching: find.text('passata')),
        findsNothing,
      );
      await _drain(tester);
    });

    for (final size in const [Size(1100, 760), Size(1440, 900)]) {
      final at = '${size.width.toInt()}x${size.height.toInt()}';

      testWidgets('at $at a comfortable card shows every fact inside it, on '
          'two lines, and the kind badge beside a long name', (tester) async {
        final container = await _pumpDashboard(tester, size);
        final card = _cardOf('/ws/rete7');
        if (size.width == 1100) {
          // Four columns of about 250 px: the width the facts were cut at.
          expect(tester.getSize(card).width, inInclusiveRange(240, 260));
        }
        for (final text in [
          'rete7',
          'Flutter',
          'aperto ieri',
          '2 modifiche',
          '↑ 2',
          '5.0 MB',
          'passata',
        ]) {
          _expectInside(tester, card, text);
        }
        // Line A (activity · changes · ahead) above line B (size, verdict).
        final lineA = tester.getCenter(_textIn(card, '2 modifiche')).dy;
        final lineB = tester.getCenter(_textIn(card, '5.0 MB')).dy;
        expect(lineB, greaterThan(lineA + 8));
        for (final text in ['aperto ieri', '↑ 2']) {
          expect(
            tester.getCenter(_textIn(card, text)).dy,
            moreOrLessEquals(lineA, epsilon: 1),
            reason: text,
          );
        }
        expect(
          tester.getCenter(_textIn(card, 'passata')).dy,
          moreOrLessEquals(lineB, epsilon: 1),
        );

        // The long name gives way to its kind, never the other way round.
        final long = _cardOf('/ws/arborurbano');
        _expectInside(tester, long, 'Dart');
        _expectInside(tester, long, 'arborurbano');
        expect(tester.takeException(), isNull);
        await _drainDashboard(tester, container);
      });

      testWidgets('at $at a compact card keeps one line, by priority: '
          'verdict, size, changes, ↑ N, activity; the rest is not built', (
        tester,
      ) async {
        final container = await _pumpDashboard(
          tester,
          size,
          density: 'compact',
        );
        final card = _cardOf('/ws/rete7');
        expect(tester.getSize(card).height, 88);
        _expectInside(tester, card, 'Flutter');

        // Highest priority first: what is shown is a prefix of this list,
        // each shown fact inside the card, each hidden one not in the tree.
        const priority = [
          'passata',
          '5.0 MB',
          '2 modifiche',
          '↑ 2',
          'aperto ieri',
        ];
        final shown = [
          for (final text in priority)
            if (_textIn(card, text).evaluate().isNotEmpty) text,
        ];
        expect(shown, priority.take(shown.length).toList());
        expect(shown, containsAll(['passata', '5.0 MB']));
        for (final text in shown) {
          _expectInside(tester, card, text);
        }
        for (final text in priority.skip(shown.length)) {
          expect(_textIn(card, text), findsNothing, reason: text);
        }
        if (size.width == 1100) {
          // About 250 px is not room for all five: the activity goes.
          expect(shown, isNot(contains('aperto ieri')));
        }
        // One line: every shown fact on the same middle.
        final middle = tester.getCenter(_textIn(card, shown.first)).dy;
        for (final text in shown) {
          expect(
            tester.getCenter(_textIn(card, text)).dy,
            moreOrLessEquals(middle, epsilon: 1),
            reason: text,
          );
        }
        expect(tester.takeException(), isNull);
        await _drainDashboard(tester, container);
      });
    }
  }, skip: _realFonts ? null : 'needs the Ubuntu and DejaVu Sans Mono fonts');

  testWidgets('with no project yet, a card opens the way already on it', (
    tester,
  ) async {
    await _pump(tester, _Runner(), projects: const []);

    expect(find.text('Cosa vuoi creare? Scegli da dove partire.'), findsOne);
    // «Ultimo progetto» is on this board and invites already: one large
    // button, not two. And nothing to search or sort.
    expect(find.byType(FirstProjectInvite), findsNothing);
    expect(find.byType(NewProjectButton), findsNothing);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byKey(const ValueKey('projects.start.reel')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final wizard = tester.widget<NewProjectWizard>(
      find.byType(NewProjectWizard),
    );
    expect(wizard.outcome?.id, 'reel');
  });

  testWidgets('with no project and no «Ultimo progetto» on the board, the '
      'invite is here', (tester) async {
    await _pump(tester, _Runner(), projects: const []);
    _container(
      tester,
    ).read(boardControllerProvider.notifier).remove('lastProject');
    await _settle(tester);

    expect(find.byType(FirstProjectInvite), findsOneWidget);
    expect(find.byType(NewProjectButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('while the first project is made, one row says so and no '
      'button asks for another', (tester) async {
    await _pump(
      tester,
      _Runner(),
      projects: const [],
      child: ProjectsView(
        config: ProjectsViewConfig.defaults,
        onConfig: (_) {},
      ),
      more: [projectCreationProvider.overrideWith((ref) => MakingProject())],
    );

    expect(find.byKey(const ValueKey('np.ghost')), findsOneWidget);
    expect(find.byType(NewProjectButton), findsNothing);
    expect(find.byKey(const ValueKey('projects.start.reel')), findsOneWidget);
    await _drain(tester);
  });

  testWidgets('the detached window, where nothing is created, keeps only the '
      'words', (tester) async {
    await _pump(
      tester,
      _Runner(),
      projects: const [],
      child: ProjectsView(
        config: ProjectsViewConfig.defaults,
        onConfig: (_) {},
        detachable: false,
      ),
    );

    expect(
      find.text('Nessun progetto ancora: creane uno (Ctrl+N)'),
      findsOneWidget,
    );
    expect(findTooltip('Rileggi le cartelle dei progetti'), findsOneWidget);
    expect(find.byType(FirstProjectInvite), findsNothing);
    expect(find.byKey(const ValueKey('projects.start.reel')), findsNothing);
  });

  for (final (width, rows) in [(1400.0, 1), (600.0, 2), (330.0, 3)]) {
    testWidgets('the six things to start from fill the place at $width: '
        '$rows ${rows == 1 ? 'row' : 'rows'}', (tester) async {
      await _pump(tester, _Runner(), projects: const [], width: width);

      final cards = [
        for (final id in [
          'reel',
          'post',
          'logo',
          'site',
          'telegram-bot',
          'free',
        ])
          tester.getRect(find.byKey(ValueKey('projects.start.$id'))),
      ];
      expect({for (final c in cards) c.top}, hasLength(rows));
      expect({for (final c in cards) c.width}, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a project of files shows what it makes, and its last picture', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('cover');
    addTearDown(() => dir.deleteSync(recursive: true));
    final picture = File('${dir.path}/uno.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9Q'
          'DwADhgGAWjR9awAAAABJRU5ErkJggg==',
        ),
      );
    final reel = WorkspaceProject(
      name: 'colazione',
      path: '/ws/colazione',
      hasLib: false,
      kind: ProjectKind.generic,
      outcome: outcomeById('reel'),
      madeOfFiles: true,
    );
    await _pump(
      tester,
      _Runner(),
      projects: [reel, ...kFakeProjects],
      more: [
        projectCoverProvider.overrideWith(
          (ref, path) async => path == reel.path
              ? (path: picture.path, modified: DateTime(2026, 10, 26))
              : null,
        ),
      ],
    );

    final card = find.byKey(const ValueKey('/ws/colazione'));
    expect(
      find.descendant(of: card, matching: find.text('Reel o storia')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image is ResizeImage &&
              ((w.image as ResizeImage).imageProvider as FileImage).file.path ==
                  picture.path,
        ),
      ),
      findsOneWidget,
    );
    // One of code keeps its stack, and never looks for a picture.
    expect(find.text('Flutter'), findsOneWidget);
  });

  group('the card of a project of files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('reel_card'));
    tearDown(() => dir.deleteSync(recursive: true));

    WorkspaceProject reel() => WorkspaceProject(
      name: 'caffe_del_mattino',
      givenTitle: ProjectManifest.load(dir.path)?.title,
      path: dir.path,
      hasLib: false,
      kind: ProjectKind.generic,
      outcome: outcomeById('reel'),
      madeOfFiles: true,
    );

    Finder inCard(Finder what) =>
        find.descendant(of: find.byKey(ValueKey(dir.path)), matching: what);

    void manifest() => const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      shape: RunShape.oneShot,
      run: 'node flusso3d.mjs video',
      outcome: 'reel',
      title: 'Caffè del mattino',
    ).save(dir.path);

    testWidgets('the whole name over what it makes; no start, no changes', (
      tester,
    ) async {
      manifest();
      await _pump(tester, _Runner(), projects: [reel()], width: 330);
      final name = tester.getRect(inCard(find.text('Caffè del mattino')));
      final what = tester.getRect(inCard(find.text('Reel o storia')));
      expect(what.top, greaterThanOrEqualTo(name.bottom - 1));
      // Not cut: as wide as the words are.
      expect(name.width, greaterThan(100));
      expect(inCard(find.byIcon(AppIcons.play)), findsNothing);
      expect(inCard(find.textContaining('modific')), findsNothing);
      await _drain(tester);
    });

    testWidgets('«Cambia nome» changes the name, not the folder', (
      tester,
    ) async {
      manifest();
      await _pump(tester, _Runner(), projects: [reel()]);
      await tester.tap(inCard(find.byIcon(AppIcons.moreHorizontal)));
      await tester.pumpAndSettle();
      expect(find.text('Grafo del codice'), findsNothing);
      await tester.tap(find.text('Cambia nome'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('project.rename.name'));
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Caffè del mattino',
      );
      FilledButton save() => tester.widget<FilledButton>(
        find.descendant(
          of: find.byKey(const ValueKey('project.rename.save')),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.enterText(field, '   ');
      await tester.pump();
      expect(save().onPressed, isNull);
      await tester.enterText(field, 'Buongiorno');
      await tester.pump();
      save().onPressed!();
      await tester.pumpAndSettle();
      final saved = ProjectManifest.load(dir.path)!;
      expect(saved.title, 'Buongiorno');
      expect(saved.run, 'node flusso3d.mjs video');
      expect(dir.existsSync(), isTrue);
      await _drain(tester);
    });

    testWidgets('no manifest, no place for a name', (tester) async {
      await _pump(tester, _Runner(), projects: [reel()]);
      await tester.tap(inCard(find.byIcon(AppIcons.moreHorizontal)));
      await tester.pumpAndSettle();
      expect(find.text('Cambia nome'), findsNothing);
      await _drain(tester);
    });
  });

  testWidgets('code made from the gallery is called by what it makes, with '
      'its stack beside; an empty project by its stack only', (tester) async {
    WorkspaceProject made(String id, String name) => WorkspaceProject(
      name: name,
      path: '/ws/$name',
      hasLib: false,
      kind: ProjectKind.node,
      outcome: outcomeById(id),
    );
    await _pump(
      tester,
      _Runner(),
      projects: [made('telegram-bot', 'prenotazioni'), made('blank', 'vuoto')],
    );
    Finder inCard(String name, Finder what) =>
        find.descendant(of: find.byKey(ValueKey('/ws/$name')), matching: what);
    expect(
      inCard('prenotazioni', find.text('Bot Telegram · Node')),
      findsOneWidget,
    );
    expect(inCard('prenotazioni', find.byType(OutcomeArtView)), findsOneWidget);
    expect(inCard('vuoto', find.text('Node')), findsOneWidget);
    expect(inCard('vuoto', find.byType(OutcomeArtView)), findsNothing);

    // In the list it has a column of its own, wide enough to read it.
    await tester.tap(find.text('Lista'));
    await _settle(tester);
    final what = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: inCard('prenotazioni', find.text('Bot Telegram')),
        matching: find.byType(RichText),
      ),
    );
    expect(what.didExceedMaxLines, isFalse);
    await _drain(tester);
  });
}
