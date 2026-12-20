import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

String fixture(String name) =>
    File('test/core/services/github/fixtures/$name').readAsStringSync();

class RecordingGh {
  RecordingGh(this.answer);

  final ProcessRunResult Function(List<String> args) answer;
  final calls = <List<String>>[];

  Future<ProcessRunResult> call(List<String> args) async {
    calls.add(args);
    return answer(args);
  }
}

void main() {
  group('auth', () {
    test('three accounts: the active one, and the count', () async {
      final gh = RecordingGh(
        (_) => ProcessRunResult.ok(fixture('auth_status_three.txt')),
      );
      final auth = await GhClient(gh.call).auth();
      expect(gh.calls.single, ['auth', 'status']);
      expect(auth.installed, isTrue);
      expect(auth.loggedIn, isTrue);
      expect(auth.activeLogin, 'cm999club');
      expect(auth.accounts, 3);
    });

    test('a stale account (exit 1) still gives the active one', () async {
      final gh = RecordingGh(
        (_) => ProcessRunResult(
          exitCode: 1,
          stdout: fixture('auth_status_one_stale.txt'),
          stderr: '',
        ),
      );
      final auth = await GhClient(gh.call).auth();
      expect(auth.activeLogin, 'cm999club');
      expect(auth.accounts, 2);
    });

    test('logged out, on stderr: installed but not logged in', () async {
      final gh = RecordingGh(
        (_) => ProcessRunResult.failed(fixture('auth_status_logged_out.txt')),
      );
      final auth = await GhClient(gh.call).auth();
      expect(auth.installed, isTrue);
      expect(auth.loggedIn, isFalse);
      expect(auth.accounts, 0);
    });

    test('exit 127: not installed', () async {
      final gh = RecordingGh(
        (_) => const ProcessRunResult.failed('no gh', exitCode: 127),
      );
      final auth = await GhClient(gh.call).auth();
      expect(auth.installed, isFalse);
      expect(auth.loggedIn, isFalse);
    });

    test('exit 124 (timeout): unread, never «not logged in»', () async {
      final gh = RecordingGh(
        (_) => const ProcessRunResult.failed('timeout', exitCode: 124),
      );
      await expectLater(GhClient(gh.call).auth(), throwsA(isA<GhCallFailed>()));
    });

    test('no output at all: unread', () async {
      for (final r in const [
        ProcessRunResult.failed(''),
        ProcessRunResult.ok(''),
      ]) {
        await expectLater(
          GhClient(RecordingGh((_) => r).call).auth(),
          throwsA(isA<GhCallFailed>()),
        );
      }
    });

    test('no network, noise only: unread', () async {
      final gh = RecordingGh(
        (_) => const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr:
              'error connecting to api.github.com\n'
              'check your internet connection or https://githubstatus.com\n',
        ),
      );
      await expectLater(GhClient(gh.call).auth(), throwsA(isA<GhCallFailed>()));
    });

    test('a true logout (exit 1) stays «not logged in»', () async {
      final gh = RecordingGh(
        (_) => const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr:
              'You are not logged into any GitHub hosts. To log in, run: '
              'gh auth login\n',
        ),
      );
      final auth = await GhClient(gh.call).auth();
      expect(auth.installed, isTrue);
      expect(auth.loggedIn, isFalse);
    });

    test('only a stale account (exit 1): not logged in, not unread', () async {
      final gh = RecordingGh(
        (_) => const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr:
              'github.com\n'
              '  X Failed to log in to github.com account old (keyring)\n'
              '  - Active account: true\n',
        ),
      );
      final auth = await GhClient(gh.call).auth();
      expect(auth.installed, isTrue);
      expect(auth.loggedIn, isFalse);
    });

    test('a timed-out account is never the active one', () async {
      final parsed = parseGhAuthStatus(
        fixture('auth_status_timeout_then_active.txt'),
      );
      expect(parsed.activeLogin, isNull);
      expect(parsed.accounts, 1);
      // The account gh acts as timed out: who it is, nobody knows.
      final gh = RecordingGh(
        (_) => ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr: fixture('auth_status_timeout_then_active.txt'),
        ),
      );
      await expectLater(GhClient(gh.call).auth(), throwsA(isA<GhCallFailed>()));
    });

    test('every account timed out: unread', () async {
      final gh = RecordingGh(
        (_) => ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr: fixture('auth_status_all_timeout.txt'),
        ),
      );
      await expectLater(
        GhClient(gh.call).auth(),
        throwsA(
          isA<GhCallFailed>().having((e) => e.line, 'line', 'gh: timeout'),
        ),
      );
    });

    test('older gh: «authentication failed» is not logged in', () async {
      final gh = RecordingGh(
        (_) => const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr:
              'github.com\n'
              '  X github.com: authentication failed\n'
              '  - The github.com token in ~/.config/gh/hosts.yml is no '
              'longer valid.\n',
        ),
      );
      final auth = await GhClient(gh.call).auth();
      expect(auth.installed, isTrue);
      expect(auth.loggedIn, isFalse);
    });

    test('failure markers ignore case, as the check before them', () {
      final auth = parseGhAuthStatus(
        'github.com\n'
        '  ✓ Logged in to github.com account old (keyring)\n'
        '  X github.com: Authentication Failed\n'
        '  - Active account: true\n',
      );
      expect(auth.activeLogin, isNull);
    });

    test('the older «as» form', () {
      final auth = parseGhAuthStatus(
        'github.com\n  ✓ Logged in to github.com as octo (oauth_token)\n',
      );
      expect(auth.activeLogin, 'octo');
      expect(auth.accounts, 1);
    });
  });

  group('reads', () {
    late RecordingGh gh;
    late GhClient client;

    setUp(() {
      gh = RecordingGh((args) {
        if (args.first == 'auth') {
          return ProcessRunResult.failed(fixture('auth_status_logged_out.txt'));
        }
        if (args.first == 'search' && args[1] == 'prs') {
          return ProcessRunResult.ok(fixture('search_prs.json'));
        }
        if (args.first == 'search') {
          return ProcessRunResult.ok(fixture('search_issues.json'));
        }
        if (args.first == 'run') {
          return ProcessRunResult.ok(fixture('run_list.json'));
        }
        return ProcessRunResult.ok(fixture('pr_view_checks_checkrun.json'));
      });
      client = GhClient(gh.call);
    });

    test('every method sends its exact argument list', () async {
      await client.reviewRequested();
      await client.myOpenPrs();
      await client.prChecks('cm999club/brainiac_plus', 6);
      await client.runs('cm999club/brainiac_plus');
      await client.assignedIssues();
      expect(gh.calls, [
        [
          'search',
          'prs',
          '--review-requested=@me',
          '--state=open',
          '--limit',
          '20',
          '--json',
          'number,title,url,repository,isDraft,updatedAt',
        ],
        [
          'search',
          'prs',
          '--author=@me',
          '--state=open',
          '--limit',
          '20',
          '--json',
          'number,title,url,repository,isDraft,updatedAt',
        ],
        [
          'pr',
          'view',
          '6',
          '-R',
          'cm999club/brainiac_plus',
          '--json',
          'statusCheckRollup',
        ],
        [
          'run',
          'list',
          '-R',
          'cm999club/brainiac_plus',
          '--limit',
          '5',
          '--json',
          'status,conclusion,workflowName,displayTitle,url,createdAt',
        ],
        [
          'search',
          'issues',
          '--assignee=@me',
          '--state=open',
          '--limit',
          '20',
          '--json',
          'number,title,url,repository,updatedAt',
        ],
      ]);
    });

    test('no call ever carries a token flag', () async {
      await client.auth();
      await client.reviewRequested();
      await client.prChecks('o/r', 1);
      await client.runs('o/r');
      await client.assignedIssues();
      for (final args in gh.calls) {
        expect(args, isNot(contains('-t')));
        expect(args, isNot(contains('--show-token')));
        expect(args, isNot(contains('token')));
      }
    });

    test(
      'the fixtures parse, an entry without nameWithOwner is skipped',
      () async {
        final prs = await client.myOpenPrs();
        expect(prs, hasLength(1));
        expect(prs.single.repo, 'cm999club/brainiac_plus');
        expect(prs.single.number, 6);
        final issues = await client.assignedIssues();
        expect(issues.single.repo, 'cm999club/brainiac_plus');
        final runs = await client.runs('cm999club/brainiac_plus');
        expect(runs.map((r) => r.ci), [GhCi.passed, GhCi.running]);
        expect(await client.prChecks('o/r', 1), GhCi.failed);
      },
    );

    test('a pull request survives its own JSON', () async {
      final pr = (await client.myOpenPrs()).single.copyWith(ci: GhCi.passed);
      final back = GhPr.tryFromJson(pr.toJson())!;
      expect(back.repo, pr.repo);
      expect(back.ci, GhCi.passed);
      expect(back.updatedAt, pr.updatedAt);
    });

    test('a bad repo name never reaches gh', () async {
      expect(() => client.runs('o/r; rm -rf ~'), throwsArgumentError);
      expect(() => client.prChecks('--repo=x', 1), throwsArgumentError);
      expect(gh.calls, isEmpty);
    });

    test("a failing call says stderr's first line, never stdout", () async {
      final failing = GhClient(
        (_) async => const ProcessRunResult(
          exitCode: 1,
          stdout: 'secret stuff',
          stderr: '\nHTTP 404: Not Found\nmore',
        ),
      );
      await expectLater(
        failing.myOpenPrs(),
        throwsA(
          isA<GhCallFailed>().having(
            (e) => e.line,
            'line',
            'HTTP 404: Not Found',
          ),
        ),
      );
    });
  });

  test('summarizeChecks', () {
    expect(summarizeChecks(const []), GhCi.none);
    expect(summarizeChecks(null), GhCi.none);
    expect(
      summarizeChecks(const [
        {'status': 'COMPLETED', 'conclusion': 'SUCCESS'},
      ]),
      GhCi.passed,
    );
    expect(
      summarizeChecks(const [
        {'status': 'COMPLETED', 'conclusion': 'SUCCESS'},
        {'status': 'COMPLETED', 'conclusion': 'FAILURE'},
      ]),
      GhCi.failed,
    );
    expect(
      summarizeChecks(const [
        {'status': 'IN_PROGRESS', 'conclusion': ''},
      ]),
      GhCi.running,
    );
    expect(
      summarizeChecks(const [
        {'state': 'SUCCESS'},
      ]),
      GhCi.passed,
    );
    expect(
      summarizeChecks(const [
        {'state': 'PENDING'},
      ]),
      GhCi.running,
    );
    expect(
      summarizeChecks(const [
        {'state': 'ERROR'},
      ]),
      GhCi.failed,
    );
  });

  test('isGithubWebUrl', () {
    expect(isGithubWebUrl('https://github.com/o/r/pull/6'), isTrue);
    expect(isGithubWebUrl('http://github.com/x'), isFalse);
    expect(isGithubWebUrl('https://github.com.evil.io/x'), isFalse);
    expect(isGithubWebUrl('https://u:p@github.com/x'), isFalse);
    expect(isGithubWebUrl('https://gist.github.com/x'), isFalse);
    expect(isGithubWebUrl('https://github.com:8443/x'), isFalse);
  });

  test('isGithubRepoName', () {
    expect(isGithubRepoName('cm999club/ferrostudio-roma'), isTrue);
    expect(isGithubRepoName('o/r.js'), isTrue);
    expect(isGithubRepoName('ferrostudio-roma'), isFalse);
    expect(isGithubRepoName('o/r/x'), isFalse);
    expect(isGithubRepoName('o/..'), isFalse);
    expect(isGithubRepoName('-o/r x'), isFalse);
  });
}
