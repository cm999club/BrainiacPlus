import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_process.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('gh_process'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<String> script(String body) async {
    final path = '${dir.path}/fake_gh';
    File(path).writeAsStringSync('#!/bin/sh\n$body\n');
    await Process.run('chmod', ['+x', path]);
    return path;
  }

  test('stdin is closed and the environment is set', () async {
    final gh = await script(
      r'if read x; then echo got; else echo eof; fi; echo "$GH_PROMPT_DISABLED"',
    );
    final r = await runGhProcess(const [], executable: gh);
    expect(r.exitCode, 0);
    expect(r.stdout, 'eof\n1\n');
  });

  test('stdinText reaches the process, then stdin closes', () async {
    final r = await runGhProcess(
      const [],
      executable: 'cat',
      stdinText: 'v=1\nx',
    );
    expect(r.exitCode, 0);
    expect(r.stdout, 'v=1\nx');
  });

  test('without stdinText stdin closes at once', () async {
    final r = await runGhProcess(const [], executable: 'cat');
    expect(r.exitCode, 0);
    expect(r.stdout, '');
  });

  test('stdinText is UTF-8', () async {
    final r = await runGhProcess(
      const [],
      executable: 'cat',
      stdinText: 'però €',
    );
    expect(r.stdout, 'però €');
  });

  test('the git started by gh repo create --push never prompts', () async {
    final gh = await script(r'echo "$GIT_TERMINAL_PROMPT"');
    final r = await runGhProcess(const [], executable: gh);
    expect(r.stdout, '0\n');
    expect(kGhEnvironment['GIT_TERMINAL_PROMPT'], '0');
  });

  test('output that is not UTF-8 is decoded, not thrown', () async {
    // A branch or path name in Latin-1 reaches stderr as raw bytes.
    final gh = await script(r"printf 'a\377b'; printf '\377' >&2; exit 1");
    final r = await runGhProcess(const [], executable: gh);
    expect(r.exitCode, 1);
    expect(r.stdout, 'a\uFFFDb');
    expect(r.stderr, '\uFFFD');
  });

  test('a hung process is killed at the timeout', () async {
    final gh = await script('exec sleep 30');
    final watch = Stopwatch()..start();
    final r = await runGhProcess(
      const [],
      executable: gh,
      timeout: const Duration(milliseconds: 300),
    );
    expect(r.exitCode, 124);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a missing executable is 127', () async {
    final r = await runGhProcess(const [
      'auth',
      'status',
    ], executable: '${dir.path}/not_there');
    expect(r.exitCode, 127);
  });

  test('arguments are a list, never a line of shell', () async {
    final gh = await script(r'for a in "$@"; do echo "[$a]"; done');
    final r = await runGhProcess(const [r'$(id)', 'a b'], executable: gh);
    expect(r.stdout, '[\$(id)]\n[a b]\n');
  });
}
