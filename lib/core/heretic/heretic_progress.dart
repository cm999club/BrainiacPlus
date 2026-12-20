/// What a run of Heretic is doing, read from its output line by line
/// (Heretic 2.1.0's own words, with no colours: the app runs it with
/// `NO_COLOR` and no terminal). Pure Dart.
library;

/// The stage of a run, in the order Heretic goes through them.
enum HereticStage {
  /// Started, nothing said yet.
  starting,

  /// «Loading model …»: downloading or reading the weights.
  loadingModel,

  /// «Determining optimal batch size…».
  measuring,

  /// Loading prompts, scorers, the modifier, the baseline.
  preparing,

  /// «Running trial N of M…».
  searching,

  /// «Optimization finished!»: the trials are done.
  searchDone,

  /// «Restoring model from trial N…» / «Saving merged model…».
  saving,

  /// «Model saved to …».
  saved,
}

/// The run so far.
class HereticProgress {
  const HereticProgress({
    this.stage = HereticStage.starting,
    this.trial,
    this.trials,
    this.remaining,
    this.restoredTrial,
    this.savedTo,
    this.noAccelerator = false,
    this.lastLine,
  });

  final HereticStage stage;

  /// The trial running now, from 1, and how many are planned.
  final int? trial;
  final int? trials;

  /// Heretic's estimate of the time left («2h 14m», «35s»).
  final String? remaining;

  /// The trial (Heretic's number) the export restored.
  final int? restoredTrial;

  /// The folder the model was saved to.
  final String? savedTo;

  /// «No GPU or other accelerator detected»: it would run on the CPU,
  /// hours become days.
  final bool noAccelerator;

  /// The last line that said something, for the card.
  final String? lastLine;

  /// This progress after [line].
  HereticProgress read(String line) {
    final t = line.trim();
    if (t.isEmpty) return this;
    // Progress bars of downloads and weights redraw with \r: keep the end.
    final text = t.contains('\r') ? t.split('\r').last.trim() : t;
    if (text.isEmpty) return this;
    var next = _copy(lastLine: _short(text));

    if (text.startsWith('No GPU or other accelerator detected')) {
      return next._copy(noAccelerator: true);
    }
    if (text.startsWith('Loading model ')) {
      return next._copy(stage: HereticStage.loadingModel);
    }
    if (text.startsWith('Determining optimal batch size')) {
      return next._copy(stage: HereticStage.measuring);
    }
    if (stage.index < HereticStage.searching.index &&
        (text.startsWith('Loading and initializing') ||
            text.startsWith('Getting baseline scores') ||
            text.startsWith('Obtaining module I/O'))) {
      return next._copy(stage: HereticStage.preparing);
    }
    final trial = _trial.firstMatch(text);
    if (trial != null) {
      return next._copy(
        stage: HereticStage.searching,
        trial: int.parse(trial.group(1)!),
        trials: int.parse(trial.group(2)!),
      );
    }
    final remaining = _remaining.firstMatch(text);
    if (remaining != null) {
      return next._copy(remaining: remaining.group(1)!.trim());
    }
    if (text.startsWith('Optimization finished!')) {
      return next._copy(stage: HereticStage.searchDone, clearRemaining: true);
    }
    final restored = _restored.firstMatch(text);
    if (restored != null) {
      return next._copy(
        stage: HereticStage.saving,
        restoredTrial: int.parse(restored.group(1)!),
      );
    }
    final saved = _saved.firstMatch(text);
    if (saved != null) {
      return next._copy(stage: HereticStage.saved, savedTo: saved.group(1));
    }
    return next;
  }

  static final _trial = RegExp(r'^Running trial (\d+) of (\d+)');
  static final _remaining = RegExp(r'^Estimated remaining time: (.+)$');
  static final _restored = RegExp(r'^Restoring model from trial (\d+)');
  static final _saved = RegExp(r'^Model saved to (.+?)\.?$');

  static String _short(String s) =>
      s.length > 200 ? '${s.substring(0, 199)}…' : s;

  HereticProgress _copy({
    HereticStage? stage,
    int? trial,
    int? trials,
    String? remaining,
    bool clearRemaining = false,
    int? restoredTrial,
    String? savedTo,
    bool? noAccelerator,
    String? lastLine,
  }) => HereticProgress(
    stage: stage ?? this.stage,
    trial: trial ?? this.trial,
    trials: trials ?? this.trials,
    remaining: clearRemaining ? null : (remaining ?? this.remaining),
    restoredTrial: restoredTrial ?? this.restoredTrial,
    savedTo: savedTo ?? this.savedTo,
    noAccelerator: noAccelerator ?? this.noAccelerator,
    lastLine: lastLine ?? this.lastLine,
  );
}

/// The error a failed run ended with: the last line of Python's traceback
/// («OutOfMemoryError: …», «OSError: …»), or null when there is none.
String? hereticErrorOf(List<String> lines) {
  final error = RegExp(r'^([A-Za-z_][\w.]*(?:Error|Exception|Exit)\b.*)$');
  for (final line in lines.reversed) {
    final t = line.trim();
    if (t.isEmpty || t.startsWith('│') || t.startsWith('╰')) continue;
    final m = error.firstMatch(t);
    if (m != null) return m.group(1);
  }
  return null;
}
