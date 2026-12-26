// Una risposta della chat disegnata in PNG, per guardare ciò che i test
// affermano: chiusa, aperta, mentre lavora, stretta.
//
//   mkdir -p /abs/cartella && CHAT_TURN_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/chat_turn_png_test.dart
//
// Senza CHAT_TURN_PNG il gruppo si salta. I dati sono inventati.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  final mono = File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
  if (mono.existsSync()) {
    await (FontLoader('monospace')
          ..addFont(Future.value(ByteData.sublistView(mono.readAsBytesSync()))))
        .load();
  }
}

const _raw = '''
Successfully retrieved 1 events from calendar 'primary':
- "Prova generale" (Starts: 2026-05-03T18:00:00+02:00, Ends: 2026-05-03T19:30:00+02:00)
  Description: No Description
  Location: Sala prove
  Color ID: None
  Reminders: popup 10 min before
  Attendees: None
  ID: abc123def456 | Link: https://www.google.com/calendar/event?eid=abc''';

List<AiMessage> _messages({bool running = false}) => [
  userMessage('Che impegni ho domani sul calendario?'),
  assistantMessage(
    '**✓ esegue** `date` · sabato 2 maggio 2026, 16:07',
    agentId: 'action',
    intent: 'action',
    reasoning:
        'La persona chiede gli impegni di domani. Prima mi serve la data di '
        'oggi, poi posso leggere il calendario con l\'intervallo giusto.',
  ),
  assistantMessage(
    'Ora leggo il calendario di domenica.\n\n'
    '**✓ usa** `google/get_events` · 8 righe\n```\n$_raw\n```',
    agentId: 'action',
    intent: 'action',
  ),
  if (!running) ...[
    assistantMessage(
      'Domani, **domenica 3 maggio**, hai un solo appuntamento:\n\n'
      '- **Prova generale**, ore **18:00–19:30**, in Sala prove, con '
      'promemoria 10 minuti prima\n\n'
      'Nessun altro evento per quel giorno.',
      agentId: 'action',
      intent: 'action',
      reasoning: 'Un solo evento. Rispondo con giorno, ora e luogo.',
    ),
    assistantMessage(
      "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      agentId: 'coordinator',
      intent: 'action',
      stats: const AnswerStats(
        totalMs: 50000,
        completionTokens: 612,
        reportedTokensPerSecond: 46,
        model: 'qwen3.8-27b',
      ),
      task: const AgentTaskRecord(request: 'x', digest: ''),
    ),
  ],
];

List<AiMessage> _plain() => [
  userMessage('Perché il cielo è blu?'),
  assistantMessage(
    'Perché l\'aria diffonde la luce blu molto più di quella rossa.\n\n'
    'La luce del sole contiene tutti i colori. Le molecole dell\'aria sono '
    'più piccole della sua lunghezza d\'onda e deviano di più le onde corte:\n\n'
    '- di giorno il blu arriva da ogni direzione\n'
    '- al tramonto la strada è più lunga, e resta il **rosso**',
    reasoning: 'Diffusione di Rayleigh.\n\n**Punto chiave**: 1/λ⁴.',
    stats: const AnswerStats(
      totalMs: 18000,
      thinkingMs: 6000,
      completionTokens: 240,
      reportedTokensPerSecond: 41,
      model: 'qwen3.8-27b',
    ),
  ),
];

void main() {
  final dir = Platform.environment['CHAT_TURN_PNG'];

  group('chat turn PNG', skip: dir == null, () {
    setUpAll(_loadFonts);

    Future<void> shoot(
      WidgetTester tester,
      String name,
      List<AiMessage> messages, {
      double width = 900,
      bool running = false,
      List<Finder> taps = const [],
    }) async {
      tester.view.physicalSize = Size(width * 2, 3000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: Align(
              alignment: Alignment.topCenter,
              child: RepaintBoundary(
                key: key,
                child: Material(
                  color: Neon.deep,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final e in groupChat(messages, running: running))
                          MessageBubble(
                            message:
                                e.message ??
                                e.turn!.report ??
                                e.turn!.steps.last.message,
                            turn: e.turn,
                            onSpeak: () {},
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final f in taps) {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    final toggle = find.byKey(const ValueKey('turn.steps.toggle'));
    testWidgets('chiusa', (t) => shoot(t, 'turno-chiuso', _messages()));
    testWidgets(
      'aperta',
      (t) => shoot(
        t,
        'turno-aperto',
        _messages(),
        taps: [toggle, find.textContaining('Google · get events')],
      ),
    );
    testWidgets(
      'al lavoro',
      (t) =>
          shoot(t, 'turno-al-lavoro', _messages(running: true), running: true),
    );
    testWidgets(
      'stretta',
      (t) => shoot(t, 'turno-320', _messages(), width: 340, taps: [toggle]),
    );
    testWidgets('chat', (t) => shoot(t, 'chat-chiusa', _plain()));
    testWidgets(
      'chat aperta',
      (t) => shoot(
        t,
        'chat-ragionamento',
        _plain(),
        taps: [find.text('Ha ragionato')],
      ),
    );
  });
}
