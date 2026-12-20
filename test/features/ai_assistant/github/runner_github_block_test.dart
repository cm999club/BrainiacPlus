import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_git_identity.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory ws;
  setUp(() => ws = Directory.systemTemp.createTempSync('gh_block'));
  tearDown(() => ws.deleteSync(recursive: true));

  Future<String> systemOf({
    String? projectContext,
    Future<String?> Function()? githubBrief,
  }) async {
    String? system;
    final runner = AgenticRunner(
      chat: (turns, {signal}) async {
        system = turns.first.content;
        return const AgentChatReply('ok');
      },
      executor: AgentToolExecutor(
        workspaceRoot: ws.path,
        policy: ExecutionPolicy.forProject(ws.path, attended: true),
        runCommand: (_) async => const ProcessRunResult.ok(''),
      ),
      projectContext: projectContext,
      githubBrief: githubBrief,
      briefWait: const Duration(milliseconds: 200),
    );
    await runner.run('go');
    return system!;
  }

  test('a project run ends with the GITHUB block', () async {
    final system = await systemOf(
      projectContext: 'Project: ferrostudio\n',
      githubBrief: () async => 'GITHUB\n- Account: cm999club (gh, attivo).',
    );
    expect(
      system,
      endsWith(
        'PROJECT CONTEXT:\nProject: ferrostudio\n\n\n'
        'GITHUB\n- Account: cm999club (gh, attivo).',
      ),
    );
  });

  test('a late or failing block is no block, and the run starts', () async {
    final late = await systemOf(
      projectContext: 'Project: ferrostudio\n',
      githubBrief: () => Completer<String?>().future,
    );
    expect(late, isNot(contains('GITHUB')));
    final failing = await systemOf(
      projectContext: 'Project: ferrostudio\n',
      githubBrief: () async => throw StateError('gh broke'),
    );
    expect(failing, isNot(contains('GITHUB')));
  });

  test('the sandbox has no block, and both have the signing rule', () async {
    final sandbox = await systemOf(
      githubBrief: () async => 'GITHUB\n- Account: x',
    );
    expect(sandbox, isNot(contains('GITHUB')));
    expect(sandbox, contains(gitAuthorRule));
    final project = await systemOf(projectContext: 'Project: p\n');
    expect(project, contains(gitAuthorRule));
  });
}
