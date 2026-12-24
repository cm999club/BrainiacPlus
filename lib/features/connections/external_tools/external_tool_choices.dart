import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/external_tools/external_tools.dart' show isToolVersion;

/// The preference that keeps what the person chose.
const kExternalToolChoicesPrefKey = 'external_tool_versions_v1';

/// The key of the Unlighthouse version `npx` fetches.
const kUnlighthouseChoice = 'npx.unlighthouse';

/// The key of the version [server] had before the last change.
String previousVersionKey(String server) => 'previous.$server';

/// The versions chosen in «Strumenti esterni» that nothing else records:
/// an MCP server keeps its own in its arguments, a Python environment in
/// its folders. Without a choice the tool runs at our version, also until
/// the preferences are read.
class ExternalToolChoices extends StateNotifier<Map<String, String>> {
  ExternalToolChoices({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance(),
      super(const {}) {
    _load();
  }

  final Future<SharedPreferences> _prefs;

  Future<void> _load() async {
    try {
      final raw = (await _prefs).getString(kExternalToolChoicesPrefKey);
      final json = raw == null ? null : jsonDecode(raw);
      if (!mounted || json is! Map) return;
      state = {
        for (final e in json.entries)
          if (e.key is String &&
              e.value is String &&
              isToolVersion(e.value as String))
            e.key as String: e.value as String,
        // A choice made meanwhile wins.
        ...state,
      };
    } on Object {
      // Unreadable: every tool stays at our version.
    }
  }

  /// Keeps [version] under [key]; null forgets it.
  Future<void> set(String key, String? version) async {
    state = {
      for (final e in state.entries)
        if (e.key != key) e.key: e.value,
      key: ?version,
    };
    try {
      await (await _prefs).setString(
        kExternalToolChoicesPrefKey,
        jsonEncode(state),
      );
    } on Object {
      // Not saved: it holds until the app closes.
    }
  }
}

final externalToolChoicesProvider =
    StateNotifierProvider<ExternalToolChoices, Map<String, String>>(
      (ref) => ExternalToolChoices(),
    );
