/// Heretic's checkpoint, read by the app: the Optuna journal (one JSON
/// operation per line, `JournalStorage` with a file backend) where Heretic
/// writes its study. From it the app knows how far a search got, whether
/// it finished, and which trials are worth choosing (the Pareto front, in
/// the order Heretic shows it). Pure Dart.
///
/// The operation codes are Optuna's `JournalOperation` (stable since
/// Optuna 3.1): 0 create study, 2 study user attribute, 4 create trial,
/// 6 trial state and values, 8 trial user attribute.
library;

import 'dart:convert';

const _createStudy = 0;
const _setStudyUserAttr = 2;
const _createTrial = 4;
const _setTrialStateValues = 6;
const _setTrialUserAttr = 8;

/// Optuna's `TrialState.COMPLETE`.
const _complete = 1;

/// Optuna's `StudyDirection.MAXIMIZE` (MINIMIZE is 1).
const _maximize = 2;

/// One score of a trial, as Heretic records it: «Refusals» 3/100, «KL
/// divergence» 0.0123.
class HereticScore {
  const HereticScore({
    required this.name,
    required this.value,
    required this.display,
    this.baselineDisplay,
  });

  final String name;
  final double value;

  /// Heretic's plain text for it («3/100», «0.0123»).
  final String display;

  /// The same score of the unmodified model, when Heretic recorded it.
  final String? baselineDisplay;
}

/// A finished trial.
class HereticTrial {
  const HereticTrial({
    required this.id,
    required this.index,
    required this.values,
    required this.scores,
  });

  /// Optuna's trial id (from 0).
  final int id;

  /// Heretic's number for it, from 1, the one it prints («Trial 12»).
  final int index;

  /// The objective values, in the order of the study's directions.
  final List<double> values;
  final List<HereticScore> scores;
}

/// What the journal says.
class HereticStudy {
  const HereticStudy({
    required this.directions,
    required this.settingsJson,
    required this.finished,
    required this.plannedTrials,
    required this.completed,
    required this.started,
  });

  /// One per objective, `true` where it is maximized.
  final List<bool> directions;

  /// The settings Heretic stored (its `settings` user attribute, a JSON
  /// object as text): the last one written. Null before the first.
  final String? settingsJson;

  /// Heretic's `finished`: every planned trial ran.
  final bool finished;

  /// `n_trials` of [settingsJson]; null when unknown.
  final int? plannedTrials;

  /// The trials that completed, in the order they ran.
  final List<HereticTrial> completed;

  /// How many trials started (completed or not).
  final int started;

  /// The trials no other trial beats on every objective, sorted as Heretic
  /// sorts its menu: by their scores, in order, smallest first, ties in the
  /// order they ran. Heretic's `trial_index` is a position in this list.
  ///
  /// A trial dominates another when it is no worse on every objective and
  /// better on one; two trials with the same values both stay, as in
  /// Optuna's `best_trials`.
  List<HereticTrial> get paretoFront {
    bool better(double a, double b, bool max) => max ? a > b : a < b;
    bool noWorse(double a, double b, bool max) => max ? a >= b : a <= b;
    bool dominates(HereticTrial a, HereticTrial b) {
      var strictly = false;
      for (var i = 0; i < directions.length; i++) {
        final max = directions[i];
        if (!noWorse(a.values[i], b.values[i], max)) return false;
        if (better(a.values[i], b.values[i], max)) strictly = true;
      }
      return strictly;
    }

    final usable = [
      for (final t in completed)
        if (t.values.length == directions.length) t,
    ];
    final front = [
      for (final t in usable)
        if (!usable.any((o) => !identical(o, t) && dominates(o, t))) t,
    ];
    // Dart's sort is not stable: the position breaks ties.
    final position = {for (var i = 0; i < front.length; i++) front[i]: i};
    front.sort((a, b) {
      final n = a.scores.length < b.scores.length
          ? a.scores.length
          : b.scores.length;
      for (var i = 0; i < n; i++) {
        final c = a.scores[i].value.compareTo(b.scores[i].value);
        if (c != 0) return c;
      }
      return position[a]!.compareTo(position[b]!);
    });
    return front;
  }

  /// Reads a journal's text; null when it holds no study. Lines that are
  /// not JSON (a half-written last line while Heretic writes) are skipped.
  static HereticStudy? parse(String text) {
    List<bool>? directions;
    String? settings;
    var finished = false;
    var nextTrialId = 0;
    final attrs = <int, Map<String, Object?>>{};
    final state = <int, int>{};
    final values = <int, List<double>>{};
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      Object? op;
      try {
        op = jsonDecode(line);
      } on FormatException {
        continue;
      }
      if (op is! Map) continue;
      switch (op['op_code']) {
        case _createStudy:
          // A second create of the same study fails in Optuna and changes
          // nothing (Heretic writes one at every run).
          if (directions != null) break;
          final d = op['directions'];
          if (d is List) {
            directions = [for (final x in d) x == _maximize];
          }
        case _setStudyUserAttr:
          if (op['study_id'] != 0 && op['study_id'] != null) break;
          final a = op['user_attr'];
          if (a is! Map) break;
          if (a['settings'] is String) settings = a['settings'] as String;
          if (a['finished'] is bool) finished = a['finished'] as bool;
        case _createTrial:
          if (op['study_id'] != 0 && op['study_id'] != null) break;
          nextTrialId++;
        case _setTrialStateValues:
          final id = op['trial_id'];
          if (id is! int) break;
          final s = op['state'];
          if (s is int) state[id] = s;
          final v = op['values'];
          if (v is List && v.every((x) => x is num)) {
            values[id] = [for (final x in v) (x as num).toDouble()];
          }
        case _setTrialUserAttr:
          final id = op['trial_id'];
          final a = op['user_attr'];
          if (id is! int || a is! Map) break;
          (attrs[id] ??= {}).addAll(a.cast<String, Object?>());
      }
    }
    if (directions == null) return null;

    final completed = <HereticTrial>[];
    for (var id = 0; id < nextTrialId; id++) {
      if (state[id] != _complete) continue;
      final a = attrs[id] ?? const {};
      final index = a['index'];
      completed.add(
        HereticTrial(
          id: id,
          index: index is int ? index : id + 1,
          values: values[id] ?? const [],
          scores: _scores(a['scores']),
        ),
      );
    }
    int? planned;
    if (settings != null) {
      try {
        final s = jsonDecode(settings);
        if (s is Map && s['n_trials'] is int) planned = s['n_trials'] as int;
      } on FormatException {
        // Unknown.
      }
    }
    return HereticStudy(
      directions: directions,
      settingsJson: settings,
      finished: finished,
      plannedTrials: planned,
      completed: completed,
      started: nextTrialId,
    );
  }

  static List<HereticScore> _scores(Object? raw) {
    if (raw is! List) return const [];
    final out = <HereticScore>[];
    for (final s in raw) {
      if (s is! Map) continue;
      final name = s['name'];
      final score = s['score'];
      if (name is! String || score is! Map) continue;
      final value = score['value'];
      if (value is! num) continue;
      final baseline = s['baseline'];
      out.add(
        HereticScore(
          name: name,
          value: value.toDouble(),
          display: _plain(score['md_display'], value),
          baselineDisplay: baseline is Map
              ? _plain(baseline['md_display'], baseline['value'])
              : null,
        ),
      );
    }
    return out;
  }

  /// Heretic's Markdown display without its emphasis, or the bare number.
  static String _plain(Object? md, Object? value) {
    if (md is String && md.isNotEmpty) {
      return md.replaceAll(RegExp(r'[*_`]'), '');
    }
    return value is num ? value.toString() : '';
  }
}

/// The journal line that makes the next «continue» save [trialIndex] of
/// [HereticStudy.paretoFront]: Heretic's settings as stored
/// ([HereticStudy.settingsJson]) with `trial_index`, `model_action` «save»
/// and `export_strategy` «merge». With [trialIndex] null it clears them
/// again, so a later search does not export by itself.
///
/// It is the operation Heretic itself writes when it records its settings
/// (`study.set_user_attr("settings", …)`): Optuna applies the last one.
/// Null when [settingsJson] is not a JSON object.
String? hereticSettingsOp(String settingsJson, {required int? trialIndex}) {
  Object? settings;
  try {
    settings = jsonDecode(settingsJson);
  } on FormatException {
    return null;
  }
  if (settings is! Map) return null;
  final updated = Map<String, Object?>.from(settings.cast<String, Object?>())
    ..['trial_index'] = trialIndex
    ..['model_action'] = trialIndex == null ? null : 'save'
    ..['export_strategy'] = 'merge';
  return jsonEncode({
    'op_code': _setStudyUserAttr,
    'worker_id': 'brainiacplus',
    'study_id': 0,
    'user_attr': {'settings': jsonEncode(updated)},
  });
}
