import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart'
    show SessionRequestError;
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_interactions.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le fixture che l'app iPhone legge e scrive per la chat e le risposte:
/// qui il **computer** le prende come le prenderebbe da un telefono, così
/// una fixture che il PC non accetta si vede subito.
const _dir = 'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures';

Map<String, Object?> _read(String name) =>
    jsonDecode(File('$_dir/$name').readAsStringSync()) as Map<String, Object?>;

const _question = InteractionRequest(
  id: 'q1',
  kind: InteractionKind.question,
  title: 'Quale tema',
  questions: [
    InteractionQuestion(
      header: 'Tema',
      question: 'Quale tema?',
      options: [
        InteractionOption(label: 'Blu'),
        InteractionOption(label: 'Rosso', description: 'Caldo'),
      ],
    ),
  ],
  sessionId: '/work/rete7::b',
);

void main() {
  test('session_interaction_answer_text.json: il PC prende il testo di '
      '«Altro…» senza scelta', () {
    final fixture = _read('session_interaction_answer_text.json');
    final params =
        (fixture['message'] as Map<String, Object?>)['params']
            as Map<String, Object?>;
    final answer = answerFromPhone(
      _question,
      params['choices'],
      params['texts'],
    );
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(params['id'], expected['id']);
    expect(answer.texts, expected['texts']);
    expect(answer.choices, isEmpty);
  });

  test('il testo dove «Altro…» è spento si rifiuta', () {
    const closed = InteractionRequest(
      id: 'q2',
      kind: InteractionKind.question,
      title: 'Sì?',
      questions: [
        InteractionQuestion(
          header: '',
          question: 'Sì?',
          options: [InteractionOption(label: 'Sì')],
          allowText: false,
        ),
      ],
    );
    expect(
      () => answerFromPhone(closed, const {}, const {'Sì?': 'forse'}),
      throwsA(isA<SessionRequestError>()),
    );
  });

  test('session_interactions_phone_decides.json: è quello che il PC manda '
      'per un invio WhatsApp', () {
    final fixture = _read('session_interactions_phone_decides.json');
    final sent =
        ((fixture['message'] as Map<String, Object?>)['result']
                as Map)['interactions']
            as List;
    final shown = sent.single as Map<String, Object?>;
    final request = InteractionRequest(
      id: shown['id'] as String,
      kind: InteractionKind.approval,
      title: shown['title'] as String,
      detail: shown['detail'] as String,
      actionKind: kWhatsappSendAction,
      sessionId: '-::${shown['sessionId']}',
    );
    expect(interactionJson(request), shown);
    final params =
        (fixture['answer'] as Map<String, Object?>)['params']
            as Map<String, Object?>;
    expect(
      answerFromPhone(
        request,
        null,
        null,
        rawApprove: params['approve'],
      ).approval,
      ApprovalScope.once,
    );
  });
}
