import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../craft_apps/craft_window_link.dart' show craftAtWindow;
import '../../settings/providers/extended_settings_provider.dart';
import 'mcp_registry.dart';

/// The app-wide MCP registry.
///
/// Kept alive for the app's lifetime on purpose: each server is a child
/// process, and rebuilding the registry on every settings read would respawn
/// them. It is refreshed explicitly via [mcpConnectionProvider] instead.
final mcpRegistryProvider = Provider<McpRegistry>((ref) {
  final registry = McpRegistry(place: craftAtWindow);
  ref.onDispose(registry.disposeAll);
  return registry;
});

/// Connects every configured server, and reconnects when the configured list
/// changes. Watch it to know when the tool catalogue is ready.
///
/// Never throws: a server that won't start is recorded in
/// [McpRegistry.failures] and the rest carry on, so a broken integration
/// cannot fail the app's startup.
final mcpConnectionProvider = FutureProvider<McpRegistry>((ref) async {
  final registry = ref.watch(mcpRegistryProvider);
  final servers = ref.watch(
    extendedSettingsProvider.select((s) => s.mcpServers),
  );
  await registry.connectAll(servers);
  return registry;
});

/// The MCP tool catalogue as the model receives it, as one comparable
/// value. The chat runner watches the connection through it
/// (`mcpConnectionProvider.select(mcpCatalogueKey)`): its snapshot of
/// [McpRegistry.toolSchemas] is retaken when servers finish connecting or
/// their catalogue changes, not on every loading/done flip. A save that
/// leaves the tools as they were (a trust toggle: trust is read live from
/// the registry) rebuilds nothing.
String mcpCatalogueKey(AsyncValue<McpRegistry> connection) =>
    jsonEncode(connection.valueOrNull?.toolSchemas ?? const []);

/// How many tools the configured servers contribute, for a settings summary.
final mcpToolCountProvider = Provider<int>((ref) {
  final connection = ref.watch(mcpConnectionProvider);
  return connection.maybeWhen(
    data: (registry) => registry.toolSchemas.length,
    orElse: () => 0,
  );
});
