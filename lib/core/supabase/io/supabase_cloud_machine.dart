import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/cloud/project_env_file.dart';
import '../../services/cloud/project_env_store.dart' show replaceFileSafely;
import '../../services/process_runner.dart';
import '../supabase_cloud.dart';
import '../supabase_context.dart' show supabaseConfigFile;
import '../supabase_local.dart';
import 'supabase_cloud_store.dart';
import 'supabase_machine.dart';

/// What the «Cloud» side of a project's database shows.
sealed class CloudState {
  const CloudState();
}

/// Something is missing: the id is the one in `kInstallables`.
class CloudNeeds extends CloudState {
  const CloudNeeds(this.installId);
  final String installId;
}

/// No account of Supabase on this computer.
class CloudSignedOut extends CloudState {
  const CloudSignedOut();
}

class CloudTrouble extends CloudState {
  const CloudTrouble(this.message);
  final String message;
}

/// Signed in: the person chooses which of [projects] this one publishes to.
class CloudChoose extends CloudState {
  const CloudChoose(this.projects);
  final List<CloudProject> projects;
}

class CloudOn extends CloudState {
  const CloudOn({
    required this.project,
    required this.tables,
    required this.pending,
  });

  final CloudProject project;

  /// Null when they could not be read.
  final List<DbTable>? tables;

  /// The numbers of the changes it does not have yet; null when they could
  /// not be read.
  final List<String>? pending;
}

/// What a publication would do, as the person reads it before saying yes.
class CloudPlan {
  const CloudPlan({
    required this.to,
    required this.all,
    required this.toPublish,
  });

  final CloudProject to;

  /// Every change of the project, as read for this plan.
  final List<DbChange> all;

  /// The ones [to] does not have yet.
  final List<DbChange> toPublish;
}

/// The one door to the person's Supabase account: the same official program
/// as [SupabaseMachine], with the arguments of supabase_cloud.dart. It reads
/// freely; it changes the cloud only in [publish], with the plan the person
/// confirmed.
class SupabaseCloud {
  const SupabaseCloud(this._local, {this.store = const SupabaseCloudStore()});

  final SupabaseMachine _local;
  final SupabaseCloudStore store;

  /// Runs [command] on a [folder]; without one on a folder of the app's
  /// own, because the program leaves its notes where it works.
  Future<ProcessRunResult> _run(
    List<String> command, {
    String? folder,
    Duration timeout = const Duration(minutes: 2),
    String? token,
  }) async {
    final String at;
    try {
      at = folder ?? _ownFolder();
    } on FileSystemException catch (e) {
      return ProcessRunResult.failed('${e.message}: ${e.path ?? ''}');
    }
    return _local.command(
      at,
      command,
      timeout: timeout,
      environment: {kSupabaseTokenEnv: ?token},
    );
  }

  String _ownFolder() {
    final d = Directory(p.join(p.dirname(store.file.path), 'supabase'))
      ..createSync(recursive: true);
    return d.path;
  }

  /// What is there now. Reads only.
  Future<CloudState> look(String project) async {
    if (_local.npx == null) return const CloudNeeds('node');
    final listed = await _run(cloudProjects);
    final json = supabaseJson(listed.stdout);
    if (isSignedOut(json)) return const CloudSignedOut();
    final all = parseCloudProjects(json);
    if (all == null) return CloudTrouble(SupabaseMachine.why(listed));
    final chosen = store.read(project);
    if (chosen == null) return CloudChoose(all);
    final now = all.where((c) => c.ref == chosen.ref).firstOrNull;
    if (now == null) {
      return CloudTrouble(
        'Il tuo account Supabase non vede più «${chosen.name}»: scegli un '
        'altro progetto o entra con l\'account giusto.',
      );
    }
    if (now.asleep) return CloudOn(project: now, tables: null, pending: null);
    final (tables, pending) = await (
      _run(cloudRead(now, kTablesSql)),
      _pending(project, now),
    ).wait;
    return CloudOn(
      project: now,
      tables: parseTables(supabaseJson(tables.stdout)),
      pending: pending,
    );
  }

  Future<List<String>?> _pending(String project, CloudProject c) async {
    if (supabaseConfigFile(project) == null) return const [];
    final now = await plan(project, c);
    return now.plan?.toPublish.map((x) => x.version).toList();
  }

  /// Signs in with [token], after Supabase said it is good. The official
  /// program keeps it where it keeps its own (the system's keyring, or
  /// `~/.supabase`); the app does not.
  Future<DbOutcome> signIn(String token) async {
    final t = token.trim();
    if (!looksLikeSupabaseToken(t)) {
      return (
        ok: false,
        message: 'Non è una chiave di accesso di Supabase: comincia con sbp_.',
      );
    }
    final tried = await _run(cloudProjects, token: t);
    if (parseCloudProjects(supabaseJson(tried.stdout)) == null) {
      return (
        ok: false,
        message: isSignedOut(supabaseJson(tried.stdout))
            ? 'Supabase non riconosce questa chiave: creane una nuova.'
            : SupabaseMachine.why(tried).replaceAll(t, '…'),
      );
    }
    final kept = await _run(cloudLogin, token: t);
    return (
      ok: kept.ok,
      message: kept.ok
          ? 'Collegato a Supabase.'
          : SupabaseMachine.why(kept).replaceAll(t, '…'),
    );
  }

  Future<DbOutcome> signOut() async {
    final r = await _run(cloudLogout);
    return (
      ok: r.ok,
      message: r.ok
          ? 'Uscito da Supabase su questo computer.'
          : SupabaseMachine.why(r),
    );
  }

  /// [cloud] is where [project] publishes; null forgets it. Nothing changes
  /// in the cloud.
  Future<DbOutcome> choose(String project, CloudProject? cloud) async {
    try {
      await store.write(project, cloud);
      return (
        ok: true,
        message: cloud == null
            ? 'Progetto cloud scollegato: là non è cambiato niente.'
            : 'Collegato a «${cloud.name}».',
      );
    } catch (e) {
      return (ok: false, message: 'Non riesco a salvare la scelta: $e');
    }
  }

  /// What publishing on [to] would do; nothing changes. With the reason
  /// when it cannot be known.
  Future<({CloudPlan? plan, String message})> plan(
    String project,
    CloudProject to,
  ) async {
    try {
      final all = readChanges(project);
      return await _inCopy(project, all, (copy) async {
        final r = await _run(cloudPreview(to), folder: copy);
        final names = parsePushed(supabaseJson(r.stdout));
        if (names == null) return (plan: null, message: SupabaseMachine.why(r));
        return (
          plan: CloudPlan(
            to: to,
            all: all,
            toPublish: [
              for (final c in all)
                if (names.contains(c.file)) c,
            ],
          ),
          message: '',
        );
      });
    } on FileSystemException catch (e) {
      return (plan: null, message: '${e.message}: ${e.path ?? ''}');
    }
  }

  /// Applies on the cloud exactly the files of [plan], as the person read
  /// them: from a copy, so what is written meanwhile in the project does
  /// not go with them.
  Future<DbOutcome> publish(String project, CloudPlan plan) async {
    try {
      return await _inCopy(project, plan.all, (copy) async {
        final before = parsePushed(
          supabaseJson(
            (await _run(cloudPreview(plan.to), folder: copy)).stdout,
          ),
        );
        final seen = [for (final c in plan.toPublish) c.file];
        if (before == null || before.join('\n') != seen.join('\n')) {
          return (
            ok: false,
            message:
                'Il cloud è cambiato mentre leggevi: riguarda le modifiche. '
                'Non ho pubblicato niente.',
          );
        }
        final r = await _run(
          cloudPush(plan.to),
          folder: copy,
          timeout: const Duration(minutes: 15),
        );
        return (
          ok: r.ok,
          message: r.ok
              ? '«${plan.to.name}» è aggiornato: le modifiche sono in '
                    'produzione.'
              : SupabaseMachine.why(r),
        );
      });
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    }
  }

  /// Runs [work] in a private folder holding the project's configuration
  /// and [changes], removed at the end.
  Future<T> _inCopy<T>(
    String project,
    List<DbChange> changes,
    Future<T> Function(String copy) work,
  ) async {
    final config = supabaseConfigFile(project);
    if (config == null) {
      throw FileSystemException('manca la cartella supabase', project);
    }
    final copy = Directory.systemTemp.createTempSync('brainiac-supabase-');
    try {
      final migrations = Directory(p.join(copy.path, 'supabase', 'migrations'))
        ..createSync(recursive: true);
      File(
        p.join(copy.path, 'supabase', p.basename(config.path)),
      ).writeAsStringSync(config.readAsStringSync());
      for (final c in changes) {
        File(p.join(migrations.path, c.file)).writeAsStringSync(c.sql);
      }
      return await work(copy.path);
    } finally {
      try {
        copy.deleteSync(recursive: true);
      } on FileSystemException {
        // Held for a moment by the program: the system empties it.
      }
    }
  }

  /// The first rows of [table] of [c]; null when they could not be read.
  Future<List<Map<String, Object?>>?> rows(CloudProject c, String table) async {
    final r = await _run(cloudRead(c, rowsSql(table)));
    return parseRows(supabaseJson(r.stdout));
  }

  /// The key of [c] an app may carry; null when it could not be read.
  Future<String?> publishableKey(CloudProject c) async {
    final r = await _run(cloudKeys(c));
    return parsePublishableKey(supabaseJson(r.stdout));
  }

  /// The published app talks to [c]: its address and publishable key in
  /// `.env.production.local`, which Vite and Next read only when they build.
  /// While working on this computer the `.env` still points here.
  Future<DbOutcome> connectApp(String project, CloudProject c) async {
    final key = await publishableKey(c);
    if (key == null) {
      return (
        ok: false,
        message: 'Non riesco a leggere la chiave pubblica di «${c.name}».',
      );
    }
    final names = supabaseEnvNamesOf(project);
    if (!names.url.contains('_SUPABASE')) {
      return (
        ok: false,
        message:
            'Non so quale file legge questo progetto quando è pubblicato: '
            'metti dove lo pubblichi ${names.url} = ${c.api} e la chiave '
            'pubblica.',
      );
    }
    const name = '.env.production.local';
    final path = p.join(project, name);
    try {
      final gitignore = p.join(project, '.gitignore');
      for (final f in [path, gitignore]) {
        if (FileSystemEntity.isLinkSync(f)) {
          return (
            ok: false,
            message: '${p.basename(f)} è un link: non ci scrivo.',
          );
        }
      }
      final file = File(path);
      final env = file.existsSync()
          ? ProjectEnvFile.parse(file.readAsStringSync())
          : ProjectEnvFile.empty;
      final now = env.valueOf(names.url)?.trim() ?? '';
      if (now.isNotEmpty && now != '${c.api}') {
        return (
          ok: false,
          message:
              'In $name c\'è già ${names.url} con un altro indirizzo: non lo '
              'cambio.',
        );
      }
      _ignore(File(gitignore), name);
      await replaceFileSafely(
        project,
        name,
        env
            .withValue(names.url, '${c.api}')
            .withValue(names.key, key)
            .serialize(),
        mode: file.existsSync() ? file.statSync().mode & 0x1ff : 0x180,
      );
      return (
        ok: true,
        message:
            'L\'app pubblicata userà «${c.name}». Sul tuo computer continua a '
            'usare il database locale.',
      );
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    }
  }

  static void _ignore(File gitignore, String name) {
    final text = gitignore.existsSync() ? gitignore.readAsStringSync() : '';
    const covers = {
      '*.local',
      '.env*',
      '.env.*',
      '.env*.local',
      '.env.*.local',
    };
    final lines = text.split('\n').map((l) => l.trim());
    if (lines.any((l) => l == name || l == '/$name' || covers.contains(l))) {
      return;
    }
    gitignore.writeAsStringSync(
      '$text${text.isEmpty || text.endsWith('\n') ? '' : '\n'}$name\n',
    );
  }
}

/// The files of `supabase/migrations`, oldest first. Links are not followed.
List<DbChange> readChanges(String project) {
  final folder = p.join(project, 'supabase', 'migrations');
  if (FileSystemEntity.typeSync(folder, followLinks: false) !=
      FileSystemEntityType.directory) {
    return const [];
  }
  final files = [
    for (final f in Directory(folder).listSync(followLinks: false))
      if (f is File && RegExp(r'^\d+_.*\.sql$').hasMatch(p.basename(f.path))) f,
  ]..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
  return [
    for (final f in files)
      DbChange(file: p.basename(f.path), sql: f.readAsStringSync()),
  ];
}
