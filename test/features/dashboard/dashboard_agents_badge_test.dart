import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/bar/app_rail.dart';
import 'package:brainiac_plus/core/widgets/bar/island_menu.dart';
import 'package:brainiac_plus/core/widgets/bar/rail_frame.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/services/composition_dispatch.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/docked_composer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_menu.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';

import 'dashboard_fakes.dart';

import '../../support/engine_control_fakes.dart';
import '../settings/images_fakes.dart' show deckReads, imageFakes;
import '../../support/find_tooltip.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  testWidgets('shell shows the agents badge when a task is active and tap '
      'opens the panel', (tester) async {
    // A queue with one task blocked mid-run, so activeCount stays > 0.
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await gate.future;
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 0,
            );
          },
    );
    queue.enqueue('long running task');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectOverrides(),
          backgroundAgentQueueProvider.overrideWith((ref) => queue),
        ],
        child: BarHost(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DashboardScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Il numero sta sul Binario, le parole anche nell'Isola; il fondo dello
    // schermo è del composer.
    expect(find.byType(DockedComposer), findsOneWidget);
    expect(find.text('1 agente al lavoro'), findsOneWidget);
    expect(findTooltip('1 agente al lavoro'), findsOneWidget);
    // Busy: the Core turns, so work is visible at a glance.
    expect(tester.widget<CoreBall>(find.byType(CoreBall)).working, isTrue);
    await tester.tap(findTooltip('1 agente al lavoro'));
    // Bounded pumps instead of pumpAndSettle: the running task's spinner (and
    // the HUD) animate forever, so the tree never fully settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);

    gate.complete();
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'the conversation opens in the middle of the window, and closing it '
    'puts the cursor back in the dashboard composer (desktop)',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          ...projectOverrides(),
          // A disabled field cannot hold focus: the model must be reachable.
          composerGateProvider.overrideWithValue((
            canCompose: true,
            canSend: true,
          )),
          backgroundAgentQueueProvider.overrideWith(
            (ref) => BackgroundAgentQueue(
              store: _MemStore(),
              run:
                  (
                    task, {
                    required onStep,
                    required shouldContinue,
                    required signal,
                    required onTeamProgress,
                  }) async => const AgentRunResult(
                    steps: [],
                    completed: true,
                    iterations: 0,
                  ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: BarHost(
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const DashboardScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      Finder place(String name) =>
          find.descendant(of: find.byType(AppRail), matching: find.text(name));

      await tester.tap(place('Chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // The conversation takes the middle of the window — no bottom sheet —
      // and the dashboard composer steps aside for the chat's own.
      expect(find.byType(ChatWorkspace), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(DockedComposer), findsNothing);
      // Wide window: the conversations sit in a column, so the chat header
      // does not repeat them in a menu.
      expect(find.byType(ChatSessionsSidebar), findsOneWidget);
      expect(find.byType(ChatSessionsMenu), findsNothing);

      await tester.tap(place('Plancia'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ChatWorkspace), findsNothing);
      expect(container.read(dockedComposerFocusProvider).hasFocus, isTrue);

      // Esc closes it too.
      await tester.tap(place('Chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ChatWorkspace), findsNothing);

      // Dispose inside the body: the binding checks for pending timers
      // before tearDown callbacks run.
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await tester.pump(const Duration(minutes: 3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('le scorciatoie valgono anche sulle Impostazioni: Ctrl+B apre '
      'il menu da li\u0300, dove prima erano tasti morti perche\u0301 le '
      'associazioni vivevano dentro la plancia', (tester) async {
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async =>
              const AgentRunResult(steps: [], completed: true, iterations: 0),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectOverrides(),
          backgroundAgentQueueProvider.overrideWith((ref) => queue),
          // Le Impostazioni si aprono sulla scheda AI, la cui sezione
          // «Ricerca» sonda SearXNG quando si apre: qui il sondaggio è
          // finto. `nlm` (l'account Google dell'utente) lo interroga solo il
          // pulsante «Controlla NotebookLM», mai la build: il client finto
          // è una rete di sicurezza, perché un test non lo tocchi per sbaglio.
          notebookLmClientProvider.overrideWithValue(NotebookLmClient()),
          searxngProbeProvider.overrideWithValue((_) async => false),
          // Le Impostazioni si aprono su Motore: l'unità di Ollama e il suo
          // servizio finti, niente systemctl, pkexec o /proc veri.
          ...engineMachineFakes(unit: OllamaUnit.missing),
          // Il motore delle immagini: niente docker né ComfyUI.
          ...imageFakes(deck: deckReads()),
          // «Modelli di Ollama» offre i consigliati e il catalogo: nessuno,
          // senza giudicare questa macchina.
          recommendedModelsProvider.overrideWith((ref) async => const []),
          allRatedModelsProvider.overrideWith((ref) async => const []),
        ],
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    await tester.pump();

    // Sulle Impostazioni, non sulla plancia.
    await NavigationService().navigateToTab(
      tester.element(find.byType(DashboardScreen)),
      NavigationService.tabSettings,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ModernSettingsScreen), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.byType(IslandMenu), findsOneWidget);
  });
}
