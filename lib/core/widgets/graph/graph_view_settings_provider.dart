import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../graph/graph_query.dart';
import '../../graph/graph_view_settings.dart';
import '../../services/bookkeeping_io.dart';

/// Where one scope's [GraphViewSettings] live, as JSON.
abstract interface class GraphViewSettingsStore {
  /// The saved JSON, or null when nothing (readable) is saved.
  Future<Map<String, Object?>?> read();

  Future<void> write(Map<String, Object?> json);
}

/// The memory's settings, in the app's preferences.
class PrefsGraphViewSettingsStore implements GraphViewSettingsStore {
  static const key = 'graph_view.memory.v1';

  @override
  Future<Map<String, Object?>?> read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      final json = raw == null ? null : jsonDecode(raw);
      return json is Map ? json.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, Object?> json) async {
    await (await SharedPreferences.getInstance()).setString(
      key,
      jsonEncode(json),
    );
  }
}

/// A project's code-graph settings, in `<project>/.brainiac/graph.json`
/// next to `workspace.json`. A few hundred bytes: read and written
/// synchronously, like the workspace layout.
class ProjectGraphViewSettingsStore implements GraphViewSettingsStore {
  ProjectGraphViewSettingsStore(this.projectPath);

  final String projectPath;

  File get file => File(p.join(projectPath, '.brainiac', 'graph.json'));

  @override
  Future<Map<String, Object?>?> read() async {
    try {
      if (!file.existsSync()) return null;
      final json = jsonDecode(file.readAsStringSync());
      return json is Map ? json.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, Object?> json) async {
    writeBookkeepingFile(
      file.path,
      const JsonEncoder.withIndent('  ').convert(json),
    );
  }
}

/// The store of a scope: the preferences for the memory, the project's
/// folder for the code. Tests override it.
final graphViewSettingsStoreProvider =
    Provider.family<GraphViewSettingsStore, GraphSettingsScope>(
      (ref, scope) => scope.isMemory
          ? PrefsGraphViewSettingsStore()
          : ProjectGraphViewSettingsStore(scope.projectPath!),
    );

/// The settings of a graph view, per scope (spec F3 §6.6).
///
/// Loading until the store has answered: a screen builds its canvas only
/// with the value in hand, so one opening is one layout. [change] changes
/// the state at once and saves 300 ms after the last change; [flush]
/// saves a pending change now. The screen calls it in its `dispose`, and
/// the notifier itself when the app leaves the foreground: a family that
/// is not auto-disposed is never disposed while the app runs.
class GraphViewSettingsNotifier
    extends FamilyAsyncNotifier<GraphViewSettings, GraphSettingsScope> {
  /// The pause after the last change before it is written.
  static const saveDelay = Duration(milliseconds: 300);

  late GraphViewSettingsStore _store;
  Timer? _timer;
  Map<String, Object?>? _pending;
  AppLifecycleListener? _lifecycle;

  @override
  Future<GraphViewSettings> build(GraphSettingsScope arg) async {
    _store = ref.watch(graphViewSettingsStoreProvider(arg));
    _lifecycle ??= AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) flush();
      },
    );
    ref.onDispose(() {
      flush();
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    final json = await _store.read();
    return json == null
        ? GraphViewSettings.defaultsFor(arg)
        : GraphViewSettings.fromJson(json, arg);
  }

  /// Shows [next] now and saves it after [saveDelay]. A «Filtra» query in
  /// error is neither kept nor saved: the last valid one stays. Before the
  /// settings are loaded there is nothing to change, and an equal value
  /// writes nothing.
  ///
  /// Not `update`: [AsyncNotifier] already has one, with another meaning.
  void change(GraphViewSettings next) {
    final current = state.valueOrNull;
    if (current == null) return;
    if (!GraphQuery.parse(
      next.filters.query,
      fields: arg.queryFields,
    ).isValid) {
      next = next.copyWith(
        filters: next.filters.copyWith(query: current.filters.query),
      );
    }
    if (next == current) return;
    state = AsyncData(next);
    _pending = next.toJson();
    _timer?.cancel();
    _timer = Timer(saveDelay, flush);
  }

  /// Writes a pending change now; nothing when none is pending. A store
  /// that cannot write (a read-only project) just doesn't remember.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final json = _pending;
    if (json == null) return;
    _pending = null;
    try {
      await _store.write(json);
    } catch (_) {}
  }
}

final graphViewSettingsProvider =
    AsyncNotifierProvider.family<
      GraphViewSettingsNotifier,
      GraphViewSettings,
      GraphSettingsScope
    >(GraphViewSettingsNotifier.new);
