// SafeGit's plain mode, the one Windows runs in: no private copy of the
// config, the same pinned repository and overrides. The first group asks a
// SafeGit told it is on Windows what it would do (any machine); the second
// runs the real git of a Windows machine (the windows-build workflow).
import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/trusted_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String root;

  final git = trustedTool('git');

  Future<void> setup(List<String> args) async {
    final r = await Process.run(git!, ['-C', root, ...args]);
    if (r.exitCode != 0) fail('setup git ${args.join(' ')}: ${r.stderr}');
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('plain_git').absolute;
    final repo = Directory('${tmp.path}${Platform.pathSeparator}repo')
      ..createSync();
    root = repo.resolveSymbolicLinksSync();
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file of git's for a moment.
    }
  });

  Map<String, String> env() => {
    ...Platform.environment,
    'HOME': tmp.path,
    'USERPROFILE': tmp.path,
  };

  group('plain mode asked of any machine', () {
    test('no private copy: git reads the real common dir', () async {
      await setup(['init', '-q']);
      final safe = SafeGit(environment: env(), git: git, os: HostOs.windows);
      expect(safe.plainMode, isTrue);
      final call = await safe.plan(['-C', root, 'status', '--porcelain']);
      final layout = discoverGitLayout(root)!;
      expect(call.environment['GIT_COMMON_DIR'], layout.commonDir);
      expect(call.environment['GIT_DIR'], layout.gitDir);
      expect(call.environment['GIT_CONFIG_NOSYSTEM'], '1');
      expect(await call.finish(), isTrue);
      expect(
        Directory('${tmp.path}/.brainiac/safe_git').existsSync(),
        isFalse,
        reason: 'plain mode makes no copy',
      );
    });

    test('the overrides are the same as with the copy', () async {
      await setup(['init', '-q']);
      await setup(['config', 'core.fsmonitor', 'echo planted']);
      final plain = await SafeGit(
        environment: env(),
        git: git,
        os: HostOs.windows,
      ).plan(['-C', root, 'status']);
      final n = int.parse(plain.environment['GIT_CONFIG_COUNT']!);
      final keys = {
        for (var i = 0; i < n; i++)
          plain.environment['GIT_CONFIG_KEY_$i']!:
              plain.environment['GIT_CONFIG_VALUE_$i']!,
      };
      expect(keys['core.fsmonitor'], 'false');
      expect(keys['core.hooksPath'], '/dev/null');
      expect(keys['credential.helper'], '');
      await plain.finish();
    });

    test('a folder outside any repository is not one', () {
      expect(discoverGitLayout(tmp.path), isNull);
    });
  }, skip: git == null ? 'no git of the system here' : false);

  group('the real git of Windows', () {
    test('status, add, commit and log go through SafeGit', () async {
      await setup(['init', '-q']);
      await setup(['config', 'user.name', 't']);
      await setup(['config', 'user.email', 't@t']);
      File('$root${Platform.pathSeparator}a.txt').writeAsStringSync('1\n');
      final safe = SafeGit(environment: env(), git: git);
      expect(safe.plainMode, isTrue);

      var r = await runSafeGit([
        '-C',
        root,
        'status',
        '--porcelain',
      ], safeGit: safe);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('a.txt'));

      r = await runSafeGit(['-C', root, 'add', 'a.txt'], safeGit: safe);
      expect(r.exitCode, 0, reason: r.stderr);
      r = await runSafeGit([
        '-C',
        root,
        'commit',
        '-q',
        '-m',
        'first',
      ], safeGit: safe);
      expect(r.exitCode, 0, reason: r.stderr);
      r = await runSafeGit(['-C', root, 'log', '--format=%s'], safeGit: safe);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout.trim(), 'first');
    });

    test('a planted hook does not run', () async {
      await setup(['init', '-q']);
      await setup(['config', 'user.name', 't']);
      await setup(['config', 'user.email', 't@t']);
      final sep = Platform.pathSeparator;
      File('$root$sep.git${sep}hooks${sep}pre-commit')
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\nexit 1\n');
      File('$root${sep}a.txt').writeAsStringSync('1\n');
      final safe = SafeGit(environment: env(), git: git);
      await runSafeGit(['-C', root, 'add', 'a.txt'], safeGit: safe);
      final r = await runSafeGit([
        '-C',
        root,
        'commit',
        '-q',
        '-m',
        'x',
      ], safeGit: safe);
      expect(r.exitCode, 0, reason: 'the hook would have refused: ${r.stderr}');
    });
  }, skip: !Platform.isWindows || git == null ? 'only on Windows' : false);
}
