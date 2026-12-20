import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_mcp_transport.dart';

// Craft suite spec «C — MCP» 4: the chat runner takes its snapshot of the
// MCP tool catalogue when it is built (buildOllamaChat's extraTools). It is
// built again when servers finish connecting or their catalogue changes —
// and only then, so a task keeps its runner and a settings save that
// leaves the tools as they were rebuilds nothing.

/// The model, under the transport: answers «Fatto.» and keeps the tools
/// each call offered.
class _Model extends OllamaService {
  final offered = <List<Map<String, dynamic>>?>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    offered.add(tools);
    return 'Fatto.';
  }
}

Set<String> _mcpNames(List<Map<String, dynamic>>? schemas) => {
  for (final s in schemas ?? const <Map<String, dynamic>>[])
    if (McpRegistry.handles((s['function'] as Map)['name'] as String))
      (s['function'] as Map)['name'] as String,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory project;
  late List<String> spawned;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('mcp_runner_catalogue');
    spawned = [];
  });
  tearDown(() {
    if (project.existsSync()) project.deleteSync(recursive: true);
  });

  /// The app's providers, fakes only at the edges: the model, the decision
  /// engine, and the MCP processes (each server offers `echo`).
  ProviderContainer app(_Model llm) {
    final c = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        ollamaServiceProvider.overrideWithValue(llm),
        activeProjectProvider.overrideWith((ref) => project.path),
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
    addTearDown(c.dispose);
    return c;
  }

  Future<void> setServers(
    ProviderContainer c,
    List<McpServerConfig> servers,
  ) async {
    await c
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          c.read(extendedSettingsProvider).copyWith(mcpServers: servers),
        );
    await c.read(mcpConnectionProvider.future);
  }

  test('nothing configured: the connection settling leaves the runner the '
      'chat already has', () async {
    final c = app(_Model());
    final runner = c.read(agentRunnerProvider);

    await c.read(mcpConnectionProvider.future);

    expect(c.read(agentRunnerProvider), same(runner));
  });

  test('a server that finishes connecting reaches the runner: a new one, '
      'and its model is offered the server\'s tools', () async {
    final llm = _Model();
    final c = app(llm);
    final before = c.read(agentRunnerProvider);
    await c.read(mcpConnectionProvider.future);

    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true'),
    ]);

    expect(spawned, ['fake']);
    final after = c.read(agentRunnerProvider);
    expect(after, isNot(same(before)));
    await after.run('ciao');
    expect(_mcpNames(llm.offered.last), {'mcp__fake__echo'});
  });

  test('a save that leaves the catalogue as it was (trust) keeps the '
      'runner, which reads trust live from the registry', () async {
    final c = app(_Model());
    c.read(agentRunnerProvider);
    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true'),
    ]);
    final runner = c.read(agentRunnerProvider);

    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true', trusted: true),
    ]);

    expect(c.read(agentRunnerProvider), same(runner));
    expect(runner.executor.mcpRegistry!.isTrusted('mcp__fake__echo'), isTrue);
    // The same process the whole time: the registry kept it on a trust
    // change instead of restarting it.
    expect(spawned, ['fake']);
  });

  test('a server removed: the next runner drops its tools', () async {
    final llm = _Model();
    final c = app(llm);
    c.read(agentRunnerProvider);
    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true'),
    ]);
    final runner = c.read(agentRunnerProvider);

    await setServers(c, const []);

    final after = c.read(agentRunnerProvider);
    expect(after, isNot(same(runner)));
    await after.run('ciao');
    expect(_mcpNames(llm.offered.last), isEmpty);
  });
}
