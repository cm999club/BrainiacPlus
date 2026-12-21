import 'package:brainiac_plus/features/ai_assistant/widgets/chat/gpu_paused_notice.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('away in every phase but idle, a problem included', () {
    for (final phase in HandoverPhase.values) {
      expect(
        GpuPausedNotice.away(HandoverState(phase: phase)),
        phase != HandoverPhase.idle,
      );
    }
    expect(GpuPausedNotice.away(const HandoverState(problem: 'x')), isFalse);
  });
}
