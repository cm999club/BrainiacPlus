/// GitHub link, live check (spec 2026-11-05 §6): the agent's `github` tool
/// against the real GitHub, with the real `gh` and `git` of this machine.
///
/// Skipped unless `GITHUB_LIVE=1`, so the normal suite ignores it:
///
///   GITHUB_LIVE=1 flutter test test/live/github_live_check_test.dart
///
/// It creates ONE new **private** repo under the account `gh` is logged in
/// as, named `brainiacplus-live-check-<timestamp>`, pushes two commits to it
/// and reads them back from GitHub. It never deletes the repo: the person
/// does, from the site or with `gh repo delete <owner>/<name>` (that needs
/// the `delete_repo` scope, which the app never asks for). The name is
/// printed at the end.
///
/// What it proves, on the real thing:
/// - a tracked `.env` stops the first publish before `gh` is called;
/// - `publish` asks with account, «privato», name, branch and commit count,
///   then `gh repo create … --private --source … --push` makes a private
///   repo whose `origin` the app reads back as `owner/name`;
/// - the commits on GitHub carry the agent's author
///   `BrainiacPlus (<engine> · <model>)` set by the environment of `run`,
///   and the user's committer;
/// - `push` asks with the repo and `1 commit`, and pushes it;
/// - a second `push` and a second `publish` are refused with nothing to do.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_process.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_git_identity.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

const String _skipReason =
    'live check — GITHUB_LIVE=1 flutter test test/live/github_live_check_test.dart';

final bool _live = Platform.environment['GITHUB_LIVE'] == '1';

void main() {
  test(
    'publish and push a private test repo for real',
    () async {
      final gh = GhClient((args) => runGhProcess(args));
      final auth = await gh.auth();
      expect(auth.installed, isTrue, reason: 'gh is not installed');
      final login = auth.activeLogin;
      expect(login, isNotNull, reason: 'gh is not logged in');

      final name =
          'brainiacplus-live-check-${DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '').substring(0, 14)}';
      final repo = '$login/$name';
      final dir = Directory.systemTemp.createTempSync('gh_live');
      final root = dir.resolveSymbolicLinksSync();
      final author = agentAuthorName(engine: 'llamacpp', model: 'qwen3.8-27b');

      // What the agent's `run` does: the command through bash, with the
      // agent's author in its environment.
      Future<ProcessResult> agentRun(String command) => Process.run('bash', [
        '-c',
        withAgentAuthor(command, author),
      ], workingDirectory: root);
      Future<String> git(List<String> args) async {
        final r = await Process.run('git', ['-C', root, ...args]);
        expect(r.exitCode, 0, reason: 'git $args: ${r.stderr}');
        return (r.stdout as String).trim();
      }

      final asked = <String>[];
      final ghCalls = <List<String>>[];
      final real = GhPublisher.system();
      final executor = AgentToolExecutor(
        workspaceRoot: root,
        policy: ExecutionPolicy.forProject(root, attended: true),
        runCommand: (_) async => const ProcessRunResult.ok(''),
        ghPublisher: GhPublisher(
          gh: (args, r) {
            ghCalls.add(args);
            return real.gh(args, r);
          },
          git: real.git,
        ),
        ghAuth: () async => auth,
        confirmRiskyCommand: (cmd, reason) async {
          asked.add(reason);
          return true;
        },
      );

      var published = false;
      try {
        await git(['init', '-q', '-b', 'main']);
        File('$root/README.md').writeAsStringSync(
          '# $name\n\nRepo di prova della prova dal vivo di BrainiacPlus. '
          'Si può cancellare.\n',
        );
        File('$root/.env.example').writeAsStringSync('API_KEY=\n');
        File('$root/.env').writeAsStringSync('API_KEY=finta-per-la-prova\n');
        final first = await agentRun(
          'git add -A && git commit -q -m "chore: first commit"',
        );
        expect(first.exitCode, 0, reason: '${first.stderr}');

        // 1. A tracked .env stops the publish; gh is never called.
        final blocked = await executor.execute(
          AgentToolCall(
            tool: ToolType.github,
            action: 'publish',
            taskName: name,
          ),
        );
        expect(blocked.ok, isFalse);
        expect(blocked.output, contains('.env'));
        expect(blocked.output, isNot(contains('.env.example')));
        expect(ghCalls, isEmpty);
        expect(asked, isEmpty);

        final untrack = await agentRun(
          'git rm -q --cached .env && echo .env > .gitignore && '
          'git add .gitignore && git commit -q -m "chore: stop tracking .env"',
        );
        expect(untrack.exitCode, 0, reason: '${untrack.stderr}');

        // 2. Publish: asked, then a private repo with origin = owner/name.
        final pub = await executor.execute(
          AgentToolCall(
            tool: ToolType.github,
            action: 'publish',
            taskName: name,
          ),
        );
        published = ghCalls.isNotEmpty;
        expect(pub.ok, isTrue, reason: pub.output);
        expect(asked.single, contains('come $login'));
        expect(asked.single, contains('privato'));
        expect(asked.single, contains('«$name»'));
        expect(asked.single, contains('branch main'));
        expect(asked.single, contains('2 commit'));
        expect(asked.single, isNot(contains('autore vecchio')));
        expect(asked.single, isNot(contains('inattesi')));
        expect(ghCalls.single, contains('--private'));
        expect(pub.output, contains(repo));
        expect(pub.output, isNot(contains('://')));

        final read = await readProjectRepo(root, runGit);
        expect(read.repo, repo);

        final view = await runGhProcess([
          'repo',
          'view',
          repo,
          '--json',
          'visibility,isPrivate',
        ]);
        expect(view.ok, isTrue, reason: view.stderr);
        final viewJson = jsonDecode(view.stdout) as Map<String, dynamic>;
        expect(viewJson['isPrivate'], isTrue);

        // 3. A second commit by the agent, then push.
        File('$root/NOTE.md').writeAsStringSync('seconda modifica\n');
        final second = await agentRun(
          'git add NOTE.md && git commit -q -m "docs: add a note"',
        );
        expect(second.exitCode, 0, reason: '${second.stderr}');

        final push = await executor.execute(
          const AgentToolCall(tool: ToolType.github, action: 'push'),
        );
        expect(push.ok, isTrue, reason: push.output);
        expect(asked.last, contains(repo));
        expect(asked.last, contains('branch main'));
        expect(asked.last, contains('1 commit'));

        // 4. What GitHub holds: three commits, the agent as author, the
        // user as committer.
        final userName = await git(['config', 'user.name']);
        final log = await runGhProcess([
          'api',
          'repos/$repo/commits?sha=main',
          '--jq',
          '[.[] | {a: .commit.author.name, ae: .commit.author.email, '
              'c: .commit.committer.name}]',
        ]);
        expect(log.ok, isTrue, reason: log.stderr);
        final commits = (jsonDecode(log.stdout) as List)
            .cast<Map<String, dynamic>>();
        expect(commits, hasLength(3));
        for (final c in commits) {
          expect(c['a'], author);
          expect(c['ae'], kAgentAuthorEmail);
          expect(c['c'], userName);
        }

        // 5. Nothing left to do: both refused, nobody asked again.
        final before = asked.length;
        final again = await executor.execute(
          const AgentToolCall(tool: ToolType.github, action: 'push'),
        );
        expect(again.ok, isFalse);
        expect(again.output, contains('Niente da pushare'));
        final republish = await executor.execute(
          AgentToolCall(
            tool: ToolType.github,
            action: 'publish',
            taskName: name,
          ),
        );
        expect(republish.ok, isFalse);
        expect(republish.output, contains('già un remote origin'));
        expect(asked, hasLength(before));
        expect(ghCalls, hasLength(1));
      } finally {
        dir.deleteSync(recursive: true);
        // ignore: avoid_print
        print(
          published
              ? 'Repo di prova creato: https://github.com/$repo — si '
                    'cancella dal sito (Settings → Delete) o con '
                    '`gh repo delete $repo`.'
              : 'Nessun repo creato.',
        );
      }
    },
    skip: _live ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
