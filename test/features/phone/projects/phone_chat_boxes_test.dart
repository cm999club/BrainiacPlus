import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_boxes/tool_box_frame.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_record_tile.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_bubbles.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/box_answers.dart';

/// The message as it arrives on the phone: over the wire, as text.
Map<String, Object?> _wire(AiMessage m) =>
    (jsonDecode(jsonEncode(messageJson(m))) as Map).cast();

Future<void> _show(WidgetTester tester, List<AiMessage> messages) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final entries = phoneChatEntries([
    for (final m in messages) PhoneMessage.fromJson(_wire(m))!,
  ]);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Material(
          color: Colors.black,
          child: SingleChildScrollView(
            child: Column(
              children: [for (final e in entries) PhoneChatEntryView(entry: e)],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final MapEntry(key: name, value: turn) in kBoxTurns.entries) {
    testWidgets('$name: il telefono disegna il box, e l\'iPhone lo riceve '
        'già letto', (tester) async {
      final messages = boxTurnMessages(turn);
      await _show(tester, messages);
      expect(tester.takeException(), isNull);
      expect(find.byType(ToolBoxFrame), findsOneWidget);

      final box = ((_wire(messages[1])['boxes']! as List).single as Map);
      expect(box['key'], isNotEmpty);
      expect(box['kind'], isNotEmpty);
      expect(box['icon'], isNotEmpty);
    });
  }

  Map<String, Object?> box(String name) =>
      ((_wire(boxTurnMessages(kBoxTurns[name]!)[1])['boxes']! as List).single
              as Map)
          .cast();

  test('i box dell\'iPhone: posta, WhatsApp e database', () {
    final mails = box('posta');
    expect(mails['icon'], 'gmail');
    expect((mails['rows']! as List).first, containsPair('title', 'Anna Neri'));

    final chats = box('whatsapp');
    expect((chats['rows']! as List).first, {
      'title': 'Marco Rinaldi',
      'detail': 'Ci vediamo alle 8?',
      'at': '2026-12-27T18:04',
      'mark': 'person',
      'link': 'https://wa.me/390000000001',
      'facts': [
        {'kind': 'unread', 'value': '2'},
      ],
    });
    final talk = box('conversazione');
    expect((talk['rows']! as List)[1], containsPair('flags', ['mine']));
    expect((talk['rows']! as List).last, {
      'note': 'Perfetto.\nCi vediamo alle 8?',
      'at': '2026-12-27T18:04',
    });

    final sql = box('database');
    expect(sql['count'], 5);
    expect(sql['flags'], ['losesData']);
    expect(
      [for (final r in sql['rows']! as List) (r as Map)['mark']],
      ['add', 'add', 'protect', 'protect', 'remove'],
    );
  });

  test('i box dell\'iPhone: un post di Instagram e gli ultimi', () {
    final out = box('instagram');
    expect((out['kind'], out['change']), ('done', 'published'));
    expect(out['link'], 'https://www.instagram.com/reel/Prova123/');
    expect((out['rows']! as List).single, {
      'title': '@casa.di.prova',
      'detail': 'Tre idee per domani.\nQual è la tua?',
      'facts': [
        {'kind': 'reel', 'value': 'domani.mp4'},
        {'kind': 'with', 'value': '@bottega_di_prova'},
      ],
    });
    final last = box('instagram-ultimi');
    expect((last['kind'], last['title']), ('results', '@casa.di.prova'));
    expect((last['rows']! as List).last, {
      'title': 'Reel',
      'at': '2026-12-24T19:00',
      'link': 'https://www.instagram.com/reel/Prova120/',
      'facts': [
        {'kind': 'comments', 'value': '4'},
      ],
    });
  });

  test('gli argomenti escono solo per i box, e senza segreti', () {
    const token = 'ghp_0123456789abcdefghijklmnopqrstuvwxyz';
    final results = [
      const ToolResult(
        call: AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__altro__leggi',
          mcpArguments: '{"percorso":"/home/nome/privato"}',
        ),
        ok: true,
        output: 'ok',
      ),
      const ToolResult(
        call: AgentToolCall(
          tool: ToolType.whatsapp,
          action: 'send',
          content: 'la chiave è $token',
        ),
        ok: true,
        output: 'Inviato a Marco Rinaldi.',
      ),
    ];
    final json = messageJson(
      assistantMessage(
        results.map(toolResultMarkdown).join('\n\n'),
        agentId: 'action',
        toolArgs: toolArgsOf(results),
      ),
    );
    expect((json['args']! as List).first, isEmpty);
    expect((json['args']! as List).last, contains('text'));
    expect(jsonEncode(json), isNot(contains(token)));
    expect(jsonEncode(json), isNot(contains('/home/nome/privato')));
  });

  AiMessage asked(InteractionRequest request, InteractionAnswer? answer) {
    final record = InteractionRecord(request: request, answer: answer);
    return AiMessage(
      id: 'q',
      role: 'assistant',
      content: record.transcriptText,
      timestamp: DateTime(2026, 12, 27),
      interaction: record,
    );
  }

  testWidgets('una domanda già risposta resta con la scelta, come sul '
      'computer', (tester) async {
    await _show(tester, [
      asked(
        const InteractionRequest(
          id: 'q1',
          kind: InteractionKind.question,
          title: 'Quale tema?',
          questions: [
            InteractionQuestion(
              header: 'Tema',
              question: 'Quale tema?',
              options: [InteractionOption(label: 'Blu', image: '/home/nome/a')],
            ),
          ],
        ),
        const InteractionAnswer(
          choices: {
            'Quale tema?': ['Blu'],
          },
        ),
      ),
    ]);
    expect(find.byType(InteractionRecordTile), findsOneWidget);
    expect(find.textContaining('Blu'), findsOneWidget);
  });

  test('di un\'approvazione escono titolo ed esito, mai gli argomenti', () {
    final json = jsonEncode(
      messageJson(
        asked(
          const InteractionRequest(
            id: 'a1',
            kind: InteractionKind.approval,
            title: 'eseguire la build',
            detail: 'argomenti-grezzi',
            look: InteractionLook(
              subject: InteractionSubject.command,
              label: 'Comando',
              code: 'comando-intero',
            ),
          ),
          const InteractionAnswer(approval: ApprovalScope.once),
        ),
      ),
    );
    expect(json, contains('"approval":"once"'));
    expect(json, isNot(contains('argomenti-grezzi')));
    expect(json, isNot(contains('comando-intero')));
  });
}
