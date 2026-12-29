import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/composition_dispatch.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:brainiac_plus/features/voice/voice_choice_target.dart';
import 'package:brainiac_plus/features/voice/voice_router.dart';
import 'package:brainiac_plus/features/workspace3d/office/office_voice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _question = InteractionRequest(
  id: 'ask-1',
  kind: InteractionKind.question,
  title: 'Stile?',
  questions: [
    InteractionQuestion(
      header: 'Stile',
      question: 'Stile?',
      options: [
        InteractionOption(label: 'Minimal'),
        InteractionOption(label: 'Bold'),
      ],
    ),
  ],
);

const _approval = InteractionRequest(
  id: 'ap-1',
  kind: InteractionKind.approval,
  title: 'chiamare gridcraft',
);

// P5 v2 Task 5: card → command → chat, one router.
void main() {
  late InteractionBroker broker;
  late List<String> sent;
  late List<String> ran;

  ProviderContainer app({
    List<InteractionRequest> pending = const [],
    bool busy = false,
    bool canSend = true,
  }) {
    broker = InteractionBroker();
    for (final r in pending) {
      broker.request(r);
    }
    final c = ProviderContainer(
      overrides: [
        interactionBrokerProvider.overrideWithValue(broker),
        pendingForChatProvider.overrideWithValue(pending),
        chatTaskRunningProvider.overrideWithValue(busy),
        composerGateProvider.overrideWithValue((
          canCompose: canSend,
          canSend: canSend,
        )),
      ],
    );
    addTearDown(c.dispose);
    c.read(voiceActionRegistryProvider.notifier).register(Object(), [
      VoiceAction(
        id: 'build',
        label: 'Compila',
        phrases: const ['compila'],
        run: () async {
          ran.add('build');
          return 'Compilo.';
        },
      ),
      VoiceAction(
        id: 'stop',
        label: 'Fermare?',
        phrases: const ['ferma'],
        needsClick: true,
        run: () async {
          ran.add('stop');
          return 'Fermato.';
        },
      ),
    ]);
    return c;
  }

  Future<VoiceOutcome> route(
    ProviderContainer c,
    String text, {
    bool click = true,
  }) => routeVoice(
    text,
    read: c.read,
    confirm: (_) async => click,
    send: (t) async => sent.add(t),
  );

  setUp(() {
    sent = [];
    ran = [];
  });

  test('a pending question is answered first', () async {
    final c = app(pending: const [_question]);
    final out = await route(c, 'la seconda');
    expect(out.route, VoiceRoute.card);
    expect(broker.pending, isEmpty);
    expect(sent, isEmpty);
  });

  test('an approval is never answered by voice: it goes on', () async {
    final c = app(pending: const [_approval]);
    final out = await route(c, 'consenti');
    expect(out.route, isNot(VoiceRoute.card));
    expect(broker.pending, hasLength(1));
  });

  test('a command of the screen runs, the chat gets nothing', () async {
    final c = app();
    final out = await route(c, 'compila');
    expect(out.route, VoiceRoute.command);
    expect(out.said, 'Compilo.');
    expect(ran, ['build']);
    expect(sent, isEmpty);
  });

  test('a command that needs a click: no click, nothing runs', () async {
    final c = app();
    final out = await route(c, 'ferma', click: false);
    expect(out.route, VoiceRoute.command);
    expect(ran, isEmpty);
  });

  test('anything else goes to the chat, once', () async {
    final c = app();
    final out = await route(c, 'crea una stella blu con VectorCraft');
    expect(out.route, VoiceRoute.chat);
    expect(sent, ['crea una stella blu con VectorCraft']);
  });

  test('a busy chat sends nothing and says so', () async {
    final c = app(busy: true);
    final out = await route(c, 'crea una stella blu');
    expect(out.route, VoiceRoute.busy);
    expect(out.said, contains('sto ancora lavorando'));
    expect(sent, isEmpty);
  });

  // Review P5, I3: a streaming reply or an engine offline: the composer
  // would not send, neither does the voice.
  test('when the composer could not send, the voice does not', () async {
    final c = app(canSend: false);
    final out = await route(c, 'crea una stella blu');
    expect(out.route, VoiceRoute.busy);
    // Said as it is: «still working» would have the person wait for nothing.
    expect(out.said, contains('non risponde'));
    expect(sent, isEmpty);
  });

  test('a text sink on screen takes the words instead of the chat', () async {
    final c = app(busy: true);
    final heard = <String>[];
    c.read(voiceTextSinkProvider.notifier).state = heard.add;
    final out = await route(c, 'può rompere qualcosa');
    expect(out.route, VoiceRoute.chat);
    expect(heard, ['può rompere qualcosa']);
    expect(sent, isEmpty);
  });

  test('screen commands still come before the text sink', () async {
    final c = app();
    final heard = <String>[];
    c.read(voiceTextSinkProvider.notifier).state = heard.add;
    final out = await route(c, 'compila');
    expect(out.route, VoiceRoute.command);
    expect(heard, isEmpty);
  });

  // O4b: with a Scheda open its field takes the words, but the office's
  // commands still win over the dictation.
  test('an office command wins over the Scheda\'s dictation', () async {
    final c = app();
    final heard = <String>[];
    c
        .read(voiceActionRegistryProvider.notifier)
        .register(
          Object(),
          officeVoiceActions(
            seats: const [
              (entityId: 'postazione', name: 'Ricerca', project: 'rete7'),
            ],
            rollCall: () => 'Nessuno al lavoro: 1 postazione pronta.',
            openList: () => ran.add('list'),
            openCatalog: () => ran.add('catalog'),
            canEdit: () => true,
            openCard: (id) => ran.add('card $id'),
            cardOpen: () => true,
            closeCard: () => ran.add('close'),
            onTop: () => true,
            showView: (v) => ran.add('view ${v.name}'),
            showStation: (id) => ran.add('station $id'),
          ),
        );
    c.read(voiceTextSinkProvider.notifier).state = heard.add;

    final out = await route(c, 'apri l\'elenco');
    expect(out.route, VoiceRoute.command);
    expect(ran, ['list']);
    expect(heard, isEmpty);

    final dictated = await route(c, 'scrivi i test');
    expect(dictated.route, VoiceRoute.chat);
    expect(heard, ['scrivi i test']);
    expect(sent, isEmpty);
  });

  // O2: the Scheda of an office agent that asks. The voice chooses an
  // option, never resumes: there is not even a way to the queue from here.
  group('the question on the Scheda (voice chooses, never sends)', () {
    const db = InteractionRequest(
      id: 'ask-1-100',
      kind: InteractionKind.question,
      title: 'Quale database?',
      questions: [
        InteractionQuestion(
          header: 'Database',
          question: 'Quale database?',
          options: [
            InteractionOption(label: 'Postgres'),
            InteractionOption(label: 'SQLite'),
          ],
        ),
      ],
    );

    List<InteractionAnswer> target(
      ProviderContainer c, [
      InteractionRequest request = db,
    ]) {
      final filled = <InteractionAnswer>[];
      c.read(voiceChoiceTargetProvider.notifier).state = VoiceChoiceTarget(
        request: request,
        fill: filled.add,
      );
      return filled;
    }

    test('«postgres» fills the choice and says how to resume', () async {
      final c = app();
      final filled = target(c);
      final out = await route(c, 'postgres');
      expect(out.route, VoiceRoute.card);
      expect(filled, hasLength(1));
      expect(filled.single.choices, {
        'Quale database?': ['Postgres'],
      });
      expect(
        out.said,
        'Ho scelto «Postgres». Per riprendere, clicca Rispondi e riprendi.',
      );
      expect(sent, isEmpty);
      expect(ran, isEmpty);
    });

    test('«non postgres» chooses nothing', () async {
      final c = app();
      final filled = target(c);
      final out = await route(c, 'non postgres');
      expect(filled, isEmpty);
      expect(out.route, isNot(VoiceRoute.card));
    });

    test('an approval as target: nothing', () async {
      final c = app();
      final filled = target(c, _approval);
      final out = await route(c, 'la prima');
      expect(filled, isEmpty);
      expect(out.route, isNot(VoiceRoute.card));
    });

    test('the chat\'s own pending card still comes first', () async {
      final c = app(pending: const [_question]);
      final filled = target(c);
      final out = await route(c, 'la seconda');
      expect(out.route, VoiceRoute.card);
      expect(broker.pending, isEmpty);
      expect(filled, isEmpty);
    });

    test('the choice comes before the screen\'s commands', () async {
      final c = app();
      final filled = target(
        c,
        const InteractionRequest(
          id: 'ask-2',
          kind: InteractionKind.question,
          title: 'Cosa?',
          questions: [
            InteractionQuestion(
              header: 'Cosa',
              question: 'Cosa?',
              options: [
                InteractionOption(label: 'Compila'),
                InteractionOption(label: 'Aspetta'),
              ],
            ),
          ],
        ),
      );
      final out = await route(c, 'compila');
      expect(out.route, VoiceRoute.card);
      expect(filled.single.choices['Cosa?'], ['Compila']);
      expect(ran, isEmpty);
    });
  });
}
