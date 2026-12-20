import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/ollama_service.dart';

/// The last hand-over from the primary engine to the reserve, kept across
/// restarts: the routing view shows it with its cause.
///
/// Only the last one: «why did my task die yesterday» needs that one, and a
/// list would grow a log nobody reads. Fed by every LLM client
/// (`llmClientForAgentProvider`).
class LastFailoverNotifier extends StateNotifier<FailoverEvent?> {
  /// SharedPreferences key, apart from the settings JSON: this is an event,
  /// not a choice, and saving it must not rewrite the settings file.
  static const prefsKey = 'ai_last_failover';

  LastFailoverNotifier() : super(null) {
    loaded = _load();
  }

  /// Completes when the stored event has been read. Tests wait on it.
  late final Future<void> loaded;

  /// Completes when the last [record] has been written. Tests wait on it.
  Future<void> saved = Future.value();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || !mounted) return;
      final event = FailoverEvent.tryParse(jsonDecode(raw));
      // A hand-over recorded while this was loading is newer.
      if (event != null && mounted && state == null) state = event;
    } catch (_) {
      // A corrupt entry is no event.
    }
  }

  void record(FailoverEvent event) {
    state = event;
    saved = _save(event);
  }

  Future<void> _save(FailoverEvent event) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(event.toJson()));
    } catch (_) {
      // Losing the record must never fail the request that produced it.
    }
  }
}

final lastFailoverProvider =
    StateNotifierProvider<LastFailoverNotifier, FailoverEvent?>(
      (ref) => LastFailoverNotifier(),
    );
