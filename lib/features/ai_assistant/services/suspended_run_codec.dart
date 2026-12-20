import 'agentic_runner.dart' show AgentTurn, SegmentEndReason, SuspendedRun;

/// The run an office agent stopped at to ask the person (O2, plan
/// 2026-11-13, task 5), as the JSON of its file: what the answer given
/// after a restart goes on from. No I/O here: the file is
/// `suspended_run_store.dart`'s.
///
/// The file holds what the chat already keeps of its own runs (what the
/// agent read, the commands it ran), so it never leaves the app's data
/// folder and it is deleted as soon as the run is taken back.

/// What says the file is ours: anything else is not read.
const kSuspendedRunFormat = 'brainiac.suspended-run';

/// The version this build writes and reads. A file with a higher one was
/// written by a newer build: it is left as it is, never read as ours.
const kSuspendedRunVersion = 1;

/// The most a run may weigh on disk, as UTF-8: past it, it is not saved and
/// the answer can only start the task again.
const kSuspendedRunMaxBytes = 8 * 1024 * 1024;

/// A file of a version newer than [kSuspendedRunVersion]: not broken, only
/// not ours to read. Kept on disk.
class NewerSuspendedRunException implements Exception {
  final int version;
  const NewerSuspendedRunException(this.version);

  @override
  String toString() =>
      'NewerSuspendedRunException: version $version > $kSuspendedRunVersion';
}

const _roles = {'system', 'user', 'assistant'};

/// [r] as the JSON of its file, every field written.
Map<String, Object?> encodeSuspendedRun(SuspendedRun r) => {
  'format': kSuspendedRunFormat,
  'version': kSuspendedRunVersion,
  'conversation': [
    for (final t in r.conversation) {'role': t.role, 'content': t.content},
  ],
  'request': r.request,
  'dirty': r.dirty.toList(),
  'gateRefusals': r.gateRefusals,
  'resumes': r.resumes,
  'endReason': r.endReason.name,
  'verifyErrors': r.verifyErrors,
  'verifyRed': r.verifyRed,
  'fixPending': r.fixPending,
  'reasoningOff': r.reasoningOff,
};

/// The run in [json], read strictly: a run read wrong would put words in
/// the model's mouth, so anything off is a [FormatException] rather than a
/// guess. A version newer than ours is a [NewerSuspendedRunException].
SuspendedRun decodeSuspendedRun(Object? json) {
  if (json is! Map) throw const FormatException('not a suspended run');
  if (json['format'] != kSuspendedRunFormat) {
    throw FormatException('format ${json['format']}');
  }
  final version = json['version'];
  if (version is! int || version < 1) {
    throw FormatException('version $version');
  }
  if (version > kSuspendedRunVersion) {
    throw NewerSuspendedRunException(version);
  }

  final rawTurns = json['conversation'];
  if (rawTurns is! List || rawTurns.isEmpty) {
    throw const FormatException('conversation');
  }
  final conversation = <AgentTurn>[
    for (final t in rawTurns)
      if (t is Map &&
          t['role'] is String &&
          _roles.contains(t['role']) &&
          t['content'] is String)
        AgentTurn(t['role'] as String, t['content'] as String)
      else
        throw FormatException('turn $t'),
  ];

  final request = json['request'];
  if (request is! int || request < 0 || request >= conversation.length) {
    throw FormatException('request $request');
  }

  final rawDirty = json['dirty'] ?? const <Object?>[];
  if (rawDirty is! List || rawDirty.any((d) => d is! String)) {
    throw FormatException('dirty $rawDirty');
  }

  final endName = json['endReason'];
  final endReason = SegmentEndReason.values
      .where((r) => r.name == endName)
      .firstOrNull;
  if (endReason == null) throw FormatException('endReason $endName');

  final verifyErrors = json['verifyErrors'];
  if (verifyErrors != null && verifyErrors is! String) {
    throw const FormatException('verifyErrors');
  }

  return SuspendedRun(
    conversation: List.unmodifiable(conversation),
    request: request,
    dirty: {for (final d in rawDirty) d as String},
    gateRefusals: _count(json, 'gateRefusals'),
    resumes: _count(json, 'resumes'),
    endReason: endReason,
    verifyErrors: verifyErrors as String?,
    verifyRed: _flag(json, 'verifyRed'),
    fixPending: _flag(json, 'fixPending'),
    reasoningOff: _flag(json, 'reasoningOff'),
  );
}

int _count(Map<Object?, Object?> json, String key) {
  final v = json[key] ?? 0;
  if (v is! int || v < 0) throw FormatException('$key $v');
  return v;
}

bool _flag(Map<Object?, Object?> json, String key) {
  final v = json[key] ?? false;
  if (v is! bool) throw FormatException('$key $v');
  return v;
}
