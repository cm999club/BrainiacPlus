import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view_config.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/project_roots_sheet.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/projects_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart' show NoIdentityService, projectProcessOverrides;

import '../../support/find_tooltip.dart';

/// Uno scanner che conta le letture e restituisce quello che c'è ORA.
class CountingScanner implements WorkspaceScanner {
  CountingScanner(this.projects);

  List<WorkspaceProject> projects;
  int scans = 0;

  @override
  List<String> get roots => const [];

  @override
  Future<List<WorkspaceProject>> scan() async {
    scans++;
    return projects;
  }
}

void main() {
  testWidgets('il pulsante rilegge la cartella dei progetti', (tester) async {
    final scanner = CountingScanner([
      WorkspaceProject(name: 'primo', path: '/tmp/primo', hasLib: true),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectProcessOverrides(),
          projectActivityProvider.overrideWithValue(const {}),
          agentRunsProvider.overrideWithValue(const []),
          workspaceScannerProvider.overrideWithValue(scanner),
          // A card asks the disk whether its project can run and for its
          // logo; this test is about the list, so no folder is read.
          projectCanRunCheckProvider.overrideWithValue((_) => false),
          projectIdentityServiceProvider.overrideWithValue(
            const NoIdentityService(),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ProjectsPanel())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(scanner.scans, 1);
    // Il pannello nasce chiuso senza un progetto attivo.
    await tester.tap(find.text('Progetti'));
    await tester.pumpAndSettle();
    expect(find.text('primo'), findsOneWidget);

    // Un progetto creato dopo l'avvio: prima non compariva fino al riavvio
    // dell'app, perché la scansione avveniva una volta sola per processo.
    scanner.projects = [
      WorkspaceProject(name: 'primo', path: '/tmp/primo', hasLib: true),
      WorkspaceProject(name: 'nuovo', path: '/tmp/nuovo', hasLib: true),
    ];

    await tester.tap(findTooltip('Rileggi le cartelle dei progetti'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(scanner.scans, 2);
    expect(find.text('nuovo'), findsOneWidget);
    // The new card asked whether its project can run, in a Timer event: let
    // it land, or the test ends with a timer pending.
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('narrow: the count stays, the rest folds into ⋯, and its '
      '«Rileggi» rereads the list', (tester) async {
    final scanner = CountingScanner([
      WorkspaceProject(name: 'primo', path: '/tmp/primo', hasLib: true),
    ]);
    // Tall enough for the whole ⋯ menu: every view choice is an entry.
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectProcessOverrides(),
          projectActivityProvider.overrideWithValue(const {}),
          agentRunsProvider.overrideWithValue(const []),
          workspaceScannerProvider.overrideWithValue(scanner),
          projectIdentityServiceProvider.overrideWithValue(
            const NoIdentityService(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 360,
                height: 400,
                child: ProjectsView(
                  config: ProjectsViewConfig.defaults,
                  onConfig: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('1 progetto'), findsOneWidget);
    expect(findTooltip('Nuovo progetto'), findsNothing);
    expect(findTooltip('Rileggi le cartelle dei progetti'), findsNothing);
    expect(scanner.scans, 1);

    await tester.tap(findTooltip('Altre azioni sui progetti'));
    await tester.pumpAndSettle();
    expect(find.text('Nuovo progetto'), findsOneWidget);
    expect(find.text('Cartelle dei progetti'), findsOneWidget);

    await tester.tap(find.text('Rileggi le cartelle dei progetti'));
    await tester.pumpAndSettle();
    expect(scanner.scans, 2);

    // An entry of the menu does what its button does.
    await tester.tap(findTooltip('Altre azioni sui progetti'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cartelle dei progetti'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ProjectRootsSheet), findsOneWidget);
  });
}
