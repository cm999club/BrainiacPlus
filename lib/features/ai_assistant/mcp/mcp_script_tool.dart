/// What the model sees of `mcp_script` (spec 2026-11-03-mcp-script-design):
/// the Python functions a script may call, the tool's schema, and the plan
/// mode preview. Pure Dart: it reads the MCP catalogue the registry already
/// publishes ([McpRegistry.toolSchemas]), so a tool kept out by an allowlist
/// is not a function either.
library;

/// One MCP tool as a Python function.
class ScriptFunction {
  const ScriptFunction({
    required this.pythonName,
    required this.toolName,
    required this.params,
    required this.required,
  });

  /// `<slug>__<tool>`, with what Python does not allow in a name as `_`.
  final String pythonName;

  /// The namespaced tool, `mcp__<slug>__<tool>`: what the call carries.
  final String toolName;

  /// The parameters a call may name, required first, in the schema's order.
  /// Names Python does not allow are left out: those go through `call_tool`.
  final List<String> params;

  /// The subset of [params] the schema requires.
  final Set<String> required;

  /// `github__search_issues(query, repo=None)`.
  String get signature =>
      '$pythonName(${[for (final p in params) required.contains(p) ? p : '$p=None'].join(', ')})';

  Map<String, Object?> toJson() => {
    'py': pythonName,
    'name': toolName,
    'params': params,
  };
}

final _notIdentifierChar = RegExp(r'[^A-Za-z0-9_]');
final _identifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

/// Python's reserved words: a parameter called `from` or `class` can not be
/// a keyword argument, so it goes through `call_tool` like any other name
/// Python refuses. A function name can not be one: it always holds `__`.
const _keywords = {
  'False',
  'None',
  'True',
  'and',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'class',
  'continue',
  'def',
  'del',
  'elif',
  'else',
  'except',
  'finally',
  'for',
  'from',
  'global',
  'if',
  'import',
  'in',
  'is',
  'lambda',
  'nonlocal',
  'not',
  'or',
  'pass',
  'raise',
  'return',
  'try',
  'while',
  'with',
  'yield',
};

bool _isParamName(String name) =>
    _identifier.hasMatch(name) && !_keywords.contains(name);

/// The functions of [toolSchemas] (OpenAI `function` schemas named
/// `mcp__<slug>__<tool>`), in their order. Two tools that map to the same
/// Python name: the first keeps it, the other is reachable through
/// `call_tool` only.
List<ScriptFunction> scriptFunctionsFrom(
  List<Map<String, dynamic>> toolSchemas,
) {
  final out = <ScriptFunction>[];
  final taken = <String>{};
  for (final schema in toolSchemas) {
    final function = schema['function'];
    if (function is! Map) continue;
    final name = function['name'];
    if (name is! String || !name.startsWith('mcp__')) continue;
    var py = name.substring('mcp__'.length).replaceAll(_notIdentifierChar, '_');
    if (py.isEmpty) continue;
    if (RegExp('^[0-9]').hasMatch(py)) py = '_$py';
    if (!taken.add(py)) continue;

    final parameters = function['parameters'];
    final properties = parameters is Map ? parameters['properties'] : null;
    final requiredRaw = parameters is Map ? parameters['required'] : null;
    final names = properties is Map
        ? [for (final k in properties.keys) '$k']
        : const <String>[];
    final requiredSet = {
      if (requiredRaw is List)
        for (final r in requiredRaw) '$r',
    };
    final usable = names.where(_isParamName).toList();
    out.add(
      ScriptFunction(
        pythonName: py,
        toolName: name,
        params: [
          ...usable.where(requiredSet.contains),
          ...usable.where((p) => !requiredSet.contains(p)),
        ],
        required: requiredSet.intersection(usable.toSet()),
      ),
    );
  }
  return out;
}

/// How many signatures the description lists: a 161-tool server without an
/// allowlist would otherwise put its catalogue in the prompt a second time.
const _maxListedSignatures = 60;

/// The `mcp_script` schema for [functions]. The description says when to
/// reach for it, not only what it does — the cheapest lever on a local
/// model (see AgentToolSchemas).
Map<String, dynamic> mcpScriptSchema(List<ScriptFunction> functions) {
  final listed = functions.take(_maxListedSignatures);
  final rest = functions.length - listed.length;
  return {
    'type': 'function',
    'function': {
      'name': 'mcp_script',
      'description':
          'Run a short Python script that calls the MCP tools as functions. '
          'Use it instead of single MCP calls when a task needs more than one '
          'call, or when a result is big and you only need part of it: the '
          'results stay inside the script and only what it prints comes '
          'back to you. Each function returns the tool\'s text; when it is '
          'JSON, r["key"], r.get("key") and r.json() read it. It raises '
          'ToolError when the call fails or is refused. They are already '
          'defined: nothing to import. call_tool("mcp__server__tool", {...}) reaches any '
          'tool, also one mcp_search can find. The script has no network, no files and no shell: only '
          'these functions. Print a short summary of what you found.\n'
          'Functions:\n'
          '${listed.map((f) => f.signature).join('\n')}'
          '${rest > 0 ? '\n… and $rest more, through call_tool.' : ''}',
      'parameters': {
        'type': 'object',
        'properties': {
          'content': {
            'type': 'string',
            'description': 'The Python script. Synchronous: no asyncio.',
          },
        },
        'required': ['content'],
      },
    },
  };
}

/// The functions of [functions] that [code] names, in the catalogue's order:
/// what plan mode can say about a script it does not run.
List<String> scriptFunctionsNamedIn(
  String code,
  List<ScriptFunction> functions,
) => [
  for (final f in functions)
    if (RegExp('\\b${RegExp.escape(f.pythonName)}\\s*\\(').hasMatch(code) ||
        code.contains(f.toolName))
      f.pythonName,
];
