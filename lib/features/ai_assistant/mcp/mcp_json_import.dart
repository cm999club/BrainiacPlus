import 'dart:convert';

import 'mcp_server_config.dart';

/// Why one entry of a pasted snippet did not become a server.
enum McpImportSkip {
  /// A remote server (`url`, `type: http|sse`): the app launches only local
  /// processes over stdio.
  remote,

  /// No `command` to launch.
  noCommand,

  /// The name is already taken, by a configured server or by an earlier
  /// entry of the same snippet: two servers would share a tool namespace.
  exists,
}

/// What a pasted snippet holds: the servers ready to add, and the entries
/// left out with the reason.
class McpImport {
  final List<McpServerConfig> servers;
  final List<({String name, McpImportSkip reason})> skipped;

  /// Set when the text is not JSON at all; [servers] and [skipped] are
  /// then empty.
  final String? error;

  const McpImport({
    this.servers = const [],
    this.skipped = const [],
    this.error,
  });

  bool get isEmpty => servers.isEmpty && skipped.isEmpty && error == null;
}

/// Reads the configuration block that server READMEs print, so a server is
/// added by pasting it instead of copying command and arguments by hand.
///
/// Accepted shapes, the ones READMEs use:
/// - `{"mcpServers": {"<name>": {...}}}` (Claude Desktop, Cursor),
/// - `{"servers": {"<name>": {...}}}` (VS Code),
/// - `{"<name>": {"command": ...}}` (the inner object alone),
/// - `{"command": ...}` (one server without a name: [fallbackName]),
/// - `"<name>": {...}` (one entry cut out of a larger object).
///
/// Every server comes in enabled and **untrusted**, whatever the snippet
/// says: trust is the user's decision, made in Settings, never pasted.
/// Values of `env` that are not strings (a number) are kept as text.
McpImport parseMcpSnippet(
  String text, {
  Set<String> existingNames = const {},
  String fallbackName = 'server',
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const McpImport();
  Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException catch (e) {
    // «"name": {...}» copiato da dentro un oggetto più grande: tra graffe
    // diventa un oggetto valido.
    try {
      decoded = jsonDecode('{${trimmed.replaceFirst(RegExp(r',\s*$'), '')}}');
    } on FormatException {
      return McpImport(error: e.message);
    }
  }
  if (decoded is! Map) {
    return const McpImport(error: 'object expected');
  }

  final Map entries;
  if (decoded['mcpServers'] is Map) {
    entries = decoded['mcpServers'] as Map;
  } else if (decoded['servers'] is Map) {
    entries = decoded['servers'] as Map;
  } else if (decoded.containsKey('command') || decoded.containsKey('url')) {
    entries = {fallbackName: decoded};
  } else {
    entries = decoded;
  }

  final taken = {...existingNames};
  final servers = <McpServerConfig>[];
  final skipped = <({String name, McpImportSkip reason})>[];
  for (final e in entries.entries) {
    final name = '${e.key}'.trim();
    final raw = e.value;
    if (raw is! Map || name.isEmpty) continue;
    final type = raw['type'];
    final url = raw['url'];
    if (url is String || type == 'http' || type == 'sse') {
      // Un server remoto: solo Streamable HTTP, su https (o http verso
      // questo computer). Il vecchio trasporto SSE no.
      if (url is! String ||
          type == 'sse' ||
          url.trim().endsWith('/sse') ||
          remoteUrlRefusal(url.trim()) != null) {
        skipped.add((name: name, reason: McpImportSkip.remote));
        continue;
      }
      if (taken.contains(name)) {
        skipped.add((name: name, reason: McpImportSkip.exists));
        continue;
      }
      taken.add(name);
      final headers = raw['headers'];
      servers.add(
        McpServerConfig(
          name: name,
          command: '',
          url: url.trim(),
          headers: {
            if (headers is Map)
              for (final h in headers.entries)
                if (h.key is String && h.value != null)
                  h.key as String: '${h.value}',
          },
          enabled: raw['disabled'] != true,
        ),
      );
      continue;
    }
    final command = raw['command'];
    if (command is! String || command.trim().isEmpty) {
      skipped.add((name: name, reason: McpImportSkip.noCommand));
      continue;
    }
    if (taken.contains(name)) {
      skipped.add((name: name, reason: McpImportSkip.exists));
      continue;
    }
    taken.add(name);
    final env = raw['env'];
    servers.add(
      McpServerConfig(
        name: name,
        command: command.trim(),
        args: [
          for (final a
              in (raw['args'] is List ? raw['args'] as List : const []))
            if (a is String || a is num || a is bool) '$a',
        ],
        env: {
          if (env is Map)
            for (final v in env.entries)
              if (v.key is String && v.value != null)
                v.key as String: '${v.value}',
        },
        // Spento solo se il testo lo dice: com'è scritto nei README, acceso.
        enabled: raw['disabled'] != true,
      ),
    );
  }
  return McpImport(servers: servers, skipped: skipped);
}
