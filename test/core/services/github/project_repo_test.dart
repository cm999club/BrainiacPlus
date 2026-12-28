import 'dart:io';

import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseGithubRepo', () {
    test('the five forms', () {
      expect(parseGithubRepo('https://github.com/o/r'), 'o/r');
      expect(parseGithubRepo('https://github.com/o/r.git\n'), 'o/r');
      expect(parseGithubRepo('git@github.com:o/r.git'), 'o/r');
      expect(parseGithubRepo('ssh://git@github.com/o/r.git'), 'o/r');
      expect(
        parseGithubRepo('https://x-access-token:abc@github.com/o/r.git'),
        'o/r',
      );
    });

    test('other hosts give nothing', () {
      expect(parseGithubRepo('https://gitlab.com/o/r'), isNull);
      expect(parseGithubRepo('https://github.com.evil.io/o/r'), isNull);
      expect(parseGithubRepo('/srv/git/r.git'), isNull);
      expect(parseGithubRepo(''), isNull);
    });
  });

  test('git and Windows write the same folder two ways', () {
    bool same(String a, String b, {bool windows = true}) =>
        sameFolderPath(a, b, windows: windows);
    expect(same('C:/Users/me/shop', r'C:\Users\me\shop'), isTrue);
    expect(same('c:/Users/Me/shop/', r'C:\Users\me\shop'), isTrue);
    expect(same('C:/Users/me', r'C:\Users\me\shop'), isFalse);
    expect(same('/a/Shop', '/a/shop', windows: false), isFalse);
    expect(same('/a/shop/', '/a/shop', windows: false), isTrue);
  });

  group('readProjectRepo', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('project_repo'));
    tearDown(() => dir.deleteSync(recursive: true));

    GitRunner fake(
      Map<String, ProcessRunResult> byVerb,
      List<List<String>> log,
    ) => (args) async {
      log.add(args);
      return byVerb[args[2]] ?? const ProcessRunResult.failed('x');
    };

    test('its own root with a GitHub origin', () async {
      final log = <List<String>>[];
      final root = dir.resolveSymbolicLinksSync();
      final repo = await readProjectRepo(
        dir.path,
        fake({
          'rev-parse': ProcessRunResult.ok('$root\n'),
          'remote': const ProcessRunResult.ok(
            'https://u:tok@github.com/cm999club/ferrostudio-roma.git\n',
          ),
        }, log),
      );
      expect(repo.isGitRoot, isTrue);
      expect(repo.hasOrigin, isTrue);
      expect(repo.repo, 'cm999club/ferrostudio-roma');
      expect(log, [
        ['-C', dir.path, 'rev-parse', '--show-toplevel'],
        ['-C', dir.path, 'remote', 'get-url', 'origin'],
      ]);
    });

    test('a project inside another repo has no repo', () async {
      final repo = await readProjectRepo(
        dir.path,
        fake({
          'rev-parse': const ProcessRunResult.ok('/home/u/BrainiacPlus\n'),
          'remote': const ProcessRunResult.ok('https://github.com/o/r\n'),
        }, []),
      );
      expect(repo.isGitRoot, isFalse);
      expect(repo.repo, isNull);
    });

    test('no origin, no repo', () async {
      final repo = await readProjectRepo(
        dir.path,
        fake({
          'rev-parse': ProcessRunResult.ok(dir.resolveSymbolicLinksSync()),
          'remote': const ProcessRunResult.failed(
            "error: No such remote 'origin'",
            exitCode: 2,
          ),
        }, []),
      );
      expect(repo.isGitRoot, isTrue);
      expect(repo.hasOrigin, isFalse);
      expect(repo.repo, isNull);
    });

    test('an origin elsewhere is an origin, not a GitHub repo', () async {
      final repo = await readProjectRepo(
        dir.path,
        fake({
          'rev-parse': ProcessRunResult.ok(dir.resolveSymbolicLinksSync()),
          'remote': const ProcessRunResult.ok('https://gitlab.com/o/r\n'),
        }, []),
      );
      expect(repo.hasOrigin, isTrue);
      expect(repo.repo, isNull);
    });

    test('a folder that does not exist reads as none, without git', () async {
      final log = <List<String>>[];
      final repo = await readProjectRepo('${dir.path}/nope', fake({}, log));
      expect(repo.isGitRoot, isFalse);
      expect(log, isEmpty);
    });

    test('a real git repo, no remote', () async {
      await Process.run('git', ['init', '-q', dir.path]);
      final repo = await readProjectRepo(dir.path, runGit);
      expect(repo.isGitRoot, isTrue);
      expect(repo.hasOrigin, isFalse);
    });
  });

  test('the provider caches per path until invalidated', () async {
    var calls = 0;
    final dir = Directory.systemTemp.createTempSync('project_repo_p');
    addTearDown(() => dir.deleteSync(recursive: true));
    final container = ProviderContainer(
      overrides: [
        projectRepoGitProvider.overrideWithValue((args) async {
          calls++;
          return const ProcessRunResult.failed('not a repo', exitCode: 128);
        }),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(projectRepoProvider(dir.path), (_, _) {});
    addTearDown(sub.close);
    await container.read(projectRepoProvider(dir.path).future);
    await container.read(projectRepoProvider(dir.path).future);
    expect(calls, 1);
    container.invalidate(projectRepoProvider(dir.path));
    await container.read(projectRepoProvider(dir.path).future);
    expect(calls, 2);
  });
}
