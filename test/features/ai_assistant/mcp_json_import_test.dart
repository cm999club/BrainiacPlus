import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_json_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseMcpSnippet', () {
    test('reads the Claude Desktop block, untrusted and enabled', () {
      final r = parseMcpSnippet('''
{
  "mcpServers": {
    "files": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-filesystem", "/home/me/My Projects"],
      "env": {"API_KEY": "a=b=c", "PORT": 8080}
    }
  }
}''');
      expect(r.error, isNull);
      final s = r.servers.single;
      expect(s.name, 'files');
      expect(s.command, 'npx');
      // Un argomento con gli spazi resta uno.
      expect(s.args.last, '/home/me/My Projects');
      expect(s.env, {'API_KEY': 'a=b=c', 'PORT': '8080'});
      expect(s.enabled, isTrue);
      expect(s.trusted, isFalse);
    });

    test('a snippet that says trusted still arrives untrusted', () {
      final r = parseMcpSnippet(
        '{"mcpServers": {"x": {"command": "x", "trusted": true}}}',
      );
      expect(r.servers.single.trusted, isFalse);
    });

    test('reads the VS Code «servers» block and the inner object alone', () {
      expect(
        parseMcpSnippet(
          '{"servers": {"git": {"command": "uvx", "args": ["mcp-server-git"]}}}',
        ).servers.single.name,
        'git',
      );
      final two = parseMcpSnippet(
        '{"a": {"command": "x"}, "b": {"command": "y"}}',
      );
      expect(two.servers.map((s) => s.name), ['a', 'b']);
    });

    test('one server without a name takes the fallback', () {
      final r = parseMcpSnippet(
        '{"command": "npx", "args": ["-y", "pkg"]}',
        fallbackName: 'nuovo',
      );
      expect(r.servers.single.name, 'nuovo');
    });

    test('one entry cut out of a larger object, trailing comma included', () {
      final r = parseMcpSnippet('"time": {"command": "uvx"},');
      expect(r.servers.single.name, 'time');
    });

    test('SSE, insecure remotes, command-less and taken names are left out '
        'with a reason', () {
      final r = parseMcpSnippet(
        '''
{"mcpServers": {
  "remote": {"url": "http://example.com/mcp"},
  "sse": {"type": "sse", "command": "x"},
  "empty": {"args": []},
  "files": {"command": "npx"},
  "dup": {"command": "a"}
}}''',
        existingNames: {'files'},
      );
      expect(r.servers.map((s) => s.name), ['dup']);
      expect(
        {for (final s in r.skipped) s.name: s.reason},
        {
          'remote': McpImportSkip.remote,
          'sse': McpImportSkip.remote,
          'empty': McpImportSkip.noCommand,
          'files': McpImportSkip.exists,
        },
      );
    });

    test('a Streamable HTTP server on https comes in, with its headers', () {
      final r = parseMcpSnippet(
        '{"mcpServers": {"notion": {"type": "http", '
        '"url": "https://mcp.notion.com/mcp", '
        '"headers": {"Authorization": "Bearer abc"}}}}',
      );
      final s = r.servers.single;
      expect(s.isRemote, isTrue);
      expect(s.url, 'https://mcp.notion.com/mcp');
      expect(s.headers, {'Authorization': 'Bearer abc'});
      expect(s.trusted, isFalse);
    });

    test('«disabled» in the snippet keeps the server off', () {
      final r = parseMcpSnippet(
        '{"mcpServers": {"x": {"command": "x", "disabled": true}}}',
      );
      expect(r.servers.single.enabled, isFalse);
    });

    test('text that is not JSON says so, empty text says nothing', () {
      expect(parseMcpSnippet('{ nope').error, isNotNull);
      expect(parseMcpSnippet('[1, 2]').error, isNotNull);
      expect(parseMcpSnippet('   ').isEmpty, isTrue);
    });
  });
}
