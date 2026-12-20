/// Which agent a piece of work belongs to, as data: a project's subagent
/// (`.brainiac/agents/<id>.md`) or the project's generalist.
///
/// The office of Workspace V.3D stores it on a workstation and the
/// background queue stores it on a task; neither ever turns it into a
/// runner by itself — the run reads the agent again when it starts
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md).
///
/// It lives with the AI area because the agent is the AI's: the room
/// imports it, never the other way round. Pure Dart.
library;

import 'project_agent.dart';

/// What kind of agent an [AgentRef] names. `registry` (the app's
/// personas) is reserved for later and refused when read.
enum AgentRefKind { project, generalist }

class AgentRef {
  final AgentRefKind kind;

  /// The project's folder: absolute, no `..`, at most [maxPathChars].
  final String projectPath;

  /// The subagent's slug (`[a-z0-9._-]`), present exactly when [kind] is
  /// [AgentRefKind.project].
  final String? agentId;

  const AgentRef({required this.kind, required this.projectPath, this.agentId});

  static const maxPathChars = 512;
  static const maxIdChars = 128;

  static final _slug = RegExp(r'^[a-z0-9._-]+$');
  static final _control = RegExp(r'[\u0000-\u001F\u007F]');

  /// How the run records name this agent: `project:<id>` for a subagent,
  /// `project` for the generalist.
  String get recordId => switch (kind) {
    AgentRefKind.project => '${ProjectAgent.recordPrefix}$agentId',
    AgentRefKind.generalist => ProjectAgent.generalistRecordId,
  };

  /// The agent a run record names inside [projectPath]; null when
  /// [recordId] is not a project's agent (an app persona, garbage) or the
  /// result would not be [isValid].
  static AgentRef? fromRecordId(
    String recordId, {
    required String projectPath,
  }) {
    final AgentRef ref;
    if (recordId == ProjectAgent.generalistRecordId) {
      ref = AgentRef(kind: AgentRefKind.generalist, projectPath: projectPath);
    } else if (recordId.startsWith(ProjectAgent.recordPrefix)) {
      ref = AgentRef(
        kind: AgentRefKind.project,
        projectPath: projectPath,
        agentId: recordId.substring(ProjectAgent.recordPrefix.length),
      );
    } else {
      return null;
    }
    return ref.isValid ? ref : null;
  }

  /// Whether the fields have the shape a stored reference must have.
  bool get isValid => _pathIsValid(projectPath) && _idIsValid();

  static bool _pathIsValid(String path) =>
      path.isNotEmpty &&
      path.length <= maxPathChars &&
      path.startsWith('/') &&
      !_control.hasMatch(path) &&
      !path.split('/').contains('..');

  bool _idIsValid() {
    final id = agentId;
    if (kind == AgentRefKind.generalist) return id == null;
    return id != null &&
        id.length <= maxIdChars &&
        id != '.' &&
        id != '..' &&
        _slug.hasMatch(id);
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'projectPath': projectPath,
    if (agentId != null) 'agentId': agentId,
  };

  /// Reads a reference written by [toJson]. Only the types are checked
  /// here; [isValid] says whether the values are acceptable.
  static AgentRef fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('«agent» deve essere un oggetto.');
    }
    final kindName = json['kind'];
    if (kindName == 'registry') {
      throw const FormatException(
        '«agent.kind»: «registry» è riservato e non si può ancora usare.',
      );
    }
    AgentRefKind? kind;
    for (final k in AgentRefKind.values) {
      if (k.name == kindName) kind = k;
    }
    if (kind == null) {
      throw FormatException(
        '«agent.kind» deve essere uno fra: '
        '${AgentRefKind.values.map((k) => k.name).join(', ')}.',
      );
    }
    final path = json['projectPath'];
    if (path is! String) {
      throw const FormatException(
        '«agent.projectPath» manca o non è un testo.',
      );
    }
    final id = json['agentId'];
    if (id != null && id is! String) {
      throw const FormatException('«agent.agentId» deve essere un testo.');
    }
    return AgentRef(kind: kind, projectPath: path, agentId: id as String?);
  }

  @override
  bool operator ==(Object other) =>
      other is AgentRef &&
      other.kind == kind &&
      other.projectPath == projectPath &&
      other.agentId == agentId;

  @override
  int get hashCode => Object.hash(kind, projectPath, agentId);

  @override
  String toString() => 'AgentRef($recordId @ $projectPath)';
}
