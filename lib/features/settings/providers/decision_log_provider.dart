import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ai_assistant/services/command_risk_assessor.dart';

/// What the decision engine judged in real agent runs, newest first, kept
/// across restarts. The card showed only whether the engine was on: here
/// is what it actually did.
class DecisionLogNotifier extends StateNotifier<List<DecisionJudgement>> {
  /// SharedPreferences key, apart from the settings JSON: a record, not a
  /// choice.
  static const prefsKey = 'decision_log';

  /// The last this many: enough for «what did it stop today».
  static const keep = 50;

  DecisionLogNotifier() : super(const []) {
    loaded = _load();
  }

  /// Completes when the stored log has been read. Tests wait on it.
  late final Future<void> loaded;

  /// Completes when the last [record] has been written. Tests wait on it.
  Future<void> saved = Future.value();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || !mounted) return;
      final decoded = jsonDecode(raw);
      final stored = [
        if (decoded is List)
          for (final e in decoded) ?DecisionJudgement.tryParse(e),
      ];
      // Judgements recorded while this was loading are newer.
      if (mounted) state = [...state, ...stored].take(keep).toList();
    } catch (_) {
      // A corrupt log is an empty log.
    }
  }

  void record(DecisionJudgement j) {
    state = [j, ...state].take(keep).toList();
    saved = _save(state);
  }

  Future<void> _save(List<DecisionJudgement> log) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode([for (final j in log) j.toJson()]),
      );
    } catch (_) {
      // Losing the record must never touch the command it judged.
    }
  }
}

final decisionLogProvider =
    StateNotifierProvider<DecisionLogNotifier, List<DecisionJudgement>>(
      (ref) => DecisionLogNotifier(),
    );
