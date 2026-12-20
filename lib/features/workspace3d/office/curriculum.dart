/// An agent's «curriculum» (spec, tappa O6): what its recorded runs say
/// about it, counted honestly. Every number says how many runs it stands
/// on («su N»), and when the run memory is full the count says it only
/// sees the runs still kept.
///
/// Pure Dart: the Scheda shows it, the tests read it without Flutter.
library;

import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/run_tone.dart';

/// Whether [r] is a run of [a]: recorded with its id and in its project.
/// A team run's parent is never one: its subtasks did the work, and they
/// are counted on their own.
bool runIsOf(AgentRunInfo r, AgentRef a) =>
    !r.isContainer && r.agent == a.recordId && r.project == a.projectPath;

/// The words a run can have on its row, in the order the curriculum says
/// them: the verdicts first, then the outcomes of runs recorded before
/// verdicts were kept. A word this build does not know comes last.
const _wordOrder = [
  'passata',
  'passata con riserva',
  'completata',
  'bloccata',
  'fermata',
  'fallita',
  'annullata',
  'interrotta',
  'senza esito',
];

/// What the run memory says about one agent.
class AgentCurriculum {
  /// The agent's runs still in memory.
  final int runs;

  /// [runs] by the word their row shows (`runToneOfInfo(r).word`: the
  /// verdict's when there is one, else the outcome's), in [_wordOrder]: a
  /// run «completed» that the verdict calls failed is «fallita» here too.
  final Map<String, int> byWord;

  /// The median wall-clock time (waits included), over [wallSamples] runs
  /// that recorded it; null when none did.
  final int? medianWallMs;
  final int wallSamples;

  /// The median time of the model's calls alone, over [modelSamples] runs
  /// that recorded it; null when none did.
  final int? medianModelMs;
  final int modelSamples;

  /// When the oldest counted run started; null when none has a date.
  final DateTime? since;

  /// The whole app's run memory is at its cap: older runs are gone, so
  /// the counts are of the last [cap] runs of every agent.
  final bool windowFull;

  /// The run memory's cap (`KnowledgeGraphController.maxTaskNodes`).
  final int cap;

  const AgentCurriculum({
    required this.runs,
    this.byWord = const {},
    this.medianWallMs,
    this.wallSamples = 0,
    this.medianModelMs,
    this.modelSamples = 0,
    this.since,
    this.windowFull = false,
    required this.cap,
  });

  @override
  bool operator ==(Object other) =>
      other is AgentCurriculum &&
      other.runs == runs &&
      _sameCounts(other.byWord, byWord) &&
      other.medianWallMs == medianWallMs &&
      other.wallSamples == wallSamples &&
      other.medianModelMs == medianModelMs &&
      other.modelSamples == modelSamples &&
      other.since == since &&
      other.windowFull == windowFull &&
      other.cap == cap;

  @override
  int get hashCode => Object.hash(
    runs,
    Object.hashAll([
      for (final MapEntry(:key, :value) in byWord.entries)
        Object.hash(key, value),
    ]),
    medianWallMs,
    wallSamples,
    medianModelMs,
    modelSamples,
    since,
    windowFull,
    cap,
  );
}

bool _sameCounts(Map<String, int> a, Map<String, int> b) {
  if (a.length != b.length) return false;
  for (final MapEntry(:key, :value) in a.entries) {
    if (b[key] != value) return false;
  }
  return true;
}

/// The curriculum of [a] from [all] the runs in memory (the whole app's,
/// so [cap] can tell a full memory). Each run counts under the word its
/// row shows (`runToneOfInfo`). Wall time is `durationMs` (the clock,
/// waits included); model time is the run's `orientation.modelMs`.
AgentCurriculum curriculumOf(
  List<AgentRunInfo> all,
  AgentRef a, {
  required int cap,
}) {
  final counts = <String, int>{};
  final wall = <int>[];
  final model = <int>[];
  DateTime? since;
  var runs = 0;
  for (final r in all) {
    if (!runIsOf(r, a)) continue;
    runs++;
    final word = runToneOfInfo(r).word;
    counts[word] = (counts[word] ?? 0) + 1;
    final ms = r.durationMs;
    if (ms != null && ms >= 0) wall.add(ms);
    final modelMs = r.orientation?.modelMs;
    if (modelMs != null && modelMs >= 0) model.add(modelMs);
    final start = r.startedAt;
    if (start != null && (since == null || start.isBefore(since))) {
      since = start;
    }
  }
  int rank(String w) {
    final i = _wordOrder.indexOf(w);
    return i < 0 ? _wordOrder.length : i;
  }

  final words = counts.keys.toList()
    ..sort((x, y) => rank(x).compareTo(rank(y)));
  return AgentCurriculum(
    runs: runs,
    byWord: Map.unmodifiable({for (final w in words) w: counts[w]!}),
    medianWallMs: _median(wall),
    wallSamples: wall.length,
    medianModelMs: _median(model),
    modelSamples: model.length,
    since: since,
    windowFull: all.length >= cap,
    cap: cap,
  );
}

/// The middle value; for an even count, the mean of the two in the middle.
int? _median(List<int> values) {
  if (values.isEmpty) return null;
  final sorted = [...values]..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) ~/ 2;
}

/// The curriculum in words, one line each: the count by outcome, the two
/// medians with how many runs they stand on, since when, and the window
/// when the memory is full. [now] adds the year to «Dal …» when it is not
/// this one.
List<String> curriculumLines(AgentCurriculum c, {DateTime? now}) {
  final window =
      'Contate solo le run ancora in memoria: le ultime ${c.cap} di tutta '
      'l\'app.';
  if (c.runs == 0) {
    return [
      'Nessuna run registrata per questo agente.',
      if (c.windowFull) window,
    ];
  }
  final counts = [
    for (final MapEntry(key: word, value: n) in c.byWord.entries)
      if (n > 0) '$n ${_plural(word, n)}',
  ];
  String median(int? ms, int samples) => ms == null
      ? 'non registrato per queste run.'
      : 'mediana ${_durationWords(ms)} su $samples';
  final since = c.since?.toLocal();
  return [
    '${c.runs} run: ${counts.join(' · ')}',
    'Tempo (orologio, attese comprese): '
        '${median(c.medianWallMs, c.wallSamples)}',
    'Tempo del modello: ${median(c.medianModelMs, c.modelSamples)}',
    if (since != null)
      'Dal ${since.day} ${_months[since.month - 1]}.'
          '${now != null && now.toLocal().year != since.year ? ' ${since.year}' : ''}',
    if (c.windowFull) window,
  ];
}

/// «completata» → «completate», «passata con riserva» → «passate con
/// riserva» past one (the first word only); «senza esito» stays.
String _plural(String word, int n) {
  if (n == 1 || word == 'senza esito') return word;
  final space = word.indexOf(' ');
  final first = space < 0 ? word : word.substring(0, space);
  if (!first.endsWith('a')) return word;
  return '${first.substring(0, first.length - 1)}e'
      '${space < 0 ? '' : word.substring(space)}';
}

/// A median as one reads it: «meno di 1 s», «42 s», «4 min», «1 h 15 min».
String _durationWords(int ms) {
  if (ms < 1000) return 'meno di 1 s';
  final seconds = (ms / 1000).round();
  if (seconds < 60) return '$seconds s';
  final minutes = (ms / 60000).round();
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

const _months = [
  'gen', 'feb', 'mar', 'apr', 'mag', 'giu', //
  'lug', 'ago', 'set', 'ott', 'nov', 'dic',
];
