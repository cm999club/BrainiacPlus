import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_cloud_machine.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_cloud_store.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_machine.dart';
import 'package:brainiac_plus/core/supabase/supabase_cloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _shop = CloudProject(ref: 'abcdefghijklmnopqrst', name: 'Gestionale');
final _token = 'sbp_${'a1' * 20}';

/// Supabase's program, and the account behind it.
class _Account implements ProcessRunner {
  final calls = <List<String>>[];
  final folders = <String>[];
  bool signedIn = true;

  /// The files the cloud already has, and what it had of each when pushed.
  final has = <String>{};
  final pushed = <String, String>{};
  void Function()? beforePreview;

  bool ran(String what) => calls.any((c) => c.join(' ').contains(what));

  static const _out = ProcessRunResult(
    exitCode: 1,
    stdout: '{"error":{"code":"AccessTokenRequiredError","message":"no"}}',
    stderr: '',
  );

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add(args);
    final folder = args[args.indexOf('--workdir') + 1];
    folders.add(folder);
    expect(args, isNot(contains(_token)), reason: 'never an argument');
    final token = environment![kSupabaseTokenEnv];
    if (args[2] == 'login') {
      signedIn = token == _token;
      return const ProcessRunResult.ok('{"message":"You are now logged in."}');
    }
    if (!signedIn && token != _token) return _out;
    switch (args.sublist(2)) {
      case ['projects', 'list', ...]:
        return const ProcessRunResult.ok(
          '{"projects":[{"ref":"abcdefghijklmnopqrst","name":"Gestionale",'
          '"status":"ACTIVE_HEALTHY"}],"message":""}',
        );
      case ['projects', 'api-keys', ...]:
        return const ProcessRunResult.ok(
          'Target: project\n{"keys":[{"type":"publishable",'
          '"api_key":"sb_publishable_c"}]}',
        );
      case ['db', 'query', ...]:
        return const ProcessRunResult.ok(
          '[\n  {"name": "rooms", "protected": true, "rows": 2},\n'
          '  {"name": "guests", "protected": true, "rows": 1}\n]',
        );
      case ['db', 'push', ...]:
        final files = Directory(p.join(folder, 'supabase', 'migrations'))
            .listSync()
            .whereType<File>()
            .where((f) => !has.contains(p.basename(f.path)))
            .toList();
        final names = [for (final f in files) p.basename(f.path)]..sort();
        if (args.contains('--dry-run')) {
          beforePreview?.call();
        } else {
          for (final f in files) {
            pushed[p.basename(f.path)] = f.readAsStringSync();
          }
          has.addAll(names);
        }
        return ProcessRunResult.ok(
          '{"upToDate":${names.isEmpty},"migrations":'
          '[${names.map((n) => '"$n"').join(',')}]}',
        );
    }
    throw StateError('$args');
  }
}

void main() {
  late Directory root;
  late String project;
  late _Account account;
  late SupabaseCloud cloud;

  File change(String name, String sql) =>
      File(p.join(project, 'supabase', 'migrations', name))
        ..createSync(recursive: true)
        ..writeAsStringSync(sql);

  setUp(() {
    root = Directory.systemTemp.createTempSync('supabase_cloud');
    project = p.join(root.path, 'app');
    File(p.join(project, 'supabase', 'config.jsonc'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"project_id": "app"}');
    change('20260101000000_rooms.sql', 'create table rooms ();');
    account = _Account();
    cloud = SupabaseCloud(
      SupabaseMachine(
        runner: account,
        os: HostOs.linux,
        env: const {'PATH': '/n'},
        exists: (f) => f == '/n/npx',
      ),
      store: SupabaseCloudStore(home: root.path),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('without an account, then with one, then a project', () async {
    account.signedIn = false;
    expect(await cloud.look(project), isA<CloudSignedOut>());

    expect((await cloud.signIn('password')).ok, isFalse);
    final wrong = await cloud.signIn('sbp_${'b' * 40}');
    expect(wrong.ok, isFalse);
    expect(account.ran('login'), isFalse, reason: 'tried before it is kept');

    expect((await cloud.signIn(' $_token\n')).ok, isTrue);
    final choose = await cloud.look(project) as CloudChoose;
    expect((await cloud.choose(project, choose.projects.single)).ok, isTrue);

    final on = await cloud.look(project) as CloudOn;
    expect(on.project.name, 'Gestionale');
    expect(on.tables!.map((t) => t.name), ['rooms', 'guests']);
    expect(on.pending, ['20260101000000']);
    // Looking left nothing in the project, and changed nothing there.
    expect(account.folders, isNot(contains(project)));
    expect(account.pushed, isEmpty);

    await cloud.choose(project, null);
    expect(await cloud.look(project), isA<CloudChoose>());
  });

  test('a project of another account is not used', () async {
    await cloud.store.write(
      project,
      const CloudProject(ref: 'zzzzzzzzzzzzzzzzzzzz', name: 'Altro'),
    );
    final s = await cloud.look(project) as CloudTrouble;
    expect(s.message, contains('«Altro»'));
  });

  test('exactly what was read goes to production', () async {
    final plan = (await cloud.plan(project, _shop)).plan!;
    expect(plan.toPublish.single.sql, 'create table rooms ();');
    expect(account.pushed, isEmpty);

    // Written while the person was reading.
    change('20260101000000_rooms.sql', 'drop table rooms;');
    change('20260102000000_more.sql', 'drop schema public;');
    final r = await cloud.publish(project, plan);
    expect(r.ok, isTrue, reason: r.message);
    expect(account.pushed, {
      '20260101000000_rooms.sql': 'create table rooms ();',
    });
    // Its copies are gone.
    for (final f in account.folders.where((f) => f.contains('brainiac-s'))) {
      expect(Directory(f).existsSync(), isFalse);
    }
  });

  test('a cloud that changed meanwhile stops it', () async {
    final plan = (await cloud.plan(project, _shop)).plan!;
    account.has.add('20260101000000_rooms.sql');
    final r = await cloud.publish(project, plan);
    expect(r.ok, isFalse);
    expect(account.ran('--yes'), isFalse);
  });

  test('the published app gets the public key, in its own file', () async {
    File(
      p.join(project, 'package.json'),
    ).writeAsStringSync('{"devDependencies":{"vite":"7"}}');
    File(p.join(project, '.env')).writeAsStringSync('VITE_SUPABASE_URL=here\n');
    final r = await cloud.connectApp(project, _shop);
    expect(r.ok, isTrue, reason: r.message);
    final file = File(p.join(project, '.env.production.local'));
    expect(file.readAsStringSync(), contains('sb_publishable_c'));
    expect(file.readAsStringSync(), contains('${_shop.ref}.supabase.co'));
    expect(
      File(p.join(project, '.env')).readAsStringSync(),
      'VITE_SUPABASE_URL=here\n',
    );
    expect(
      File(p.join(project, '.gitignore')).readAsStringSync(),
      contains('.env.production.local'),
    );

    // One already there is never replaced.
    file.writeAsStringSync('VITE_SUPABASE_URL=https://other.example\n');
    expect((await cloud.connectApp(project, _shop)).ok, isFalse);
    expect(file.readAsStringSync(), contains('other.example'));
  });

  test('a choice from a newer app is not overwritten', () async {
    cloud.store.file
      ..createSync(recursive: true)
      ..writeAsStringSync('{"schema":9,"projects":{}}');
    expect((await cloud.choose(project, _shop)).ok, isFalse);
    expect(cloud.store.file.readAsStringSync(), contains('9'));
    expect(cloud.store.read(project), isNull);
  });
}
