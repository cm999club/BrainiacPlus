import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../services/outgoing_scrub.dart' show scrubSecretValues;
import '../../craft_apps/craft_mcp.dart' show isCraftServer;
import 'mcp_client.dart';
import 'mcp_http_transport.dart';
import 'mcp_oauth.dart';
import 'mcp_server_config.dart';

/// Prefix that marks a tool as coming from an MCP server rather than from the
/// built-in executor. The double underscore cannot collide with a built-in
/// name (`write_file`, `read_file`, `run`, …) — none contain one.
const String kMcpToolPrefix = 'mcp__';

/// Namespaced tool name the model sees: `mcp__<server>__<tool>`.
String mcpToolName(String serverSlug, String toolName) =>
    '$kMcpToolPrefix${serverSlug}__$toolName';

/// One connected server plus the tools it offered.
class _Connected {
  final McpServerConfig config;
  final McpClient client;
  const _Connected(this.config, this.client);
}

/// Owns every configured MCP server: connects them, aggregates their tools
/// into one namespaced catalogue for the model, and routes calls back.
///
/// **Failure is per-server on purpose.** A broken integration must cost the
/// user that integration, not the whole agent — so a server that won't start
/// is recorded in [failures] and everything else carries on.
class McpRegistry {
  final List<_Connected> _connected = [];
  final Map<String, String> _failures = {};

  /// What the latest [connectAll] asked for: the enabled servers by name.
  ///
  /// Set the moment [connectAll] is called, before its reconcile is even
  /// queued, while [_connected] only changes when a reconcile publishes — and
  /// a reconcile waits on every server it starts, up to its timeout twice
  /// over. So a change that takes something away (trust, a tool, the server
  /// itself) cannot hide behind a slow handshake: everything a caller can
  /// reach has to pass both this and the published entry. Widening waits for
  /// the publish, narrowing does not.
  Map<String, McpServerConfig> _desired = const {};

  /// The reconcile in progress. Each one reads which clients are running, so
  /// two at once would both start the same new server — two processes, and
  /// its tool names twice in the catalogue.
  Future<void> _reconciling = Future<void>.value();

  /// Builds a client for one config. Injectable so tests supply a fake
  /// transport instead of spawning processes.
  final Future<McpClient> Function(McpServerConfig) _connect;

  /// Where a server should do its work now: the same config, or one that
  /// reaches the program's open window. Null = always as configured.
  final Future<McpServerConfig> Function(McpServerConfig)? _place;

  /// How each running client was really launched, when [_place] moved it, and
  /// when it was last used.
  final _launched = Expando<McpServerConfig>();
  final _used = Expando<DateTime>();

  /// A program working out of sight may hold documents nobody saved, so it
  /// moves to its window only before its first call or after this long
  /// without one.
  static const _idle = Duration(minutes: 10);

  McpRegistry({
    Future<McpClient> Function(McpServerConfig)? connect,
    Future<McpServerConfig> Function(McpServerConfig)? place,
  }) : _connect = connect ?? _spawnStdio,
       _place = place;

  static Future<McpClient> _spawnStdio(McpServerConfig config) async {
    final McpTransport transport;
    if (config.isRemote) {
      // Un server remoto: niente processo, una connessione HTTP col token del
      // suo accesso, se la persona l'ha fatto.
      final home = appHomeDir();
      final store = home == null ? null : McpOAuthStore(home);
      final oauth = McpOAuth(http: IoOAuthHttp());
      transport = HttpMcpTransport.forConfig(
        config,
        bearer: store == null
            ? null
            : () => mcpBearerFor(config.url!, store: store, oauth: oauth),
      );
    } else {
      transport = await StdioMcpTransport.spawn(config);
    }
    return McpClient(
      config: config,
      transport: transport,
      // A creative app rendering a page can need more than the default; the
      // user's config says.
      timeout: config.timeout,
    );
  }

  /// Server name → why it isn't available. Surfaced in settings so a
  /// misconfigured server is visible instead of silently absent.
  Map<String, String> get failures => Map.unmodifiable(_failures);

  /// The connected servers the latest settings still want, as the very
  /// process they run. A server they dropped, disabled or now launch
  /// differently (a narrower `--filesystem`, edited args or env) is
  /// unreachable from that moment, though its shutdown and restart wait in
  /// the reconcile queue.
  Iterable<_Connected> get _live => _connected.where(
    (c) => _desired[c.config.name]?.sameProcess(c.config) ?? false,
  );

  /// Names of the servers currently connected.
  List<String> get connectedServers => [for (final c in _live) c.config.name];

  /// Bring the running servers in line with [configs]. Disabled ones are
  /// skipped entirely — they stay in settings without costing a process.
  ///
  /// A reconcile, not a restart: a server still running the same process
  /// (same name, [McpServerConfig.sameProcess], not exited) keeps its client
  /// and only takes the new trust, allowlist, hint and timeout. Servers that
  /// were removed, disabled, renamed or now need another process are shut
  /// down; new ones are connected one at a time, each failure recorded for
  /// that server alone. Calls queue behind each other, but what they take away
  /// (trust, tools, a whole server) is withdrawn right here, not when the
  /// queue reaches them.
  Future<void> connectAll(List<McpServerConfig> configs) {
    _desired = {
      for (final c in configs)
        if (c.enabled) c.name: c,
    };
    final run = _reconciling.then((_) => _reconcile(configs));
    // Never throws today; if it ever did, the next reconcile must still run.
    _reconciling = run.catchError((Object _) {});
    return run;
  }

  Future<void> _reconcile(List<McpServerConfig> configs) async {
    final running = List.of(_connected);
    final wanted = configs.where((c) => c.enabled).toList();
    // slots[i] is wanted[i]'s client: claimed from [running] when its process
    // is unchanged and alive, connected further down otherwise.
    final slots = List<McpClient?>.filled(wanted.length, null);
    for (var i = 0; i < wanted.length; i++) {
      final config = wanted[i];
      final at = running.indexWhere(
        (r) =>
            r.config.name == config.name &&
            r.config.sameProcess(config) &&
            !r.client.isClosed,
      );
      if (at < 0) continue;
      final kept = running.removeAt(at);
      if (kept.config.timeoutSeconds != config.timeoutSeconds) {
        kept.client.timeout = config.timeout;
      }
      slots[i] = kept.client;
    }

    // Settings order, whatever was running before.
    void publish() => _connected
      ..clear()
      ..addAll([
        for (var i = 0; i < wanted.length; i++)
          if (slots[i] case final client?) _Connected(wanted[i], client),
      ]);

    // Before the first await: from here on a call reaches the kept servers
    // under their new settings, and never a server about to be shut down.
    publish();
    _failures.clear();
    // What is left was removed, disabled, renamed, changed process or died.
    for (final stale in running) {
      await _disposeQuietly(stale.client);
    }
    for (var i = 0; i < wanted.length; i++) {
      if (slots[i] != null) continue;
      final config = wanted[i];
      McpClient? client;
      try {
        client = await _connect(config);
        await client.connect();
        // Read once per process: a server's prompts are fixed at start.
        await client.listPrompts();
        slots[i] = client;
        publish();
      } catch (e) {
        // The process may be up with only its handshake failed (a timeout,
        // an error reply): kept nowhere, it would live until the app exits,
        // and every later save would start one more.
        if (client != null) await _disposeQuietly(client);
        _failures[config.name] = e.toString();
        debugPrint('MCP: server "${config.name}" unavailable — $e');
      }
    }
  }

  /// Every MCP tool the model may use, as OpenAI function schemas ready to
  /// append to the built-in catalogue. Empty when no server is connected,
  /// which is the default and reproduces today's behavior exactly.
  ///
  /// A server's `allowedTools` filters its catalogue here: these schemas go
  /// out on **every** agent request, and a 161-tool server would eat the
  /// context budget on its own.
  ///
  /// A server marked on demand is not here (spec 2026-11-03, «Fase 2»): its
  /// tools wait in [onDemandSchemas] until `mcp_search` finds them.
  List<Map<String, dynamic>> get toolSchemas => [
    for (final entry in _live)
      if (!entry.config.onDemand)
        for (final tool in _shown(entry)) _schemaOf(entry, tool),
  ];

  /// The tools of the on-demand servers, after their allowlists, in the
  /// shape of [toolSchemas]: what `mcp_search` looks through.
  List<Map<String, dynamic>> get onDemandSchemas => [
    for (final entry in _live)
      if (entry.config.onDemand)
        for (final tool in _shown(entry)) _schemaOf(entry, tool),
  ];

  /// Server name → how many tools it keeps on demand, for the servers that
  /// do: what the `mcp_search` description tells the model is there.
  Map<String, int> get onDemandToolCounts => {
    for (final entry in _live)
      if (entry.config.onDemand && _shown(entry).isNotEmpty)
        entry.config.name: _shown(entry).length,
  };

  /// The on-demand tools whose name or description holds the words of
  /// [query], best match first, at most [limit]. A word counts once per
  /// tool; a match in the name counts twice, since that is what the model
  /// will type. No word: nothing — a search is for something.
  List<Map<String, dynamic>> searchOnDemand(String query, {int limit = 8}) {
    final words = query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length > 1)
        .toSet();
    if (words.isEmpty) return const [];
    final scored = <(int, int, Map<String, dynamic>)>[];
    final schemas = onDemandSchemas;
    for (var i = 0; i < schemas.length; i++) {
      final function = schemas[i]['function'] as Map;
      final name = '${function['name']}'.toLowerCase();
      final description = '${function['description']}'.toLowerCase();
      var score = 0;
      for (final w in words) {
        if (name.contains(w)) {
          score += 2;
        } else if (description.contains(w)) {
          score += 1;
        }
      }
      if (score > 0) scored.add((score, i, schemas[i]));
    }
    scored.sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2 - b.$2);
    return [for (final s in scored.take(limit)) s.$3];
  }

  Map<String, dynamic> _schemaOf(_Connected entry, McpTool tool) => {
    'type': 'function',
    'function': {
      'name': mcpToolName(entry.config.slug, tool.name),
      'description': _describe(entry.config, tool),
      'parameters': tool.inputSchema,
    },
  };

  /// Server name → how many tools it gives the model (after its allowlist).
  /// Drives the settings summary, where "connected" alone doesn't tell the
  /// user whether the server actually gave the agent anything.
  Map<String, int> get toolCountByServer => {
    for (final entry in _live) entry.config.name: _shown(entry).length,
  };

  /// Server name → the tools the model sees and all the server offers, so
  /// Settings can say «4 di 161 strumenti» — and flag an allowlist that
  /// matches nothing instead of showing it as an empty server.
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final entry in _live)
      entry.config.name: (
        shown: _shown(entry).length,
        total: entry.client.tools.length,
      ),
  };

  /// Server name → every tool it offers, in the server's order, each with
  /// whether its allowlist lets the model see it. What Settings lists under
  /// a server, so an allowlist is ticked from the real names instead of
  /// typed from a README.
  Map<String, List<({String name, String description, bool shown})>>
  get toolsByServer => {
    for (final entry in _live)
      entry.config.name: [
        for (final tool in entry.client.tools)
          (
            name: tool.name,
            description: tool.description,
            shown: _admits(entry, tool.name),
          ),
      ],
  };

  /// Whether [config] lets the model see and call [toolName]. No allowlist
  /// admits every tool, as before allowlists existed.
  static bool _allows(McpServerConfig config, String toolName) =>
      config.allowedTools?.contains(toolName) ?? true;

  /// Whether [entry] may offer [toolName]: its published allowlist and the
  /// latest settings' both admit it, so a tool removed from the allowlist is
  /// gone at once and one added to it waits for the publish.
  bool _admits(_Connected entry, String toolName) {
    final wanted = _desired[entry.config.name];
    return wanted != null &&
        _allows(entry.config, toolName) &&
        _allows(wanted, toolName);
  }

  /// The tools of [entry] that pass its allowlist, in the server's order.
  Iterable<McpTool> _shown(_Connected entry) =>
      entry.client.tools.where((t) => _admits(entry, t.name));

  /// The tool's own description, then the server's hint on its own line:
  /// the hint is what the model reads at the moment it picks the tool.
  static String _describe(McpServerConfig config, McpTool tool) {
    final description = tool.description.isEmpty
        ? 'Tool "${tool.name}" from the ${config.name} server.'
        : tool.description;
    final hint = config.hint;
    return hint == null || hint.isEmpty ? description : '$description\n$hint';
  }

  /// Whether [name] addresses an MCP tool rather than a built-in one.
  static bool handles(String name) => name.startsWith(kMcpToolPrefix);

  /// `mcp__<slug>__<tool>` → the server slug and the server's own tool name,
  /// or null when the name is not a well-formed MCP tool.
  static (String, String)? splitToolName(String namespaced) =>
      _split(namespaced);

  /// Whether the server behind [namespacedName] was marked trusted.
  ///
  /// An unknown server is **not** trusted: when in doubt about who would run
  /// the call, refuse rather than assume.
  bool isTrusted(String namespacedName) {
    final parsed = _split(namespacedName);
    if (parsed == null) return false;
    final entry = _live.where((c) => c.config.slug == parsed.$1).firstOrNull;
    // Trusted in the published entry AND in the latest settings: revoking
    // trust holds from the moment the user asks, granting it from the publish.
    return entry != null &&
        entry.config.trusted &&
        (_desired[entry.config.name]?.trusted ?? false);
  }

  /// Display name of the server behind [namespacedName], for prompts. Falls
  /// back to the slug when the server isn't connected.
  String serverNameFor(String namespacedName) {
    final parsed = _split(namespacedName);
    if (parsed == null) return namespacedName;
    final entry = _live.where((c) => c.config.slug == parsed.$1).firstOrNull;
    return entry?.config.name ?? parsed.$1;
  }

  /// Why [call] would refuse [namespacedName] before reaching any server —
  /// a malformed name, a server that is not connected, a tool outside the
  /// allowlist — or null when the call would go through. Plan mode asks
  /// this too, so its preview never promises a tool that cannot run.
  String? refusalFor(String namespacedName) {
    final parsed = _split(namespacedName);
    if (parsed == null) return 'Not a valid MCP tool name: $namespacedName';
    final (slug, toolName) = parsed;

    final entry = _live.where((c) => c.config.slug == slug).firstOrNull;
    if (entry == null) {
      final known = _live.map((c) => c.config.slug).join(', ');
      return 'MCP server "$slug" is not connected. '
          '${known.isEmpty ? 'No servers are configured.' : 'Available: $known'}';
    }

    // The allowlist is enforced here too, not only in what the model is
    // shown: a name read elsewhere (an old transcript, the server's docs)
    // must not reach a tool the user kept out.
    if (!_admits(entry, toolName)) {
      return 'Refused: the tool "$toolName" is not enabled for the MCP server '
          '"${entry.config.name}".';
    }
    return null;
  }

  /// Whether the live server behind [namespacedName] lists that tool in its
  /// own catalogue. [call] does not ask — the server answers an unknown name
  /// itself — but a plan-mode preview has no server to answer, so it must.
  bool offersTool(String namespacedName) {
    final parsed = _split(namespacedName);
    if (parsed == null) return false;
    final (slug, toolName) = parsed;
    final entry = _live.where((c) => c.config.slug == slug).firstOrNull;
    return entry != null && entry.client.tools.any((t) => t.name == toolName);
  }

  /// Whether [namespacedName] is a tool that only reads: it declares
  /// `readOnlyHint`, its server is trusted (as in [isTrusted]) and the tool
  /// is admitted by the allowlist. The hint comes from the server, so an
  /// untrusted one is never believed; an unknown name is not read-only.
  ///
  /// Used to tell "the agent looked something up" from "the agent may have
  /// changed the workspace" (QA gate, end-of-run report). It never relaxes a
  /// permission: trust and confirmation stay with [isTrusted].
  bool isReadOnly(String? namespacedName) {
    if (namespacedName == null || !isTrusted(namespacedName)) return false;
    final parsed = _split(namespacedName);
    if (parsed == null) return false;
    final (slug, toolName) = parsed;
    final entry = _live.where((c) => c.config.slug == slug).firstOrNull;
    if (entry == null || !_admits(entry, toolName)) return false;
    return entry.client.tools.any((t) => t.name == toolName && t.readOnly);
  }

  /// The arguments [call] sends for [raw]: an empty or non-object JSON value
  /// sends no arguments, text that is not JSON is an error and sends nothing.
  static ({Map<String, dynamic>? arguments, String? error}) decodeArguments(
    String raw,
  ) {
    try {
      final decoded = raw.trim().isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(raw);
      return (
        arguments: decoded is Map
            ? decoded.cast<String, dynamic>()
            : const <String, dynamic>{},
        error: null,
      );
    } catch (e) {
      return (arguments: null, error: 'Could not parse arguments as JSON: $e');
    }
  }

  /// Prompts of every live server, keyed by the server's slug (the name the
  /// `skill` tool shows as `<server>:<prompt>`), in settings order.
  List<({String server, McpPrompt prompt})> get prompts => [
    for (final entry in _live)
      for (final prompt in entry.client.prompts)
        (server: entry.config.slug, prompt: prompt),
  ];

  /// The body of [server]'s prompt [name]. Throws [McpException] when the
  /// server is not live (never configured, disabled, or gone since the
  /// listing) — the caller turns that into a sentence for the model.
  Future<String> getPrompt(
    String server,
    String name,
    Map<String, String> arguments,
  ) {
    final entry = _live.where((c) => c.config.slug == server).firstOrNull;
    if (entry == null || entry.client.isClosed) {
      return Future.error(McpException('Il server $server non è collegato.'));
    }
    return entry.client.getPrompt(name, arguments);
  }

  /// Route a namespaced call to its server.
  ///
  /// Returns a readable message for every failure rather than throwing: the
  /// result goes straight back to the model, and "server X is not connected"
  /// is something it can act on, while an exception would end the run.
  ///
  /// [maxChars] is the ceiling of the result, [_maxOutputChars] when null: a
  /// result going to the model is cut; one going to a script may be longer.
  Future<({String output, bool ok})> call(
    String namespacedName,
    String rawArguments, {
    int? maxChars,
    McpProgress? onProgress,
    void Function(Uint8List bytes)? onImage,
  }) async {
    final refusal = refusalFor(namespacedName);
    if (refusal != null) return (output: refusal, ok: false);
    final (slug, toolName) = _split(namespacedName)!;
    final (:arguments, :error) = decodeArguments(rawArguments);
    if (arguments == null) return (output: error!, ok: false);

    // Only the creative apps have a window to move to; the calls of any
    // other server do not wait in this queue.
    if (_place != null && isCraftServer(configFor(namespacedName)!)) {
      final move = _reconciling.then((_) => _moveToWindow(slug));
      _reconciling = move.catchError((Object _) {});
      await _reconciling;
      // The settings may have changed while the window was opening.
      final refusal = refusalFor(namespacedName);
      if (refusal != null) return (output: refusal, ok: false);
    }
    final entry = _live.firstWhere((c) => c.config.slug == slug);
    _used[entry.client] = DateTime.now();

    try {
      final result = await entry.client.callTool(
        toolName,
        // Ciò che va a un server remoto lascia il computer: passa dal filtro
        // dei segreti, come ogni testo che esce dal cuore.
        entry.config.isRemote ? scrubMcpArguments(arguments) : arguments,
        onProgress: onProgress,
        onImage: onImage,
      );
      return (
        output: _truncate(result.text, maxChars ?? _maxOutputChars),
        ok: !result.isError,
      );
    } on McpException catch (e) {
      return (output: e.message, ok: false);
    } catch (e) {
      return (output: 'MCP call failed: $e', ok: false);
    }
  }

  /// Restarts the server [slug] where [_place] says it should work now. One
  /// that cannot start there goes back to how it is configured.
  Future<void> _moveToWindow(String slug) async {
    final at = _connected.indexWhere((c) => c.config.slug == slug);
    if (at < 0) return;
    final (:config, :client) = (
      config: _connected[at].config,
      client: _connected[at].client,
    );
    final moved = _launched[client];
    final used = _used[client];
    if (moved == null &&
        used != null &&
        DateTime.now().difference(used) < _idle) {
      return;
    }
    final wanted = await _place!(config);
    if (wanted.sameProcess(moved ?? config)) return;
    await _disposeQuietly(client);
    for (final launch in [wanted, if (!wanted.sameProcess(config)) config]) {
      McpClient? next;
      try {
        next = await _connect(launch);
        await next.connect();
        await next.listPrompts();
        if (!launch.sameProcess(config)) _launched[next] = launch;
        _connected[at] = _Connected(config, next);
        _failures.remove(config.name);
        return;
      } catch (e) {
        if (next != null) await _disposeQuietly(next);
        _failures[config.name] = e.toString();
      }
    }
  }

  /// The configuration of the live server [namespacedName] belongs to.
  McpServerConfig? configFor(String namespacedName) =>
      _entryOf(namespacedName)?.config;

  /// Whether the server says this tool changes nothing. Its word only: for a
  /// permission there is [isReadOnly].
  bool saysReadOnly(String namespacedName) {
    final tool = _split(namespacedName)?.$2;
    return _entryOf(
          namespacedName,
        )?.client.tools.any((t) => t.name == tool && t.readOnly) ??
        false;
  }

  /// What the server of [namespacedName] shows of its document, asked for
  /// with the call [pick] finds among all its tools: only ones that change
  /// nothing. For the person's eyes: nothing of it reaches the model. Null
  /// when there is no such tool or it fails.
  Future<({Uint8List? image, String text})?> look(
    String namespacedName,
    ({String tool, Map<String, dynamic> arguments})? Function(
      List<McpTool> tools,
    )
    pick,
  ) async {
    final client = _entryOf(namespacedName)?.client;
    final ask = client == null ? null : pick(client.tools);
    if (client == null || ask == null) return null;
    Uint8List? image;
    try {
      final r = await client.callTool(
        ask.tool,
        ask.arguments,
        onImage: (bytes) => image = bytes,
      );
      return r.isError ? null : (image: image, text: r.text);
    } on McpException {
      return null;
    }
  }

  _Connected? _entryOf(String namespacedName) {
    final slug = _split(namespacedName)?.$1;
    return _live.where((c) => c.config.slug == slug).firstOrNull;
  }

  /// Shut every server down. Nothing is reachable from the call on; the
  /// shutdown itself queues behind the reconcile in flight, so a client that
  /// reconcile publishes later is shut down too instead of outliving the
  /// registry, and no publish changes the list while it is walked.
  Future<void> disposeAll() {
    _desired = const {};
    final run = _reconciling.then((_) async {
      final clients = [for (final c in _connected) c.client];
      _connected.clear();
      _failures.clear();
      for (final client in clients) {
        await _disposeQuietly(client);
      }
    });
    _reconciling = run.catchError((Object _) {});
    return run;
  }

  static Future<void> _disposeQuietly(McpClient client) async {
    try {
      await client.dispose();
    } catch (_) {
      // Shutting down must not throw; the process is going away regardless.
    }
  }

  /// `mcp__<slug>__<tool>` → (slug, tool). The tool name may itself contain
  /// `__`, so the split is on the FIRST separator after the prefix only.
  static (String, String)? _split(String namespaced) {
    if (!handles(namespaced)) return null;
    final rest = namespaced.substring(kMcpToolPrefix.length);
    final sep = rest.indexOf('__');
    if (sep <= 0 || sep + 2 >= rest.length) return null;
    return (rest.substring(0, sep), rest.substring(sep + 2));
  }

  /// Same ceiling the built-in `fetch` tool uses: a tool result big enough to
  /// blow the context window is worse than a truncated one.
  static const _maxOutputChars = 8000;

  static String _truncate(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max)}\n…[truncated]';
}

/// [arguments] with every string passed through [scrubSecretValues]: what
/// goes to a remote server leaves this computer.
Map<String, dynamic> scrubMcpArguments(Map<String, dynamic> arguments) {
  Object? walk(Object? v) => switch (v) {
    String() => scrubSecretValues(v),
    List() => [for (final e in v) walk(e)],
    Map() => {for (final e in v.entries) e.key: walk(e.value)},
    _ => v,
  };
  return {for (final e in arguments.entries) e.key: walk(e.value)};
}
