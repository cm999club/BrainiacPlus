import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  testWidgets('the copy icon under a reply is a real button that copies it', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: AiMessage(
              id: '1',
              role: 'assistant',
              content: 'Sono le tre.',
              timestamp: DateTime(2026, 9, 27, 15),
            ),
          ),
        ),
      ),
    );

    final button = findTooltip('Copia la risposta');
    expect(button, findsOneWidget);
    expect(tester.getSize(button).width, greaterThanOrEqualTo(36));
    await tester.tap(button);
    await tester.pump();
    expect(copied, 'Sono le tre.');
    // Feedback on the icon, not a snackbar over the composer.
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.byIcon(Icons.check), findsNothing);
  });
}
