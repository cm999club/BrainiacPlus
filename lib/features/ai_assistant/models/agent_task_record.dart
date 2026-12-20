/// What a chat agent run leaves on its report message, saved with the
/// history: enough to pick the task up again after the app restarts.
///
/// «Continua», «Annulla le modifiche» and the agent's memory of the work
/// lived only in the controller. A restart — or the chat being rebuilt —
/// dropped all three while the transcript still showed the stopped run:
/// the only button left was ↻, and a typed «continua» started a new task
/// whose whole request was the word «continua».
class AgentTaskRecord {
  /// The task, as the run was given it (not «continua»).
  final String request;

  /// The undo record's id under the checkpoints folder; null when the run
  /// wrote nothing it could undo (a plan, a run that only read).
  final String? checkpointId;

  /// Files the run changed: a resumed run reports them as its own.
  final List<String> changed;

  /// The agent's own recap of the run — what the next task sees of it.
  final String digest;

  /// The run stopped where it can be taken up again: after a restart it
  /// starts over from [request], knowing [digest].
  final bool resumable;

  /// The run only proposed changes (Plan mode).
  final bool planMode;

  /// Files a plan proposed to change and did not write (F4 spec §5.5).
  final List<String> proposed;

  /// The folder the run worked in, the executor's: [changed] and
  /// [proposed] are relative to it. Null on records saved before it was
  /// kept, which get no impact strip (F4 spec §5.5).
  final String? root;

  const AgentTaskRecord({
    required this.request,
    this.checkpointId,
    this.changed = const [],
    required this.digest,
    this.resumable = false,
    this.planMode = false,
    this.proposed = const [],
    this.root,
  });

  Map<String, dynamic> toJson() => {
    'request': request,
    if (checkpointId != null) 'checkpointId': checkpointId,
    if (changed.isNotEmpty) 'changed': changed,
    'digest': digest,
    'resumable': resumable,
    if (planMode) 'planMode': true,
    if (proposed.isNotEmpty) 'proposed': proposed,
    if (root != null) 'root': root,
  };

  /// Null for anything unreadable: a damaged record costs the button, not
  /// the message.
  static AgentTaskRecord? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final request = json['request'];
    final digest = json['digest'];
    if (request is! String || digest is! String) return null;
    final checkpointId = json['checkpointId'];
    final changed = json['changed'];
    final proposed = json['proposed'];
    final root = json['root'];
    return AgentTaskRecord(
      request: request,
      checkpointId: checkpointId is String ? checkpointId : null,
      changed: changed is List
          ? changed.whereType<String>().toList()
          : const [],
      digest: digest,
      resumable: json['resumable'] == true,
      planMode: json['planMode'] == true,
      proposed: proposed is List
          ? proposed.whereType<String>().toList()
          : const [],
      root: root is String && root.isNotEmpty ? root : null,
    );
  }
}
