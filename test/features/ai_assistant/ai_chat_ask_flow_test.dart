import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_interactions.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

const _question = InteractionRequest(
  id: 'ask-1',
  kind: InteractionKind.question,
  title: 'Colore?',
  questions: [
    InteractionQuestion(
      header: 'Tema',
      question: 'Colore?',
      options: [
        InteractionOption(label: 'Blu'),
        InteractionOption(label: 'Rosso'),
      ],
    ),
  ],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('askPersonVia', () {
    test('stamps the chat, waits for the answer, records it', () async {
      final broker = InteractionBroker()..addViewer();
      final records = <InteractionRecord>[];
      final ask = askPersonVia(
        broker,
        sessionKey: () => 'p::s1',
        onRecord: records.add,
      );
      final future = ask(_question);
      final pending = broker.pending.single;
      expect(pending.sessionId, 'p::s1');
      expect(pending.questions.single.question, 'Colore?');
      broker.answer(
        pending.id,
        const InteractionAnswer(
          choices: {
            'Colore?': ['Blu'],
          },
        ),
      );
      expect((await future)!.choices['Colore?'], ['Blu']);
      expect(records.single.answer!.choices['Colore?'], ['Blu']);
      expect(records.single.request.sessionId, 'p::s1');
    });

    test('no chat on screen: the agent decides, nothing waits', () async {
      final broker = InteractionBroker();
      final records = <InteractionRecord>[];
      final answer = await askPersonVia(
        broker,
        sessionKey: () => 'p::s1',
        onRecord: records.add,
      )(_question);
      expect(broker.pending, isEmpty);
      expect(answer!.unseen, isTrue);
      expect(answer.toModelText(_question), kAskUnseenOutput);
      expect(records.single.outcome, 'Nessuno la vedeva: ha deciso l\'agente');
    });

    test('no answer is recorded as such', () async {
      final broker = InteractionBroker()..addViewer();
      final records = <InteractionRecord>[];
      final future = askPersonVia(
        broker,
        sessionKey: () => 'p::s1',
        onRecord: records.add,
      )(_question);
      broker.cancelSession('p::s1');
      expect(await future, isNull);
      expect(records.single.answer, isNull);
    });
  });

  group('the chat keeps what was asked', () {
    test('a record becomes a message that survives a save', () async {
      final h = ChatHarness.create();
      addTearDown(h.dispose);
      await h.ready();
      h.chat.recordInteraction(
        const InteractionRecord(
          request: _question,
          answer: InteractionAnswer(
            choices: {
              'Colore?': ['Blu'],
            },
          ),
        ),
      );
      final last = h.messages.last;
      expect(last.interaction!.answer!.choices['Colore?'], ['Blu']);
      expect(last.content, contains('Colore?'));
      final back = AiMessage.fromJson(
        jsonDecode(jsonEncode(last.toJson())) as Map<String, dynamic>,
      );
      expect(back.interaction!.request.title, 'Colore?');
    });

    test('Stop closes the chat\'s pending cards', () async {
      final h = ChatHarness.create();
      addTearDown(h.dispose);
      await h.ready();
      final broker = h.container.read(interactionBrokerProvider);
      final key = h.container.read(chatInteractionKeyProvider);
      final mine = broker.request(
        const InteractionRequest(
          id: 'a',
          kind: InteractionKind.question,
          title: 'x',
        ).withSession(key),
      );
      final other = broker.request(
        const InteractionRequest(
          id: 'b',
          kind: InteractionKind.question,
          title: 'y',
        ).withSession('altro::s'),
      );
      h.chat.stopAgentTask();
      expect(await mine, isNull);
      expect(broker.pending.map((r) => r.id), ['b']);
      broker.cancel('b');
      await other;
    });
  });

  group('the panel', () {
    testWidgets('a panel under another page is not a viewer', (tester) async {
      final h = await pumpChatPanel(tester, const []);
      final broker = h.container.read(interactionBrokerProvider);
      expect(broker.viewers, 1);
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Text('pagina')));
      await tester.pumpAndSettle();
      expect(broker.viewers, 0);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(broker.viewers, 1);
      await tearDownPanel(tester, h);
    });

    testWidgets('a new card scrolls into view and answers its request', (
      tester,
    ) async {
      final seed = [
        for (var i = 0; i < 40; i++)
          seedMessage('m$i', i.isEven ? 'user' : 'assistant', 'riga $i'),
      ];
      final h = await pumpChatPanel(tester, seed);
      final broker = h.container.read(interactionBrokerProvider);
      final key = h.container.read(chatInteractionKeyProvider);
      final answer = broker.request(_question.withSession(key));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final card = find.byType(InteractionCard);
      expect(card, findsOneWidget);
      // Visibile senza scorrere a mano: la run aspetta te.
      final box = tester.getRect(card);
      final view = tester.getRect(find.byType(ListView));
      expect(box.top < view.bottom, isTrue);
      await tester.tap(find.text('Blu'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();
      // Prima la coda: se nessuno ha risposto, il future non finirebbe mai.
      expect(broker.pending, isEmpty);
      expect((await answer)!.choices['Colore?'], ['Blu']);
      await tester.pump();
      expect(find.byType(InteractionCard), findsNothing);
      await tearDownPanel(tester, h);
    });
  });

  group('the transcript shows the answer', () {
    Future<void> pumpBubble(WidgetTester tester, InteractionRecord r) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MessageBubble(
                message: AiMessage(
                  id: 'm',
                  role: 'assistant',
                  content: 'x',
                  timestamp: DateTime(2026, 11, 6),
                  interaction: r,
                ),
              ),
            ),
          ),
        );

    testWidgets('a chosen option', (tester) async {
      await pumpBubble(
        tester,
        const InteractionRecord(
          request: _question,
          answer: InteractionAnswer(
            choices: {
              'Colore?': ['Blu'],
            },
          ),
        ),
      );
      expect(find.text('Colore?'), findsOneWidget);
      // La scelta è un gettone nella tessera, non più «Hai scelto: …».
      expect(find.byKey(const ValueKey('record.choice.Blu')), findsOneWidget);
      expect(find.text('Blu'), findsOneWidget);
    });

    testWidgets('no answer', (tester) async {
      await pumpBubble(tester, const InteractionRecord(request: _question));
      expect(find.text('Senza risposta'), findsOneWidget);
    });

    testWidgets('an approval allowed once', (tester) async {
      await pumpBubble(
        tester,
        const InteractionRecord(
          request: InteractionRequest(
            id: 'ap',
            kind: InteractionKind.approval,
            title: 'chiamare gridcraft',
          ),
          answer: InteractionAnswer(approval: ApprovalScope.once),
        ),
      );
      expect(find.text('Consentito una volta'), findsOneWidget);
    });
  });
}
