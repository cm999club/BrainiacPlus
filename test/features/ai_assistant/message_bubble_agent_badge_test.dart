import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget bubble(String agentId) => MaterialApp(
    home: Scaffold(
      body: MessageBubble(
        message: AiMessage(
          id: '1',
          role: 'assistant',
          content: 'Fatto.',
          timestamp: DateTime(2026, 10, 10, 9),
          agentId: agentId,
        ),
      ),
    ),
  );

  testWidgets('the agent badge uses the same Italian name as Settings', (
    tester,
  ) async {
    await tester.pumpWidget(bubble('coordinator'));
    expect(find.text('Agente: Coordinatore'), findsOneWidget);
    expect(find.text('Agente: Coordinator Agent'), findsNothing);
  });

  testWidgets('an id the registry does not know is shown as it is', (
    tester,
  ) async {
    await tester.pumpWidget(bubble('sconosciuto'));
    expect(find.text('Agente: sconosciuto'), findsOneWidget);
  });
}
