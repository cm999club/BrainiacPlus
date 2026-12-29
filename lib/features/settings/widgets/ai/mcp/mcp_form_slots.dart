import '../../../../ai_assistant/mcp/mcp_server_config.dart';
import 'mcp_server_templates.dart';

/// What a [McpFormSlot] asks for.
enum McpSlotKind { folder, repository, secret, text }

/// Something of the person's a server cannot start without, left open in its
/// configuration as [token]: a sample path, or a `<…>` of the library.
///
/// The form asks for it with a field of its own, in plain words, and puts
/// the answer where the token stands when the server is added.
class McpFormSlot {
  const McpFormSlot(this.token, this.kind);

  final String token;
  final McpSlotKind kind;

  /// What it is called: the words inside `<…>`; empty for a sample path,
  /// which [kind] already names.
  String get name =>
      token.startsWith('<') ? token.substring(1, token.length - 1) : '';
}

final _open = RegExp(r'<[^<>\s][^<>]*>');

/// The slots left open in [texts] (command, arguments), then in [secrets]
/// (header values), each once.
List<McpFormSlot> mcpSlotsIn(
  Iterable<String> texts, {
  Iterable<String> secrets = const [],
}) {
  final found = <String, McpFormSlot>{};
  for (final text in texts) {
    if (text == McpServerTemplate.filesPlaceholder) {
      found[text] = McpFormSlot(text, McpSlotKind.folder);
    } else if (text == McpServerTemplate.gitPlaceholder) {
      found[text] = McpFormSlot(text, McpSlotKind.repository);
    }
    for (final m in _open.allMatches(text)) {
      final token = m[0]!;
      found[token] ??= McpFormSlot(
        token,
        // «<cartella del progetto>»: the library writes them in Italian.
        token.startsWith('<cartella') ? McpSlotKind.folder : McpSlotKind.text,
      );
    }
  }
  for (final value in secrets) {
    for (final m in _open.allMatches(value)) {
      found[m[0]!] ??= McpFormSlot(m[0]!, McpSlotKind.secret);
    }
  }
  return found.values.toList();
}

/// [text] with every token of [answers] that has one replaced.
String mcpFillSlots(String text, Map<String, String> answers) {
  var out = text;
  for (final e in answers.entries) {
    if (e.value.isNotEmpty) out = out.replaceAll(e.key, e.value);
  }
  return out;
}

/// [name], or `name-2`, `name-3`… while it is taken.
String mcpFreeName(String name, Set<String> taken) {
  var free = name;
  for (var i = 2; taken.contains(free); i++) {
    free = '$name-$i';
  }
  return free;
}

/// The program [command] needs on this computer, as its id in
/// `kInstallables`; null when the app cannot tell.
String? mcpRuntimeOf(String command) => switch (command.trim()) {
  'npx' || 'node' || 'npm' => 'node',
  'uvx' || 'uv' => 'uv',
  'obscura' => 'obscura',
  _ => null,
};

/// The version [server] is fixed to, for the person to see; null when it
/// names none (a remote server, a commit).
String? mcpPinnedVersion(McpServerConfig server) {
  for (final a in server.args) {
    final m = RegExp(r'^(?!-)[^\s]*(?:@|==)(\d+(?:\.\d+)+)$').firstMatch(a);
    if (m != null) return m[1];
  }
  return null;
}
