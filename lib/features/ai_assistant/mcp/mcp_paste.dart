import 'mcp_json_import.dart';
import 'mcp_server_config.dart';

/// Reads whatever a server's README says to use, for the add form: the
/// `mcpServers` block ([parseMcpSnippet]), a command line
/// (`npx -y pkg`, also inside `claude mcp add …`), or an https address.
///
/// Nothing is run and nothing is trusted: the result only fills the form.
/// An empty [McpImport] means the text was not recognised.
McpImport parseMcpPaste(String raw) {
  final text = _unfenced(raw);
  if (text.isEmpty) return const McpImport();
  if (text.startsWith('{') || text.startsWith('"')) {
    final parsed = parseMcpSnippet(text);
    return parsed.error == null ? parsed : const McpImport();
  }
  final words = splitCommandLine(text);
  if (words.isEmpty) return const McpImport();
  final server = words.length == 1 && _isAddress(words.first)
      ? _remote(words.first)
      : _program(words);
  return server == null ? const McpImport() : McpImport(servers: [server]);
}

/// The text without the ``` fence and the `$ ` prompt a README puts around
/// a command, and with its `\` line breaks joined.
String _unfenced(String raw) => raw
    .trim()
    .replaceFirst(RegExp(r'^```[^\n]*\n'), '')
    .replaceFirst(RegExp(r'\n?```$'), '')
    .replaceAll(RegExp(r'\\\r?\n\s*'), ' ')
    .trim()
    .replaceFirst(RegExp(r'^\$\s+'), '');

bool _isAddress(String s) => RegExp(r'^https?://').hasMatch(s);

/// The words of one command line, quotes respected. A backslash escapes
/// only a space, a quote or itself, so a Windows path keeps its own. More
/// than one line, or a quote left open, is not a command: no words.
List<String> splitCommandLine(String line) {
  if (line.contains('\n')) return const [];
  final words = <String>[];
  final word = StringBuffer();
  var open = false;
  String? quote;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    final next = i + 1 < line.length ? line[i + 1] : '';
    if (c == r'\' && quote != "'" && next.isNotEmpty && ' "\''.contains(next)) {
      word.write(next);
      open = true;
      i++;
    } else if (quote != null) {
      c == quote ? quote = null : word.write(c);
    } else if (c == '"' || c == "'") {
      quote = c;
      open = true;
    } else if (c.trim().isEmpty) {
      if (open) words.add(word.toString());
      word.clear();
      open = false;
    } else {
      word.write(c);
      open = true;
    }
  }
  if (quote != null) return const [];
  if (open) words.add(word.toString());
  return words;
}

McpServerConfig? _remote(
  String url, {
  String? name,
  Map<String, String> headers = const {},
}) {
  if (remoteUrlRefusal(url) != null) return null;
  return McpServerConfig(
    name: name ?? _nameOfHost(Uri.parse(url).host),
    command: '',
    url: url,
    headers: headers,
  );
}

/// `mcp.notion.com` → `notion`.
String _nameOfHost(String host) {
  final parts = host.split('.')
    ..removeWhere((p) => const {'mcp', 'www', 'api'}.contains(p));
  return parts.isEmpty ? 'server' : parts.first;
}

/// The programs a README launches a server with. Anything else counts as a
/// command only when it is written as a path: prose is not a program.
const _launchers = {
  'npx',
  'uvx',
  'uv',
  'bunx',
  'bun',
  'pnpm',
  'node',
  'deno',
  'pipx',
  'python',
  'python3',
  'docker',
  'podman',
  'go',
  'java',
  'dotnet',
};

final _assignment = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=');

McpServerConfig? _program(List<String> words) {
  if (words.length > 3 &&
      const {'claude', 'codex', 'gemini'}.contains(words[0]) &&
      words[1] == 'mcp' &&
      words[2] == 'add') {
    return _cliAdd(words.sublist(3));
  }
  final env = <String, String>{};
  var i = 0;
  for (; i < words.length && _assignment.hasMatch(words[i]); i++) {
    _put(env, words[i], '=');
  }
  if (i == words.length) return null;
  final command = words[i];
  final args = words.sublist(i + 1);
  final isPath = RegExp(r'^(~|\.{0,2}|[A-Za-z]:)[/\\]').hasMatch(command);
  if (!isPath && !_launchers.contains(command)) return null;
  if (!isPath && args.isEmpty) return null;
  return McpServerConfig(
    name: _nameOfProgram(command, args),
    command: command,
    args: args,
    env: env,
  );
}

/// What follows `claude mcp add`: options, the name, then the command or the
/// address.
McpServerConfig? _cliAdd(List<String> words) {
  final env = <String, String>{};
  final headers = <String, String>{};
  final rest = <String>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    // After the name and `--`, everything belongs to the server.
    if (w == '--') {
      rest.addAll(words.skip(i + 1));
      break;
    }
    // The options of an address may come after it.
    final taken = rest.length > 1 && !_isAddress(rest[1]);
    if (!w.startsWith('-') || taken) {
      rest.add(w);
      continue;
    }
    if (i + 1 == words.length) return null;
    final value = words[++i];
    if (w == '-e' || w == '--env') {
      _put(env, value, '=');
    } else if (w == '-H' || w == '--header') {
      _put(headers, value, ':');
    }
  }
  if (rest.length < 2) return null;
  if (_isAddress(rest[1])) {
    return _remote(rest[1], name: rest[0], headers: headers);
  }
  return McpServerConfig(
    name: rest[0],
    command: rest[1],
    args: rest.sublist(2),
    env: env,
  );
}

void _put(Map<String, String> into, String pair, String sign) {
  final at = pair.indexOf(sign);
  if (at <= 0) return;
  into[pair.substring(0, at).trim()] = pair.substring(at + 1).trim();
}

/// `npx -y @scope/mcp-server-files@1.2.0` → `files`.
String _nameOfProgram(String command, List<String> args) {
  final package = args
      .where((a) => !a.startsWith('-') && !_assignment.hasMatch(a))
      .where((a) => !const {'run', 'exec', 'dlx', 'tool', 'x'}.contains(a))
      .firstOrNull;
  final whole = package ?? command;
  var s = whole.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).last;
  s = s
      .split('==')
      .first
      .split('[')
      .first
      .split('@')
      .first
      .replaceFirst(RegExp(r'\.(exe|js|mjs|py|ts|jar)$'), '')
      .replaceAll(
        RegExp(r'^(mcp-server-|server-|mcp-)|(-mcp-server|-mcp|-server)$'),
        '',
      );
  return s.isEmpty ? 'server' : s;
}
