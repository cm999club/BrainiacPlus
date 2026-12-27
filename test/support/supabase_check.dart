import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_machine.dart';
import 'package:brainiac_plus/core/supabase/supabase_local.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Everything real but Docker, which the Mac and Windows machines of GitHub
/// do not run: `docker` and the start itself are answered here.
class _NoDocker implements ProcessRunner {
  final started = <List<String>>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    if (args.first == 'ps') return const ProcessRunResult.ok('');
    if (args.first == 'network') return const ProcessRunResult.ok('127.0.0.1');
    if (args.contains('start')) {
      started.add(args);
      return const ProcessRunResult.ok('{}');
    }
    return const KillOnTimeoutProcessRunner().run(
      executable,
      args,
      timeout: timeout,
      environment: environment,
    );
  }
}

/// Node found where this system keeps it, Supabase's program really run on
/// a folder with a space, and its configuration made the project's own.
void supabaseCheck() {
  test('Supabase prepares a project here', () async {
    final root = Directory.systemTemp.createTempSync('supabase_here');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Still held for a moment.
      }
    });
    final project = Directory(p.join(root.path, 'il mio progetto'))
      ..createSync();
    final runner = _NoDocker();
    final machine = SupabaseMachine(
      runner: runner,
      exists: (f) => f.contains('ocker') || File(f).existsSync(),
    );
    expect(machine.npx, isNotNull);
    final r = await machine.start(project.path);
    expect(r.ok, isTrue, reason: r.message);
    final config = File(
      p.join(project.path, 'supabase', 'config.jsonc'),
    ).readAsStringSync();
    expect(projectIdIn(config), supabaseProjectId(project.path));
    expect(projectIdIn(config), startsWith('il-mio-progetto-'));
    expect(config, isNot(matches(RegExp(r'"\w*port"\s*:\s*5432[0-479]'))));
    expect(runner.started, hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 6)));
}
