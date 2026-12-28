import '../models/agent_tool_call.dart';
import '../models/tool_outcome.dart';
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
  ToolType.instagram: 'Instagram',
  ToolType.seo: 'SEO',
  ToolType.computer: 'PC',
  ToolType.generate: 'generazione',
  ToolType.images: 'immagini',
  ToolType.mcp: 'usa',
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
  final target =
      r.call.command ??
      r.call.path ??
      r.call.query ??
      r.call.url ??
      _mcpTarget(r.call);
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

/// «google/get_events»: il server e lo strumento, senza il prefisso con cui
/// li chiama il modello.
String? _mcpTarget(AgentToolCall call) {
  final split = call.tool == ToolType.mcp
      ? RegExp(r'^mcp__(.+?)__(.+)$').firstMatch(call.mcpTool ?? '')
      : null;
  return split == null ? null : '${split.group(1)}/${split.group(2)}';
}

/// Le intestazioni di [toolResultMarkdown] al contrario. «mcp» è com'era
/// scritto prima di avere un verbo.
final Map<String, ToolType> _toolOfVerb = {
  for (final t in ToolType.values) t.name: t,
  for (final e in _verbs.entries) e.value: e.key,
};

final _header = RegExp(
  r'^\*\*([✓✗]) ([^*\n]+)\*\*(?: `([^`]*)`)?',
  multiLine: true,
);
final _gate = RegExp(r'^(🛡️|⛔|📋) \*\*QA Gate([^*\n]*)\*\*', multiLine: true);
final _fencedBody = RegExp(r'^ · \d+ (?:riga|righe)\n(`{3,})[^\n`]*\n');

/// Divide il testo di un passo in ciò che il modello ha scritto e nei
/// risultati degli strumenti: l'inverso di [toolResultMarkdown] e delle
/// righe «QA Gate» della chat.
(String prose, List<ToolOutcome> outcomes) splitToolResults(String content) {
  final outcomes = <ToolOutcome>[];
  int? proseEnd;
  var at = 0;
  while (at < content.length) {
    final head = _nextHeader(content, at);
    if (head == null) break;
    proseEnd ??= head.start;
    if (head.pattern == _gate) {
      final next = _nextHeader(content, head.end);
      final end = next?.start ?? content.length;
      final said = head.group(2)!;
      outcomes.add(
        ToolOutcome(
          tool: ToolType.verify,
          ok: head.group(1) != '⛔',
          output: content
              .substring(head.end, end)
              .replaceFirst(RegExp(r'^ — '), '')
              .trim(),
          target: said.contains('skipped') ? 'plan mode' : null,
        ),
      );
      at = end;
      continue;
    }
    final tool = _toolOfVerb[head.group(2)]!;
    final rest = content.substring(head.end);
    var output = '';
    final fenced = _fencedBody.firstMatch(rest);
    if (fenced != null) {
      final close = rest.indexOf('\n${fenced.group(1)}', fenced.end - 1);
      final bodyEnd = close < 0 ? rest.length : close;
      output = bodyEnd <= fenced.end ? '' : rest.substring(fenced.end, bodyEnd);
      at =
          head.end +
          (close < 0 ? rest.length : close + 1 + fenced.group(1)!.length);
    } else {
      final eol = rest.indexOf('\n');
      final line = eol < 0 ? rest : rest.substring(0, eol);
      output = line.replaceFirst(RegExp(r'^ · '), '').trim();
      at = head.end + line.length;
    }
    final target = head.group(3);
    final slash = tool == ToolType.mcp ? target?.indexOf('/') ?? -1 : -1;
    outcomes.add(
      ToolOutcome(
        tool: tool,
        ok: head.group(1) == '✓',
        target: slash < 0 ? target : null,
        server: slash < 0 ? null : target!.substring(0, slash),
        name: slash < 0 ? null : target!.substring(slash + 1),
        output: output,
      ),
    );
  }
  return (content.substring(0, proseEnd ?? content.length).trim(), outcomes);
}

/// La prima intestazione da [from] in poi. Un grassetto del modello che le
/// somiglia ma non nomina uno strumento resta prosa.
RegExpMatch? _nextHeader(String content, int from) {
  RegExpMatch? tool;
  for (final m in _header.allMatches(content, from)) {
    if (_toolOfVerb.containsKey(m.group(2))) {
      tool = m;
      break;
    }
  }
  final gate = _gate.allMatches(content, from).firstOrNull;
  if (tool == null || gate == null) return tool ?? gate;
  return tool.start < gate.start ? tool : gate;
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
