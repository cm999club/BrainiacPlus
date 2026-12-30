/// One MCP server the user has configured, launched as a local process and
/// spoken to over stdio.
///
/// Adding a server means launching an arbitrary program with the user's
/// permissions — the same trust level as the `run` tool. The default is no
/// servers at all; every entry here is something the user explicitly added.
class McpServerConfig {
  /// Display name, and the middle segment of every tool this server exposes
  /// (`mcp__<name>__<tool>`). Sanitized on the way into a tool name.
  final String name;

  /// Executable to launch (e.g. `npx`, `uvx`, an absolute path).
  final String command;

  final List<String> args;

  /// Extra environment for the child process — where an API key for the
  /// server would go.
  final Map<String, String> env;

  /// Disabled servers are kept in settings but never launched, so a user can
  /// park an integration without losing its configuration.
  final bool enabled;

  /// Whether the agent may call this server's tools without asking first.
  ///
  /// **Defaults to false on purpose.** A newly added server connects and shows
  /// what it offers, but the agent cannot act through it until the user says
  /// so — an untrusted call asks for confirmation in interactive chat, and is
  /// refused outright in an unattended background run, where nobody is there
  /// to answer.
  final bool trusted;

  /// The only tools of this server the model sees and may call; null = every
  /// tool it offers. An empty list is not null: it allows nothing, and
  /// settings shows it as a warning instead of a silent zero.
  ///
  /// Absent from settings files written before it existed, which therefore
  /// read back exactly as they did: every tool. A value that is not a list
  /// reads back as an empty one.
  final List<String>? allowedTools;

  /// How long one request to this server may take; null =
  /// [defaultTimeoutSeconds]. A Flatpak app opening a large document needs
  /// more.
  final int? timeoutSeconds;

  /// What a server without [timeoutSeconds] gets: the 30 s every server had
  /// before the setting existed.
  static const int defaultTimeoutSeconds = 30;

  /// [timeoutSeconds] as the client takes it, the default when unset.
  Duration get timeout =>
      Duration(seconds: timeoutSeconds ?? defaultTimeoutSeconds);

  /// A line appended to the description of every tool of this server — where
  /// to tell the model what the server cannot say for itself (e.g. which
  /// folders a sandboxed app can actually save into).
  final String? hint;

  /// Whether this server's tools stay out of the catalogue the model gets
  /// on every step (spec 2026-11-03, «Fase 2»): the model finds them with
  /// `mcp_search`, and what it finds joins the catalogue. What the server
  /// may do does not change — only what the model sees up front.
  ///
  /// Absent from settings files written before it existed: false, every
  /// tool shown as before.
  final bool onDemand;

  /// A remote server's address (MCP Streamable HTTP; spec
  /// 2026-12-08-mcp-catalog-remote): null for a local one, launched from
  /// [command]. Only `https`, or `http` to the loopback ([remoteUrlRefusal]).
  final String? url;

  /// The HTTP headers a remote server asks for (an `Authorization` with an
  /// API key, say). Secret like [env]: the card shows the names only.
  final Map<String, String> headers;

  /// Whether this is a remote server.
  bool get isRemote => url != null;

  const McpServerConfig({
    required this.name,
    required this.command,
    this.url,
    this.headers = const {},
    this.args = const [],
    this.env = const {},
    this.enabled = true,
    this.trusted = false,
    this.allowedTools,
    this.timeoutSeconds,
    this.hint,
    this.onDemand = false,
  });

  /// Copy with the given fields replaced. A null argument keeps the current
  /// value, so this cannot clear [allowedTools], [timeoutSeconds] or [hint]:
  /// build a new config for that.
  McpServerConfig copyWith({
    String? name,
    String? command,
    List<String>? args,
    Map<String, String>? env,
    bool? enabled,
    bool? trusted,
    List<String>? allowedTools,
    int? timeoutSeconds,
    String? hint,
    bool? onDemand,
    Map<String, String>? headers,
  }) => McpServerConfig(
    name: name ?? this.name,
    command: command ?? this.command,
    url: url,
    headers: headers ?? this.headers,
    args: args ?? this.args,
    env: env ?? this.env,
    enabled: enabled ?? this.enabled,
    trusted: trusted ?? this.trusted,
    allowedTools: allowedTools ?? this.allowedTools,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    hint: hint ?? this.hint,
    onDemand: onDemand ?? this.onDemand,
  );

  /// Whether [other] launches the very same process: same command, same argv
  /// in the same order, same environment. Everything else (name, switch,
  /// trust, allowlist, timeout, hint, on demand) is metadata the registry can change on
  /// a running server without restarting it.
  bool sameProcess(McpServerConfig other) =>
      url == other.url &&
      _sameMap(headers, other.headers) &&
      command == other.command &&
      _sameList(args, other.args) &&
      _sameMap(env, other.env);

  @override
  bool operator ==(Object other) =>
      other is McpServerConfig &&
      other.name == name &&
      other.enabled == enabled &&
      other.trusted == trusted &&
      other.timeoutSeconds == timeoutSeconds &&
      other.hint == hint &&
      other.onDemand == onDemand &&
      sameProcess(other) &&
      _sameList(allowedTools, other.allowedTools);

  @override
  int get hashCode => Object.hash(
    name,
    command,
    url,
    Object.hashAllUnordered([
      for (final e in headers.entries) Object.hash(e.key, e.value),
    ]),
    Object.hashAll(args),
    Object.hashAllUnordered([
      for (final e in env.entries) Object.hash(e.key, e.value),
    ]),
    enabled,
    trusted,
    allowedTools == null ? null : Object.hashAll(allowedTools!),
    timeoutSeconds,
    hint,
    onDemand,
  );

  static bool _sameList(List<String>? a, List<String>? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameMap(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
    }
    return true;
  }

  /// The server's segment of a namespaced tool name. Anything outside
  /// `[a-zA-Z0-9_-]` becomes `-`, so a server called "My Files!" cannot
  /// produce a tool name the model can't reliably reproduce.
  String get slug => slugOf(name);

  /// The slug of a server called [name], for who only kept the name.
  static String slugOf(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '-');
    return cleaned.isEmpty ? 'server' : cleaned;
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'command': command,
    if (url != null) 'url': url,
    if (headers.isNotEmpty) 'headers': headers,
    'args': args,
    'env': env,
    'enabled': enabled,
    'trusted': trusted,
    // Left out when unset, so a server without them writes the same JSON
    // as before they existed.
    if (allowedTools != null) 'allowedTools': allowedTools,
    if (timeoutSeconds != null) 'timeoutSeconds': timeoutSeconds,
    if (hint != null) 'hint': hint,
    if (onDemand) 'onDemand': true,
  };

  /// Lenient parse: a malformed entry is not a server, and says so with null
  /// rather than throwing. Settings files outlive the code that wrote them.
  static McpServerConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final command = raw['command'];
    if (name is! String || name.trim().isEmpty) return null;
    final rawUrl = raw['url'];
    // Un indirizzo che l'app non apre non è un server: meglio sparire dalla
    // lista che collegarsi in chiaro a internet.
    final url = rawUrl is String && remoteUrlRefusal(rawUrl.trim()) == null
        ? rawUrl.trim()
        : null;
    if (rawUrl != null && url == null) return null;
    if (url == null && (command is! String || command.trim().isEmpty)) {
      return null;
    }
    final allowed = raw['allowedTools'];
    final timeout = raw['timeoutSeconds'];
    final hint = raw['hint'];
    return McpServerConfig(
      name: name.trim(),
      command: command is String ? command.trim() : '',
      url: url,
      headers: _stringMap(raw['headers']),
      args: [
        for (final a in (raw['args'] is List ? raw['args'] as List : const []))
          if (a is String) a,
      ],
      env: {
        for (final e
            in (raw['env'] is Map
                    ? (raw['env'] as Map)
                    : const <String, Object?>{})
                .entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      },
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
      // Absent = untrusted. A settings file written before trust existed must
      // not silently grant it.
      trusted: raw['trusted'] is bool ? raw['trusted'] as bool : false,
      // Absent (or null) = every tool, as before allowlists existed. A list
      // keeps its strings even when none survive: an empty allowlist allows
      // nothing, it does not fall back to everything. Anything else is a
      // hand edit the app cannot read, and fails closed: as «every tool» it
      // would open all 161 tools of a suite server.
      allowedTools: switch (allowed) {
        null => null,
        List() => [
          for (final t in allowed)
            if (t is String) t,
        ],
        _ => const <String>[],
      },
      timeoutSeconds: timeout is int && timeout > 0 ? timeout : null,
      hint: hint is String && hint.trim().isNotEmpty ? hint : null,
      onDemand: raw['onDemand'] == true,
    );
  }

  static Map<String, String> _stringMap(Object? raw) => {
    if (raw is Map)
      for (final e in raw.entries)
        if (e.key is String && e.value is String)
          e.key as String: e.value as String,
  };

  static List<McpServerConfig> decodeList(Object? raw) {
    if (raw is! List) return const [];
    return [for (final entry in raw) ?tryParse(entry)];
  }

  static List<Object?> encodeList(List<McpServerConfig> servers) => [
    for (final s in servers) s.toJson(),
  ];
}

/// Why the app will not open [url] as a remote MCP server; null when it
/// will: `https` with a host, or `http` only to the loopback (a server on
/// this machine). Never user info in it: a password in an address ends up
/// in logs.
String? remoteUrlRefusal(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return 'Indirizzo non valido.';
  }
  if (uri.userInfo.isNotEmpty) {
    return 'Niente nome e password nell\'indirizzo: usa le intestazioni.';
  }
  if (uri.scheme == 'https') return null;
  if (uri.scheme == 'http' &&
      (uri.host == '127.0.0.1' ||
          uri.host == 'localhost' ||
          uri.host == '::1')) {
    return null;
  }
  return 'Solo https (http solo verso questo computer).';
}
