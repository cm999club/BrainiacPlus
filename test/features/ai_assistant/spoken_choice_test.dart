import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/spoken_choice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const colors = ['Blu', 'Rosso'];

  test('an ordinal picks by position', () {
    expect(matchSpokenChoice('la seconda', colors), 1);
    expect(matchSpokenChoice('la prima', colors), 0);
    expect(matchSpokenChoice('uno', colors), 0);
    expect(matchSpokenChoice('2', colors), 1);
    expect(matchSpokenChoice('la quarta', colors), isNull);
  });

  test('a label, with a filler or two around it', () {
    expect(matchSpokenChoice('blu grazie', colors), 0);
    expect(matchSpokenChoice('Rosso.', colors), 1);
    expect(matchSpokenChoice('il rosso per favore', colors), 1);
  });

  test('a longer label with accents', () {
    expect(
      matchSpokenChoice('identità visiva', ['Identità visiva', 'Video']),
      0,
    );
  });

  test('anything more than a choice is not a choice', () {
    expect(
      matchSpokenChoice('mi piace il blu ma anche il rosso', colors),
      null,
    );
    expect(matchSpokenChoice('non il blu', colors), isNull);
    expect(matchSpokenChoice('', colors), isNull);
  });

  test('two labels heard at once are ambiguous', () {
    expect(matchSpokenChoice('blu rosso', colors), isNull);
  });

  group('spokenAnswerFor', () {
    const question = InteractionRequest(
      id: 'q',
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
    const approval = InteractionRequest(
      id: 'a',
      kind: InteractionKind.approval,
      title: 'chiamare gridcraft',
    );

    test('a pending question is answered by voice', () {
      final hit = spokenAnswerFor('la seconda', const [question]);
      expect(hit!.id, 'q');
      expect(hit.label, 'Rosso');
      expect(hit.answer.choices['Colore?'], ['Rosso']);
    });

    test('an approval is never answered by voice', () {
      expect(spokenAnswerFor('la prima', const [approval]), isNull);
      expect(spokenAnswerFor('consenti una volta', const [approval]), isNull);
      // Con entrambe in attesa, la voce risponde solo alla domanda.
      expect(spokenAnswerFor('blu', const [approval, question])!.id, 'q');
    });

    test('a question with more than one part waits for the card', () {
      const two = InteractionRequest(
        id: 't',
        kind: InteractionKind.question,
        title: 'A?',
        questions: [
          InteractionQuestion(
            header: 'A',
            question: 'A?',
            options: [
              InteractionOption(label: 'x'),
              InteractionOption(label: 'y'),
            ],
          ),
          InteractionQuestion(
            header: 'B',
            question: 'B?',
            options: [
              InteractionOption(label: 'z'),
              InteractionOption(label: 'w'),
            ],
          ),
        ],
      );
      expect(spokenAnswerFor('x', const [two]), isNull);
    });
  });
}
