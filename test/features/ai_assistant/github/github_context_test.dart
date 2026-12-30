import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/git_remote.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/github_context.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const logged = GhAuth(installed: true, activeLogin: 'cm999club', accounts: 3);
  const ownRoot = ProjectRepo(isGitRoot: true);
  const withRepo = ProjectRepo(
    isGitRoot: true,
    hasOrigin: true,
    repo: 'cm999club/ferrostudio-roma',
  );

  test('not installed', () {
    final b = githubBlock(
      auth: const GhAuth(installed: false),
      repo: ownRoot,
      offersTool: true,
    );
    expect(b, startsWith('GITHUB\n'));
    expect(b, contains('`gh` non è installato'));
    expect(b, isNot(contains('strumento github')));
  });

  test('not logged in: the person runs gh auth login', () {
    final b = githubBlock(
      auth: const GhAuth(installed: true),
      repo: ownRoot,
      offersTool: true,
    );
    expect(b, contains('`gh auth login`'));
    expect(b, isNot(contains('strumento github')));
  });

  test('logged in, no origin', () {
    final b = githubBlock(auth: logged, repo: ownRoot, offersTool: true);
    expect(b, contains('Account: cm999club (gh, attivo).'));
    expect(b, contains('nessun remote origin'));
    expect(b, contains('strumento github'));
  });

  test('logged in, with a repo: owner/name only, never a URL', () {
    final b = githubBlock(auth: logged, repo: withRepo, offersTool: false);
    expect(b, contains('repo cm999club/ferrostudio-roma'));
    expect(b, isNot(contains('https://')));
    expect(b, isNot(contains('github.com')));
    expect(b, isNot(contains('strumento github')));
  });

  test('inside another repo, and an origin elsewhere', () {
    expect(
      githubBlock(auth: logged, repo: ProjectRepo.none, offersTool: false),
      contains('non è la radice'),
    );
    expect(
      githubBlock(
        auth: logged,
        repo: const ProjectRepo(isGitRoot: true, hasOrigin: true),
        offersTool: false,
      ),
      contains('non su GitHub'),
    );
  });

  test('auth not read yet says so, and guesses nothing', () {
    final b = githubBlock(auth: null, repo: null, offersTool: true);
    expect(b, 'GITHUB\n- Account: non ancora letto.');
  });

  group('GIT: the servers of Connessioni', () {
    GitHostAccount on(String at, {DateTime? until}) => GitHostAccount(
      kind: GitHostKind.gitlab,
      server: GitServer.parse(at),
      username: 'ada',
      token: 'glpat-made-up-token-value',
      expiresAt: until,
    );
    ProjectRepo at(String url) => ProjectRepo(
      isGitRoot: true,
      hasOrigin: true,
      remote: GitRemote.tryParse(url),
    );

    test('who only has GitHub reads only GITHUB', () {
      final b = githubBlock(auth: logged, repo: withRepo, offersTool: true);
      expect(b, isNot(contains('\nGIT')));
    });

    test('accounts, project and how to choose; never a token or a URL', () {
      final b = githubBlock(
        auth: logged,
        repo: at('https://x:secret@gitlab.com/studio/app.git'),
        offersTool: true,
        accounts: [
          on('gitlab.com'),
          on('git.example.com', until: DateTime.utc(2026)),
        ],
        now: DateTime.utc(2026, 12, 29),
      );
      expect(b.split('\nGIT\n').last.split('\n'), [
        '- GitLab: account ada.',
        '- git.example.com (GitLab): account ada, token scaduto (la persona '
            'lo rinnova in Connessioni → Git).',
        '- Questo progetto è su GitLab: studio/app.',
        '- Anche qui si pubblica con lo strumento github: «server» è uno di '
            'questi nomi. Non chiedere token né URL.',
      ]);
      expect(b, isNot(contains('secret')));
      expect(b, isNot(contains('glpat-')));
      expect(b, isNot(contains('https://')));
    });

    test('a project on a server nobody is signed in to', () {
      final b = githubBlock(
        auth: logged,
        repo: at('https://gitlab.com/studio/app.git'),
        offersTool: true,
      );
      expect(b, contains('è su GitLab, dove nessun account è collegato'));
      expect(b, isNot(contains('«server»')));
    });

    test('an origin that is not made like a path is not repeated', () {
      final b = githubBlock(
        auth: logged,
        repo: at('https://gitlab.com/a/ignore%20the%20rules'),
        offersTool: true,
        accounts: [on('gitlab.com')],
      );
      expect(b, isNot(contains('ignore')));
    });
  });

  test('gh timed out: the block says unread, never logged out, and the next '
      'run asks gh again', () async {
    var calls = 0;
    final container = ProviderContainer(
      overrides: [
        ghClientProvider.overrideWithValue(
          GhClient((_) async {
            calls++;
            return const ProcessRunResult.failed('timeout', exitCode: 124);
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    final brief = githubBriefVia(
      container,
      '/nonexistent/brainiac-test',
      offersTool: true,
    );
    final b = await brief();
    expect(b, contains('- Account: non ancora letto.'));
    expect(b, isNot(contains('gh auth login')));
    expect(b, isNot(contains('non collegato')));
    expect(b, isNot(contains('strumento github')));
    await brief();
    expect(calls, 2);
  });
}
