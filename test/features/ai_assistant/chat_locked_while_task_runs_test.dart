import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart'
    show kDefaultChatSessionId;
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_menu.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// Mentre un compito agente lavora, i comandi che sostituirebbero la sua
/// chat (modalità, conversazione) sono spenti: cambiarli lo staccava.
void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('locked_while_running');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<Override> overrides() => [
    extendedSettingsProvider.overrideWith(
      (ref) => _SeedSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
    ),
    llmAvailabilityProvider.overrideWith((ref) async => true),
    llmAvailabilityRefreshProvider.overrideWithValue(const Duration(days: 1)),
    backendStatusProvider.overrideWith(
      (ref) async => (primary: true, fallback: true),
    ),
    activeBackendUrlProvider.overrideWith((ref) => null),
    chatSessionsDirProvider.overrideWithValue(() async => dir),
    jarvisPresenceProvider.overrideWithValue(
      const JarvisPresence(
        mood: JarvisMood.idle,
        line: 'In ascolto',
        queued: 0,
        running: 0,
      ),
    ),
  ];

  /// Il pannello avvia timer periodici (telemetria, presenza): l'albero va
  /// tolto e il contenitore chiuso DENTRO il test, prima che il binding
  /// controlli i timer rimasti.
  Future<void> teardown(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    c.dispose();
  }

  Future<ProviderContainer> pump(WidgetTester tester, Widget child) async {
    final container = ProviderContainer(overrides: overrides());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return container;
  }

  testWidgets('the mode chips do nothing while a task runs', (tester) async {
    final container = await pump(tester, const AiChatPanel());
    container.read(chatTasksInFlightProvider.notifier).state = 1;
    await tester.pump();

    await tester.tap(find.byIcon(Icons.map_outlined));
    await tester.pump();
    expect(container.read(agentModeProvider), AgentMode.agent);

    container.read(chatTasksInFlightProvider.notifier).state = 0;
    await tester.pump();
    await tester.tap(find.byIcon(Icons.map_outlined));
    await tester.pump();
    expect(container.read(agentModeProvider), AgentMode.plan);
    await teardown(tester, container);
  });

  testWidgets('a conversation brings back the mode chosen in it', (
    tester,
  ) async {
    final container = await pump(tester, const AiChatPanel());
    final sessions = container.read(chatSessionsProvider(null).notifier);
    await tester.runAsync(() => sessions.ready);

    await tester.tap(find.byIcon(Icons.map_outlined));
    await tester.pump();
    await tester.runAsync(() => sessions.newSession());
    await tester.pump();
    expect(
      container.read(agentModeProvider),
      AgentMode.plan,
      reason: 'a new conversation keeps the current mode',
    );
    await tester.tap(find.byIcon(Icons.bolt));
    await tester.pump();

    await tester.runAsync(() => sessions.select(kDefaultChatSessionId));
    await tester.pump();
    expect(container.read(agentModeProvider), AgentMode.plan);
    await teardown(tester, container);
  });

  testWidgets('the sessions menu does not open while a task runs', (
    tester,
  ) async {
    final container = await pump(tester, const ChatSessionsMenu());
    container.read(chatTasksInFlightProvider.notifier).state = 1;
    await tester.pump();

    await tester.tap(find.byType(ChatSessionsMenu));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Nuova chat'), findsNothing);
    await teardown(tester, container);
  });

  testWidgets('«Nuova chat» in the sidebar is off while a task runs', (
    tester,
  ) async {
    final container = await pump(tester, const ChatSessionsSidebar());
    container.read(chatTasksInFlightProvider.notifier).state = 1;
    await tester.pump();

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Nuova chat'),
    );
    expect(button.onPressed, isNull);
    await teardown(tester, container);
  });

  testWidgets('a pending scope says where the chat is staying', (tester) async {
    final container = await pump(tester, const AiChatPanel());
    final gate = ChatScopeGate.read(container.read);
    gate.scope.state = '/p/rete7';
    gate.taskStarted();
    gate.request(null);
    await tester.pump();

    expect(
      find.textContaining('la chat resta lì finché il compito non finisce'),
      findsOneWidget,
    );
    gate.taskEnded();
    await tester.pump();
    expect(
      find.textContaining('la chat resta lì finché il compito non finisce'),
      findsNothing,
    );
    await teardown(tester, container);
  });

  testWidgets('waiting for the engine, Ferma says so and counts down', (
    tester,
  ) async {
    var stopped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StopTaskButton(
            waitUntil: DateTime.now().add(const Duration(seconds: 75)),
            onStop: () => stopped++,
          ),
        ),
      ),
    );
    expect(
      find.textContaining('Ferma (in attesa del motore · 1:1'),
      findsOneWidget,
    );
    await tester.tap(find.byType(StopTaskButton));
    expect(stopped, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: StopTaskButton(onStop: () => stopped++)),
      ),
    );
    expect(find.text('Ferma il compito'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
