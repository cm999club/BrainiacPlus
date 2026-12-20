import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/markdown_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

ToolResult _r(
  ToolType t,
  String out, {
  String? path,
  String? cmd,
  bool ok = true,
}) => ToolResult(
  call: AgentToolCall(tool: t, path: path, command: cmd),
  ok: ok,
  output: out,
);

void main() {
  test('a read file becomes a header plus a fenced block in its language', () {
    final md = toolResultMarkdown(
      _r(
        ToolType.readFile,
        'Contents of pubspec.yaml:\n# The name\nname: rete7\n# fonts:\n',
        path: 'pubspec.yaml',
      ),
    );
    expect(md, startsWith('**✓ legge** `pubspec.yaml` · 3 righe'));
    final blocks = parseMarkdownBlocks(md);
    // No heading came out of the YAML comments: they are code now.
    expect(blocks.where((b) => b.kind == MdBlockKind.heading), isEmpty);
    final code = blocks.singleWhere((b) => b.kind == MdBlockKind.code);
    expect(code.language, 'yaml');
    expect(code.text, '# The name\nname: rete7\n# fonts:');
  });

  test('backticks inside the output cannot close the block early', () {
    final md = toolResultMarkdown(
      _r(
        ToolType.readFile,
        'Contents of README.md:\nUso:\n```\nflutter run\n```\nfine',
        path: 'README.md',
      ),
    );
    final code = parseMarkdownBlocks(
      md,
    ).singleWhere((b) => b.kind == MdBlockKind.code);
    expect(code.text, 'Uso:\n```\nflutter run\n```\nfine');
  });

  test('a short one-line outcome stays inline', () {
    final md = toolResultMarkdown(
      _r(
        ToolType.writeFile,
        'Wrote lib/main.dart (1.2 KB)',
        path: 'lib/main.dart',
      ),
    );
    expect(md, '**✓ scrive** `lib/main.dart` · Wrote lib/main.dart (1.2 KB)');
  });

  test('a command shows what ran and its output as console text', () {
    final md = toolResultMarkdown(
      _r(
        ToolType.run,
        'line1\nline2\nexit code: 1',
        cmd: 'flutter test',
        ok: false,
      ),
    );
    expect(md, startsWith('**✗ esegue** `flutter test` · 3 righe'));
    expect(
      parseMarkdownBlocks(
        md,
      ).singleWhere((b) => b.kind == MdBlockKind.code).language,
      'console',
    );
  });

  test('a four-backtick fence parses and closes only on four', () {
    final blocks = parseMarkdownBlocks('````md\na\n```\nb\n````\ndopo');
    final code = blocks.firstWhere((b) => b.kind == MdBlockKind.code);
    expect(code.text, 'a\n```\nb');
    expect(code.language, 'md');
  });

  test('un JSON su una riga (un server MCP) arriva indentato, come json', () {
    final md = toolResultMarkdown(
      _r(
        ToolType.mcp,
        '{"username":"cm.999club","followers":1200,"media":[{"id":"1"},{"id":"2"}]}',
      ),
    );
    final code = parseMarkdownBlocks(
      md,
    ).singleWhere((b) => b.kind == MdBlockKind.code);
    expect(code.language, 'json');
    expect(code.text, contains('\n  "followers": 1200,'));
    expect(md, contains('· 12 righe'));
  });
}
