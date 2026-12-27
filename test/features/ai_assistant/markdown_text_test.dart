import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/markdown_text.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  testWidgets('on a phone a wide table opens on the whole screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownText(
            '| Camera | Posti | Prezzo |\n| --- | --- | --- |\n| Mare | 2 | 85 |',
          ),
        ),
      ),
    );
    expect(find.textContaining('Mare'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('markdown.table.open')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mare'), findsOneWidget);
    expect(find.byKey(const ValueKey('markdown.table.open')), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('markdown.table.open')), findsOneWidget);
  });

  testWidgets('an assistant reply renders Markdown, not asterisks', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: AiMessage(
                id: '1',
                role: 'assistant',
                content:
                    '## Passi\n- usa **Riverpod**\n\n```bash\nflutter test\n```',
                timestamp: DateTime(2026, 9, 30),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(MarkdownText), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.textContaining('##'), findsNothing);
    expect(find.text('flutter test'), findsOneWidget);
    expect(find.text('bash'), findsOneWidget);
    // Claude-style: the reply is page text — no blur layer per message.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(findTooltip('Copia la risposta'), findsOneWidget);
  });

  testWidgets('codice dentro un grassetto: nessun accento resta scritto', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: MarkdownText('Perché **`endMatch` chiudeva**.')),
      ),
    );
    expect(
      find.text('Perché endMatch chiudeva.', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a code block copies its own code', (tester) async {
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
      const MaterialApp(
        home: Scaffold(body: MarkdownText('Prova:\n```\nls -la\n```')),
      ),
    );
    await tester.tap(find.text('Copia'));
    await tester.pump();
    expect(copied, 'ls -la');
    expect(find.text('Copiato'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('what the user typed stays literal', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: AiMessage(
              id: '2',
              role: 'user',
              content: 'cerca **tutto**',
              timestamp: DateTime(2026, 9, 30),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(MarkdownText), findsNothing);
    expect(find.text('cerca **tutto**'), findsOneWidget);
  });

  test('the parser keeps code where the model wrote it', () {
    final parsed = AgentResponseParser().parse(
      'Ecco:\n```dart\nvoid main() {}\n```\nfatto',
    );
    expect(parsed.content, contains('void main() {}'));
    expect(parsed.content, isNot(contains('[Code snippet attached]')));
    expect(parsed.codeSnippet, 'void main() {}');
  });

  testWidgets('a long code block starts folded and unfolds on demand', (
    tester,
  ) async {
    final code = List.generate(40, (i) => 'riga $i').join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: MarkdownText('```\n$code\n```')),
        ),
      ),
    );
    expect(find.textContaining('riga 11'), findsOneWidget);
    expect(find.textContaining('riga 39'), findsNothing);
    await tester.tap(find.text('Mostra tutto (40 righe)'));
    await tester.pump();
    expect(find.textContaining('riga 39'), findsOneWidget);
  });
}
