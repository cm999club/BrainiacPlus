import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final stop = AiMessage(
    id: 'stop',
    role: 'assistant',
    content:
        '⚠️ **Fermo al limite di 12 passi.** Ha letto 3 file, non ha '
        'modificato nulla, nessuna verifica.\n\n**Continua** riprende da qui '
        'finché la chat resta aperta.',
    timestamp: DateTime(2026, 10, 10, 14),
  );

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onResume,
    VoidCallback? onUndo,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MessageBubble(message: stop, onResume: onResume, onUndo: onUndo),
      ),
    ),
  );

  testWidgets('a run stopped at the limit offers «Continua» next to undo', (
    tester,
  ) async {
    var resumed = 0;
    await pump(tester, onResume: () => resumed++, onUndo: () {});

    expect(find.text('Annulla le modifiche'), findsOneWidget);
    await tester.tap(find.text('Continua'));
    expect(resumed, 1);
  });

  testWidgets('no «Continua» when there is nothing to resume', (tester) async {
    await pump(tester, onUndo: () {});

    expect(find.text('Continua'), findsNothing);
    expect(find.text('Annulla le modifiche'), findsOneWidget);
  });
}
