// PNG di revisione dei box e delle domande nella chat del telefono:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/phone_boxes_png_test.dart
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_interactions.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/box_answers.dart';
import '../projects/phone_session_fakes.dart';
import 'phone_png_harness.dart';

const _key = '/work/rete7::b';

const _questions = InteractionRequest(
  id: 'q1',
  kind: InteractionKind.question,
  title: 'Che aspetto diamo alla pagina?',
  sessionId: _key,
  questions: [
    InteractionQuestion(
      header: 'Aspetto',
      question: 'Che aspetto diamo alla pagina?',
      options: [
        InteractionOption(
          label: 'Notte',
          description: 'Fondo scuro, vetro e viola, come il resto dell’app',
          recommended: true,
        ),
        InteractionOption(
          label: 'Carta',
          description: 'Fondo chiaro, inchiostro nero',
        ),
        InteractionOption(label: 'Mare', description: 'Blu e sabbia'),
      ],
    ),
    InteractionQuestion(
      header: 'Sezioni',
      question: 'Quali sezioni ci vanno?',
      multiSelect: true,
      options: [
        InteractionOption(label: 'Calendario'),
        InteractionOption(label: 'Classifica'),
        InteractionOption(label: 'Foto'),
      ],
    ),
  ],
);

const _withPreview = InteractionRequest(
  id: 'q2',
  kind: InteractionKind.question,
  title: 'Come scrivo la classifica?',
  sessionId: _key,
  questions: [
    InteractionQuestion(
      header: 'Classifica',
      question: 'Come scrivo la classifica?',
      options: [
        InteractionOption(
          label: 'Una tabella',
          recommended: true,
          preview: 'Squadra    Punti\nGabbiani      12\nDelfini        9',
        ),
        InteractionOption(
          label: 'Un elenco',
          preview: '1. Gabbiani, 12 punti\n2. Delfini, 9 punti',
        ),
      ],
    ),
  ],
);

const _whatsapp = InteractionRequest(
  id: 'w1',
  kind: InteractionKind.approval,
  title: 'WhatsApp: inviare a Marco Rinaldi',
  detail: 'Va bene, alle 8 in stazione.',
  actionKind: kWhatsappSendAction,
  sessionId: _key,
);

void main() {
  final skip = phonePngSetup();

  Future<void> chat(
    WidgetTester tester,
    String name,
    List<AiMessage> messages, {
    List<InteractionRequest> waiting = const [],
    double height = 844,
    Future<void> Function(WidgetTester)? prepare,
  }) async {
    final client = FakeSessionClient();
    Object? wire(Object? v) => jsonDecode(jsonEncode(v));
    client.handlers['chat.read'] = (_) async => {
      'messages': wire([for (final m in messages) messageJson(m)]),
      'more': false,
    };
    client.handlers['focus.get'] = (_) async => {'busy': false};
    client.handlers['interactions.list'] = (_) async => {
      'interactions': wire([for (final r in waiting) interactionJson(r)]),
      'canAnswer': true,
    };
    await drawPhone(
      tester,
      name: name,
      client: client,
      height: height,
      pushed: true,
      child: const PhoneChatView(
        project: '/work/rete7',
        projectName: 'rete7',
        sessionId: 'b',
        title: 'Torneo di dicembre',
      ),
      prepare: (tester) async {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PhoneChatView)),
        );
        await container.read(phoneLinkProvider.notifier).refresh();
        await tester.pump();
        await prepare?.call(tester);
      },
    );
  }

  for (final MapEntry(key: name, value: turn) in kBoxTurns.entries) {
    testWidgets('box-$name', skip: skip, (tester) async {
      await chat(tester, 'box-$name', boxTurnMessages(turn));
    });
  }

  final before = boxTurnMessages(kBoxTurns['whatsapp']!);

  testWidgets('domanda', skip: skip, (tester) async {
    await chat(
      tester,
      'domanda',
      [userMessage('Prepara la pagina del torneo')],
      waiting: [_questions],
    );
  });

  testWidgets('domanda-due', skip: skip, (tester) async {
    await chat(
      tester,
      'domanda-due',
      [userMessage('Prepara la pagina del torneo')],
      waiting: [_questions],
      prepare: (tester) async {
        await tester.tap(find.text('Notte'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Classifica'));
      },
    );
  });

  testWidgets('domanda-anteprima', skip: skip, (tester) async {
    await chat(
      tester,
      'domanda-anteprima',
      [userMessage('Metti la classifica')],
      waiting: [_withPreview],
    );
  });

  testWidgets('domanda-whatsapp', skip: skip, (tester) async {
    await chat(tester, 'domanda-whatsapp', before, waiting: [_whatsapp]);
  });

  testWidgets('risposte-date', skip: skip, (tester) async {
    AiMessage record(InteractionRequest r, InteractionAnswer a) {
      final said = InteractionRecord(request: r, answer: a);
      return AiMessage(
        id: r.id,
        role: 'assistant',
        content: said.transcriptText,
        timestamp: DateTime.now(),
        interaction: said,
      );
    }

    await chat(tester, 'risposte-date', [
      userMessage('Prepara la pagina del torneo'),
      record(
        _questions,
        const InteractionAnswer(
          choices: {
            'Che aspetto diamo alla pagina?': ['Notte'],
            'Quali sezioni ci vanno?': ['Calendario', 'Classifica'],
          },
        ),
      ),
      record(_whatsapp, const InteractionAnswer(approval: ApprovalScope.once)),
      assistantMessage(
        'La pagina è pronta. Ecco la classifica:\n\n'
        '| Squadra | Giocate | Vinte | Punti | Prossima partita |\n'
        '|---|---|---|---|---|\n'
        '| Gabbiani | 5 | 4 | 12 | Domenica alle 10 contro i Delfini |\n'
        '| Delfini | 5 | 3 | 9 | Domenica alle 10 contro i Gabbiani |\n'
        '| Tritoni | 5 | 1 | 3 | Riposa |\n',
      ),
    ]);
  });

  testWidgets('tabella-intera', skip: skip, (tester) async {
    await chat(
      tester,
      'tabella-intera',
      [
        assistantMessage(
          '| Squadra | Giocate | Vinte | Punti | Prossima partita |\n'
          '|---|---|---|---|---|\n'
          '| Gabbiani | 5 | 4 | 12 | Domenica alle 10 contro i Delfini |\n'
          '| Delfini | 5 | 3 | 9 | Domenica alle 10 contro i Gabbiani |\n'
          '| Tritoni | 5 | 1 | 3 | Riposa |\n',
        ),
      ],
      height: 520,
      prepare: (tester) async {
        await tester.tap(find.byKey(const ValueKey('markdown.table.open')));
      },
    );
  });
}
