import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_engine_pill.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/projects_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart' show NoIdentityService, projectProcessOverrides;

import '../../support/find_tooltip.dart';
import '../../support/git_runner_fakes.dart';

void main() {
  testWidgets('ProjectsPanel lists built apps and opens a detail sheet', (
    tester,
  ) async {
    // The detail screen embeds the live assistant — give it a desktop surface
    // and silence its background pollers so the test is deterministic.
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectProcessOverrides(),
          projectActivityProvider.overrideWithValue(const {}),
          agentRunsProvider.overrideWithValue(const []),
          workspaceProjectsProvider.overrideWith(
            (ref) async => const [
              WorkspaceProject(
                name: 'rainbow_arc',
                path: '/ws/rainbow_arc',
                description: 'A rainbow demo',
                hasLib: true,
              ),
            ],
          ),
          projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
          projectGitRunnerProvider.overrideWithValue(
            gitAnswering((cmd) async => ''),
          ),
          projectCanRunCheckProvider.overrideWithValue((_) => false),
          projectIdentityServiceProvider.overrideWithValue(
            const NoIdentityService(),
          ),
          ollamaAvailabilityProvider.overrideWith((ref) => false),
          inferenceTelemetryProvider.overrideWith(
            (ref) => InferenceTelemetryNotifier(
              ref.watch(inferenceTelemetryServiceProvider),
              pollInterval: null,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ProjectsPanel())),
      ),
    );
    await tester.pumpAndSettle();

    // Il pannello nasce chiuso senza un progetto attivo: si apre.
    expect(find.text('Progetti'), findsOneWidget);
    await tester.tap(find.text('Progetti'));
    await tester.pumpAndSettle();
    expect(find.text('PROGETTI'), findsOneWidget);
    expect(find.text('rainbow_arc'), findsOneWidget);

    await tester.tap(find.text('rainbow_arc'));
    // Not pumpAndSettle: the assistant's ambient glow animation never settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Navigates to the rich project detail screen with the assistant embedded
    // as the primary panel and the source map in the context rail.
    expect(find.text('MAPPA DEL CODICE'), findsOneWidget);
    expect(find.byType(ChatEnginePill), findsOneWidget);
  });

  testWidgets('ProjectsPanel shows an empty state with no apps', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectProcessOverrides(),
          projectActivityProvider.overrideWithValue(const {}),
          agentRunsProvider.overrideWithValue(const []),
          workspaceProjectsProvider.overrideWith((ref) async => const []),
        ],
        // Its real place scrolls (the detached window's list).
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ProjectsPanel())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Progetti'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Cosa vuoi creare?'), findsOneWidget);
    // Header actions are real touch targets, not 28px dots.
    for (final tip in [
      'Nuovo progetto · Ctrl+N',
      'Cartelle dei progetti',
      'Rileggi le cartelle dei progetti',
    ]) {
      final size = tester.getSize(findTooltip(tip).first);
      expect(size.width, greaterThanOrEqualTo(40), reason: tip);
    }
    // The empty state offers the way out, not only a sentence: a few things
    // to make, and the button in the place it keeps.
    expect(find.byType(NewProjectButton), findsOneWidget);
    expect(find.byKey(const ValueKey('projects.start.reel')), findsOneWidget);
    expect(find.byKey(const ValueKey('projects.start.free')), findsOneWidget);
  });
}
