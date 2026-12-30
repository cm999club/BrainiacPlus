import 'dart:io';

import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Hermetic (re-review N5): the app's git, and the fakes that stand for it,
  // read a temporary HOME, never the machine's ~/.gitconfig or
  // ~/.brainiac/safe_git.
  late SafeGit savedSafeGit;
  late Directory safeGitHome;
  setUp(() {
    savedSafeGit = appSafeGit;
    safeGitHome = Directory.systemTemp.createTempSync('safe_git_home');
    appSafeGit = SafeGit(
      environment: {'PATH': '/usr/bin:/bin', 'HOME': safeGitHome.path},
    );
  });
  tearDown(() {
    appSafeGit = savedSafeGit;
    safeGitHome.deleteSync(recursive: true);
  });
  group('runHistoryNetworkGit', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('history_net_git'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// A git that answers SafeGit's own `config --list` with nothing, and
    /// runs [body] for the call itself.
    Future<String> fakeGit(String body) async {
      final path = '${dir.path}/fake_git';
      File(path).writeAsStringSync(
        '#!/bin/sh\ncase "\$*" in *"config --list"*) exit 0;; esac\n$body\n',
      );
      await Process.run('chmod', ['+x', path]);
      return path;
    }

    /// A real (empty) repository: SafeGit runs nothing outside one.
    String repo() {
      final r = Directory('${dir.path}/repo')..createSync();
      Process.runSync('git', ['init', '-q', r.path]);
      return r.resolveSymbolicLinksSync();
    }

    test('a fetch has stdin closed and no terminal prompt', () async {
      final git = await fakeGit(
        r'if read x; then echo got; else echo eof; fi; '
        r'echo "$GIT_TERMINAL_PROMPT"; for a in "$@"; do echo "[$a]"; done',
      );
      final root = repo();
      final r = await runHistoryNetworkGit([
        '-C',
        root,
        'fetch',
        '--quiet',
      ], executable: git);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(kGitPushEnvironment['GIT_TERMINAL_PROMPT'], '0');
      expect(
        r.stdout,
        'eof\n0\n[--no-pager]\n[-C]\n[$root]\n[fetch]\n[--quiet]\n',
      );
    });

    test('a fetch that never ends is killed at the timeout and comes back as '
        'exit 124 «timeout», not as an exception', () async {
      // E.g. ssh asking a passphrase on /dev/tty: it waits.
      final git = await fakeGit('exec sleep 30');
      final watch = Stopwatch()..start();
      final r = await runHistoryNetworkGit(
        ['-C', repo(), 'fetch', '--quiet'],
        executable: git,
        timeout: const Duration(milliseconds: 300),
      );
      expect(r.exitCode, 124);
      expect(r.stderr, 'timeout');
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('previewUpdate turns that timeout into a sentence', () async {
      final root = repo();
      final git = await fakeGit('exec sleep 30');
      final sau = SaveAndUpdate(
        (args) async => const ProcessRunResult.ok('origin/main'),
        network: (args) => runHistoryNetworkGit(
          args,
          executable: git,
          timeout: const Duration(milliseconds: 300),
        ),
      );
      final p = await sau.previewUpdate(root);
      expect(p.error, 'Non riesco a leggere il progetto online: timeout');
    });
  });
}
