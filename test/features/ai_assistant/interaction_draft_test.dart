import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction_draft.dart';
import 'package:flutter_test/flutter_test.dart';

const _db = InteractionQuestion(
  header: 'Database',
  question: 'Quale database?',
  options: [
    InteractionOption(label: 'Postgres'),
    InteractionOption(label: 'SQLite'),
  ],
  allowText: false,
);

const _extras = InteractionQuestion(
  header: 'Extra',
  question: 'Cosa aggiungo?',
  options: [
    InteractionOption(label: 'Test'),
    InteractionOption(label: 'Documentazione'),
    InteractionOption(label: 'CI'),
  ],
  multiSelect: true,
);

const _request = InteractionRequest(
  id: 'ask-1-100',
  kind: InteractionKind.question,
  title: 'Quale database?',
  questions: [_db, _extras],
);

void main() {
  test('una scelta singola sostituisce la precedente', () {
    final d = const InteractionDraft()
        .pick(_db, 'Postgres')
        .pick(_db, 'SQLite');
    expect(d.choices['Quale database?'], ['SQLite']);
  });

  test('una scelta multipla aggiunge e toglie, nell\'ordine dei clic', () {
    var d = const InteractionDraft()
        .pick(_extras, 'CI')
        .pick(_extras, 'Test')
        .pick(_extras, 'Documentazione');
    expect(d.choices['Cosa aggiungo?'], ['CI', 'Test', 'Documentazione']);
    d = d.pick(_extras, 'Test');
    expect(d.choices['Cosa aggiungo?'], ['CI', 'Documentazione']);
  });

  test('completa solo quando ogni domanda ha una risposta; una domanda '
      'senza «Altro…» vuole una scelta', () {
    var d = const InteractionDraft();
    expect(d.complete(_request), isFalse);
    d = d.text(_extras, 'un README');
    expect(d.complete(_request), isFalse, reason: 'il database manca');
    // Il testo di una domanda senza «Altro…» non conta: non c'è il campo.
    d = d.text(_db, 'MariaDB');
    expect(d.complete(_request), isFalse);
    d = d.pick(_db, 'Postgres');
    expect(d.complete(_request), isTrue);
    // Solo spazi non è una risposta.
    expect(
      const InteractionDraft()
          .pick(_db, 'Postgres')
          .text(_extras, '   ')
          .complete(_request),
      isFalse,
    );
    // Un'approvazione non si completa mai con una bozza.
    expect(
      d.complete(
        const InteractionRequest(
          id: 'ap',
          kind: InteractionKind.approval,
          title: 'chiamare',
        ),
      ),
      isFalse,
    );
  });

  test('toAnswer dice al modello le stesse righe di una risposta scritta a '
      'mano con le stesse scelte', () {
    final d = const InteractionDraft()
        .pick(_db, 'Postgres')
        .pick(_extras, 'Test')
        .pick(_extras, 'CI')
        .text(_extras, '  un README  ');
    const byHand = InteractionAnswer(
      choices: {
        'Quale database?': ['Postgres'],
        'Cosa aggiungo?': ['Test', 'CI'],
      },
      texts: {'Cosa aggiungo?': 'un README'},
    );
    expect(d.toAnswer().toModelText(_request), byHand.toModelText(_request));
    expect(
      d.toAnswer().toModelText(_request),
      '"Quale database?" → "Postgres"\n'
      '"Cosa aggiungo?" → "Test, CI" (testo: un README)',
    );
  });

  test('una scelta tolta del tutto non resta come lista vuota', () {
    final d = const InteractionDraft().pick(_extras, 'CI').pick(_extras, 'CI');
    expect(d.toAnswer().choices, isEmpty);
  });

  test('fromAnswer riparte dalla risposta; la voce lo dice, la mano lo '
      'toglie', () {
    const said = InteractionAnswer(
      choices: {
        'Quale database?': ['SQLite'],
      },
    );
    final d = InteractionDraft.fromAnswer(said, byVoice: true);
    expect(d.byVoice, isTrue);
    expect(d.choices['Quale database?'], ['SQLite']);
    // Una scelta fatta dopo con la mano non è più «a voce».
    expect(d.pick(_db, 'Postgres').byVoice, isFalse);
    expect(d.text(_extras, 'x').byVoice, isFalse);
    expect(InteractionDraft.fromAnswer(said).byVoice, isFalse);
  });
}
