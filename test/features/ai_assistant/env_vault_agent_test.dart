// The key of the encrypted .env copy never reaches the agent (spec
// 2026-11-23-env-github, §6.8): its folder is off limits to the file
// tools, a run naming it is refused, and any age secret key is hidden in
// every result, refusals and crashes included.
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shape-valid fake: not a real key.
final _key = 'AGE-SECRET-KEY-1${'Q' * 58}';

void main() {
  late Directory project;

  setUp(() {
    project = Directory.systemTemp.createTempSync('vault_agent');
    File('${project.path}/.brainiac/env_vault/brainiac-env-key.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('$_key\n');
    File('${project.path}/lib/a.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('hello AGE\n');
  });
  tearDown(() => project.deleteSync(recursive: true));

  AgentToolExecutor exec({CommandRunner? run}) => AgentToolExecutor(
    workspaceRoot: project.path,
    lockedFiles: const {},
    policy: ExecutionPolicy.forProject(project.path, attended: true),
    homeDir: () => null,
    runCommand: run ?? (c) async => ProcessRunResult.ok('out $_key'),
  );

  test('the refusal and the path', () {
    expect(
      envVaultRefusal,
      "La chiave della copia cifrata la legge solo l'app.",
    );
    expect(
      isEnvVaultPath('/h/.brainiac/env_vault/brainiac-env-key.txt'),
      isTrue,
    );
    expect(isEnvVaultPath('/h/.brainiac/env_vault'), isTrue);
    expect(isEnvVaultPath('/h/.brainiac/env_vault_notes'), isFalse);
    expect(appSecretRefusal('/h/.brainiac/env_vault/x'), envVaultRefusal);
    expect(appSecretRefusal('/h/.brainiac/gateway/x'), gatewaySecretRefusal);
    expect(appSecretRefusal('/h/lib/a.dart'), isNull);
  });

  test('a write into the folder is denied by the policy', () {
    final d = ExecutionPolicy.forProject('/home/u', attended: true).check(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: '.brainiac/env_vault/brainiac-env-key.txt',
        content: 'x',
      ),
      workspaceRoot: '/home/u',
    );
    expect(d.allowed, isFalse);
    expect(d.reason, envVaultRefusal);
  });

  test('read_file, list_dir and grep of the folder are denied', () async {
    for (final call in [
      const AgentToolCall(
        tool: ToolType.readFile,
        path: '.brainiac/env_vault/brainiac-env-key.txt',
      ),
      const AgentToolCall(tool: ToolType.listDir, path: '.brainiac/env_vault'),
      const AgentToolCall(
        tool: ToolType.grep,
        path: '.brainiac/env_vault',
        query: 'AGE',
      ),
      const AgentToolCall(
        tool: ToolType.grep,
        path: '.brainiac/env_vault/brainiac-env-key.txt',
        query: 'AGE',
      ),
    ]) {
      final r = await exec().execute(call);
      expect(r.ok, isFalse, reason: '${call.tool}');
      expect(r.output, envVaultRefusal, reason: '${call.tool}');
    }
  });

  test('grep over the parent skips the key without failing', () async {
    final r = await exec().execute(
      const AgentToolCall(tool: ToolType.grep, query: 'AGE'),
    );
    expect(r.ok, isTrue);
    expect(r.output, contains('lib/a.txt'));
    expect(r.output, isNot(contains('env_vault')));
    expect(r.output, isNot(contains(_key)));
  });

  test('a run naming the key file is refused', () {
    expect(
      credentialFileRefusal('cat ~/.brainiac/env_vault/brainiac-env-key.txt'),
      isNotNull,
    );
    expect(
      credentialFileRefusal(
        'age -d -i ~/.brainiac/env_vault/brainiac-env-key.txt .env.age',
      ),
      isNotNull,
    );
    // A glob or a near name reaches the key without naming the file: the
    // folder and the stem are refused in any form.
    for (final command in [
      'cat ~/.brainiac/env_vault/* | base64',
      'xxd ~/.brainiac/env_vault/brainiac-env-key*',
      'cp x ~/.brainiac/env_vault/brainiac-env-key.tx?',
      'cd ~/.brainiac/env_vault && cat *',
      'ln -s ~/p/k /home/u/.brainiac/env_vault',
    ]) {
      expect(credentialFileRefusal(command), isNotNull, reason: command);
    }
    expect(credentialFileRefusal('grep -r TODO lib'), isNull);
  });

  test('a key in a command output never reaches the model', () async {
    final r = await exec().execute(
      const AgentToolCall(tool: ToolType.run, command: 'echo hi'),
    );
    expect(r.output, isNot(contains(_key)));
    expect(r.output, contains(kAgeKeyHidden));
  });

  test('a key in a crash never reaches the model', () async {
    final r = await exec(
      run: (c) async => throw StateError('boom $_key'),
    ).execute(const AgentToolCall(tool: ToolType.run, command: 'echo hi'));
    expect(r.ok, isFalse);
    expect(r.output, isNot(contains(_key)));
  });
}
