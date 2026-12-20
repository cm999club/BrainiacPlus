import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/mcp/mcp_registry.dart';
import '../../ai_assistant/mcp/mcp_server_config.dart';
import 'extended_settings_provider.dart';

/// Where one configured MCP server stands, as Settings tells it.
enum McpHealth {
  /// Switched off: kept in settings, never launched.
  disabled,

  /// Starting, or the registry is being repopulated.
  connecting,

  /// Did not start, or the handshake failed: [McpServerState.reason] says why.
  failed,

  /// Connected; the model sees every tool it offers.
  connected,

  /// Connected; an allowlist shows the model part of the tools.
  allowed,

  /// Connected, but the allowlist matches no tool: the agent gets nothing.
  noneAllowed,
}

/// One server's state: [health], the tools the model sees out of all the
/// server offers, and the reason of a failure.
class McpServerState {
  final McpHealth health;
  final int shown;
  final int total;
  final String? reason;

  const McpServerState(
    this.health, {
    this.shown = 0,
    this.total = 0,
    this.reason,
  });

  /// What the page counts under «Da controllare»: a server that is on and
  /// gives the agent nothing, for a fault or for its allowlist.
  bool get needsAttention =>
      health == McpHealth.failed || health == McpHealth.noneAllowed;

  @override
  bool operator ==(Object other) =>
      other is McpServerState &&
      other.health == health &&
      other.shown == shown &&
      other.total == total &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(health, shown, total, reason);
}

/// The rule behind every status pill of the MCP page, out of the widgets so
/// the row, the overview and the filter read the same answer.
///
/// Disabled first (a switched-off server is never asked about); then the
/// connection: loading is connecting, a whole failed connection fails every
/// server, and once done a server is a failure, connected with its tools,
/// or — with no record anywhere — still connecting: `connectAll` puts every
/// enabled server in one of the two, and no record means the registry is
/// being repopulated. Before, that read as a red «not connected» and sent
/// the user to debug a healthy server.
McpServerState mcpServerState(
  McpServerConfig server,
  AsyncValue<McpRegistry> connection,
) {
  if (!server.enabled) return const McpServerState(McpHealth.disabled);
  return connection.when(
    loading: () => const McpServerState(McpHealth.connecting),
    error: (e, _) => McpServerState(McpHealth.failed, reason: e.toString()),
    data: (registry) {
      final failure = registry.failures[server.name];
      if (failure != null) {
        return McpServerState(McpHealth.failed, reason: failure);
      }
      final count = registry.toolCountByServer[server.name];
      if (count == null) return const McpServerState(McpHealth.connecting);
      if (server.allowedTools == null) {
        return McpServerState(McpHealth.connected, shown: count, total: count);
      }
      // Con un'allowlist il modello vede solo una parte del server: «4
      // strumenti» taceva gli altri 157, e un'allowlist che non trova nessun
      // nome si leggeva «0 strumenti», verde come un server sano.
      final stats =
          registry.toolStatsByServer[server.name] ??
          (shown: count, total: count);
      // Un server che non offre nessuno strumento: l'allowlist non c'entra.
      if (stats.total == 0) {
        return const McpServerState(McpHealth.connected);
      }
      return McpServerState(
        stats.shown == 0 ? McpHealth.noneAllowed : McpHealth.allowed,
        shown: stats.shown,
        total: stats.total,
      );
    },
  );
}

/// The four numbers at the top of the MCP page.
typedef McpOverview = ({int servers, int active, int tools, int attention});

/// [servers] in numbers: how many, how many switched on, how many tools the
/// agent gets from them (on demand included: it finds them when it needs
/// them), and how many need a look ([McpServerState.needsAttention]).
McpOverview mcpOverview(
  List<McpServerConfig> servers,
  AsyncValue<McpRegistry> connection,
) {
  var active = 0, tools = 0, attention = 0;
  for (final s in servers) {
    if (!s.enabled) continue;
    active++;
    final state = mcpServerState(s, connection);
    tools += state.shown;
    if (state.needsAttention) attention++;
  }
  return (
    servers: servers.length,
    active: active,
    tools: tools,
    attention: attention,
  );
}

/// The filters above the list of servers.
enum McpFilter { all, active, attention, off }

/// Whether [state] of a server belongs under [filter].
bool mcpFilterAdmits(McpFilter filter, McpServerState state) =>
    switch (filter) {
      McpFilter.all => true,
      McpFilter.active => state.health != McpHealth.disabled,
      McpFilter.attention => state.needsAttention,
      McpFilter.off => state.health == McpHealth.disabled,
    };

/// A provider reader: a `WidgetRef.read` or a `ProviderContainer.read`, so
/// an undo can still save after the page that removed the server is gone.
typedef McpRead = T Function<T>(ProviderListenable<T>);

/// Every change the MCP page makes to the list of servers, in one place:
/// the widgets call these and never assemble the list themselves.
///
/// Each one writes the whole list through `extendedSettingsProvider`,
/// whose save the registry follows (`mcpConnectionProvider`): a change to
/// command, arguments or environment restarts that server, any other
/// (switch, trust, allowlist, timeout, hint, on demand) reaches the running
/// one in place.
class McpServersEditor {
  const McpServersEditor(this._read);

  final McpRead _read;

  List<McpServerConfig> get servers =>
      _read(extendedSettingsProvider).mcpServers;

  void save(List<McpServerConfig> servers) {
    final settings = _read(extendedSettingsProvider);
    _read(
      extendedSettingsProvider.notifier,
    ).setSettings(settings.copyWith(mcpServers: servers));
  }

  /// Puts [updated] where the server called [name] is. A rename keeps the
  /// place in the list.
  void replace(String name, McpServerConfig updated) => save([
    for (final s in servers)
      if (s.name == name) updated else s,
  ]);

  /// Appends [added] after the configured servers.
  void add(Iterable<McpServerConfig> added) => save([...servers, ...added]);

  /// Takes the server called [name] out, and returns it with the index it
  /// had, for [undo]; null when there is no such server.
  (int, McpServerConfig)? remove(String name) {
    final now = servers;
    final at = now.indexWhere((s) => s.name == name);
    if (at < 0) return null;
    final removed = now[at];
    save([...now]..removeAt(at));
    final pending = _read(mcpPendingRemovalsProvider);
    _read(mcpPendingRemovalsProvider.notifier).state = (
      gen: pending.gen + 1,
      items: [...pending.items, (at, removed)],
    );
    return (at, removed);
  }

  /// The removals «Annulla» would put back now.
  List<(int, McpServerConfig)> get pendingRemovals =>
      _read(mcpPendingRemovalsProvider).items;

  /// The count of removals, which a SnackBar closing compares to its own to
  /// know whether a later removal replaced it.
  int get removalGeneration => _read(mcpPendingRemovalsProvider).gen;

  /// Forgets the pending removals, unless a removal newer than [gen] came.
  void forgetRemovals(int gen) {
    if (removalGeneration != gen) return;
    _read(mcpPendingRemovalsProvider.notifier).state = (
      gen: gen,
      items: const [],
    );
  }

  /// Puts the removed servers back in the list as it is **now**, not as it
  /// was at the bin: a switch or a trust changed meanwhile on another server
  /// stays. Backwards, because each index holds for the list of the moment
  /// that server left. A server whose name came back meanwhile is skipped.
  void undo() {
    final pending = _read(mcpPendingRemovalsProvider);
    final now = [...servers];
    for (final (index, config) in pending.items.reversed) {
      if (now.any((s) => s.name == config.name)) continue;
      now.insert(index.clamp(0, now.length), config);
    }
    save(now);
    _read(mcpPendingRemovalsProvider.notifier).state = (
      gen: pending.gen,
      items: const [],
    );
  }
}

/// The servers the «Annulla» of the SnackBar in view would put back, each
/// with the index it had. A provider and not a static field: it lives as
/// long as the app's container, like the SnackBar, and does not leak from
/// one test to the next. `gen` grows at every removal, so the closing of a
/// SnackBar replaced by the next one does not empty the count.
final mcpPendingRemovalsProvider =
    StateProvider<({int gen, List<(int, McpServerConfig)> items})>(
      (ref) => (gen: 0, items: const []),
    );
