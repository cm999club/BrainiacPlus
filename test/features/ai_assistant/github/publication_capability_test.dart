import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const push = AgentToolCall(
    tool: ToolType.run,
    command: 'git push origin main',
  );
  const status = AgentToolCall(tool: ToolType.run, command: 'git status');

  test('a push is a publication, a status is a command', () {
    expect(capabilityOfCall(push), CapabilityClass.publication);
    expect(capabilityOfCall(status), CapabilityClass.shellExecution);
  });

  test('attended runs may publish, unattended ones may not', () {
    final attended = ExecutionPolicy.forProject('/p', attended: true);
    final unattended = ExecutionPolicy.forProject('/p', attended: false);
    expect(attended.check(push, workspaceRoot: '/p').allowed, isTrue);
    final denied = unattended.check(push, workspaceRoot: '/p');
    expect(denied.allowed, isFalse);
    expect(denied.reason, contains('pubblicazione'));
    expect(unattended.check(status, workspaceRoot: '/p').allowed, isTrue);
  });

  group('the executor asks before a push', () {
    late Directory ws;
    late List<String> ran;
    late List<String> asked;
    setUp(() {
      ws = Directory.systemTemp.createTempSync('publication');
      ran = [];
      asked = [];
    });
    tearDown(() => ws.deleteSync(recursive: true));

    AgentToolExecutor executor({
      required bool attended,
      Future<bool> Function(String, String)? confirm,
    }) => AgentToolExecutor(
      workspaceRoot: ws.path,
      policy: ExecutionPolicy.forProject(ws.path, attended: attended),
      runCommand: (cmd) async {
        ran.add(cmd);
        return const ProcessRunResult.ok('pushed');
      },
      confirmRiskyCommand: confirm,
    );

    test('yes: it runs', () async {
      final r = await executor(
        attended: true,
        confirm: (cmd, reason) async {
          asked.add('$cmd|$reason');
          return true;
        },
      ).execute(push);
      expect(r.ok, isTrue);
      expect(ran, ['git push origin main']);
      expect(asked.single, contains('pubblica fuori da questa macchina'));
    });

    test('no: it does not run, and the agent is told not to retry', () async {
      final r = await executor(
        attended: true,
        confirm: (_, _) async => false,
      ).execute(push);
      expect(r.ok, isFalse);
      expect(r.output, contains('declined'));
      expect(ran, isEmpty);
    });

    test('nobody to ask: refused', () async {
      final r = await executor(attended: true).execute(push);
      expect(r.ok, isFalse);
      expect(ran, isEmpty);
    });

    test('unattended: refused by the perimeter, nobody asked', () async {
      final r = await executor(
        attended: false,
        confirm: (cmd, _) async {
          asked.add(cmd);
          return true;
        },
      ).execute(push);
      expect(r.ok, isFalse);
      expect(ran, isEmpty);
      expect(asked, isEmpty);
    });

    test('a plain command asks nobody', () async {
      await executor(
        attended: true,
        confirm: (cmd, _) async {
          asked.add(cmd);
          return true;
        },
      ).execute(status);
      expect(asked, isEmpty);
      expect(ran, ['git status']);
    });
  });
}
