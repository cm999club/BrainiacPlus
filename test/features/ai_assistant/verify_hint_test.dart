import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('hint'));
  tearDown(() => workspace.deleteSync(recursive: true));

  Future<String> systemPromptFor(String? hint) async {
    String? system;
    final runner = AgenticRunner(
      chat: (turns, {signal}) async {
        system ??= turns.first.content;
        return const AgentChatReply(
          '```tool\n{"tool":"done","summary":"ok"}\n```',
        );
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok(''),
      ),
      projectContext: 'demo',
      verifyHint: hint,
    );
    await runner.run('ciao');
    return system!;
  }

  test(
    'a Go project is told its gate is go vet + go test, not flutter',
    () async {
      final prompt = await systemPromptFor(
        verifyDescriptionForKind(ProjectKind.go),
      );
      expect(prompt, contains("real toolchain check (go vet + go test)"));
      expect(prompt, isNot(contains('flutter analyze + flutter test')));
      expect(prompt, isNot(contains('{{VERIFY}}')));
    },
  );

  test('no hint keeps the line generic, never a stray placeholder', () async {
    final prompt = await systemPromptFor(null);
    expect(prompt, contains("real toolchain check and"));
    expect(prompt, isNot(contains('{{VERIFY}}')));
  });

  test('kinds without a gate have no description', () {
    expect(verifyDescriptionForKind(ProjectKind.generic), isNull);
    expect(verifyDescriptionForKind(ProjectKind.flutter), contains('flutter'));
  });
}
