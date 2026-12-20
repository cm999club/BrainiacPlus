import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/services/project_git_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A git that answers by the arguments it receives: the first key found in
/// them, joined by spaces, gives the output; none, a failure.
Future<ProcessRunResult> Function(List<String>) answers(
  Map<String, String> responses, {
  List<String>? calls,
}) => (args) async {
  final cmd = args.join(' ');
  calls?.add(cmd);
  for (final entry in responses.entries) {
    if (cmd.contains(entry.key)) return ProcessRunResult.ok(entry.value);
  }
  return const ProcessRunResult.failed('fatal: not a git repository');
};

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
  ProjectGitService service(Map<String, String> responses) =>
      ProjectGitService('/proj', git: answers(responses));

  group('isGitRepo', () {
    test('true when the folder is the top of its repo', () async {
      final s = service({'show-toplevel': '/proj\n'});
      expect(await s.isGitRepo(), isTrue);
    });

    test('false when the top of the repo is a folder above', () async {
      final s = service({'show-toplevel': '/\n'});
      expect(await s.isGitRepo(), isFalse);
    });

    test('false when rev-parse is empty', () async {
      expect(await service({}).isGitRepo(), isFalse);
    });
  });

  group('headSha', () {
    const sha = '0592335049bea86079e711e10ed6d0ebb12b8b52';

    test('reads the full sha of HEAD, newline trimmed', () async {
      final cmds = <String>[];
      final s = ProjectGitService(
        '/proj',
        git: answers({'rev-parse': '$sha\n'}, calls: cmds),
      );
      expect(await s.headSha(), sha);
      expect(cmds.single, '-C /proj rev-parse HEAD');
    });

    test(
      'null outside a repo, on an error message, or when git fails',
      () async {
        expect(await service({}).headSha(), isNull);
        expect(
          await service({
            'rev-parse HEAD': "fatal: ambiguous argument 'HEAD'",
          }).headSha(),
          isNull,
        );
        final failing = ProjectGitService(
          '/proj',
          git: (_) async => throw const ProcessException('git', []),
        );
        expect(await failing.headSha(), isNull);
      },
    );
  });

  group('commitsSince', () {
    const sha = '3eb04a2c99d01300e0da4c2e4e5f881715812b92';

    test('counts the commits from sha to HEAD', () async {
      final cmds = <String>[];
      final s = ProjectGitService(
        '/proj',
        git: answers({'rev-list': '4\n'}, calls: cmds),
      );
      expect(await s.commitsSince(sha), 4);
      expect(cmds.single, '-C /proj rev-list --count $sha..HEAD');
    });

    test('null when git cannot answer (unknown sha, not a repo)', () async {
      expect(await service({}).commitsSince(sha), isNull);
      final failing = ProjectGitService(
        '/proj',
        git: (_) async => throw const ProcessException('git', []),
      );
      expect(await failing.commitsSince(sha), isNull);
    });

    // Lo sha viene da graphify-out/graph.json, un file del progetto: se non
    // è uno sha git non parte nemmeno.
    test('anything but a hex sha never reaches git', () async {
      var calls = 0;
      final s = ProjectGitService(
        '/proj',
        git: (_) async {
          calls++;
          return const ProcessRunResult.ok('1');
        },
      );
      for (final bad in [
        '',
        'HEAD',
        r'abc$(touch PWNED)',
        'abc123; rm -rf ~',
        'abc..HEAD',
      ]) {
        expect(await s.commitsSince(bad), isNull, reason: bad);
      }
      expect(calls, 0);
    });
  });

  group('init', () {
    test('runs git init and returns its output', () async {
      final cmds = <String>[];
      final s = ProjectGitService(
        '/proj',
        git: answers({'init': 'Initialized empty Git repository'}, calls: cmds),
      );
      final out = await s.init();
      expect(cmds.single, '-C /proj init');
      expect(out, contains('Initialized'));
    });
  });

  test(r'a project folder named with $(…) never runs it — the real git of '
      'the app, on every git call the detail screen makes', () async {
    final root = Directory.systemTemp.createTempSync('git_inject');
    addTearDown(() => root.deleteSync(recursive: true));
    final marker = File('${root.path}/PWNED');
    // A name an agent-created project could carry.
    // No slash allowed in a folder name: the payload writes next to the
    // shell's working directory, which is [root].
    final project = Directory('${root.path}/app\$(touch PWNED)')..createSync();

    final svc = ProjectGitService(project.path, git: runSafeGit);
    await svc.isGitRepo();
    await svc.init();
    expect(await svc.isGitRepo(), isTrue, reason: 'git really ran there');

    expect(marker.existsSync(), isFalse);
  });

  test(
    'a folder inside another repo is not a repo of its own (real git)',
    () async {
      final root = Directory.systemTemp.createTempSync('git_nested');
      addTearDown(() => root.deleteSync(recursive: true));
      await Process.run('git', ['init', '-q', root.path]);
      File('${root.path}/.gitignore').writeAsStringSync('agent_workspace/\n');
      final sub = Directory('${root.path}/agent_workspace/app')
        ..createSync(recursive: true);
      expect(
        await ProjectGitService(sub.path, git: runSafeGit).isGitRepo(),
        isFalse,
      );
      expect(
        await ProjectGitService(root.path, git: runSafeGit).isGitRepo(),
        isTrue,
      );
    },
  );
}
