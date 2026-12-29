import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/services/inference_scope.dart';
import '../models/agent_tool_call.dart';
import '../models/tool_outcome.dart';
import 'document_marks.dart';
import 'operation_words.dart';

/// Where one call to a program is.
enum OperationPhase { waiting, running, done, failed, refused, stopped }

/// Where the program does the work: in the window the person has open, or in
/// a session of its own that shows nothing.
enum WorkPlace { openWindow, noWindow }

/// One call to an MCP server, from when the agent asks for it.
@immutable
class ToolOperation {
  const ToolOperation({
    required this.id,
    required this.words,
    required this.phase,
    this.startedAt,
    this.took,
    this.progress,
    this.note,
  });

  final int id;
  final OperationWords words;
  final OperationPhase phase;

  /// When the call left (or was asked for, while [OperationPhase.waiting]).
  /// Null for an operation read back from a saved conversation.
  final DateTime? startedAt;
  final Duration? took;

  /// 0 to 1, only when the server itself says how far it is.
  final double? progress;

  /// The server's own words on what it is doing.
  final String? note;

  bool get open =>
      phase == OperationPhase.waiting || phase == OperationPhase.running;

  ToolOperation _with({
    OperationPhase? phase,
    DateTime? startedAt,
    Duration? took,
    double? progress,
    String? note,
  }) => ToolOperation(
    id: id,
    words: words,
    phase: phase ?? this.phase,
    startedAt: startedAt ?? this.startedAt,
    took: took ?? this.took,
    progress: progress ?? this.progress,
    note: note ?? this.note,
  );
}

/// Everything a run did in one program.
@immutable
class ToolWork {
  const ToolWork({
    required this.server,
    required this.operations,
    this.dropped = 0,
    this.image,
    this.marks = const [],
    this.place,
  });

  /// The server's slug («vectorcraft», «blender»).
  final String server;

  /// Oldest first; the ones past [ToolActivity.maxOperations] are counted in
  /// [dropped].
  final List<ToolOperation> operations;
  final int dropped;

  /// The last picture the program gave of its own document.
  final Uint8List? image;

  /// What the agent touched in [image], in the order it did.
  final List<WorkMark> marks;
  final WorkPlace? place;

  int get count => operations.length + dropped;
  ToolOperation? get current =>
      operations.lastWhereOrNull((o) => o.open) ?? operations.lastOrNull;

  int get failed => operations
      .where(
        (o) =>
            o.phase == OperationPhase.failed ||
            o.phase == OperationPhase.refused,
      )
      .length;

  /// The time spent inside the program, without the model's own.
  Duration get took => operations.fold(
    Duration.zero,
    (sum, o) => sum + (o.took ?? Duration.zero),
  );

  ToolWork _with({
    List<ToolOperation>? operations,
    int? dropped,
    Uint8List? image,
    List<WorkMark>? marks,
    WorkPlace? place,
  }) => ToolWork(
    server: server,
    operations: operations ?? this.operations,
    dropped: dropped ?? this.dropped,
    image: image ?? this.image,
    marks: marks ?? this.marks,
    place: place ?? this.place,
  );

  /// The work of a conversation saved before this session: what was called
  /// and how it went, with no times and no picture.
  static List<ToolWork> fromOutcomes(Iterable<ToolOutcome> outcomes) {
    final by = <String, List<ToolOperation>>{};
    for (final o in outcomes) {
      final server = o.server, name = o.name;
      if (server == null || name == null) continue;
      final list = by.putIfAbsent(server, () => []);
      list.add(
        ToolOperation(
          id: list.length,
          words: describeOperation(name, o.args),
          phase: o.ok ? OperationPhase.done : OperationPhase.failed,
        ),
      );
    }
    return [
      for (final e in by.entries)
        ToolWork(server: e.key, operations: List.unmodifiable(e.value)),
    ];
  }
}

/// What the agents are doing inside other programs, call by call, while it
/// happens. The executor writes it, the chat draws it.
///
/// In memory on purpose, as `BackgroundRunLog`: a picture of the person's
/// document never lands on disk because of a card.
class ToolActivity extends ChangeNotifier {
  ToolActivity({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final ToolActivity instance = ToolActivity();

  static const maxRuns = 12;
  static const maxOperations = 200;

  final DateTime Function() _now;
  final _runs = <int, Map<String, ToolWork>>{};
  final _scopeOfCall = Expando<int>('tool-activity-scope');
  final _scopeOfMessage = <String, int>{};
  var _nextId = 0;
  var _told = false;

  /// The programs of the run in [scope], in the order it reached them.
  List<ToolWork> worksOf(int? scope) =>
      List.unmodifiable(_runs[scope]?.values ?? const <ToolWork>[]);

  /// The programs of the run that wrote one of these messages.
  List<ToolWork> worksOfMessages(Iterable<String> messageIds) {
    for (final id in messageIds) {
      final works = worksOf(_scopeOfMessage[id]);
      if (works.isNotEmpty) return works;
    }
    return const [];
  }

  /// The step [messageId] shows the results of [calls].
  void bind(String messageId, Iterable<AgentToolCall> calls) {
    for (final c in calls) {
      final scope = _scopeOfCall[c];
      if (scope == null) continue;
      _scopeOfMessage[messageId] = scope;
      while (_scopeOfMessage.length > 2000) {
        _scopeOfMessage.remove(_scopeOfMessage.keys.first);
      }
      return;
    }
  }

  /// [call] belongs to the run of the current zone, even if it opens no
  /// operation of its own (a script that makes the calls).
  void tag(AgentToolCall call) {
    if (InferenceScope.current case final scope?) {
      _scopeOfCall[call] = scope.id;
    }
  }

  /// The agent asks [server] for something. Null outside a run: nobody is
  /// looking.
  OperationHandle? begin(
    AgentToolCall call, {
    required String server,
    required OperationWords words,
    bool waiting = false,
  }) {
    final scope = InferenceScope.current?.id;
    if (scope == null) return null;
    _scopeOfCall[call] = scope;
    final works = _runs.putIfAbsent(scope, () => {});
    while (_runs.length > maxRuns) {
      _runs.remove(_runs.keys.first);
    }
    final work =
        works[server] ?? ToolWork(server: server, operations: const []);
    final all = [
      ...work.operations,
      ToolOperation(
        id: _nextId++,
        words: words,
        phase: waiting ? OperationPhase.waiting : OperationPhase.running,
        startedAt: _now(),
      ),
    ];
    final over = (all.length - maxOperations).clamp(0, all.length);
    works[server] = work._with(
      operations: List.unmodifiable(all.skip(over)),
      dropped: work.dropped + over,
    );
    _tell();
    return OperationHandle._(this, scope, server, all.last.id);
  }

  /// The run of [scope] is over: a call still open was stopped with it.
  void closeRun(int? scope) {
    final works = _runs[scope];
    if (works == null) return;
    for (final w in works.values.toList()) {
      if (!w.operations.any((o) => o.open)) continue;
      works[w.server] = w._with(
        operations: List.unmodifiable([
          for (final o in w.operations)
            o.open ? o._with(phase: OperationPhase.stopped) : o,
        ]),
      );
    }
    _tell();
  }

  void _change(
    int scope,
    String server,
    int id,
    ToolOperation Function(ToolOperation) f,
  ) {
    final work = _runs[scope]?[server];
    if (work == null) return;
    _runs[scope]![server] = work._with(
      operations: List.unmodifiable([
        for (final o in work.operations) o.id == id ? f(o) : o,
      ]),
    );
    _tell();
  }

  /// One notification per turn of the event loop: a script can make a
  /// hundred calls in a row.
  void _tell() {
    if (_told) return;
    _told = true;
    scheduleMicrotask(() {
      _told = false;
      notifyListeners();
    });
  }
}

/// The open end of one operation.
class OperationHandle {
  OperationHandle._(this._feed, this._scope, this._server, this._id);

  final ToolActivity _feed;
  final int _scope;
  final String _server;
  final int _id;

  int get scope => _scope;
  String get server => _server;

  /// Said yes: the call leaves now.
  void running() => _feed._change(
    _scope,
    _server,
    _id,
    (o) => o._with(phase: OperationPhase.running, startedAt: _feed._now()),
  );

  void progress(double? value, String? note) => _feed._change(
    _scope,
    _server,
    _id,
    (o) => o.open ? o._with(progress: value, note: note) : o,
  );

  void refused() => _feed._change(
    _scope,
    _server,
    _id,
    (o) => o._with(phase: OperationPhase.refused),
  );

  void finished({required bool ok}) => _feed._change(
    _scope,
    _server,
    _id,
    (o) => o.open
        ? o._with(
            phase: ok ? OperationPhase.done : OperationPhase.failed,
            took: _feed._now().difference(o.startedAt!),
          )
        : o,
  );

  /// Where the program turned out to do the work.
  void place(WorkPlace place) {
    final works = _feed._runs[_scope];
    final work = works?[_server];
    if (work == null || work.place == place) return;
    works![_server] = work._with(place: place);
    _feed._tell();
  }

  /// The program's own picture of its document, with what changed in it.
  /// Null [marks] leaves the ones there are.
  void image(Uint8List bytes, {List<WorkMark>? marks = const []}) {
    final works = _feed._runs[_scope];
    final work = works?[_server];
    if (work == null) return;
    works![_server] = work._with(image: bytes, marks: marks);
    _feed._tell();
  }

  /// Whether the agent has not asked this program for anything else since.
  bool get isLast =>
      _feed._runs[_scope]?[_server]?.operations.lastOrNull?.id == _id;
}

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (var i = length - 1; i >= 0; i--) {
      if (test(this[i])) return this[i];
    }
    return null;
  }
}
