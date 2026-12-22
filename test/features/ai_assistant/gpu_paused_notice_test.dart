import 'package:brainiac_plus/features/ai_assistant/widgets/chat/gpu_paused_notice.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

  testWidgets('it names Lophius when the card is with it', (tester) async {
    Future<void> pump(HandoverState state) => tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          generationHandoverProvider.overrideWith((ref) => _Fixed(state)),
        ],
        child: const MaterialApp(home: Scaffold(body: GpuPausedNotice())),
      ),
    );
    await pump(
      const HandoverState(phase: HandoverPhase.paused, workbench: true),
    );
    expect(find.textContaining('Lophius'), findsOneWidget);
    await pump(const HandoverState(phase: HandoverPhase.paused));
    expect(find.textContaining('Lophius'), findsNothing);
    expect(find.textContaining('generazione'), findsOneWidget);
  });
}

class _Fixed extends StateNotifier<HandoverState>
    implements GenerationHandover {
  _Fixed(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
