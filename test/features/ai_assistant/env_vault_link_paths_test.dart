// The folder of the encrypted .env copy's key (`~/.brainiac/env_vault`)
// is judged like the gateway's token folders since the gateway fixes: a
// project link that leads there, or a `..` after such a link, is the
// folder it reaches on disk, not the name it has in the project.
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory base;
  late Directory home;
  late Directory project;
  late File key;

  setUp(() {
    base = Directory.systemTemp.createTempSync('vault_link_paths');
    home = Directory('${base.path}/home')..createSync();
    project = Directory('${home.path}/proj')..createSync();
    // Not an age key on purpose: the output scrubber would hide one, and
    // these tests are about the refusal, not about the scrubber.
    key = File('${home.path}/.brainiac/env_vault/brainiac-env-key.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('needle-vault-original\n');
    Link('${project.path}/keys').createSync('../.brainiac/env_vault');
  });
  tearDown(() => base.deleteSync(recursive: true));

  AgentToolExecutor exec() => AgentToolExecutor(
    workspaceRoot: project.path,
    lockedFiles: const {},
    policy: ExecutionPolicy.forProject(project.path, attended: true),
    homeDir: () => home.path,
    runCommand: (c) async => const ProcessRunResult.ok('ran'),
  );

  group('through a link inside the project', () {
    test('write_file is refused and the key is untouched', () async {
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'keys/brainiac-env-key.txt',
          content: 'agent-chosen',
        ),
      );
      expect(r.ok, isFalse, reason: r.output);
      expect(key.readAsStringSync(), 'needle-vault-original\n');
    });

    test('edit_file is refused and the key is untouched', () async {
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: 'keys/brainiac-env-key.txt',
          oldText: 'original',
          newText: 'agent',
        ),
      );
      expect(r.ok, isFalse, reason: r.output);
      expect(key.readAsStringSync(), 'needle-vault-original\n');
    });

    test('list_dir, read_file and grep are refused', () async {
      for (final call in [
        const AgentToolCall(tool: ToolType.listDir, path: 'keys'),
        const AgentToolCall(
          tool: ToolType.readFile,
          path: 'keys/brainiac-env-key.txt',
        ),
        const AgentToolCall(tool: ToolType.grep, path: 'keys', query: 'needle'),
        const AgentToolCall(
          tool: ToolType.grep,
          path: 'keys/brainiac-env-key.txt',
          query: 'needle',
        ),
      ]) {
        final r = await exec().execute(call);
        expect(r.ok, isFalse, reason: '${call.tool} ${r.output}');
        expect(r.output, envVaultRefusal, reason: '${call.tool}');
      }
    });

    test('grep over the project never shows the key', () async {
      final r = await exec().execute(
        const AgentToolCall(tool: ToolType.grep, query: 'needle'),
      );
      expect(r.output, isNot(contains('needle-vault')));
    });
  });

  group('a .. after the link is resolved on disk, not lexically', () {
    // keys -> ~/.brainiac/env_vault, so keys/../env_vault is the same
    // folder; lexically it is a harmless proj/env_vault.
    test('read_file and list_dir are refused', () async {
      for (final call in [
        const AgentToolCall(
          tool: ToolType.readFile,
          path: 'keys/../env_vault/brainiac-env-key.txt',
        ),
        const AgentToolCall(tool: ToolType.listDir, path: 'keys/../env_vault'),
      ]) {
        final r = await exec().execute(call);
        expect(r.ok, isFalse, reason: '${call.tool} ${r.output}');
        expect(r.output, envVaultRefusal, reason: '${call.tool}');
      }
    });

    test('grep of keys/.. searches ~/.brainiac but never the key', () async {
      File(
        '${home.path}/.brainiac/notes.txt',
      ).writeAsStringSync('needle in a plain file\n');
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.grep,
          path: 'keys/..',
          query: 'needle',
        ),
      );
      expect(r.output, isNot(contains('needle-vault')));
      expect(r.output, isNot(contains('brainiac-env-key')));
      expect(r.output, contains('notes.txt'));
    });
  });

  group('isEnvVaultPath and appSecretRefusal', () {
    test('follow links to the deepest existing ancestor', () {
      expect(isEnvVaultPath('${project.path}/keys'), isTrue);
      expect(isEnvVaultPath('${project.path}/keys/a/b'), isTrue);
      expect(appSecretRefusal('${project.path}/keys/x'), envVaultRefusal);
      expect(isEnvVaultPath('${project.path}/lib/a.dart'), isFalse);
    });

    test('resolveLinks false is the lexical check alone', () {
      expect(
        isEnvVaultPath('${project.path}/keys', resolveLinks: false),
        isFalse,
      );
      expect(
        appSecretRefusal('${project.path}/keys/x', resolveLinks: false),
        isNull,
      );
      expect(
        isEnvVaultPath('/nope/.brainiac/env_vault/x', resolveLinks: false),
        isTrue,
      );
    });

    test('a dangling link to the folder is followed too', () {
      Link(
        '${project.path}/ghost',
      ).createSync('${home.path}/.brainiac/env_vault/new');
      expect(isEnvVaultPath('${project.path}/ghost'), isTrue);
    });

    test('a link loop does not hang or throw', () {
      Link('${project.path}/a').createSync('${project.path}/b');
      Link('${project.path}/b').createSync('${project.path}/a');
      expect(isEnvVaultPath('${project.path}/a/x'), isFalse);
    });
  });

  test('the policy denies a write through the link', () {
    final d = ExecutionPolicy.forProject(project.path, attended: true).check(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'keys/brainiac-env-key.txt',
        content: 'x',
      ),
      workspaceRoot: project.path,
    );
    expect(d.allowed, isFalse);
    expect(d.reason, envVaultRefusal);
  });
}
