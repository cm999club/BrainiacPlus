import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_machine.dart';
import 'package:brainiac_plus/core/supabase/supabase_local.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _closed = 'db 127.0.0.1:15002->5432/tcp';
const _open = 'db 0.0.0.0:15002->5432/tcp';

/// Docker and Supabase as the machine sees them.
class _World implements ProcessRunner {
  _World(this.project);

  final String project;
  final calls = <List<String>>[];

  /// What `docker ps` says while it runs.
  String ports = '';
  String portsOnceStarted = _closed;
  bool dockerAnswers = true;

  /// The address the network is on; null: no network yet.
  String? network;
  ProcessRunResult startAnswer = const ProcessRunResult.ok('{}');

  bool ran(String command) => calls.any((c) => c.join(' ').contains(command));

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add(args);
    if (executable.contains('docker')) {
      if (!dockerAnswers) return const ProcessRunResult.failed('no daemon');
      switch (args) {
        case ['ps', ...]:
          return ProcessRunResult.ok(ports);
        case ['network', 'inspect', ...]:
          final n = network;
          return n == null
              ? const ProcessRunResult.failed('none')
              : ProcessRunResult.ok('$n\n');
        case ['network', 'create', ...]:
          network = '127.0.0.1';
          return const ProcessRunResult.ok('id');
      }
    }
    expect(environment, kSupabaseEnv);
    switch (args[2]) {
      case 'init':
        File(p.join(project, 'supabase', 'config.jsonc'))
          ..createSync(recursive: true)
          ..writeAsStringSync(
            File(
              'test/core/supabase/fixtures/config-3.8.0.jsonc',
            ).readAsStringSync(),
          );
        return const ProcessRunResult.ok('{}');
      case 'start':
        if (startAnswer.ok) ports = portsOnceStarted;
        return startAnswer;
      case 'stop':
        ports = '';
        return const ProcessRunResult.ok('{}');
      case 'status':
        return const ProcessRunResult.ok(
          '{"API_URL":"http://127.0.0.1:15001",'
          '"STUDIO_URL":"http://127.0.0.1:15003",'
          '"PUBLISHABLE_KEY":"sb_publishable_x","SECRET_KEY":"sb_secret_y"}',
        );
      case 'db':
        return const ProcessRunResult.ok(
          '[\n  {"name": "rooms", "rows": 2, "protected": false}\n]',
        );
      case 'migration':
        return const ProcessRunResult.ok(
          '{"migrations":[{"local":"1","remote":""}]}',
        );
    }
    throw StateError('$args');
  }
}

void main() {
  late Directory dir;
  late _World world;
  late SupabaseMachine machine;

  SupabaseMachine make({
    bool docker = true,
    bool node = true,
    Future<bool> Function(int)? isFree,
  }) => SupabaseMachine(
    runner: world,
    os: HostOs.linux,
    env: const {'PATH': '/n'},
    exists: (f) => f == '/n/npx' ? node : f.contains('docker') && docker,
    isFree: isFree ?? (_) async => true,
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sb_machine');
    world = _World(dir.path);
    machine = make();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String config() =>
      File(p.join(dir.path, 'supabase', 'config.jsonc')).readAsStringSync();

  test('says what is missing, one thing at a time', () async {
    final a = await make(docker: false, node: false).look(dir.path);
    expect((a as DbNeeds).installId, 'docker');
    final b = await make(node: false).look(dir.path);
    expect((b as DbNeeds).installId, 'node');
    world.dockerAnswers = false;
    expect(await machine.look(dir.path), isA<DbTrouble>());
  });

  test('the first start prepares the project, closed to the network', () async {
    expect((await machine.look(dir.path) as DbOff).prepared, isFalse);
    final r = await machine.start(dir.path);
    expect(r.ok, isTrue, reason: r.message);
    expect(projectIdIn(config()), supabaseProjectId(dir.path));
    expect(world.ran('network create'), isTrue);
    final on = await machine.look(dir.path) as DbOn;
    expect(on.open, isFalse);
    expect(on.tables!.single.name, 'rooms');
    expect(on.pending, ['1']);
    await machine.stop(dir.path);
    expect((await machine.look(dir.path) as DbOff).prepared, isTrue);
  });

  test('a taken port moves the project to other ones', () async {
    final first = supabasePortBase(dir.path);
    final m = make(isFree: (port) async => port != first + 2);
    expect((await m.start(dir.path)).ok, isTrue);
    expect(
      config(),
      contains(': ${first % 4000 == 2990 ? 15002 : first + 12}'),
    );
  });

  test('one that Docker opened to the network is turned off at once', () async {
    world.portsOnceStarted = _open;
    final r = await machine.start(dir.path);
    expect(r.ok, isFalse);
    expect(world.ports, isEmpty);
  });

  test('one the person had started their way stays on, and is seen', () async {
    await machine.start(dir.path);
    world
      ..ports = _open
      ..portsOnceStarted = _open;
    expect((await machine.start(dir.path)).ok, isTrue);
    expect((await machine.look(dir.path) as DbOn).open, isTrue);
    world.portsOnceStarted = _closed;
    expect((await machine.restart(dir.path)).ok, isTrue);
    expect((await machine.look(dir.path) as DbOn).open, isFalse);
  });

  test('a network of that name that is not ours stops the start', () async {
    world.network = '';
    expect((await machine.start(dir.path)).ok, isFalse);
    expect(world.ran(' start '), isFalse);
  });

  test('the experimental way is refused before starting', () async {
    File(p.join(dir.path, 'supabase', 'config.toml'))
      ..createSync(recursive: true)
      ..writeAsStringSync('project_id = "x"\n[experimental]\nstack = true\n');
    expect((await machine.start(dir.path)).ok, isFalse);
    expect(world.ran(' start '), isFalse);
  });

  test('a failed start says the program\'s own reason', () async {
    world.startAnswer = const ProcessRunResult(
      exitCode: 1,
      stdout: '{"error":{"message":"port is taken"}}',
      stderr: 'noise',
    );
    expect((await machine.start(dir.path)).message, 'port is taken');
  });

  group('«Collega l\'app»', () {
    final here = SupabaseAddresses(
      api: Uri.parse('http://127.0.0.1:15001'),
      studio: Uri.parse('http://127.0.0.1:15003'),
      publishableKey: 'sb_publishable_x',
    );
    File env() => File(p.join(dir.path, '.env'));

    test('writes address and key, keeps the rest, hides .env', () async {
      File(p.join(dir.path, 'package.json')).writeAsStringSync('{"vite":1}');
      env().writeAsStringSync('OTHER=1\n');
      final r = await machine.connectApp(dir.path, here);
      expect(r.ok, isTrue, reason: r.message);
      final text = env().readAsStringSync();
      expect(text, contains('OTHER=1'));
      expect(text, contains('VITE_SUPABASE_URL=http://127.0.0.1:15001'));
      expect(text, contains('VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_x'));
      expect(
        File(p.join(dir.path, '.gitignore')).readAsStringSync(),
        contains('.env'),
      );
    });

    test('never replaces the address of the cloud', () async {
      env().writeAsStringSync('SUPABASE_URL=https://x.supabase.co\n');
      expect((await machine.connectApp(dir.path, here)).ok, isFalse);
      expect(env().readAsStringSync(), 'SUPABASE_URL=https://x.supabase.co\n');
    });
  });
}
