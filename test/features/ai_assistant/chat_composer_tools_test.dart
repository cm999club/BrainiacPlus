import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_mode_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

const _menu = ValueKey('chat.send.menu');

/// What the next message does is chosen where it is written: the mode, and
/// for a task whether it runs here or in the background (the person,
/// 2026-12-26: they were icons in the header).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// A menu opens or closes: one frame to start, one at its end.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('the mode is in the composer, in words, and changes there', (
    tester,
  ) async {
    final h = await pumpChatPanel(tester, const []);
    final composer = find.byType(ChatInputBar);
    expect(
      find.descendant(of: composer, matching: find.byType(ChatModeSelector)),
      findsOneWidget,
    );
    for (final word in ['Chat', 'Piano', 'Agente']) {
      expect(
        find.descendant(of: composer, matching: find.text(word)),
        findsOneWidget,
      );
    }
    await tester.tap(find.byKey(const ValueKey('chat.mode.plan')));
    await tester.pump();
    expect(h.container.read(agentModeProvider), AgentMode.plan);
    await tearDownPanel(tester, h);
  });

  testWidgets('in Chat nothing runs: no choice beside «Invia»', (tester) async {
    final h = await pumpChatPanel(tester, const [], mode: AgentMode.chat);
    expect(find.byKey(_menu), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat.mode.agent')));
    await tester.pump();
    expect(find.byKey(_menu), findsOneWidget);
    await tearDownPanel(tester, h);
  });

  testWidgets('with nothing written the choice does not open', (tester) async {
    final h = await pumpChatPanel(tester, const []);
    await tester.tap(find.byKey(_menu), warnIfMissed: false);
    await settle(tester);
    expect(find.text('Esegui in background'), findsNothing);
    await tearDownPanel(tester, h);
  });

  for (final (background, key) in [
    (true, 'chat.send.background'),
    (false, 'chat.send.here'),
  ]) {
    testWidgets('$key sends there, and empties the field', (tester) async {
      final h = await pumpChatPanel(tester, const []);
      final sent = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: UncontrolledProviderScope(
                container: h.container,
                child: ChatInputBar(
                  onSend: (_) => sent.add(false),
                  onSendInBackground: (_) => sent.add(true),
                  tools: const ChatComposerTools(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'sistema i test');
      await tester.pump();
      await tester.tap(find.byKey(_menu));
      await settle(tester);
      await tester.tap(find.byKey(ValueKey(key)));
      await settle(tester);
      expect(sent, [background]);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await tearDownPanel(tester, h);
    });
  }

  testWidgets('from the panel: the task is queued, the chat stays free', (
    tester,
  ) async {
    final h = await pumpChatPanel(tester, const []);
    await tester.enterText(find.byType(TextField), 'sistema i test');
    await tester.pump();
    await tester.tap(find.byKey(_menu));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('chat.send.background')));
    await settle(tester);
    expect(h.agent.calls, isEmpty);
    expect(h.messages.last.content, contains('in background'));
    expect(h.container.read(aiChatControllerProvider).isLoading, isFalse);
    await tearDownPanel(tester, h);
  });
}
