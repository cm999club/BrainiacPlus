import '../models/agent_tool_call.dart';
import '../widgets/chat/code_highlight.dart';

/// Italian verb for each tool, as the step reads in the chat: «✓ legge
/// pubspec.yaml», «✗ esegue flutter test».
const _verbs = {
  ToolType.readFile: 'legge',
  ToolType.writeFile: 'scrive',
  ToolType.editFile: 'modifica',
  ToolType.listDir: 'elenca',
  ToolType.codeMap: 'consulta la mappa',
  ToolType.grep: 'cerca',
  ToolType.run: 'esegue',
  ToolType.fetch: 'scarica',
  ToolType.search: 'cerca sul web',
  ToolType.status: 'controlla lo stato',
  ToolType.remember: 'ricorda',
  ToolType.proposeUpdate: 'propone',
  ToolType.schedule: 'pianifica',
  ToolType.projects: 'progetti',
  // Un nome, come per projects: «apre» mentiva su `apps list`.
  ToolType.apps: 'app creative',
  ToolType.ask: 'chiede',
  ToolType.skill: 'legge la skill',
  ToolType.phone: 'telefono',
  ToolType.github: 'GitHub',
  ToolType.browser: 'browser',
  ToolType.threads: 'thread',
  ToolType.room: 'stanza 3D',
  ToolType.whatsapp: 'WhatsApp',
  ToolType.seo: 'SEO',
  ToolType.computer: 'PC',
  ToolType.generate: 'generazione',
};

/// File extension → fence language, for the ones worth naming.
const _languages = {
  'dart': 'dart',
  'yaml': 'yaml',
  'yml': 'yaml',
  'json': 'json',
  'md': 'md',
  'kts': 'kotlin',
  'kt': 'kotlin',
  'java': 'java',
  'py': 'python',
  'js': 'js',
  'ts': 'ts',
  'go': 'go',
  'rs': 'rust',
  'c': 'c',
  'cc': 'cpp',
  'cpp': 'cpp',
  'h': 'cpp',
  'sh': 'bash',
  'xml': 'xml',
  'html': 'html',
  'css': 'css',
  'txt': 'text',
};

/// One tool outcome as Markdown the chat can read: a bold header that says
/// what happened to what, then the output as a fenced code block — never
/// as prose. A pubspec's `# comments` used to come out as a page of
/// headings, and a 300-line file filled the whole thread.
String toolResultMarkdown(ToolResult r) {
  final icon = r.ok ? '✓' : '✗';
  final verb = _verbs[r.call.tool] ?? r.call.tool.name;
  final target = r.call.command ?? r.call.path ?? r.call.query ?? r.call.url;
  final head = StringBuffer('**$icon $verb**');
  if (target != null && target.trim().isNotEmpty) {
    head.write(' `${target.trim().replaceAll('`', "'")}`');
  }

  var body = r.output;
  // The executor prefixes file and folder reads; the header already says it.
  final prefix = RegExp(r'^Contents of [^\n]*:\n').firstMatch(body);
  if (prefix != null) body = body.substring(prefix.end);
  body = body.replaceAll(RegExp(r'\s+$'), '');
  // Un JSON su una riga sola (quasi ogni server MCP risponde così) era una
  // riga da scorrere per metri: indentato si legge.
  final pretty = prettyJson(body);
  if (pretty != null) body = pretty;

  final lines = body.isEmpty ? 0 : '\n'.allMatches(body).length + 1;
  if (lines <= 1 && body.length <= 120 && prefix == null) {
    return body.isEmpty ? head.toString() : '$head · $body';
  }

  final fence = '`' * _longestBacktickRun(body).clamp(2, 1000) + '`';
  final lang = pretty != null ? 'json' : _languageFor(r);
  return '$head · $lines ${lines == 1 ? 'riga' : 'righe'}\n'
      '$fence$lang\n$body\n$fence';
}

String _languageFor(ToolResult r) {
  if (r.call.tool == ToolType.run) return 'console';
  if (r.call.tool == ToolType.readFile || r.call.tool == ToolType.writeFile) {
    final path = r.call.path ?? '';
    final dot = path.lastIndexOf('.');
    if (dot >= 0) {
      return _languages[path.substring(dot + 1).toLowerCase()] ?? '';
    }
  }
  return '';
}

int _longestBacktickRun(String s) {
  var best = 0;
  for (final m in RegExp('`+').allMatches(s)) {
    if (m.group(0)!.length > best) best = m.group(0)!.length;
  }
  return best;
}
