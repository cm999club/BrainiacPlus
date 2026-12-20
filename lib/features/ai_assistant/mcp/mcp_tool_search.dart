import 'dart:convert';

import 'mcp_registry.dart';

/// The tools `mcp_search` found for one runner (spec 2026-11-03, «Fase
/// 2»): shared by the executor, which adds what a search returns, and the
/// chat, which sends their schemas on every call from then on. One per
/// runner, never global: what one conversation found does not show up in
/// another's catalogue.
class McpToolLoadout {
  final _found = <String>{};

  /// The namespaced names found so far, in the order they were found.
  Set<String> get names => Set.unmodifiable(_found);

  void addAll(Iterable<String> names) => _found.addAll(names);

  /// The schemas of what was found, as [registry] publishes them now: a
  /// tool whose server stopped being on demand is in the catalogue anyway,
  /// and one that left the allowlist or the server is gone from here too.
  List<Map<String, dynamic>> schemasIn(McpRegistry registry) => _found.isEmpty
      ? const []
      : [
          for (final s in registry.onDemandSchemas)
            if (_found.contains((s['function'] as Map)['name'])) s,
        ];
}

/// The `mcp_search` schema. The description names the on-demand servers
/// and how many tools each keeps: the model knows there is something to
/// look for, and where.
Map<String, dynamic> mcpSearchSchema(Map<String, int> onDemandCounts) => {
  'type': 'function',
  'function': {
    'name': 'mcp_search',
    'description':
        'Find tools of the MCP servers whose tools are not listed here: '
        '${[for (final e in onDemandCounts.entries) '${e.key} (${e.value} tools)'].join(', ')}. '
        'Call this before saying a server cannot do something. Search with a '
        'few words of what the tool does; the tools found can be called from '
        'your next step, by their full name.',
    'parameters': {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description': 'What the tool should do, in a few words.',
        },
      },
      'required': ['query'],
    },
  },
};

/// How much of one parameter schema the result shows: enough to call the
/// tool, not a second catalogue.
const _maxParametersChars = 800;

/// What `mcp_search` says back for [found], the result of looking for
/// [query] among [onDemandCounts]' servers.
String describeFound(
  String query,
  List<Map<String, dynamic>> found,
  Map<String, int> onDemandCounts,
) {
  if (found.isEmpty) {
    return 'No on-demand MCP tool matches "$query". On demand: '
        '${[for (final e in onDemandCounts.entries) '${e.key} (${e.value} tools)'].join(', ')}. '
        'Try other words.';
  }
  final buf = StringBuffer(
    'Found ${found.length} tool${found.length == 1 ? '' : 's'}; '
    'from your next step you can call ${found.length == 1 ? 'it' : 'them'} '
    'by name:\n',
  );
  for (final schema in found) {
    final function = schema['function'] as Map;
    var parameters = jsonEncode(function['parameters'] ?? const {});
    if (parameters.length > _maxParametersChars) {
      parameters = '${parameters.substring(0, _maxParametersChars)}…';
    }
    buf
      ..writeln('- ${function['name']}: ${function['description']}')
      ..writeln('  parameters: $parameters');
  }
  return buf.toString().trimRight();
}
