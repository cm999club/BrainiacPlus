import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_activity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AgentActivity', () {
    test('elapsed measures from startedAt', () {
      final start = DateTime(2026, 1, 1, 12, 0, 0);
      final a = AgentActivity.start(start);
      expect(a.elapsed(start.add(const Duration(seconds: 47))).inSeconds, 47);
    });

    test('copyWith preserves startedAt and overrides fields', () {
      final start = DateTime(2026);
      final a = AgentActivity.start(start).copyWith(
        filesWritten: {'lib/a.dart'},
        commandsRun: 2,
        phase: AgentPhase.writing,
      );
      expect(a.startedAt, start);
      expect(a.filesWritten, {'lib/a.dart'});
      expect(a.commandsRun, 2);
      expect(a.phase, AgentPhase.writing);
      // Untouched fields keep defaults.
      expect(a.filesRead, isEmpty);
      expect(a.verifyPending, isFalse);
    });

    test('copyWith carries the inference scope and the last step time', () {
      final scope = InferenceScope(ScopeKind.task);
      final at = DateTime(2026, 10, 21, 10, 30);
      final a = AgentActivity.start(
        DateTime(2026),
      ).copyWith(inferenceScope: scope, lastStepAt: at);
      expect(identical(a.inferenceScope, scope), isTrue);
      expect(a.lastStepAt, at);
      // A later copy that says nothing about them keeps both.
      final b = a.copyWith(stepCount: 3, phase: AgentPhase.running);
      expect(identical(b.inferenceScope, scope), isTrue);
      expect(b.lastStepAt, at);
      // Fresh: neither is set.
      expect(AgentActivity.start(DateTime(2026)).inferenceScope, isNull);
      expect(AgentActivity.start(DateTime(2026)).lastStepAt, isNull);
    });
  });
}
