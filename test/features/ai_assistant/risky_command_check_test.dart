import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory workspace;
  late List<String> ran;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('risky');
    ran = [];
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  AgentToolExecutor executor({
    RiskyCommandCheck? assessRisk,
    ConfirmRiskyCommand? confirm,
    bool readOnly = false,
  }) => AgentToolExecutor(
    workspaceRoot: workspace.path,
    runCommand: (cmd) async {
      ran.add(cmd);
      return ProcessRunResult.ok('ran');
    },
    assessRisk: assessRisk,
    confirmRiskyCommand: confirm,
    readOnly: readOnly,
  );

  const reset = AgentToolCall(
    tool: ToolType.run,
    command: 'git reset --hard HEAD~3',
  );

  test('no assessor: commands run as before', () async {
    final r = await executor().execute(reset);
    expect(r.ok, isTrue);
    expect(ran, ['git reset --hard HEAD~3']);
  });

  test('assessor says safe: runs without asking', () async {
    var asked = false;
    final r = await executor(
      assessRisk: (_) async => null,
      confirm: (_, _) async => asked = true,
    ).execute(reset);
    expect(r.ok, isTrue);
    expect(asked, isFalse);
  });

  test('flagged and the user approves: runs', () async {
    String? shownReason;
    final r = await executor(
      assessRisk: (_) async => 'può cancellare lavoro non salvato',
      confirm: (cmd, reason) async {
        shownReason = reason;
        return true;
      },
    ).execute(reset);
    expect(r.ok, isTrue);
    expect(shownReason, contains('cancellare'));
    expect(ran, hasLength(1));
  });

  test('flagged and the user declines: not run, the model is told', () async {
    final r = await executor(
      assessRisk: (_) async => 'può cancellare lavoro non salvato',
      confirm: (_, _) async => false,
    ).execute(reset);
    expect(r.ok, isFalse);
    expect(r.output, contains('declined'));
    expect(ran, isEmpty);
  });

  test('flagged with nobody to ask (background): refused, not run', () async {
    final r = await executor(
      assessRisk: (_) async => 'può cancellare lavoro non salvato',
    ).execute(reset);
    expect(r.ok, isFalse);
    expect(r.output, contains('needs a person'));
    expect(ran, isEmpty);
  });

  test('a throwing assessor never blocks: the check is optional', () async {
    final r = await executor(
      assessRisk: (_) async => throw Exception('engine down'),
      confirm: (_, _) async => false,
    ).execute(reset);
    expect(r.ok, isTrue);
    expect(ran, hasLength(1));
  });

  test('CommandGuard blocks still win: the assessor is never asked', () async {
    var assessed = false;
    final r = await executor(
      assessRisk: (_) async {
        assessed = true;
        return null;
      },
    ).execute(const AgentToolCall(tool: ToolType.run, command: 'rm -rf /'));
    expect(r.ok, isFalse);
    expect(assessed, isFalse);
  });

  test('plan mode does not ask: nothing runs anyway', () async {
    var assessed = false;
    final r = await executor(
      readOnly: true,
      assessRisk: (_) async {
        assessed = true;
        return 'x';
      },
    ).execute(reset);
    expect(r.ok, isTrue);
    expect(r.output, contains('PLAN'));
    expect(assessed, isFalse);
  });
}
