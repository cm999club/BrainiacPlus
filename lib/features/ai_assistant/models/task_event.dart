/// What happened to a background task, and when: the queue's transitions
/// and the person's actions, one entry each. The Scheda of the office reads
/// them to say when a task waited in the queue, worked, or waited for the
/// person — from times that were recorded, never estimated.
///
/// Pure Dart. A kind this build does not know, written by a newer one, is
/// kept as it was ([TaskEvent.raw]) and written back unchanged.
library;

/// The transitions of a task. [given], [retried], [answered], [resumed],
/// [letGo] and [cancelled] are the person's; the rest are the queue's.
enum TaskEventKind {
  given,
  retried,
  queued,
  started,
  asked,
  paused,
  answered,
  resumed,
  letGo,
  cancelled,
  ended,
}

/// How many events a task keeps: past this the oldest go, except the first
/// «given»/«retried», which says when the task began.
const kTaskEventsMax = 48;

/// How long an event's [TaskEvent.text] may be, «…» included.
const kTaskEventTextMax = 160;

const _byPerson = {
  TaskEventKind.given,
  TaskEventKind.retried,
  TaskEventKind.answered,
  TaskEventKind.resumed,
  TaskEventKind.letGo,
  TaskEventKind.cancelled,
};

const _known = {'kind', 'at', 'text', 'steps', 'status', 'cut'};

class TaskEvent {
  /// Null exactly when [raw] is not: an event this build cannot read.
  final TaskEventKind? kind;

  /// Always UTC. For a [raw] event whose time does not read, the epoch.
  final DateTime at;

  /// A short line (the answer, the question's title, the old task's id),
  /// at most [kTaskEventTextMax] characters.
  final String? text;

  /// Steps of the round that just ended ([TaskEventKind.asked],
  /// [TaskEventKind.paused], [TaskEventKind.ended]).
  final int? steps;

  /// The task's final status by name ([TaskEventKind.ended]).
  final String? status;

  /// Events right after this one were removed to stay within
  /// [kTaskEventsMax] ([appendTaskEvent] sets it on the first event when it
  /// removes any): the interval after this one has lost its end. Set by
  /// the removal itself, never guessed from the length: a list of exactly
  /// [kTaskEventsMax] events may have lost nothing.
  final bool cut;

  /// The event exactly as it was read, when its kind is unknown or its time
  /// does not read: written back as it was, never shown.
  final Map<String, Object?>? raw;

  /// Keys a newer build added to an event this build does know.
  final Map<String, Object?> _more;

  const TaskEvent._(
    this.kind,
    this.at, {
    this.text,
    this.steps,
    this.status,
    this.raw,
    this.cut = false,
    Map<String, Object?> more = const {},
  }) : _more = more;

  /// [at] is kept in UTC whatever it was built from; [text] is cut to
  /// [kTaskEventTextMax] characters ending with «…».
  ///
  /// Not `const`, unlike the plan's sketch: a `DateTime` is never a
  /// constant anyway, and the UTC/length rules need a body.
  factory TaskEvent(
    TaskEventKind kind,
    DateTime at, {
    String? text,
    int? steps,
    String? status,
  }) => TaskEvent._(
    kind,
    at.toUtc(),
    text: _clip(text),
    steps: steps,
    status: status,
  );

  /// The person did this (it was not the queue).
  bool get byPerson => kind != null && _byPerson.contains(kind);

  Map<String, Object?> toJson() {
    final r = raw;
    if (r != null) return Map<String, Object?>.of(r);
    return {
      for (final e in _more.entries)
        if (!_known.contains(e.key)) e.key: e.value,
      'kind': kind!.name,
      'at': at.toIso8601String(),
      'text': ?text,
      'steps': ?steps,
      'status': ?status,
      if (cut) 'cut': true,
    };
  }

  /// This event, marked [cut]. An event this build cannot read keeps its
  /// map, with the mark in it.
  TaskEvent _withCut() => cut
      ? this
      : TaskEvent._(
          kind,
          at,
          text: text,
          steps: steps,
          status: status,
          raw: raw == null ? null : {...raw!, 'cut': true},
          cut: true,
          more: _more,
        );

  /// Null only for what is not a map. A map whose kind is unknown, or whose
  /// time does not read, becomes a [raw] event.
  static TaskEvent? fromJson(Object? json) {
    if (json is! Map) return null;
    final map = <String, Object?>{
      for (final e in json.entries) '${e.key}': e.value,
    };
    final kind = TaskEventKind.values.asNameMap()[map['kind']];
    final rawAt = map['at'];
    final at = rawAt is String ? DateTime.tryParse(rawAt) : null;
    final cut = map['cut'] == true;
    if (kind == null || at == null) {
      return TaskEvent._(
        null,
        (at ?? DateTime.fromMillisecondsSinceEpoch(0)).toUtc(),
        raw: map,
        cut: cut,
      );
    }
    final text = map['text'], steps = map['steps'], status = map['status'];
    return TaskEvent._(
      kind,
      at.toUtc(),
      text: _clip(text is String ? text : null),
      steps: steps is num ? steps.toInt() : null,
      status: status is String ? status : null,
      cut: cut,
      more: {
        for (final e in map.entries)
          if (!_known.contains(e.key)) e.key: e.value,
      },
    );
  }

  static String? _clip(String? text) {
    if (text == null || text.length <= kTaskEventTextMax) return text;
    var end = kTaskEventTextMax - 1;
    // Never leave half of a surrogate pair before the «…».
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return '${text.substring(0, end)}…';
  }
}

/// [events] with [e] at the end, at most [kTaskEventsMax] long: past the
/// cap the oldest go, except the first «given»/«retried», which stays.
/// When any go, the first event left is marked [TaskEvent.cut].
/// [events] is not touched.
List<TaskEvent> appendTaskEvent(List<TaskEvent> events, TaskEvent e) {
  final out = [...events, e];
  var removed = false;
  while (out.length > kTaskEventsMax) {
    final anchor = out.indexWhere(
      (x) => x.kind == TaskEventKind.given || x.kind == TaskEventKind.retried,
    );
    out.removeAt(anchor == 0 ? 1 : 0);
    removed = true;
  }
  if (removed) out[0] = out[0]._withCut();
  return List.unmodifiable(out);
}
