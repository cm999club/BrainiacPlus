import 'dart:io';

import 'package:path/path.dart' as p;

import '../../platform/docker_locator.dart';
import '../../platform/host_os_kind.dart';
import '../../platform/npx_locator.dart';
import '../../project_recipes/postgres_addon.dart' show ignoreDotEnv;
import '../../services/cloud/project_env_store.dart';
import '../../services/port_allocator.dart' show canBindLoopback;
import '../../services/process_runner.dart';
import '../supabase_context.dart';
import '../supabase_local.dart';

/// How a step ended, and what to tell the person.
typedef DbOutcome = ({bool ok, String message});

/// What the «Database» panel shows.
sealed class DbState {
  const DbState();
}

/// Something is missing: the id is the one in `kInstallables`.
class DbNeeds extends DbState {
  const DbNeeds(this.installId);
  final String installId;
}

/// Not running. [prepared]: the project already has its Supabase folder.
class DbOff extends DbState {
  const DbOff({required this.prepared});
  final bool prepared;
}

/// Docker is there and does not answer, or something could not be read.
class DbTrouble extends DbState {
  const DbTrouble(this.message);
  final String message;
}

class DbOn extends DbState {
  const DbOn({
    required this.addresses,
    required this.tables,
    required this.pending,
    required this.open,
  });

  final SupabaseAddresses addresses;

  /// Null when they could not be read.
  final List<DbTable>? tables;

  /// The changes still to apply; null when they could not be read.
  final List<String>? pending;

  /// Whether other computers of the network can reach it: someone started
  /// it outside the app.
  final bool open;
}

/// The one door through which the app runs a project's Supabase: fixed
/// argument lists, no shell, Docker from the system's folders, never the
/// cloud (supabase_local.dart).
class SupabaseMachine {
  SupabaseMachine({
    required ProcessRunner runner,
    HostOs? os,
    Map<String, String>? env,
    bool Function(String path)? exists,
    Future<bool> Function(int port)? isFree,
  }) : os = os ?? hostOsFrom(Platform.operatingSystem),
       _runner = runner,
       _env = env ?? Platform.environment,
       _exists = exists ?? ((f) => File(f).existsSync()),
       _isFree = isFree ?? canBindLoopback;

  final HostOs os;
  final ProcessRunner _runner;
  final Map<String, String> _env;
  final bool Function(String path) _exists;
  final Future<bool> Function(int port) _isFree;

  String? get dockerPath {
    for (final f in dockerCandidates(os: os, env: _env)) {
      if (_exists(f)) return f;
    }
    return null;
  }

  NpxLaunch? get npx => findNpx(os: os, pathEnv: _pathEnv, exists: _exists);

  /// Windows spells it `Path`.
  String get _pathEnv {
    for (final e in _env.entries) {
      if (e.key.toUpperCase() == 'PATH') return e.value;
    }
    return '';
  }

  /// Runs Supabase's program on [project]. [environment] is added to the
  /// one every run has.
  Future<ProcessRunResult> command(
    String project,
    List<String> command, {
    Duration timeout = const Duration(minutes: 2),
    Map<String, String> environment = const {},
  }) async {
    final n = npx;
    if (n == null) {
      return const ProcessRunResult.failed('Manca Node.js.');
    }
    try {
      return await _runner.run(
        n.executable,
        [...n.prefix, ...supabaseArgs(project, command)],
        timeout: timeout,
        environment: {...kSupabaseEnv, ...environment},
      );
    } catch (e) {
      return ProcessRunResult.failed('$e');
    }
  }

  Future<ProcessRunResult> _docker(List<String> args) async {
    final docker = dockerPath;
    if (docker == null) return const ProcessRunResult.failed('Manca Docker.');
    try {
      return await _runner.run(
        docker,
        args,
        timeout: const Duration(seconds: 20),
      );
    } catch (e) {
      return ProcessRunResult.failed('$e');
    }
  }

  /// What [project]'s database publishes. Without a configuration it never
  /// started from here.
  Future<ProcessRunResult> _portsOf(String project) async {
    final config = supabaseConfigFile(project);
    if (config == null) {
      // Docker is asked all the same: off, the panel says so at once.
      return _docker(dockerPorts('-'));
    }
    String? id;
    try {
      id = projectIdIn(config.readAsStringSync());
    } on FileSystemException {
      id = null;
    }
    return _docker(dockerPorts(id ?? p.basename(project)));
  }

  static const _dockerOff =
      'Docker non risponde: aprilo (o avvialo) e premi «Ricontrolla».';

  /// What is there now. Reads only.
  Future<DbState> look(String project) async {
    if (dockerPath == null) return const DbNeeds('docker');
    if (npx == null) return const DbNeeds('node');
    final ports = await _portsOf(project);
    if (!ports.ok) return const DbTrouble(_dockerOff);
    if (ports.stdout.trim().isEmpty) {
      return DbOff(prepared: supabaseConfigFile(project) != null);
    }
    final status = await command(project, supabaseStatus);
    final addresses = SupabaseAddresses.tryParse(supabaseJson(status.stdout));
    if (addresses == null) return DbTrouble(why(status));
    final (tables, migrations) = await (
      command(project, supabaseRead(kTablesSql)),
      command(project, supabaseMigrations),
    ).wait;
    return DbOn(
      addresses: addresses,
      tables: parseTables(supabaseJson(tables.stdout)),
      pending: parsePending(supabaseJson(migrations.stdout)),
      open: isOpenToNetwork(ports.stdout),
    );
  }

  /// Prepares the project the first time, then turns its database on. The
  /// first time on a computer it downloads about 2 GB.
  Future<DbOutcome> start(String project) async {
    if (supabaseConfigFile(project) == null) {
      final made = await _prepare(project);
      if (!made.ok) return made;
    }
    final config = supabaseConfigFile(project);
    if (config == null) {
      return (ok: false, message: 'La cartella supabase non si legge.');
    }
    final String text;
    try {
      text = config.readAsStringSync();
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    }
    if (usesExperimentalStack(text)) {
      return (
        ok: false,
        message:
            'Questo progetto usa la modalità sperimentale di Supabase, che '
            'apre il database anche agli altri computer della rete. Togli '
            '«stack» da ${p.basename(config.path)} per usarlo da qui.',
      );
    }
    final net = await _network();
    if (!net.ok) return net;
    final before = await _portsOf(project);
    if (!before.ok) return (ok: false, message: _dockerOff);
    final started = await command(
      project,
      supabaseStart,
      timeout: const Duration(minutes: 30),
    );
    if (!started.ok) return (ok: false, message: why(started));
    // Trusting the network's option is not enough: look at the ports. When
    // Docker does not answer, it is not known to be safe.
    final ports = await _portsOf(project);
    if (!ports.ok || isOpenToNetwork(ports.stdout)) {
      // One the person had already started their way is theirs: the panel
      // warns about it, and its button brings it back closed.
      if (before.stdout.trim().isEmpty) {
        await command(project, supabaseStop);
        return (
          ok: false,
          message:
              'L\'ho spento: Docker lo apriva anche agli altri computer '
              'della rete.',
        );
      }
    }
    return (ok: true, message: 'Database acceso.');
  }

  /// Turns it off. The data stay.
  Future<DbOutcome> stop(String project) async {
    final r = await command(project, supabaseStop);
    return (
      ok: r.ok,
      message: r.ok ? 'Database spento. I dati restano.' : why(r),
    );
  }

  /// Off and on again: how one started outside the app comes back on this
  /// computer only.
  Future<DbOutcome> restart(String project) async {
    final off = await stop(project);
    return off.ok ? start(project) : off;
  }

  /// Applies the changes written in `supabase/migrations`.
  Future<DbOutcome> applyChanges(String project) async {
    final r = await command(
      project,
      supabaseMigrate,
      timeout: const Duration(minutes: 10),
    );
    return (ok: r.ok, message: r.ok ? 'Modifiche applicate.' : why(r));
  }

  /// The first rows of [table]; null when they could not be read.
  Future<List<Map<String, Object?>>?> rows(String project, String table) async {
    final r = await command(project, supabaseRead(rowsSql(table)));
    return parseRows(supabaseJson(r.stdout));
  }

  /// Writes the address and the publishable key into the project's `.env`.
  /// An address that is not on this computer (the cloud's) is never
  /// replaced.
  Future<DbOutcome> connectApp(String project, SupabaseAddresses a) async {
    try {
      final names = supabaseEnvNamesOf(project);
      final env = readProjectEnvForWrite(project);
      final now = env.valueOf(names.url)?.trim() ?? '';
      final host = Uri.tryParse(now)?.host ?? '';
      if (now.isNotEmpty && host != '127.0.0.1' && host != 'localhost') {
        return (
          ok: false,
          message:
              'Nel .env c\'è già ${names.url} con un altro indirizzo: '
              'non lo cambio.',
        );
      }
      final next = env
          .withValue(names.url, '${a.api}')
          .withValue(names.key, a.publishableKey);
      if (FileSystemEntity.isLinkSync(p.join(project, '.gitignore'))) {
        return (ok: false, message: '.gitignore è un link: non ci scrivo.');
      }
      ignoreDotEnv(project);
      await writeProjectEnv(project, next);
      return (
        ok: true,
        message: 'Scritti ${names.url} e ${names.key} in .env.',
      );
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    } on ProjectEnvUnreadable {
      return (ok: false, message: 'Il .env non si legge: non lo tocco.');
    } on ProjectEnvIsLink {
      return (ok: false, message: 'Il .env è un link: non lo tocco.');
    } on ProjectEnvIsHardLink {
      return (ok: false, message: 'Il .env ha più nomi: non lo tocco.');
    }
  }

  /// `supabase init`, then the project's own name and ports.
  Future<DbOutcome> _prepare(String project) async {
    final folder = p.join(project, 'supabase');
    if (FileSystemEntity.isLinkSync(folder)) {
      return (ok: false, message: 'supabase è un link: non ci scrivo.');
    }
    final base = await _freeBase(project);
    if (base == null) {
      return (ok: false, message: 'Non trovo porte libere per il database.');
    }
    final r = await command(project, supabaseInit);
    final file = File(p.join(folder, 'config.jsonc'));
    if (!r.ok || !file.existsSync()) return (ok: false, message: why(r));
    if (FileSystemEntity.isLinkSync(file.path)) {
      return (ok: false, message: 'config.jsonc è un link: non ci scrivo.');
    }
    try {
      final ours = ownConfig(
        file.readAsStringSync(),
        projectPath: project,
        base: base,
      );
      if (ours == null) {
        // Left there, it would start on the ports every project asks for.
        file.deleteSync();
        return (
          ok: false,
          message: 'Supabase ha scritto una configurazione che non conosco.',
        );
      }
      file.writeAsStringSync(ours, flush: true);
      return (ok: true, message: '');
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    }
  }

  Future<int?> _freeBase(String project) async {
    for (var i = 0; i < 40; i++) {
      final base = supabasePortBase(project, attempt: i);
      final free = await Future.wait(supabasePorts(base).map(_isFree));
      if (!free.contains(false)) return base;
    }
    return null;
  }

  Future<DbOutcome> _network() async {
    final now = await _docker(dockerNetworkInspect);
    if (now.ok) {
      return now.stdout.trim() == '127.0.0.1'
          ? (ok: true, message: '')
          : (
              ok: false,
              message:
                  'La rete Docker «$kSupabaseNetwork» non è quella dell\'app: '
                  'toglila con «docker network rm $kSupabaseNetwork».',
            );
    }
    final made = await _docker(dockerNetworkCreate);
    return made.ok ? (ok: true, message: '') : (ok: false, message: _dockerOff);
  }

  /// The program's own reason, short.
  static String why(ProcessRunResult r) {
    final json = supabaseJson(r.stdout);
    if (json?['error'] case {'message': final String m} when m.isNotEmpty) {
      return m;
    }
    final lines = r.combined.trim().split('\n');
    final tail = lines.length > 6 ? lines.sublist(lines.length - 6) : lines;
    final text = tail.join('\n').trim();
    return text.isEmpty ? 'Supabase non ha risposto.' : text;
  }
}

/// [supabaseEnvNames] of the project at [project].
({String url, String key}) supabaseEnvNamesOf(String project) {
  final package = File(p.join(project, 'package.json'));
  return supabaseEnvNames(
    package.existsSync() ? package.readAsStringSync() : null,
  );
}
