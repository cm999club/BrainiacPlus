/// The timeline of an office task (plan O2, task 7): what happened, in
/// words, and how long it waited in the queue, worked and waited for the
/// person — counted only between two times the queue recorded
/// (`BackgroundTask.events`), never estimated.
///
/// *Scelta di Claude su delega (2026-11-13):* a task written before the
/// events existed gets no timeline rebuilt from `createdAt`, `startedAt` and
/// `finishedAt`: with a resume in between those three would lie.
///
/// Pure Dart: the Scheda shows it, the tests read it without Flutter.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../ai_assistant/models/autopilot_meter.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/interaction.dart' show kAskSkippedOutput;
import '../../ai_assistant/models/task_event.dart';

/// The sign of a row of the timeline: who or what it is about. The Scheda
/// draws a glyph for each, beside the words, never a colour alone.
enum TimelineMark {
  /// Something the person did: handed over, answered, resumed, let go,
  /// cancelled.
  person,

  /// In the queue, waiting for the one GPU.
  queue,

  /// At work.
  work,

  /// Stopped to wait for the person.
  waitsYou,

  /// The round ended.
  end,
}

/// One row: when (UTC, as recorded), the words, the sign.
typedef TimelineEntry = ({DateTime at, String words, TimelineMark mark});

class TaskTimeline {
  /// The task has events: false for a task written before they existed.
  final bool recorded;

  /// The events this build can read, in order.
  final List<TimelineEntry> entries;

  /// Time in the queue: from a hand-over, a retry, an answer or a resume to
  /// the start that followed.
  final Duration queued;

  /// Time the round was under way: from a start to the question, the
  /// pause or the end. The Scheda says «in corso», not «al lavoro»: the
  /// span holds the autopilot's waits for the engine and the waits for the
  /// chat to free the GPU, which no event records.
  ///
  /// *Scelta di Claude su delega (2026-11-13):* no event per wait. A wait
  /// for the engine is one per RetryMove, and the cap of [kTaskEventsMax]
  /// would spend itself on them; the autopilot's meter on the same card
  /// already says the round's active time (its «Tempo», chat waits left
  /// out). The words say what is counted instead of claiming work.
  final Duration working;

  /// Time the task waited for the person: from its question or pause to
  /// the answer, the resume or «Lascia stare».
  final Duration waitedYou;

  /// An interval ended before it began (the computer's clock moved back):
  /// it is not counted, and the Scheda says so.
  final bool clockJumped;

  /// Events after the first were removed at the cap ([kTaskEventsMax],
  /// [TaskEvent.cut]): the interval right after the first is not counted
  /// (its end went with them). A list that only reached the cap lost
  /// nothing, and is counted whole.
  final bool trimmed;

  /// How many times it started to work.
  final int rounds;

  const TaskTimeline({
    required this.recorded,
    required this.entries,
    required this.queued,
    required this.working,
    required this.waitedYou,
    required this.clockJumped,
    required this.trimmed,
    required this.rounds,
  });
}

/// The words of «ended» by the task's final status.
String _endedWords(String? status, AppLocalizations t) =>
    t.ttEnded(status ?? 'other');

/// [words], then [text] on the same line: an answer to several questions
/// comes one per line, and a row shows them joined by « · ».
String _withText(String words, String? text) {
  final joined = (text ?? '')
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .join(' · ');
  return joined.isEmpty ? words : '$words: $joined';
}

/// «Hai risposto»: «decidi tu» when the person let the agent choose («Decidi
/// tu» in the Scheda, «Riprendi senza rispondere» in the chat's panel).
String _answeredWords(String? text, AppLocalizations t) =>
    text?.trim() == kAskSkippedOutput
    ? t.ttAnsweredSkip
    : _withText(t.ttAnswered, text);

/// The one table of words and signs of the timeline. [round] is how many
/// starts came before this one (for «Di nuovo al lavoro»).
(String, TimelineMark) _read(
  TaskEvent e,
  int round,
  AppLocalizations t,
) => switch (e.kind!) {
  TaskEventKind.given => (t.ttGiven, TimelineMark.person),
  TaskEventKind.retried => (t.ttRetried, TimelineMark.person),
  TaskEventKind.queued => (t.ttQueued, TimelineMark.queue),
  TaskEventKind.started => (
    round == 0 ? t.ttStarted : t.ttStartedAgain,
    TimelineMark.work,
  ),
  TaskEventKind.asked => (_withText(t.ttAsked, e.text), TimelineMark.waitsYou),
  TaskEventKind.paused => (
    _withText(t.ttPaused, e.text),
    TimelineMark.waitsYou,
  ),
  TaskEventKind.answered => (_answeredWords(e.text, t), TimelineMark.person),
  TaskEventKind.resumed => (t.ttResumed, TimelineMark.person),
  TaskEventKind.letGo => (t.ttLetGo, TimelineMark.person),
  TaskEventKind.cancelled => (t.ttCancelled, TimelineMark.person),
  TaskEventKind.ended => (_endedWords(e.status, t), TimelineMark.end),
};

/// [t]'s timeline at [now]. An interval still open is closed with [now]
/// only while the task is in the state that keeps it open (in the queue,
/// at work, waiting for the person); otherwise it is not counted.
TaskTimeline taskTimeline(
  BackgroundTask t, {
  required DateTime now,
  AppLocalizations? l10n,
}) {
  final words = l10n ?? italianL10n;
  final events = t.events;
  final trimmed = events.isNotEmpty && events.first.cut;
  final entries = <TimelineEntry>[];
  var queued = Duration.zero, working = Duration.zero, waited = Duration.zero;
  var jumped = false;
  var rounds = 0;
  DateTime? openQueue, openWork, openWait;

  // The time from [from] to [to], or nothing when the clock went back.
  Duration span(DateTime from, DateTime to) {
    final d = to.difference(from);
    if (d.isNegative) {
      jumped = true;
      return Duration.zero;
    }
    return d;
  }

  for (var i = 0; i < events.length; i++) {
    final e = events[i];
    final kind = e.kind;
    if (kind == null) continue;
    final (said, mark) = _read(e, rounds, words);
    entries.add((at: e.at, words: said, mark: mark));
    switch (kind) {
      case TaskEventKind.started:
        if (openQueue != null) queued += span(openQueue, e.at);
        openQueue = null;
        // A start that finds a question still open: its end was not
        // recorded; nothing is counted.
        openWait = null;
        openWork = e.at;
        rounds++;
      case TaskEventKind.asked || TaskEventKind.paused:
        if (openWork != null) working += span(openWork, e.at);
        openWork = null;
        openQueue = null;
        openWait = e.at;
      case TaskEventKind.ended:
        if (openWork != null) working += span(openWork, e.at);
        openWork = null;
        openQueue = null;
        openWait = null;
      case TaskEventKind.letGo:
        if (openWait != null) waited += span(openWait, e.at);
        openWait = null;
      case TaskEventKind.cancelled:
        // The person's click: the state changes after, with «ended».
        break;
      case TaskEventKind.given ||
          TaskEventKind.retried ||
          TaskEventKind.queued ||
          TaskEventKind.answered ||
          TaskEventKind.resumed:
        if (kind == TaskEventKind.answered || kind == TaskEventKind.resumed) {
          if (openWait != null) waited += span(openWait, e.at);
          openWait = null;
        }
        // At the cap, the first event's interval may have lost its end.
        final cut = trimmed && i == 0;
        openQueue ??= cut ? null : e.at;
    }
  }

  switch (t.status) {
    case TaskStatus.queued when openQueue != null:
      queued += span(openQueue, now);
    case TaskStatus.running when openWork != null:
      working += span(openWork, now);
    case TaskStatus.needsInput when openWait != null:
      waited += span(openWait, now);
    default:
      break;
  }

  return TaskTimeline(
    recorded: events.isNotEmpty,
    entries: List.unmodifiable(entries),
    queued: queued,
    working: working,
    waitedYou: waited,
    clockJumped: jumped,
    trimmed: trimmed,
    rounds: rounds,
  );
}

/// Whether [t]'s timeline has an interval that grows with the clock: the
/// Scheda redraws it on the beat only then.
bool timelineOpen(BackgroundTask t) =>
    t.events.isNotEmpty &&
    (t.status == TaskStatus.queued ||
        t.status == TaskStatus.running ||
        t.status == TaskStatus.needsInput);

/// A duration in words: «45 s», «3 min 10 s», «2 h 5 min». Never negative.
String durationWords(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  if (h > 0) return m == 0 ? '$h h' : '$h h $m min';
  if (m > 0) return sec == 0 ? '$m min' : '$m min $sec s';
  return '$sec s';
}

/// A local «hh:mm» for a row of the timeline.
String clockWords(DateTime at) {
  final l = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}

/// The time of each of [ats] (rows in order) for the timeline: «hh:mm»
/// when they are all on one local day; otherwise «14 nov 09:05» on the
/// first row and on every row whose day is not the one of the row before.
/// A question waits across days: without the date, 18:40 → 09:05 read as
/// the clock going back.
List<String> timelineClockWords(List<DateTime> ats, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  ({int y, int m, int d}) day(DateTime t) {
    final l = t.toLocal();
    return (y: l.year, m: l.month, d: l.day);
  }

  final days = [for (final t in ats) day(t)];
  final oneDay = days.toSet().length <= 1;
  return [
    for (var i = 0; i < ats.length; i++)
      oneDay || (i > 0 && days[i] == days[i - 1])
          ? clockWords(ats[i])
          : '${t.ttDayMonth('${days[i].d}', t.ttMonth('m${days[i].m}'))} '
                '${clockWords(ats[i])}',
  ];
}

/// A count of tokens, short: «400», «41K», «1,2M». Below a thousand the
/// number is whole, so a small count is never «0K».
String _tokens(int n) {
  if (n < 1000) return '$n';
  if (n < 1000000) return '${(n / 1000).round()}K';
  return '${(n / 1000000).toStringAsFixed(1).replaceAll('.', ',')}M';
}

/// [value] of [max] as a bar, or none when the ceiling is not a number.
double? _fraction(num value, num max) =>
    max <= 0 ? null : (value / max).clamp(0, 1).toDouble();

/// The autopilot's ceilings as rows: label, words, and how full the bar is
/// (null: no bar, as for tokens the engine does not report).
///
/// [live]: the round is still going. The numbers are the ones read at the
/// autopilot's last decision ([AutopilotMeter.at]), not at every beat, so
/// «Tempo» says when it was read («· alle 14:05»): before, a twenty-minute
/// segment showed the same minutes with nothing saying they were old.
List<({String label, String value, double? fraction})> meterRows(
  AutopilotMeter m, {
  bool live = false,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final minutes = m.activeSeconds ~/ 60;
  final time = m.activeSeconds < 60
      ? t.ttOf('${m.activeSeconds} s', '${m.maxMinutes} min')
      : t.ttOf('$minutes', '${m.maxMinutes} min');
  final tokens = m.generatedTokens;
  return [
    (
      label: t.ttSegments,
      value: t.ttOf('${m.segments}', '${m.maxSegments}'),
      fraction: _fraction(m.segments, m.maxSegments),
    ),
    (
      label: t.ttTime,
      value: '$time${live ? ' · ${t.ttAtClock(clockWords(m.at))}' : ''}',
      fraction: _fraction(m.activeSeconds, m.maxMinutes * 60),
    ),
    tokens == null
        ? (label: t.ttTokens, value: t.ttNotReported, fraction: null)
        : (
            label: t.ttTokens,
            value: t.ttOf(_tokens(tokens), _tokens(m.maxGeneratedTokens)),
            fraction: _fraction(tokens, m.maxGeneratedTokens),
          ),
    (
      label: t.ttSegmentSteps,
      value: t.ttOf('${m.segmentSteps}', '${m.maxSegmentSteps}'),
      fraction: _fraction(m.segmentSteps, m.maxSegmentSteps),
    ),
  ];
}
