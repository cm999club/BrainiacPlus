import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/time_travel_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _state = TimeTravelState(
  branch: 'main',
  headSha: 'b' * 40,
  trialSha: 'a' * 40,
  at: DateTime(2026, 11, 3, 9, 5),
);

String? _refusal(AgentToolCall call, {TimeTravelState? state}) =>
    timeTravelRefusal('/p', call, read: (_) => state);

void main() {
  test('write_file and edit_file are refused during a trial', () {
    final r = _refusal(
      const AgentToolCall(tool: ToolType.writeFile, path: 'a'),
      state: _state,
    );
    expect(
      r,
      'Il progetto è in prova della versione del 3 nov, 09:05: torna al '
      'presente prima di scrivere.',
    );
    expect(
      _refusal(
        const AgentToolCall(tool: ToolType.editFile, path: 'a'),
        state: _state,
      ),
      isNotNull,
    );
  });

  test('a read-only command runs, a writing one is refused', () {
    for (final ok in [
      'git status',
      'git log --oneline -5',
      'ls -la lib',
      'cat pubspec.yaml | head -20',
      'grep -rn foo lib',
      'git diff HEAD~1',
    ]) {
      expect(
        _refusal(
          AgentToolCall(tool: ToolType.run, command: ok),
          state: _state,
        ),
        isNull,
        reason: ok,
      );
    }
    for (final bad in [
      'flutter test',
      'echo x > a.txt',
      'git commit -am x',
      'git checkout main',
      'ls; rm -rf lib',
      'find . -delete',
      'cat a | tee b',
      'ls \$(rm x)',
      'git branch -D x',
    ]) {
      expect(
        _refusal(
          AgentToolCall(tool: ToolType.run, command: bad),
          state: _state,
        ),
        isNotNull,
        reason: bad,
      );
    }
    expect(
      _refusal(
        const AgentToolCall(tool: ToolType.verify, command: 'flutter test'),
        state: _state,
      ),
      isNotNull,
    );
  });

  test('mcp and publication refused, reading and the phone allowed', () {
    expect(
      _refusal(const AgentToolCall(tool: ToolType.mcp), state: _state),
      isNotNull,
    );
    expect(
      _refusal(
        const AgentToolCall(tool: ToolType.github, action: 'push'),
        state: _state,
      ),
      isNotNull,
    );
    expect(
      _refusal(
        const AgentToolCall(tool: ToolType.readFile, path: 'a'),
        state: _state,
      ),
      isNull,
    );
    expect(
      _refusal(
        const AgentToolCall(tool: ToolType.phone, action: 'write'),
        state: _state,
      ),
      isNull,
    );
  });

  test('no trial, no refusal', () {
    expect(
      _refusal(const AgentToolCall(tool: ToolType.writeFile, path: 'a')),
      isNull,
    );
  });

  test(
    'the executor refuses and records it when the state file exists',
    () async {
      final dir = Directory.systemTemp.createTempSync('guard');
      addTearDown(() => dir.deleteSync(recursive: true));
      final root = dir.resolveSymbolicLinksSync();
      final state = Directory(p.join(root, '.git', 'brainiac'))
        ..createSync(recursive: true);
      // A git directory has a HEAD: without one git looks past it.
      File(
        p.join(root, '.git', 'HEAD'),
      ).writeAsStringSync('ref: refs/heads/main\n');
      File(
        p.join(state.path, kTimeTravelFile),
      ).writeAsStringSync(jsonEncode(_state.toJson()));

      final executor = AgentToolExecutor(
        workspaceRoot: root,
        policy: ExecutionPolicy.forProject(root, attended: true),
        runCommand: (_) async => const ProcessRunResult.ok(''),
      );
      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'x.txt',
          content: 'no',
        ),
      );
      expect(result.ok, isFalse);
      expect(result.output, contains('in prova della versione'));
      expect(executor.policyRefusals.single, contains('in prova'));
      expect(File(p.join(root, 'x.txt')).existsSync(), isFalse);
    },
  );

  test('commands that look like readers but write are refused', () {
    for (final bad in [
      'sort -o f a',
      'sort --compress-program=sh a',
      'uniq in out',
      'tree -o f',
      'git diff --output=f',
      'git log --output f',
      'find . -fprint0 f',
      'rg --pre ./x.sh foo',
      'less -o f a',
      'cat <(touch x)',
      'file -C -m magic',
    ]) {
      expect(
        _refusal(
          AgentToolCall(tool: ToolType.run, command: bad),
          state: _state,
        ),
        isNotNull,
        reason: bad,
      );
    }
  });

  test('remember and propose_update do not write during a trial', () {
    for (final tool in [ToolType.remember, ToolType.proposeUpdate]) {
      expect(
        _refusal(AgentToolCall(tool: tool), state: _state),
        isNotNull,
        reason: '$tool',
      );
    }
  });
}
