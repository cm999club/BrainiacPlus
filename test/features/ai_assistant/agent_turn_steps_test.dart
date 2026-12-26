import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/tool_outcome.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_prefs.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/tool_presenter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Box extends ToolPresenter {
  const _Box();
  @override
  bool handles(ToolOutcome o) => o.server == 'google';
  @override
  String? title(BuildContext context, ToolOutcome o) => 'Eventi di domani';
  @override
  Widget? card(BuildContext context, ToolOutcome o) => const Text('BOX');
}

AiMessage _step(String content) => assistantMessage(
  content,
  agentId: 'action',
  intent: 'action',
  reasoning: 'penso al giorno',
);

final _run = [
  _step(
    'Ora leggo.\n\n**✓ usa** `google/get_events` · 2 righe\n'
    '```\nColor ID: None\nAttendees: None\n```',
  ),
  _step('**✗ esegue** `rm x` · rifiutato'),
];
final _answer = [
  _step('Domani hai un impegno.'),
  assistantMessage(
    "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
    agentId: 'coordinator',
    intent: 'action',
    task: const AgentTaskRecord(request: 'x', digest: ''),
  ),
];

void main() {
  final toggle = find.byKey(const ValueKey('turn.steps.toggle'));

  Future<void> pump(
    WidgetTester tester, {
    bool running = false,
    ChatViewMode mode = ChatViewMode.normal,
    int? hit,
    double width = 700,
  }) async {
    final messages = [..._run, if (!running) ..._answer];
    final turn = groupChat(messages, running: running).single.turn!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: MessageBubble(
                message: turn.report ?? turn.steps.last.message,
                turn: turn,
                viewMode: mode,
                searchHitId: hit == null ? null : messages[hit].id,
                presenters: const [_Box()],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('finita: risposta e box in vista, passaggi e grezzo chiusi', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Domani hai un impegno.'), findsOneWidget);
    expect(find.text('BOX'), findsOneWidget);
    expect(find.text('Google · Comando'), findsOneWidget);
    expect(find.text('1 non riuscito'), findsOneWidget);
    expect(find.textContaining('Color ID'), findsNothing);
    expect(find.textContaining('Agente:'), findsNothing);
    expect(find.textContaining('nessun file'), findsNothing);
  });

  testWidgets('un clic apre i passaggi, un altro il testo grezzo', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('Ora leggo.'), findsOneWidget);
    expect(find.textContaining('penso al giorno'), findsNWidgets(3));
    // La risposta non si ripete fra i passaggi.
    expect(find.text('Domani hai un impegno.'), findsOneWidget);
    expect(find.textContaining('Color ID'), findsNothing);

    await tester.tap(find.text('Eventi di domani'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Color ID'), findsOneWidget);
  });

  testWidgets('mentre lavora i passaggi sono aperti, senza box né risposta', (
    tester,
  ) async {
    await pump(tester, running: true);
    expect(find.text('Al lavoro'), findsOneWidget);
    expect(find.text('Ora leggo.'), findsOneWidget);
    expect(find.text('BOX'), findsNothing);
  });

  testWidgets('la vista ragionamento li apre, la compatta li chiude', (
    tester,
  ) async {
    await pump(tester, mode: ChatViewMode.reasoning);
    expect(find.text('Ora leggo.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, mode: ChatViewMode.compact, running: true);
    expect(find.text('Ora leggo.'), findsNothing);
  });

  testWidgets('la ricerca apre il passo dove ha trovato', (tester) async {
    await pump(tester, hit: 0);
    expect(find.byKey(const ValueKey('chat.searchHit')), findsOneWidget);
    expect(find.textContaining('Color ID'), findsOneWidget);
  });

  testWidgets('a 320 px non esce niente dal bordo', (tester) async {
    await pump(tester, mode: ChatViewMode.reasoning, width: 320);
    expect(tester.takeException(), isNull);
  });
}
