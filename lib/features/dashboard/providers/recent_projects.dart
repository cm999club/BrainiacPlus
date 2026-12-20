// I progetti visti di recente (spec 2026-10-26-dashboard-board §6.1):
// `recent_projects_v1`, timbrato quando si apre la pagina di un progetto.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Why a project was stamped: its page was [opened], or it was only
/// [picked] (a chip that put it on the last-project tile).
enum RecentWhy {
  opened,
  picked;

  /// The saved name; anything unknown reads as [opened].
  static RecentWhy byName(Object? name) =>
      name == picked.name ? picked : opened;
}

/// One visit to a project: where, when and why.
class RecentProject {
  const RecentProject({
    required this.path,
    required this.at,
    required this.why,
  });

  final String path;
  final DateTime at;
  final RecentWhy why;

  /// `at` in local time, without an offset.
  Map<String, Object> toJson() => {
    'path': path,
    'at': at.toLocal().toIso8601String(),
    'why': why.name,
  };

  /// Null for an entry without a path or without a readable time.
  static RecentProject? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'];
    final at = json['at'];
    if (path is! String || path.isEmpty || at is! String) return null;
    final when = DateTime.tryParse(at);
    if (when == null) return null;
    return RecentProject(
      path: path,
      at: when,
      why: RecentWhy.byName(json['why']),
    );
  }
}

/// The projects visited, newest first, one entry per path, at most
/// [maxEntries].
///
/// It starts empty and reads the saved list as it is built. A stamp made
/// before that read is kept: the read merges the saved entries with the
/// early stamps (the newer time of a path wins) and writes the result. It
/// never skips the saved list, nor writes over it before reading it.
class RecentProjectsController extends StateNotifier<List<RecentProject>> {
  static const storageKey = 'recent_projects_v1';
  static const maxEntries = 20;

  RecentProjectsController({DateTime Function() now = DateTime.now})
    : _now = now,
      super(const []) {
    unawaited(_load());
  }

  final DateTime Function() _now;
  final _ready = Completer<void>();
  bool _loaded = false;

  /// Stamps made before the saved list was read.
  bool _early = false;

  /// Completes once the saved list is read (and, after early stamps, the
  /// merge written); never fails.
  Future<void> get ready => _ready.future;

  Future<void> _load() async {
    var saved = const <RecentProject>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = _decode(prefs.getString(storageKey));
    } catch (_) {
      // Preferenze irraggiungibili: si parte da ciò che è stato timbrato.
    }
    try {
      _loaded = true;
      if (!mounted) return;
      state = _merge([...state, ...saved]);
      if (_early) await _write(state);
    } finally {
      _ready.complete();
    }
  }

  static List<RecentProject> _decode(String? raw) {
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return _merge([for (final e in list) ?RecentProject.tryFromJson(e)]);
    } catch (_) {
      return const [];
    }
  }

  /// One entry per path (the newer wins), newest first, at most
  /// [maxEntries].
  static List<RecentProject> _merge(List<RecentProject> entries) {
    final byPath = <String, RecentProject>{};
    for (final e in entries) {
      final known = byPath[e.path];
      if (known == null || e.at.isAfter(known.at)) byPath[e.path] = e;
    }
    final merged = byPath.values.toList()..sort((a, b) => b.at.compareTo(a.at));
    return merged.take(maxEntries).toList();
  }

  /// Puts [path] at the front, stamped now, and writes the list at once.
  /// Before the saved list is read, the read writes it instead.
  Future<void> stamp(String path, {RecentWhy why = RecentWhy.opened}) async {
    if (!mounted) return;
    final entry = RecentProject(path: path, at: _now(), why: why);
    state = [
      entry,
      ...state.where((e) => e.path != path),
    ].take(maxEntries).toList();
    if (!_loaded) {
      _early = true;
      return ready;
    }
    await _write(state);
  }

  static Future<void> _write(List<RecentProject> entries) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        storageKey,
        jsonEncode([for (final e in entries) e.toJson()]),
      );
    } catch (_) {
      // L'elenco resta in memoria per questa sessione: perderlo al riavvio
      // è meno grave che rompere l'apertura di un progetto.
    }
  }
}

/// The projects visited, newest first.
final recentProjectsProvider =
    StateNotifierProvider<RecentProjectsController, List<RecentProject>>(
      (ref) => RecentProjectsController(),
    );
