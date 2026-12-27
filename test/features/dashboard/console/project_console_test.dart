@TestOn('linux || mac-os')
library;

import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/platform/process_tree.dart';
import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/agent_command_feed.dart';
import 'package:brainiac_plus/features/dashboard/console/project_console.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real commands, real processes, all harmless ones.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('console_run'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> until(bool Function() ok) async {
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('never came');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// `ps` lists it, and not as a zombie nobody has collected yet.
  bool alive(int pid) {
    final r = Process.runSync('ps', ['-o', 'stat=', '-p', '$pid']);
    final stat = '${r.stdout}'.trim();
    return stat.isNotEmpty && !stat.startsWith('Z');
  }

  test('ps rows and descendants', () {
    final rows = parseProcessRows(
      '  10     1 Sun Dec 27 10:00:00 2026\n'
      '  11    10 Sun Dec 27 10:00:01 2026\n'
      '  12    11 Sun Dec 27 10:00:02 2026\n'
      '  13     1 Sun Dec 27 10:00:02 2026\nnoise\n',
    );
    expect([for (final r in descendantsOf(10, rows)) r.pid], [11, 12]);
  });

  test('stop ends the children too, and is not a failure', () async {
    final run = ProjectRunController();
    addTearDown(run.dispose);
    // Not exec'd: the shell is ours, the sleep is its child.
    final done = run.start('sleep 60 & echo "child \$!"; wait');
    await until(() => run.state.output.contains('child '));
    final child = int.parse(
      RegExp(r'child (\d+)').firstMatch(run.state.output)!.group(1)!,
    );
    expect(alive(child), isTrue);
    run.stop();
    await done;
    await until(() => !alive(child));
    expect(run.state.outcome, RunOutcome.stopped);
    expect(run.state.output, isNot(contains('exited with code')));
  });

  test('restart waits for the old one, then runs the same again', () async {
    final run = ProjectRunController();
    addTearDown(run.dispose);
    final log = File('${dir.path}/log');
    unawaited(
      run.start(
        'trap "echo end >> ${log.path}; exit" TERM; '
        'echo start >> ${log.path}; echo up; '
        'while true; do sleep 0.05; done',
      ),
    );
    await until(() => run.state.output.contains('up'));
    unawaited(run.restart());
    await until(() => log.readAsLinesSync().length == 3);
    expect(log.readAsLinesSync(), ['start', 'end', 'start']);
    expect(run.state.running, isTrue);
    run.stop();
  });

  test('a chatty command keeps the end, and few publications', () async {
    final run = ProjectRunController();
    addTearDown(run.dispose);
    var seen = 0;
    run.addListener((_) => seen++, fireImmediately: false);
    await run.start('seq 1 60000');
    expect(
      run.state.output.length,
      lessThanOrEqualTo(ProjectRunController.maxOutput),
    );
    expect(run.state.lines.last.text, '60000');
    expect(run.state.outcome, RunOutcome.succeeded);
    expect(seen, lessThan(200));
  });

  test('each command has its place, in the project\'s folder', () async {
    final console = ProjectConsoleController(dir.path);
    addTearDown(console.dispose);
    final results = await Future.wait([
      console.run('where', 'pwd -P # here'),
      console.run('bad', 'echo no; exit 3'),
    ]);
    expect(results, [RunOutcome.succeeded, RunOutcome.failed]);
    final [where, bad] = console.state.tasks;
    expect(where.run.lines.first.text, r'$ pwd -P # here');
    expect(where.run.lines[1].text, dir.resolveSymbolicLinksSync());
    expect(bad.run.exitCode, 3);
    console.clearFinished();
    expect(console.state.tasks, isEmpty);
  });

  test(
    'a refused command is never started, and the console says why',
    () async {
      final shell = _NoShell();
      final console = ProjectConsoleController(
        dir.path,
        shell: () => shell,
        refusal: (_) => 'not this one',
      );
      addTearDown(console.dispose);
      expect(await console.run('x', 'echo hello'), RunOutcome.unstartable);
      expect(shell.asked, isEmpty);
      expect(console.state.tasks.single.run.output, contains('not this one'));
    },
  );

  test('the agent\'s commands of this project only', () async {
    final feed = AgentCommandFeed();
    final console = ProjectConsoleController(dir.path, feed: feed);
    addTearDown(console.dispose);
    for (final root in [dir.path, '/elsewhere']) {
      feed.tell(
        AgentCommand(root: root, command: 'ls', output: 'a.txt', ok: true),
      );
    }
    await pumpEventQueue();
    final task = console.state.tasks.single;
    expect(task.source, ConsoleSource.agent);
    expect(task.run.output, contains('a.txt'));
  });
}

/// Starts nothing.
class _NoShell extends ShellService {
  final asked = <String>[];

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) async {
    asked.add(command);
    return 0;
  }
}
