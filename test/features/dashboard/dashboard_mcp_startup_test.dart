import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_assistant/fake_mcp_transport.dart';
import 'dashboard_fakes.dart';

// Craft suite spec «C — MCP» 4: the MCP servers connect when the app
// starts, not when Settings → AI → «Server MCP» is first built. The shell
// is the one widget alive on every tab, so it holds the connection.

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the shell connects the configured MCP servers at startup, '
      'with Settings never opened', (tester) async {
    final spawned = <String>[];
    final container = ProviderContainer(
      overrides: [
        ...projectOverrides(),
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
        mcpRegistryProvider.overrideWith((ref) {
          final registry = McpRegistry(
            connect: (config) async {
              spawned.add(config.name);
              return McpClient(
                config: config,
                transport: FakeMcpTransport.offering(const ['echo']),
              );
            },
          );
          ref.onDispose(registry.disposeAll);
          return registry;
        }),
      ],
    );
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          const ExtendedAppSettings(
            mcpServers: [McpServerConfig(name: 'fake', command: '/bin/true')],
          ),
        );
    // Saved, and nobody holds the connection yet: nothing spawned.
    expect(spawned, isEmpty);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    // The handshake and the tool list answer in microtasks.
    await tester.pump();
    await tester.pump();

    expect(spawned, ['fake']);
    expect(container.read(mcpRegistryProvider).connectedServers, ['fake']);
    expect(
      container
          .read(mcpRegistryProvider)
          .toolSchemas
          .map((s) => (s['function'] as Map)['name']),
      ['mcp__fake__echo'],
    );

    // Dispose inside the body: the binding checks for pending timers
    // before tearDown callbacks run.
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 3));
  });
}
