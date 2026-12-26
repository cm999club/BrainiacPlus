import 'package:path/path.dart' as p;

import '../vault/vault_yaml_reader.dart';
import 'agent_tool_call.dart';

/// One of a project's own subagents, from `.brainiac/agents/<id>.md`
/// (docs/superpowers/specs/2026-10-20-project-subagents-design.md).
///
/// The header says who it is and how far it may go — [folders] it writes
/// in, [tools] it calls, the [model] it runs on — and the body is its
/// prompt. Every limit narrows the run it works in and never widens it:
/// that is decided where the run is built (`ExecutionPolicy.narrowedTo`),
/// this class only reads and writes the file. Pure Dart.
class ProjectAgent {
  /// The file's slug: `[a-z0-9._-]`, never free text in a path.
  final String id;

  /// What it is called, on one line, at most [maxNameChars].
  final String name;

  /// What it does, on one line, at most [maxRoleChars]: the planner reads
  /// it to decide who gets a subtask.
  final String role;

  /// The project folders it writes in, relative and normalized (`.` is the
  /// whole project). Empty: the run's perimeter, the whole project.
  final List<String> folders;

  /// The only tools it calls (`done` always too). Null: the run's.
  final Set<ToolType>? tools;

  /// A model id on the run's engine. Null: the run's model. Never an
  /// address: the engine stays the one in the settings.
  final String? model;

  /// Its prompt: the file's body.
  final String prompt;

  /// What reading the file dropped, in Italian, for the panel: a folder
  /// outside the project, an unknown tool, a key it does not know.
  final List<String> problems;

  /// False when the header could not be read: the panel shows it with the
  /// error, and the team leaves it out.
  final bool readable;

  const ProjectAgent({
    required this.id,
    required this.name,
    this.role = '',
    this.folders = const [],
    this.tools,
    this.model,
    this.prompt = '',
    this.problems = const [],
    this.readable = true,
  });

  static const maxNameChars = 60;
  static const maxRoleChars = 200;

  /// How much of the prompt reaches the persona block.
  static const maxPromptChars = 4000;

  /// The keys a header may have.
  static const keys = {'name', 'role', 'folders', 'tools', 'model'};

  /// The tools a header may name, in the order the model sees them
  /// (`AgentToolSchemas.all`): every built-in one but `done` (always
  /// there), and `mcp` for the MCP servers.
  static const List<ToolType> namedTools = [
    ToolType.readFile,
    ToolType.listDir,
    ToolType.codeMap,
    ToolType.grep,
    ToolType.editFile,
    ToolType.writeFile,
    ToolType.run,
    ToolType.search,
    ToolType.fetch,
    ToolType.status,
    ToolType.verify,
    ToolType.remember,
    ToolType.proposeUpdate,
    ToolType.schedule,
    ToolType.projects,
    ToolType.package,
    ToolType.apps,
    ToolType.ask,
    ToolType.skill,
    ToolType.phone,
    ToolType.github,
    ToolType.browser,
    ToolType.generate,
    ToolType.images,
    ToolType.mcp,
  ];

  /// How this subagent is recorded on a run (the knowledge graph, the
  /// metrics, the team's checklist): namespaced, so one called `test` is
  /// never the app's Test Agent.
  String get recordId => '$recordPrefix$id';

  /// The prefix of [recordId].
  static const recordPrefix = 'project:';

  /// How a subtask of the project's generalist is recorded: the project's
  /// team, without a subagent's persona or limits.
  static const generalistRecordId = 'project';

  /// File-safe id from a name: the skills' rule (lowercase, spaces to
  /// dashes, `[a-z0-9._-]` only).
  static String slugify(String name) {
    final lowered = name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '-');
    return lowered.replaceAll(RegExp(r'[^a-z0-9._-]'), '');
  }

  static final _modelId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,127}$');

  /// Whether [model] reads as a model id: letters, digits and `._:/@+-`,
  /// starting with a letter or a digit, no `://`.
  static bool isModelId(String model) =>
      _modelId.hasMatch(model) && !model.contains('://');

  /// [text] on one line: every run of white space (newlines, tabs, control
  /// characters) becomes one space, cut at [max].
  static String _oneLine(String text, int max) {
    final line = text
        .replaceAll(RegExp(r'[\s\u0000-\u001F\u007F]+'), ' ')
        .trim();
    return line.length <= max ? line : line.substring(0, max).trimRight();
  }

  /// Reads the file [text] of subagent [id]. Never throws: a header it
  /// cannot read gives an unreadable agent that keeps the whole text as its
  /// prompt, so the editor can still show it.
  factory ProjectAgent.parse(String id, String text) {
    final normal = text.replaceAll('\r\n', '\n');
    if (!normal.startsWith('---\n')) {
      return ProjectAgent(id: id, name: id, prompt: normal.trim());
    }
    final Map<String, Object?>? read;
    try {
      read = readFrontmatter(normal);
    } on FormatException catch (e) {
      return _unreadable(id, text, e.message);
    }
    if (read == null) return _unreadable(id, text, 'manca il --- finale');
    final header = read;
    // The body after the closing line; an empty header closes at once.
    final rest = normal.substring(4);
    final close =
        rest.startsWith('---') && (rest.length == 3 || rest[3] == '\n')
        ? (rest.length == 3 ? 3 : 4)
        : RegExp(r'\n---(\n|$)').firstMatch(rest)!.end;
    final body = rest.substring(close).trim();

    final problems = <String>[];
    for (final key in header.keys) {
      if (!keys.contains(key)) {
        problems.add('campo sconosciuto, ignorato: $key');
      }
    }
    String? scalar(String key) {
      final v = header[key];
      return v == null ? null : '$v';
    }

    final name = _oneLine(scalar('name') ?? '', maxNameChars);
    final folders = <String>[];
    for (final raw in _list(header['folders'])) {
      final folder = _folder(raw);
      if (folder == null) {
        problems.add('$outsideFolderProblem$raw');
      } else if (!folders.contains(folder)) {
        folders.add(folder);
      }
    }
    Set<ToolType>? tools;
    if (header.containsKey('tools')) {
      tools = {};
      for (final raw in _list(header['tools'])) {
        final toolName = raw.trim().toLowerCase();
        if (toolName == 'done') continue;
        // mcp_script and mcp_search are ways of using MCP, not tools of
        // their own: naming one gives the agent `mcp`, which carries both.
        final tool =
            toolName == 'mcp' ||
                toolName == 'mcp_script' ||
                toolName == 'mcp_search'
            ? ToolType.mcp
            : AgentToolCall.typeFromName(toolName);
        if (tool == ToolType.unknown) {
          problems.add('strumento sconosciuto, ignorato: $raw');
        } else {
          tools.add(tool);
        }
      }
    }
    var model = scalar('model')?.trim();
    if (model != null && model.isEmpty) model = null;
    if (model != null && !isModelId(model)) {
      problems.add('modello non valido, ignorato: $model');
      model = null;
    }
    return ProjectAgent(
      id: id,
      name: name.isEmpty ? id : name,
      role: _oneLine(scalar('role') ?? '', maxRoleChars),
      folders: List.unmodifiable(folders),
      tools: tools == null ? null : Set.unmodifiable(tools),
      model: model,
      prompt: body,
      problems: List.unmodifiable(problems),
    );
  }

  static ProjectAgent _unreadable(String id, String text, String why) =>
      ProjectAgent(
        id: id,
        name: id,
        prompt: text,
        problems: ['intestazione non leggibile: $why'],
        readable: false,
      );

  /// A list value: a YAML list, or one string with commas between items.
  static List<String> _list(Object? value) => switch (value) {
    null => const [],
    final List<Object?> items => [
      for (final i in items)
        if (i != null && '$i'.trim().isNotEmpty) '$i'.trim(),
    ],
    _ => [
      for (final part in '$value'.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ],
  };

  /// [raw] as a project-relative folder, or null when it is not one: an
  /// absolute path, one that climbs out with `..`, or a control character.
  static String? _folder(String raw) {
    var f = raw.trim();
    if (f.isEmpty || RegExp(r'[\u0000-\u001F\u007F\\]').hasMatch(f)) {
      return null;
    }
    if (p.posix.isAbsolute(f) || f.startsWith('~')) return null;
    f = p.posix.normalize(f);
    if (f == '..' || f.startsWith('../')) return null;
    return f;
  }

  /// How [problems] begins for a folder the header named outside the
  /// project.
  static const outsideFolderProblem = 'cartella fuori dal progetto, ignorata: ';

  /// The header named folders and every one was thrown out: it asked to be
  /// narrow, and [folders] is empty only because of that. Its runs fail
  /// closed rather than read empty as the whole project.
  bool get lostEveryFolder =>
      folders.isEmpty &&
      problems.any((p) => p.startsWith(outsideFolderProblem));

  /// Where it writes, absolute under [root]; null when it names no folder
  /// (the run's perimeter).
  List<String>? writePathsIn(String root) =>
      folders.isEmpty ? null : [for (final f in folders) p.join(root, f)];

  /// The persona block of its runs: who it is, its prompt (cut at
  /// [maxPromptChars]), and the limits the run enforces — said so the model
  /// does not waste a step on a refusal.
  String get persona {
    final b = StringBuffer(
      'You are «$name», one of this project\'s own '
      'subagents.',
    );
    if (role.isNotEmpty) b.write('\nRole: $role');
    final body = prompt.trim();
    if (body.isNotEmpty) {
      b.write('\n\n');
      b.write(
        body.length <= maxPromptChars
            ? body
            : '${body.substring(0, maxPromptChars)}\n…[prompt cut]',
      );
    }
    if (folders.isNotEmpty) {
      b.write(
        '\n\nYou write only inside: '
        '${folders.map((f) => f == '.' ? './' : '$f/').join(', ')} — '
        'writes anywhere else are refused.',
      );
    }
    final allowed = tools;
    if (allowed != null) {
      final names = [
        for (final t in namedTools)
          if (allowed.contains(t)) AgentToolCall.nameOf(t),
        'done',
      ];
      b.write('\nYour tools: ${names.join(', ')} — any other tool is refused.');
    }
    return b.toString();
  }

  /// The file, in its canonical form: every value double-quoted, a field
  /// left at its default not written (but an empty [tools] is: it means
  /// «only done»).
  String toMarkdown() {
    final b = StringBuffer('---\n')
      ..writeln('name: ${_quote(name)}')
      ..writeln('role: ${_quote(role)}');
    if (folders.isNotEmpty) {
      b.writeln('folders: [${folders.map(_quote).join(', ')}]');
    }
    final allowed = tools;
    if (allowed != null) {
      final names = [
        for (final t in namedTools)
          if (allowed.contains(t)) AgentToolCall.nameOf(t),
      ];
      b.writeln('tools: [${names.map(_quote).join(', ')}]');
    }
    if (model != null) b.writeln('model: ${_quote(model!)}');
    b.writeln('---');
    final body = prompt.trim();
    if (body.isNotEmpty) b.writeln(body);
    return b.toString();
  }

  static String _quote(String s) {
    final escaped = s
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\t', r'\t')
        .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ');
    return '"$escaped"';
  }

  ProjectAgent copyWith({
    String? name,
    String? role,
    List<String>? folders,
    Set<ToolType>? Function()? tools,
    String? Function()? model,
    String? prompt,
  }) => ProjectAgent(
    id: id,
    name: name ?? this.name,
    role: role ?? this.role,
    folders: folders ?? this.folders,
    tools: tools == null ? this.tools : tools(),
    model: model == null ? this.model : model(),
    prompt: prompt ?? this.prompt,
    problems: problems,
    readable: readable,
  );
}
