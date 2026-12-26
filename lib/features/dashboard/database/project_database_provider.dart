import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/host_os.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/supabase/io/supabase_cloud_machine.dart';
import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/supabase/supabase_cloud.dart';
import '../../../core/supabase/supabase_local.dart';

/// Runs the Supabase of the projects. Tests hand in a fake.
final supabaseMachineProvider = Provider<SupabaseMachine>(
  (ref) => SupabaseMachine(
    os: ref.watch(hostOsProvider),
    runner: const KillOnTimeoutProcessRunner(),
  ),
);

/// The person's Supabase account. Tests hand in a fake.
final supabaseCloudProvider = Provider<SupabaseCloud>(
  (ref) => SupabaseCloud(ref.watch(supabaseMachineProvider)),
);

/// What is being done to a project's database, here or in the cloud.
enum DbWork {
  starting,
  stopping,
  applying,
  connecting,
  signingIn,
  signingOut,
  choosing,
  checking,
  publishing,
}

/// One side of a project's database: what is there, what is under way, how
/// the last thing ended.
class DbSide<S> {
  const DbSide({this.state, this.work, this.last});

  /// Null until the first look.
  final S? state;
  final DbWork? work;
  final DbOutcome? last;
}

typedef ProjectDatabase = DbSide<DbState>;
typedef ProjectCloud = DbSide<CloudState>;

/// The database of the project at a path. Not disposed with the page: the
/// first start takes minutes, and closing the page must not lose it.
final projectDatabaseProvider =
    StateNotifierProvider.family<
      ProjectDatabaseController,
      ProjectDatabase,
      String
    >(
      (ref, path) =>
          ProjectDatabaseController(path, ref.watch(supabaseMachineProvider)),
    );

/// The same project in the cloud; kept for the same reason.
final projectCloudProvider =
    StateNotifierProvider.family<ProjectCloudController, ProjectCloud, String>(
      (ref, path) =>
          ProjectCloudController(path, ref.watch(supabaseCloudProvider)),
    );

/// The first rows of a table, of the cloud project when one is given. Read
/// again each time it is opened.
final databaseRowsProvider = FutureProvider.autoDispose
    .family<
      List<Map<String, Object?>>?,
      ({String project, String table, CloudProject? cloud})
    >(
      (ref, at) => switch (at.cloud) {
        null => ref.watch(supabaseMachineProvider).rows(at.project, at.table),
        final c => ref.watch(supabaseCloudProvider).rows(c, at.table),
      },
    );

/// One thing at a time on one side.
abstract class _SideController<S> extends StateNotifier<DbSide<S>> {
  _SideController() : super(DbSide<S>());

  bool _looking = false;

  Future<S> _read();

  /// Looks again, unless something is under way.
  Future<void> look() async {
    if (_looking || state.work != null) return;
    _looking = true;
    try {
      final now = await _read();
      if (mounted && state.work == null) {
        state = DbSide(state: now, last: state.last);
      }
    } finally {
      _looking = false;
    }
  }

  /// Runs [run], then looks again when it may have changed something.
  Future<void> _do(
    DbWork work,
    Future<DbOutcome?> Function() run, {
    bool lookAfter = true,
  }) async {
    if (state.work != null) return;
    final was = state.state;
    state = DbSide(state: was, work: work);
    DbOutcome? ended;
    try {
      ended = await run();
    } catch (e) {
      ended = (ok: false, message: '$e');
    }
    if (!mounted) return;
    final now = lookAfter ? await _read() : was;
    if (mounted) state = DbSide(state: now, last: ended);
  }
}

class ProjectDatabaseController extends _SideController<DbState> {
  ProjectDatabaseController(this.projectPath, this._machine);

  final String projectPath;
  final SupabaseMachine _machine;

  @override
  Future<DbState> _read() => _machine.look(projectPath);

  Future<void> start() =>
      _do(DbWork.starting, () => _machine.start(projectPath));

  Future<void> stop() => _do(DbWork.stopping, () => _machine.stop(projectPath));

  /// Closes to the network one that was started outside the app.
  Future<void> restart() =>
      _do(DbWork.starting, () => _machine.restart(projectPath));

  Future<void> applyChanges() =>
      _do(DbWork.applying, () => _machine.applyChanges(projectPath));

  Future<void> connectApp(SupabaseAddresses a) => _do(
    DbWork.connecting,
    () => _machine.connectApp(projectPath, a),
    lookAfter: false,
  );
}

class ProjectCloudController extends _SideController<CloudState> {
  ProjectCloudController(this.projectPath, this._cloud);

  final String projectPath;
  final SupabaseCloud _cloud;

  @override
  Future<CloudState> _read() => _cloud.look(projectPath);

  Future<void> signIn(String token) =>
      _do(DbWork.signingIn, () => _cloud.signIn(token));

  Future<void> signOut() => _do(DbWork.signingOut, _cloud.signOut);

  Future<void> choose(CloudProject? to) =>
      _do(DbWork.choosing, () => _cloud.choose(projectPath, to));

  Future<void> connectApp(CloudProject c) => _do(
    DbWork.connecting,
    () => _cloud.connectApp(projectPath, c),
    lookAfter: false,
  );

  /// What publishing would do, for the person to read; null when it could
  /// not be known, and then the reason is in the state.
  Future<CloudPlan?> plan(CloudProject to) async {
    CloudPlan? plan;
    await _do(DbWork.checking, () async {
      final r = await _cloud.plan(projectPath, to);
      plan = r.plan;
      return plan == null ? (ok: false, message: r.message) : null;
    }, lookAfter: false);
    return plan;
  }

  /// Puts [plan] in production. Only after the person confirmed it.
  Future<void> publish(CloudPlan plan) =>
      _do(DbWork.publishing, () => _cloud.publish(projectPath, plan));
}
