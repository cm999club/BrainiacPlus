import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/host_os.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/supabase/supabase_local.dart';

/// Runs the Supabase of the projects. Tests hand in a fake.
final supabaseMachineProvider = Provider<SupabaseMachine>(
  (ref) => SupabaseMachine(
    os: ref.watch(hostOsProvider),
    runner: const KillOnTimeoutProcessRunner(),
  ),
);

/// What is being done to a project's database.
enum DbWork { starting, stopping, applying, connecting }

/// The panel's state: what is there, what is under way, how it ended.
class ProjectDatabase {
  const ProjectDatabase({this.state, this.work, this.last});

  /// Null until the first look.
  final DbState? state;
  final DbWork? work;
  final DbOutcome? last;
}

/// The database of the project at a path. Not disposed with the panel: the
/// first start takes minutes, and closing the panel must not lose it.
final projectDatabaseProvider =
    StateNotifierProvider.family<
      ProjectDatabaseController,
      ProjectDatabase,
      String
    >(
      (ref, path) =>
          ProjectDatabaseController(path, ref.watch(supabaseMachineProvider)),
    );

/// The first rows of a table. Read again each time it is opened.
final databaseRowsProvider = FutureProvider.autoDispose
    .family<List<Map<String, Object?>>?, ({String project, String table})>(
      (ref, at) =>
          ref.watch(supabaseMachineProvider).rows(at.project, at.table),
    );

class ProjectDatabaseController extends StateNotifier<ProjectDatabase> {
  ProjectDatabaseController(this.projectPath, this._machine)
    : super(const ProjectDatabase());

  final String projectPath;
  final SupabaseMachine _machine;
  bool _looking = false;

  /// Looks again, unless something is under way.
  Future<void> look() async {
    if (_looking || state.work != null) return;
    _looking = true;
    try {
      final now = await _machine.look(projectPath);
      if (mounted && state.work == null) {
        state = ProjectDatabase(state: now, last: state.last);
      }
    } finally {
      _looking = false;
    }
  }

  Future<void> start() =>
      _do(DbWork.starting, () => _machine.start(projectPath));

  Future<void> stop() => _do(DbWork.stopping, () => _machine.stop(projectPath));

  /// Closes to the network one that was started outside the app.
  Future<void> restart() =>
      _do(DbWork.starting, () => _machine.restart(projectPath));

  Future<void> applyChanges() =>
      _do(DbWork.applying, () => _machine.applyChanges(projectPath));

  Future<void> connectApp(SupabaseAddresses a) =>
      _do(DbWork.connecting, () => _machine.connectApp(projectPath, a));

  /// One thing at a time.
  Future<void> _do(DbWork work, Future<DbOutcome> Function() run) async {
    if (state.work != null) return;
    final was = state.state;
    state = ProjectDatabase(state: was, work: work);
    DbOutcome ended;
    try {
      ended = await run();
    } catch (e) {
      ended = (ok: false, message: '$e');
    }
    if (!mounted) return;
    final now = await _machine.look(projectPath);
    if (!mounted) return;
    state = ProjectDatabase(state: now, last: ended);
  }
}
