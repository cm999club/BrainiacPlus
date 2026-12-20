import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late List<List<String>> ghCalls;
  late List<String> asked;

  Future<void> git(List<String> args, {Map<String, String>? env}) async {
    final r = await Process.run('git', [
      '-C',
      dir.path,
      ...args,
    ], environment: env);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('github_tool');
    ghCalls = [];
    asked = [];
    await git(['init', '-q', '-b', 'master']);
    await git(['config', 'user.name', 'Test User']);
    await git(['config', 'user.email', 'test@example.com']);
    await git(['config', 'commit.gpgsign', 'false']);
    File('${dir.path}/a').writeAsStringSync('a');
    await git(['add', 'a']);
    await git(
      ['commit', '-q', '-m', 'a'],
      env: {
        'GIT_AUTHOR_NAME': 'BrainiacPlus',
        'GIT_AUTHOR_EMAIL': 'brainiacplus@local',
      },
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const logged = GhAuth(installed: true, activeLogin: 'cm999club', accounts: 1);

  AgentToolExecutor executor({
    bool attended = true,
    bool? answer = true,
    GhAuth auth = logged,
    bool authUnread = false,
    bool readOnly = false,
    Future<void> Function()? meanwhile,
  }) => AgentToolExecutor(
    workspaceRoot: dir.path,
    policy: ExecutionPolicy.forProject(dir.path, attended: attended),
    runCommand: (_) async => const ProcessRunResult.ok(''),
    readOnly: readOnly,
    ghPublisher: GhPublisher(
      gh: (args, root) async {
        ghCalls.add(args);
        return const ProcessRunResult.ok('');
      },
      git: runGit,
    ),
    ghAuth: () async => authUnread ? throw GhCallFailed('gh: timeout') : auth,
    confirmRiskyCommand: answer == null
        ? null
        : (cmd, reason) async {
            asked.add('$cmd\n$reason');
            await meanwhile?.call();
            return answer;
          },
  );

  const publish = AgentToolCall(
    tool: ToolType.github,
    action: 'publish',
    taskName: 'ferrostudio-roma',
  );

  test('status reads, asks nobody, and is a retrieval', () async {
    const call = AgentToolCall(tool: ToolType.github, action: 'status');
    expect(capabilityOfCall(call), CapabilityClass.retrieval);
    final r = await executor(attended: false).execute(call);
    expect(r.ok, isTrue, reason: r.output);
    expect(r.output, contains('Account: cm999club.'));
    expect(r.output, contains('Nessun remote origin'));
    expect(r.output, contains('Branch: master.'));
    expect(asked, isEmpty);
    expect(ghCalls, isEmpty);
  });

  test(
    'publish asks with account, repo, visibility, branch, commits',
    () async {
      final r = await executor().execute(publish);
      expect(r.ok, isTrue, reason: r.output);
      final question = asked.single;
      expect(question, contains('come cm999club'));
      expect(question, contains('privato'));
      expect(question, contains('«ferrostudio-roma»'));
      expect(question, contains('branch master'));
      expect(question, contains('1 commit'));
      expect(question, contains('autore vecchio'));
      expect(ghCalls.single, contains('--private'));
    },
  );

  // Review of 7a8aa9c6, P3: a commit made while the card waits.
  group('the card waited: what goes out is read again', () {
    test('a .env committed meanwhile stops the publish', () async {
      final r = await executor(
        meanwhile: () async {
          File('${dir.path}/.env').writeAsStringSync('K=made-up\n');
          await git(['add', '-f', '.env']);
          await git(['commit', '-q', '-m', 'env']);
        },
      ).execute(publish);
      expect(r.ok, isFalse);
      expect(r.output, contains('cambiato'));
      expect(ghCalls, isEmpty);
    });

    test('any commit meanwhile stops it: the count was confirmed', () async {
      final r = await executor(
        meanwhile: () async {
          File('${dir.path}/b').writeAsStringSync('b');
          await git(['add', 'b']);
          await git(['commit', '-q', '-m', 'b']);
        },
      ).execute(publish);
      expect(r.ok, isFalse);
      expect(r.output, contains('cambiato'));
      expect(ghCalls, isEmpty);
    });

    test('a .env staged meanwhile is still refused', () async {
      final r = await executor(
        meanwhile: () async {
          File('${dir.path}/.env').writeAsStringSync('K=made-up\n');
          await git(['add', '-f', '.env']);
        },
      ).execute(publish);
      expect(r.ok, isFalse);
      expect(r.output, contains('tracciati'));
      expect(ghCalls, isEmpty);
    });

    // Review of 90b28ea0, publish-d599-test-coverage: an amend keeps the
    // count, another branch keeps HEAD's commits; neither was confirmed.
    test('an amend meanwhile stops it, though the count is the same', () async {
      final r = await executor(
        meanwhile: () async {
          File('${dir.path}/b').writeAsStringSync('b');
          await git(['add', 'b']);
          await git(['commit', '-q', '--amend', '-m', 'a, amended']);
        },
      ).execute(publish);
      expect(r.ok, isFalse);
      expect(r.output, contains('cambiato'));
      expect(ghCalls, isEmpty);
    });

    test('another branch checked out meanwhile stops it', () async {
      final r = await executor(
        meanwhile: () => git(['checkout', '-q', '-b', 'other']),
      ).execute(publish);
      expect(r.ok, isFalse);
      expect(r.output, contains('cambiato'));
      expect(ghCalls, isEmpty);
    });

    test('a push sends only the commits the person confirmed', () async {
      final bare = Directory.systemTemp.createTempSync('github_tool_bare');
      addTearDown(() => bare.deleteSync(recursive: true));
      await Process.run('git', ['init', '-q', '--bare', bare.path]);
      await git(['remote', 'add', 'origin', bare.path]);
      await git(['push', '-q', 'origin', 'master']);
      File('${dir.path}/b').writeAsStringSync('b');
      await git(['add', 'b']);
      await git(['commit', '-q', '-m', 'b']);
      final r = await executor(
        meanwhile: () async {
          File('${dir.path}/c').writeAsStringSync('c');
          await git(['add', 'c']);
          await git(['commit', '-q', '-m', 'c']);
        },
      ).execute(const AgentToolCall(tool: ToolType.github, action: 'push'));
      expect(r.ok, isFalse);
      expect(r.output, contains('cambiato'));
      final remote = await Process.run('git', [
        '-C',
        bare.path,
        'rev-list',
        'master',
      ]);
      expect(remote.stdout.toString().trim().split('\n'), hasLength(1));
    });
  });

  test('public only when asked', () async {
    await executor().execute(
      const AgentToolCall(
        tool: ToolType.github,
        action: 'publish',
        taskName: 'site',
        visibility: 'public',
      ),
    );
    expect(asked.single, contains('PUBBLICO'));
    expect(ghCalls.single, contains('--public'));
  });

  test('no: nothing reaches gh, and the agent is told not to retry', () async {
    final r = await executor(answer: false).execute(publish);
    expect(r.ok, isFalse);
    expect(r.output, contains('declined'));
    expect(ghCalls, isEmpty);
  });

  test('unattended: refused by the perimeter, nobody asked', () async {
    final r = await executor(attended: false).execute(publish);
    expect(r.ok, isFalse);
    expect(r.output, contains('pubblicazione'));
    expect(asked, isEmpty);
    expect(ghCalls, isEmpty);
  });

  test('nobody to confirm: refused', () async {
    final r = await executor(answer: null).execute(publish);
    expect(r.ok, isFalse);
    expect(ghCalls, isEmpty);
  });

  test('not logged in: publish says gh auth login', () async {
    final r = await executor(
      auth: const GhAuth(installed: true),
    ).execute(publish);
    expect(r.ok, isFalse);
    expect(r.output, contains('gh auth login'));
    expect(asked, isEmpty);
  });

  test('gh unread: publish says retry, never gh auth login', () async {
    final r = await executor(authUnread: true).execute(publish);
    expect(r.ok, isFalse);
    expect(r.output, contains('non letto'));
    expect(r.output, isNot(contains('gh auth login')));
    expect(r.output, isNot(contains('non è collegato')));
    expect(ghCalls, isEmpty);
    expect(asked, isEmpty);
  });

  test('plan mode: simulated, nobody asked', () async {
    final r = await executor(readOnly: true).execute(publish);
    expect(r.ok, isTrue);
    expect(r.output, startsWith('PLAN:'));
    expect(asked, isEmpty);
    expect(ghCalls, isEmpty);
  });

  test('push without origin points at publish', () async {
    final r = await executor().execute(
      const AgentToolCall(tool: ToolType.github, action: 'push'),
    );
    expect(r.ok, isFalse);
    expect(r.output, contains('publish'));
    expect(asked, isEmpty);
  });

  test('the block and native forms parse name and visibility', () {
    final calls = ToolCallParser().parse(
      '```tool\n{"tool":"github","action":"publish","name":"x",'
      '"visibility":"public"}\n```',
    );
    expect(calls.single.tool, ToolType.github);
    expect(calls.single.taskName, 'x');
    expect(calls.single.visibility, 'public');
  });

  test('offered only where asked, never in the sandbox', () {
    List<String> names(List<Map<String, dynamic>> tools) => [
      for (final t in tools) (t['function'] as Map)['name'] as String,
    ];
    expect(
      names(AgentToolSchemas.forRun(CodeMapFeatures.shipped, sandbox: false)),
      isNot(contains('github')),
    );
    expect(
      names(
        AgentToolSchemas.forRun(
          CodeMapFeatures.shipped,
          sandbox: false,
          github: true,
        ),
      ),
      contains('github'),
    );
    expect(
      names(
        AgentToolSchemas.forRun(
          CodeMapFeatures.shipped,
          sandbox: true,
          github: true,
        ),
      ),
      isNot(contains('github')),
    );
  });
}
