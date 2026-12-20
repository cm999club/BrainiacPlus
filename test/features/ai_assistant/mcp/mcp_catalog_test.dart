import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _entry(Map<String, Object?> server, {String? status}) => {
  'server': {'version': '1.0.0', ...server},
  '_meta': {
    'io.modelcontextprotocol.registry/official': {'status': status ?? 'active'},
  },
};

void main() {
  test(
    'a page reads entries, skips the withdrawn ones and keeps the cursor',
    () {
      final page = parseCatalogPage(
        jsonEncode({
          'servers': [
            _entry({'name': 'io.github.a/one'}),
            _entry({'name': 'io.github.a/two'}, status: 'deleted'),
            {'oops': true},
          ],
          'metadata': {'nextCursor': 'io.github.a/one:1.0.0'},
        }),
      )!;
      expect(page.entries.map((e) => e.name), ['io.github.a/one']);
      expect(page.next, 'io.github.a/one:1.0.0');
      expect(parseCatalogPage('not json'), isNull);
    },
  );

  test('an npm package becomes npx with the version pinned, its required '
      'secret empty and required', () {
    final e = McpCatalogEntry.tryParse(
      _entry({
        'name': 'io.github.acme/notes-mcp',
        'title': 'Notes',
        'packages': [
          {
            'registryType': 'npm',
            'identifier': '@acme/notes-mcp',
            'version': '2.1.0',
            'transport': {'type': 'stdio'},
            'environmentVariables': [
              {'name': 'NOTES_TOKEN', 'isRequired': true, 'isSecret': true},
              {'name': 'NOTES_DEBUG'},
            ],
            'packageArguments': [
              {'type': 'positional', 'valueHint': 'folder', 'isRequired': true},
              {'type': 'named', 'name': '--mode', 'value': 'read'},
            ],
          },
        ],
      }),
    )!;
    expect(e.displayName, 'Notes');
    expect(e.publisher, 'io.github.acme');
    final d = mcpCatalogDraft(e, taken: {'notes'})!;
    expect(d.config.name, 'notes-2');
    expect(d.config.command, 'npx');
    expect(d.config.args, [
      '-y',
      '@acme/notes-mcp@2.1.0',
      '<folder>',
      '--mode',
      'read',
    ]);
    expect(d.config.env, {'NOTES_TOKEN': ''});
    expect(d.required, {'NOTES_TOKEN'});
    expect(d.config.trusted, isFalse);
  });

  test(
    'PyPI runs through uvx; a range is not a version and is not offered',
    () {
      McpCatalogEntry entry(String version) => McpCatalogEntry.tryParse(
        _entry({
          'name': 'io.github.acme/time',
          'packages': [
            {
              'registryType': 'pypi',
              'identifier': 'acme-time',
              'version': version,
              'transport': {'type': 'stdio'},
            },
          ],
        }),
      )!;
      expect(mcpCatalogDraft(entry('0.3.1'), taken: {})!.config.args, [
        'acme-time==0.3.1',
      ]);
      expect(entry('^0.3').addable, isFalse);
    },
  );

  test('a remote on https becomes a remote server; SSE and http are not '
      'offered', () {
    McpCatalogEntry entry(String type, String url) => McpCatalogEntry.tryParse(
      _entry({
        'name': 'com.example/notion',
        'remotes': [
          {
            'type': type,
            'url': url,
            'headers': [
              {
                'name': 'Authorization',
                'value': 'Bearer {token}',
                'isRequired': true,
                'isSecret': true,
              },
            ],
          },
        ],
      }),
    )!;
    final d = mcpCatalogDraft(
      entry('streamable-http', 'https://mcp.example.com/mcp'),
      taken: {},
    )!;
    expect(d.config.isRemote, isTrue);
    expect(d.config.url, 'https://mcp.example.com/mcp');
    expect(d.config.headers, {'Authorization': ''});
    expect(d.required, {'Authorization'});
    expect(entry('sse', 'https://x.example/sse').addable, isFalse);
    expect(entry('streamable-http', 'http://x.example/mcp').addable, isFalse);
  });

  test(
    'the search asks for the latest versions, with the words typed only',
    () async {
      Uri? asked;
      final client = McpCatalogClient(
        get: (url) async {
          asked = url;
          return (status: 200, body: '{"servers": [], "metadata": {}}');
        },
      );
      final page = await client.search(' github ');
      expect(page!.entries, isEmpty);
      expect(asked!.host, 'registry.modelcontextprotocol.io');
      expect(asked!.queryParameters, {
        'limit': '30',
        'version': 'latest',
        'search': 'github',
      });
      final down = McpCatalogClient(get: (_) async => throw Exception('x'));
      expect(await down.search('a'), isNull);
    },
  );
}
