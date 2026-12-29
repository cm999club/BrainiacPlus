import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_paste.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  McpServerConfig one(String text) => parseMcpPaste(text).servers.single;

  test('a command line, with its name from the package', () {
    final s = one('npx -y @modelcontextprotocol/server-memory@2.2.4');
    expect(s.name, 'memory');
    expect(s.command, 'npx');
    expect(s.args, ['-y', '@modelcontextprotocol/server-memory@2.2.4']);
    expect(s.trusted, isFalse);
    expect(one('uvx mcp-server-fetch==2026.12.25').name, 'fetch');
    expect(
      one(r'C:\obscura\obscura.exe mcp').command,
      r'C:\obscura\obscura.exe',
    );
    expect(one('/opt/tools/files-mcp --stdio').name, 'files');
  });

  test('quotes, variables in front, a fence, a prompt and joined lines', () {
    final s = one(
      '```bash\n\$ API_KEY="a=b c" npx -y pkg-mcp \\\n  "/home/me/My Projects"\n```',
    );
    expect(s.env, {'API_KEY': 'a=b c'});
    expect(s.args, ['-y', 'pkg-mcp', '/home/me/My Projects']);
    expect(s.name, 'pkg');
  });

  test('«claude mcp add», a program and an address', () {
    final s = one(
      'claude mcp add -s user -e TOKEN=x=1 notes -- npx -y notes-mcp -v 2',
    );
    expect(s.name, 'notes');
    expect(s.env, {'TOKEN': 'x=1'});
    expect(s.args, ['-y', 'notes-mcp', '-v', '2']);
    final r = one(
      'claude mcp add --transport http linear https://mcp.linear.app/mcp '
      '--header "Authorization: Bearer <KEY>"',
    );
    expect(r.name, 'linear');
    expect(r.url, 'https://mcp.linear.app/mcp');
    expect(r.headers, {'Authorization': 'Bearer <KEY>'});
  });

  test('an address, named after its site; plain http is refused', () {
    expect(one('https://mcp.notion.com/mcp').name, 'notion');
    expect(parseMcpPaste('http://mcp.notion.com/mcp').isEmpty, isTrue);
  });

  test('the README block, one server or more', () {
    expect(
      parseMcpPaste(
        '{"mcpServers": {"a": {"command": "npx", "args": ["x"]},'
        ' "b": {"url": "https://b.dev/mcp"}}}',
      ).servers.map((s) => s.name),
      ['a', 'b'],
    );
    expect(parseMcpPaste('{"mcpServers": ').isEmpty, isTrue);
  });

  test('prose and half commands are not servers', () {
    for (final text in [
      '',
      'usa questo server per i file',
      'npx',
      'npx "aperto',
      'rm -rf cartella',
      'claude mcp add solo',
      'npx a\nnpx b',
    ]) {
      expect(parseMcpPaste(text).servers, isEmpty, reason: text);
    }
  });
}
