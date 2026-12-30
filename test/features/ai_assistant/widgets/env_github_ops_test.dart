import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_github_ops.dart';
import 'package:flutter_test/flutter_test.dart';

const _loggedIn =
    'github.com\n'
    '  ✓ Logged in to github.com account cm999club (keyring)\n'
    '  - Active account: true\n';

/// A `gh` answering by its first two words.
class _Gh {
  _Gh(this.replies, {this.custom});

  final Map<String, ProcessRunResult> replies;

  /// Asked first: an answer that depends on the whole argument list.
  final ProcessRunResult? Function(List<String> args)? custom;
  final calls = <(List<String>, String?)>[];

  Future<ProcessRunResult> call(List<String> args, {String? input}) async {
    calls.add((args, input));
    final special = custom?.call(args);
    if (special != null) return special;
    final key = args.take(2).join(' ');
    return replies[key] ?? const ProcessRunResult.failed('unexpected');
  }
}

void main() {
  late Directory project;
  late Directory home;
  late GithubEnvSyncStore store;

  setUp(() {
    project = Directory.systemTemp.createTempSync('env_gh_ops');
    home = Directory.systemTemp.createTempSync('env_gh_home');
    store = GithubEnvSyncStore(home: home.path);
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    home.deleteSync(recursive: true);
  });

  /// A git where the project is its own root with [origin] (or none).
  Future<ProcessRunResult> Function(List<String>) git({String? origin}) =>
      (args) async {
        if (args.contains('rev-parse')) {
          return ProcessRunResult.ok('${project.resolveSymbolicLinksSync()}\n');
        }
        if (args.contains('remote')) {
          return origin == null
              ? const ProcessRunResult.failed('no origin', exitCode: 2)
              : ProcessRunResult.ok('$origin\n');
        }
        return const ProcessRunResult.failed('?');
      };

  ProcessEnvGithubOps ops(_Gh gh, {String? origin, DateTime? now}) =>
      ProcessEnvGithubOps(
        gh: gh.call,
        git: git(origin: origin),
        store: store,
        now: now == null ? null : () => now,
      );

  final ready = {
    'auth status': const ProcessRunResult.ok(_loggedIn),
    'secret list': const ProcessRunResult.ok(
      '[{"name":"API_KEY","updatedAt":"2026-11-20T10:00:00Z"}]',
    ),
    'variable list': const ProcessRunResult.ok(
      '[{"name":"URL","value":"https://x","updatedAt":"2026-11-20T10:00:00Z"}]',
    ),
    'repo view': const ProcessRunResult.ok('{"visibility":"PRIVATE"}'),
    'secret set': const ProcessRunResult.ok(''),
    'variable set': const ProcessRunResult.ok(''),
  };

  // Review of 90b28ea0, publish-8854: a gh outside the system folders reads
  // as missing on purpose, and the section says where it is and why.
  test('gh missing says where the gh it does not use is', () async {
    final o = ProcessEnvGithubOps(
      gh: _Gh({
        'auth status': const ProcessRunResult.failed('nope', exitCode: 127),
      }).call,
      store: store,
      ghElsewhere: () => "C'è /home/x/.local/bin/gh",
    );
    final snap = await o.read(project.path);
    expect(snap.reach, GithubReach.ghMissing);
    expect(snap.error, "C'è /home/x/.local/bin/gh");
  });

  test('gh missing, not logged in, no repo, failed', () async {
    final missing = _Gh({
      'auth status': const ProcessRunResult.failed('nope', exitCode: 127),
    });
    expect(
      (await ops(missing).read(project.path)).reach,
      GithubReach.ghMissing,
    );

    final out = _Gh({
      'auth status': const ProcessRunResult.failed(
        'You are not logged into any GitHub hosts. To log in, run: gh auth login',
      ),
    });
    expect((await ops(out).read(project.path)).reach, GithubReach.notLoggedIn);

    final noRepo = await ops(_Gh(ready)).read(project.path);
    expect(noRepo.reach, GithubReach.noRepo);
    expect(noRepo.login, 'cm999club');

    final gitlab = await ops(
      _Gh(ready),
      origin: 'https://gitlab.com/o/r.git',
    ).read(project.path);
    // On another service gh is not even asked: its page is offered instead.
    expect(gitlab.reach, GithubReach.elsewhere);
    expect(gitlab.place.name, 'GitLab');

    final failing = _Gh({
      ...ready,
      'secret list': const ProcessRunResult.failed('HTTP 403: Forbidden'),
    });
    final failed = await ops(
      failing,
      origin: 'https://github.com/o/r.git',
    ).read(project.path);
    expect(failed.reach, GithubReach.failed);
    expect(failed.error, 'HTTP 403: Forbidden');
    expect(failed.repo, 'o/r');
  });

  test('ready snapshot, level from the store', () async {
    store.rememberChoice(
      'o/r',
      level: const GhEnvLevel.environment('production'),
    );
    final gh = _Gh(ready);
    final snap = await ops(
      gh,
      origin: 'git@github.com:o/r.git',
    ).read(project.path);
    expect(snap.reach, GithubReach.ready);
    expect(snap.repo, 'o/r');
    expect(snap.login, 'cm999club');
    expect(snap.isPublic, isFalse);
    expect(snap.level, const GhEnvLevel.environment('production'));
    expect(snap.secrets.single.name, 'API_KEY');
    expect(snap.variables.single.value, 'https://x');
    final list = gh.calls.firstWhere(
      (c) => c.$1.take(2).join(' ') == 'secret list',
    );
    expect(list.$1, containsAllInOrder(['--env', 'production']));

    final repoLevel = await ops(
      gh,
      origin: 'git@github.com:o/r.git',
    ).read(project.path, level: const GhEnvLevel.repository());
    expect(repoLevel.level, const GhEnvLevel.repository());
  });

  test('visibility unknown does not fail the snapshot', () async {
    final gh = _Gh({
      ...ready,
      'repo view': const ProcessRunResult.failed('HTTP 500'),
    });
    final snap = await ops(
      gh,
      origin: 'https://github.com/o/r',
    ).read(project.path);
    expect(snap.reach, GithubReach.ready);
    expect(snap.isPublic, isNull);
  });

  test('send records only on success', () async {
    final at = DateTime.utc(2026, 11, 23, 22);
    final gh = _Gh(ready);
    final ok = await ops(gh, now: at).send(
      'o/r',
      const GhEnvLevel.repository(),
      'API_KEY',
      SentKind.secret,
      'sk-test-0001',
    );
    expect(ok.ok, isTrue);
    final record = store.load()['o/r']!.sent['repo|API_KEY']!;
    expect(record.matches('sk-test-0001'), isTrue);
    expect(record.sentAt, at);
    expect(gh.calls.last.$2, 'sk-test-0001');
    expect(gh.calls.last.$1.join(' '), isNot(contains('sk-test-0001')));

    final fileOk = await ops(gh).send(
      'o/r',
      const GhEnvLevel.repository(),
      'ENV_FILE_B64',
      SentKind.file,
      'A=1\n',
      names: const ['A'],
    );
    expect(fileOk.ok, isTrue);
    expect(gh.calls.last.$1.take(2), ['secret', 'set']);
    // The text goes base64; the fingerprint is of the text.
    expect(gh.calls.last.$2, 'QT0xCg==');
    final fileRecord = store.load()['o/r']!.sent['repo|ENV_FILE_B64']!;
    expect(fileRecord.names, ['A']);
    expect(fileRecord.matches('A=1\n'), isTrue);

    final variable = await ops(gh).send(
      'o/r',
      const GhEnvLevel.repository(),
      'URL',
      SentKind.variable,
      'https://y',
    );
    expect(variable.ok, isTrue);
    expect(gh.calls.last.$1.take(2), ['variable', 'set']);
    // A variable's value is read back from GitHub: no fingerprint, so it
    // never takes the place of a secret's of the same name.
    expect(store.load()['o/r']!.sent.containsKey('repo|URL'), isFalse);

    final failing = _Gh({
      ...ready,
      'secret set': const ProcessRunResult.failed(
        'HTTP 403: sk-test-0002 forbidden\nmore',
      ),
    });
    final ko = await ops(failing).send(
      'o/r',
      const GhEnvLevel.repository(),
      'OTHER',
      SentKind.secret,
      'sk-test-0002',
    );
    expect(ko.ok, isFalse);
    expect(ko.error, 'HTTP 403: [valore nascosto] forbidden');
    expect(store.load()['o/r']!.sent.containsKey('repo|OTHER'), isFalse);
  });

  test('a bad name never runs gh and never echoes the value', () async {
    final gh = _Gh(ready);
    final ko = await ops(gh).send(
      'o/r',
      const GhEnvLevel.repository(),
      'my.key',
      SentKind.secret,
      'sk-test-0003',
    );
    expect(ko.ok, isFalse);
    expect(ko.error, isNot(contains('sk-test-0003')));
    expect(gh.calls, isEmpty);
  });

  test('environments, and none when gh fails', () async {
    final gh = _Gh({
      'api --hostname': const ProcessRunResult.ok(
        '{"environments":[{"name":"production"}]}',
      ),
    });
    expect(await ops(gh).environments('o/r'), ['production']);
    expect(await ops(_Gh({})).environments('o/r'), isEmpty);
  });

  test('the variables of a project elsewhere: whose page, and where', () async {
    Future<EnvGithubSnapshot> at(
      String origin, [
      List<GitHostAccount> accounts = const [],
    ]) => ProcessEnvGithubOps(
      gh: _Gh(const {}).call,
      git: git(origin: origin),
      store: store,
      accounts: () => accounts,
    ).read(project.path);

    expect(
      '${(await at('git@gitlab.com:studio/web/app.git')).page}',
      'https://gitlab.com/studio/web/app/-/settings/ci_cd'
          '#js-cicd-variables-settings',
    );
    final own = GitHostAccount(
      kind: GitHostKind.gitea,
      server: GitServer.parse('git.example.com'),
      username: 'ada',
      token: 'made-up-token',
    );
    expect(
      '${(await at('https://x:y@git.example.com/a/b', [own])).page}',
      'https://git.example.com/a/b/settings/actions/secrets',
    );
    // Nobody knows what this server is: its name, and no invented page.
    final unknown = await at('https://git.example.com/a/b');
    expect(unknown.reach, GithubReach.elsewhere);
    expect(unknown.page, isNull);
  });

  test('openSettings opens the secrets page of the repo', () async {
    Uri? opened;
    final o = ProcessEnvGithubOps(
      gh: _Gh(ready).call,
      store: store,
      openUrl: (u) async => opened = u,
    );
    await o.openSettings('o/r');
    expect(
      opened,
      Uri.parse('https://github.com/o/r/settings/secrets/actions'),
    );
  });

  test('the default runners spawn nothing under flutter test', () async {
    final snap = await ProcessEnvGithubOps(store: store).read(project.path);
    expect(snap.reach, GithubReach.ghMissing);
    expect(await ProcessEnvGithubOps(store: store).installGh(), isFalse);

    // A real repository with a GitHub origin: the real git would find it,
    // the default one under test must not even look.
    for (final args in [
      ['init', '-q'],
      ['remote', 'add', 'origin', 'https://github.com/o/r.git'],
    ]) {
      final r = await Process.run('git', ['-C', project.path, ...args]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }
    final withGit = await ProcessEnvGithubOps(
      gh: _Gh(ready).call,
      store: store,
    ).read(project.path);
    expect(withGit.reach, GithubReach.noRepo);
  });

  test(
    'a remembered environment that is gone falls back to the repository',
    () async {
      store.rememberChoice('o/r', level: const GhEnvLevel.environment('old'));
      final gh = _Gh(
        {
          ...ready,
          // GitHub lists the repo's environments: «old» is not there.
          'api --hostname': const ProcessRunResult.ok(
            '{"environments":[{"name":"production"}]}',
          ),
        },
        custom: (args) => args.contains('--env')
            ? const ProcessRunResult.failed('HTTP 404: Not Found')
            : null,
      );
      final snap = await ops(
        gh,
        origin: 'https://github.com/o/r.git',
      ).read(project.path);
      expect(snap.reach, GithubReach.ready);
      expect(snap.level, const GhEnvLevel.repository());
      expect(store.load()['o/r']!.level, const GhEnvLevel.repository());

      // Asked for explicitly (the dialog), a failing environment says so.
      final asked = await ops(
        gh,
        origin: 'https://github.com/o/r.git',
      ).read(project.path, level: const GhEnvLevel.environment('old'));
      expect(asked.reach, GithubReach.failed);
      expect(asked.error, 'HTTP 404: Not Found');
    },
  );

  // Post-merge review GH-6: only an environment GitHub no longer lists is
  // gone; a 502 or a timeout leaves the choice as it was.
  for (final (what, environments) in [
    (
      'a 502 while the environment is still there',
      '{"environments":[{"name":"production"}]}',
    ),
    ('a 502 when the list cannot be read either', null),
  ]) {
    test('$what keeps the remembered environment', () async {
      store.rememberChoice(
        'o/r',
        level: const GhEnvLevel.environment('production'),
      );
      final gh = _Gh(
        {
          ...ready,
          if (environments != null)
            'api --hostname': ProcessRunResult.ok(environments),
        },
        custom: (args) => args.contains('--env')
            ? const ProcessRunResult.failed('HTTP 502: Bad Gateway')
            : null,
      );
      final snap = await ops(
        gh,
        origin: 'https://github.com/o/r.git',
      ).read(project.path);
      expect(snap.reach, GithubReach.failed);
      expect(snap.error, 'HTTP 502: Bad Gateway');
      expect(snap.level, const GhEnvLevel.environment('production'));
      expect(
        store.load()['o/r']!.level,
        const GhEnvLevel.environment('production'),
      );
    });
  }

  test('controller notifies around reload', () async {
    final c = EnvGithubController(
      ops(_Gh(ready), origin: 'https://github.com/o/r'),
      project.path,
    );
    final seen = <bool>[];
    c.addListener(() => seen.add(c.loading));
    expect(c.snapshot, isNull);
    await c.reload();
    expect(seen, [true, false]);
    expect(c.snapshot!.reach, GithubReach.ready);
    c.dispose();
  });
}
