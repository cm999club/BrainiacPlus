import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_interactions.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

const _ask = InteractionRequest(
  id: 'q1',
  kind: InteractionKind.question,
  title: 'Quale tema',
  sessionId: '/work/rete7::chat-a',
  questions: [
    InteractionQuestion(
      header: 'Tema',
      question: 'Quale tema?',
      options: [
        InteractionOption(label: 'Blu', description: 'Freddo'),
        InteractionOption(label: 'Rosso'),
      ],
    ),
    InteractionQuestion(
      header: 'Lingua',
      question: 'Quali lingue?',
      options: [
        InteractionOption(label: 'IT'),
        InteractionOption(label: 'EN'),
      ],
      multiSelect: true,
      allowText: false,
    ),
  ],
);

const _approval = InteractionRequest(
  id: 'a1',
  kind: InteractionKind.approval,
  title: 'eseguire la build',
  detail: 'flutter build apk',
  sessionId: '-::chat-libera',
);

void main() {
  late List<InteractionRequest> pending;
  final answered = <(String, InteractionAnswer)>[];
  late PhoneSessionApi api;

  setUp(() {
    pending = [_ask, _approval];
    answered.clear();
    api = PhoneSessionApi(
      projects: () async => const [],
      chatsDir: () async => throw UnimplementedError(),
      pendingInteractions: () => pending,
      answerInteraction: (id, answer) => answered.add((id, answer)),
    );
  });

  Future<PhoneApiError> refused(Future<Object?> call) async {
    try {
      await call;
    } on PhoneApiError catch (e) {
      return e;
    }
    fail('doveva essere rifiutato');
  }

  test('interactions.list: domande con opzioni; approvazioni solo in attesa '
      'del computer, senza opzioni', () async {
    final r = await api.handle('interactions.list', {});
    final list = [for (final i in r['interactions'] as List) i as Map];
    final ask = list.firstWhere((i) => i['id'] == 'q1');
    expect(ask['kind'], 'question');
    expect(ask['project'], '/work/rete7');
    expect(ask['sessionId'], 'chat-a');
    final qs = ask['questions'] as List;
    expect(qs, hasLength(2));
    expect((qs.first as Map)['options'], [
      {'label': 'Blu', 'description': 'Freddo'},
      {'label': 'Rosso'},
    ]);

    final approval = list.firstWhere((i) => i['id'] == 'a1');
    expect(approval['kind'], 'approval');
    expect(approval['waiting'], 'computer');
    expect(approval.containsKey('questions'), isFalse);
    // Niente argomenti grezzi: solo il titolo.
    expect(approval.containsKey('detail'), isFalse);
    expect(approval['project'], isNull);
    expect(approval['sessionId'], 'chat-libera');
  });

  test('risposta a una domanda: scelte e testo arrivano alla card', () async {
    final r = await api.handle('interaction.answer', {
      'id': 'q1',
      'choices': {
        'Quale tema?': ['Blu'],
        'Quali lingue?': ['IT', 'EN'],
      },
      'texts': {},
    });
    expect(r, {'id': 'q1', 'answered': true});
    expect(answered, hasLength(1));
    expect(answered.single.$1, 'q1');
    expect(answered.single.$2.choices['Quale tema?'], ['Blu']);
    expect(answered.single.$2.choices['Quali lingue?'], ['IT', 'EN']);
    expect(answered.single.$2.skipped, isFalse);
    expect(answered.single.$2.approval, isNull);
  });

  test(
    'Altro…: il testo si accetta solo dove la domanda lo permette',
    () async {
      final e = await refused(
        api.handle('interaction.answer', {
          'id': 'q1',
          'choices': {
            'Quale tema?': ['Blu'],
            'Quali lingue?': ['IT'],
          },
          'texts': {'Quali lingue?': 'latino'},
        }),
      );
      expect(e.code, 'badAnswer');
      expect(answered, isEmpty);

      await api.handle('interaction.answer', {
        'id': 'q1',
        'choices': {
          'Quale tema?': <String>[],
          'Quali lingue?': ['IT'],
        },
        'texts': {'Quale tema?': '  verde  '},
      });
      expect(answered.single.$2.texts, {'Quale tema?': 'verde'});
    },
  );

  test('un approvazione non si risponde dal telefono: refused', () async {
    final e = await refused(
      api.handle('interaction.answer', {
        'id': 'a1',
        'choices': {
          'eseguire la build': ['sì'],
        },
        'texts': {},
      }),
    );
    expect(e.code, 'refused');
    expect(answered, isEmpty);
  });

  test('risposte non valide: scelta fuori opzione, più scelte su una sola, '
      'domanda senza risposta, testo oltre il limite', () async {
    Future<String> code(Map<String, Object?> params) async {
      final e = await refused(api.handle('interaction.answer', params));
      return e.code;
    }

    expect(
      await code({
        'id': 'q1',
        'choices': {
          'Quale tema?': ['Verde'],
          'Quali lingue?': ['IT'],
        },
        'texts': {},
      }),
      'badAnswer',
    );
    expect(
      await code({
        'id': 'q1',
        'choices': {
          'Quale tema?': ['Blu', 'Rosso'],
          'Quali lingue?': ['IT'],
        },
        'texts': {},
      }),
      'badAnswer',
    );
    expect(
      await code({
        'id': 'q1',
        'choices': {
          'Quale tema?': ['Blu'],
        },
        'texts': {},
      }),
      'badAnswer',
    );
    expect(
      await code({
        'id': 'q1',
        'choices': {
          'Quale tema?': ['Blu'],
          'Quali lingue?': ['IT'],
        },
        'texts': {'Quale tema?': 'x' * (maxPhoneAnswerText + 1)},
      }),
      'badAnswer',
    );
    expect(answered, isEmpty);
  });

  test('id che non aspetta più una risposta: gone', () async {
    final e = await refused(
      api.handle('interaction.answer', {'id': 'nessuna', 'choices': {}}),
    );
    expect(e.code, 'gone');
  });

  test('scelte ripetute: contano una volta; più scelte delle opzioni: '
      'badAnswer', () async {
    await api.handle('interaction.answer', {
      'id': 'q1',
      'choices': {
        'Quale tema?': ['Blu', 'Blu'],
        'Quali lingue?': ['IT', 'IT'],
      },
      'texts': {},
    });
    expect(answered.single.$2.choices['Quale tema?'], ['Blu']);
    expect(answered.single.$2.choices['Quali lingue?'], ['IT']);

    final e = await refused(
      api.handle('interaction.answer', {
        'id': 'q1',
        'choices': {
          'Quale tema?': ['Blu'],
          'Quali lingue?': List.filled(300, 'IT'),
        },
        'texts': {},
      }),
    );
    expect(e.code, 'badAnswer');
  });

  test('la scelta consigliata e l\'anteprima arrivano al telefono, il file '
      'dell\'immagine no', () async {
    const token = 'ghp_0123456789abcdefghijklmnopqrstuvwxyz';
    pending = [
      const InteractionRequest(
        id: 'q2',
        kind: InteractionKind.question,
        title: 'Quale?',
        questions: [
          InteractionQuestion(
            header: 'Conto',
            question: 'Quale?',
            options: [
              InteractionOption(
                label: 'A',
                recommended: true,
                preview: 'chiave $token',
                image: '/home/nome/foto.png',
              ),
              InteractionOption(label: 'B'),
            ],
          ),
        ],
      ),
    ];
    final r = await api.handle('interactions.list', {});
    final ask = (r['interactions'] as List).single as Map;
    expect(ask['canSkip'], isTrue);
    final options = ((ask['questions'] as List).single as Map)['options'];
    expect((options as List).first, containsPair('recommended', true));
    expect(options.first, contains('preview'));
    expect(options.last, {'label': 'B'});
    expect('$r', isNot(contains(token)));
    expect('$r', isNot(contains('/home/nome')));
  });

  test('«Salta»: decide l\'agente; un\'approvazione non si salta', () async {
    await api.handle('interaction.answer', {'id': 'q1', 'skipped': true});
    expect(answered.single.$2.skipped, isTrue);
    expect(answered.single.$2.choices, isEmpty);
    answered.clear();
    final e = await refused(
      api.handle('interaction.answer', {'id': 'a1', 'skipped': true}),
    );
    expect(e.code, 'refused');
    expect(answered, isEmpty);
  });
}
