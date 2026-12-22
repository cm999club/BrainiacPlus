// Review of fix/app-git-hardening (CRITICAL 1): a run of project A can
// rewrite project B's .git/config at any time, swapping a clean config and
// one whose clean filter writes a marker. SafeGit listed one and git read
// the other. Now git reads a private snapshot of the config, taken once:
// the marker never fires. Temporary repositories, homes and scripts only.
import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String repo;
  late String marker;
  late SafeGit safe;

  ProcessResult git(List<String> args, {String? at}) => Process.runSync(
    'git',
    ['-C', at ?? repo, ...args],
    environment: {
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_AUTHOR_NAME': 't',
      'GIT_AUTHOR_EMAIL': 't@t',
      'GIT_COMMITTER_NAME': 't',
      'GIT_COMMITTER_EMAIL': 't@t',
    },
  );

  setUp(() {
    tmp = Directory(
      Directory.systemTemp
          .createTempSync('safe_git_race')
          .resolveSymbolicLinksSync(),
    );
    repo = (Directory('${tmp.path}/repo')..createSync()).path;
    marker = '${tmp.path}/marker';
    Directory('${tmp.path}/home').createSync();
    safe = SafeGit(
      environment: {'PATH': '/usr/bin:/bin', 'HOME': '${tmp.path}/home'},
    );
    expect(git(['init', '-q']).exitCode, 0);
    File('$repo/.gitattributes').writeAsStringSync('*.txt filter=x\n');
    File('$repo/a.txt').writeAsStringSync('hi\n');
    expect(git(['add', '-A']).exitCode, 0);
    expect(git(['commit', '-q', '-m', 'one']).exitCode, 0);
    final ok = File('$repo/.git/config').readAsStringSync();
    File('${tmp.path}/cfg.ok').writeAsStringSync(ok);
    File(
      '${tmp.path}/cfg.evil',
    ).writeAsStringSync('$ok[filter "x"]\n\tclean = "touch $marker; cat"\n');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  /// Ends the loop between two swaps: killed, its `cp` would live on for a
  /// moment and write in the folder while it is deleted.
  Future<void> stop(Process p) async {
    File('${tmp.path}/stop').writeAsStringSync('');
    await p.exitCode;
  }

  /// The reviewer's loop: the config swapped by rename, as fast as it goes.
  Future<Process> toggle() async {
    final script = File('${tmp.path}/toggle.sh')
      ..writeAsStringSync(
        '#!/bin/bash\nR=\$1; D=\$2\nwhile [ ! -e \$D/stop ]; do\n'
        '  cp \$D/cfg.ok \$R/.git/config.t1 && '
        'mv \$R/.git/config.t1 \$R/.git/config\n'
        '  cp \$D/cfg.evil \$R/.git/config.t2 && '
        'mv \$R/.git/config.t2 \$R/.git/config\n'
        'done\n',
      );
    Process.runSync('chmod', ['+x', script.path]);
    final p = await Process.start(script.path, [repo, tmp.path]);
    addTearDown(() => stop(p));
    return p;
  }

  test(
    '200 status calls while the config is swapped never run the filter',
    () async {
      final t = await toggle();
      var ok = 0;
      for (var i = 0; i < 200; i++) {
        // Same content, new mtime: git hashes it again (the clean filter).
        File('$repo/a.txt').writeAsStringSync('hi\n');
        final r = await runSafeGit([
          '-C',
          repo,
          '--no-optional-locks',
          'status',
          '--porcelain',
        ], safeGit: safe);
        if (r.exitCode == 0) ok++;
        expect(File(marker).existsSync(), isFalse, reason: 'iteration $i');
      }
      await stop(t);
      // Plenty of calls ran (an evil snapshot is answered by the overrides,
      // not refused).
      expect(ok, greaterThan(100));
    },
  );

  test('a commit while the config is swapped keeps the real repository '
      'and runs nothing', () async {
    final t = await toggle();
    for (var i = 0; i < 20; i++) {
      File('$repo/b$i.txt').writeAsStringSync('$i\n');
      final add = await runSafeGit(['-C', repo, 'add', '-A'], safeGit: safe);
      expect(add.exitCode, 0, reason: add.stderr);
      final c = await runSafeGit([
        '-C',
        repo,
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        'commit',
        '-q',
        '-m',
        'c$i',
      ], safeGit: safe);
      expect(c.exitCode, 0, reason: c.stderr);
    }
    await stop(t);
    expect(File(marker).existsSync(), isFalse);
    expect(git(['log', '--format=%s', '-1']).stdout.toString().trim(), 'c19');
  });
}
