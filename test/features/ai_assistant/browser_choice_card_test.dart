import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un computer coi browser che il test decide.
class _Link extends EverydayLink {
  final Set<ChromeFlavor> here;
  const _Link([this.here = const {}]);

  @override
  Set<ChromeFlavor> installed() => here;
}

const _mario = EverydayChrome(
  flavor: ChromeFlavor.chrome,
  directory: 'Default',
);
const _lavoro = EverydayChrome(
  flavor: ChromeFlavor.chrome,
  directory: 'Profile 3',
);
const _lavoroLabel =
    'Il tuo Chrome: Lavoro — Mario@Gmail.com (Chrome, Profile 3)';

void main() {
  late Directory home;
  late BrowserChoiceStore store;
  late ChromeProfiles profiles;
  late InteractionBroker broker;
  final records = <InteractionRecord>[];

  setUp(() {
    home = Directory.systemTemp.createTempSync('browser_card');
    store = BrowserChoiceStore(home: home.path);
    profiles = ChromeProfiles(home: home.path, platform: 'linux');
    broker = InteractionBroker()..addViewer();
    records.clear();
    final f = File('${home.path}/.config/google-chrome/Local State');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
      jsonEncode({
        'profile': {
          'info_cache': {
            'Default': {'name': 'Mario', 'user_name': 'mario@gmail.com'},
            'Profile 3': {'name': 'Lavoro', 'user_name': 'Mario@Gmail.com'},
            'Profile 4': {'name': 'Ospite'},
          },
          'profiles_order': ['Default', 'Profile 3', 'Profile 4'],
        },
      }),
    );
  });
  tearDown(() {
    broker.dispose();
    home.deleteSync(recursive: true);
  });

  Future<BrowserChoice> resolve({
    String? project = '/p',
    ChromeProfiles? of,
    EverydayLink link = const _Link(),
  }) => resolveBrowserChoice(
    broker,
    projectPath: project,
    sessionKey: 'k',
    store: store,
    profiles: of ?? profiles,
    link: link,
    onRecord: records.add,
  );

  /// Nessun profilo: un Chrome mai aperto, o che non c'è.
  ChromeProfiles none() =>
      ChromeProfiles(home: '${home.path}/vuota', platform: 'linux');

  Future<void> reply(InteractionAnswer answer) async {
    await Future<void>.delayed(Duration.zero);
    broker.answer(broker.pending.single.id, answer);
  }

  Future<void> pick(String label) => reply(
    InteractionAnswer(
      choices: {
        kBrowserChoiceQuestion: [label],
      },
    ),
  );

  Matcher refuses(String words) => throwsA(
    isA<BrowserUnavailable>().having(
      (e) => e.message,
      'message',
      contains(words),
    ),
  );

  test('una riga per profilo del Chrome della persona, e nient\'altro', () {
    final rows = browserChoiceOptions(profiles.list());
    expect(rows.map((r) => r.option.label), [
      'Il tuo Chrome: Mario — mario@gmail.com (Chrome, Default)',
      _lavoroLabel,
      'Il tuo Chrome: Ospite (Chrome, Profile 4)',
    ]);
    expect(rows.map((r) => r.option.label).join(), isNot(contains('Brainiac')));
    expect(browserChoiceQuestion(rows).groups, [kBrowserGroupEveryday]);
  });

  test('le tessere: nomi corti, email, avatar dal profilo', () {
    final o = [
      for (final r in browserChoiceOptions(const [
        ChromeProfile(
          flavor: ChromeFlavor.chrome,
          directory: 'Default',
          name: 'Mario',
          email: 'mario@gmail.com',
          accountName: 'Mario Rossi',
          picture: '/foto.png',
          color: 0xFF112233,
        ),
        ChromeProfile(
          flavor: ChromeFlavor.chrome,
          directory: 'Profile 4',
          name: 'Ospite',
        ),
        ChromeProfile(
          flavor: ChromeFlavor.chromium,
          directory: 'Default',
          name: 'Prova',
          email: 'p@example.com',
        ),
      ]))
        r.option,
    ];
    expect(
      (o[0].title, o[0].subtitle, o[0].image, o[0].tint, o[0].person),
      ('Mario', 'mario@gmail.com', '/foto.png', 0xFF112233, true),
    );
    expect(o[1].subtitle, 'Chrome, Profile 4');
    // Chromium si nomina: il logo sulla tessera è lo stesso.
    expect(o[2].subtitle, 'p@example.com · Chromium');
  });

  test('Chrome installato e mai aperto: una riga che lo apre', () async {
    final future = resolve(
      of: none(),
      link: const _Link({ChromeFlavor.chrome}),
    );
    await pick('Il tuo Chrome');
    expect(await future, _mario);
  });

  test('scegliere un profilo lo salva per il progetto', () async {
    final future = resolve();
    await pick(_lavoroLabel);
    expect(await future, _lavoro);
    expect(store.read('/p'), _lavoro);
    expect(records.single.outcome, contains('Lavoro'));
  });

  test('la card è una domanda della chat giusta, senza testo libero', () async {
    final future = resolve(project: null);
    await Future<void>.delayed(Duration.zero);
    final r = broker.pending.single;
    expect(r.kind, InteractionKind.question);
    expect(r.sessionId, 'k');
    expect(r.title, kBrowserChoiceQuestion);
    expect(r.questions.single.allowText, isFalse);
    expect(r.detail, contains('chat libera'));
    await pick(_lavoroLabel);
    await future;
  });

  test('una scelta salvata non richiede la card', () async {
    store.write('/p', _lavoro);
    expect(await resolve(), _lavoro);
    expect(broker.pending, isEmpty);
  });

  // Chi aveva scelto un browser di BrainiacPlus prima del 2026-12-30 non deve
  // trovare un errore: richiede, e la scelta nuova prende il posto.
  for (final (name, old) in <(String, BrowserChoice)>[
    ('la finestra di BrainiacPlus', const AppWebviewChoice()),
    ('il Chrome di BrainiacPlus', const BrainiacChrome(profileId: 'x')),
    (
      'un profilo cancellato',
      const EverydayChrome(flavor: ChromeFlavor.chrome, directory: 'Profile 9'),
    ),
  ]) {
    test('$name salvato prima: la card richiede', () async {
      store.write('/p', old);
      final future = resolve();
      await pick(_lavoroLabel);
      expect(await future, _lavoro);
      expect(store.read('/p'), _lavoro);
    });
  }

  for (final (name, answer) in <(String, InteractionAnswer)>[
    ('saltata', const InteractionAnswer(skipped: true)),
    (
      'un\'etichetta sconosciuta',
      const InteractionAnswer(
        choices: {
          kBrowserChoiceQuestion: ['Il tuo Chrome: inventato'],
        },
      ),
    ),
  ]) {
    test('$name: non si apre niente e non si salva', () async {
      final check = expectLater(resolve(), refuses('non ha scelto'));
      await reply(answer);
      await check;
      expect(store.read('/p'), isNull);
    });
  }

  test('run fermata mentre aspetta: non si apre niente', () async {
    final check = expectLater(resolve(), refuses('non ha scelto'));
    await Future<void>.delayed(Duration.zero);
    broker.cancel(broker.pending.single.id);
    await check;
  });

  test('senza nessun Chrome: dice da dove si installa', () async {
    await expectLater(
      resolve(of: none()),
      refuses('https://www.google.com/chrome'),
    );
    expect(broker.pending, isEmpty);
  });

  group('la riserva, che la card non mostra', () {
    test('nessuna chat sullo schermo e nessuna scelta: niente card', () async {
      broker.removeViewer();
      expect(await resolve(), kBrowserFallbackChoice);
      expect(broker.pending, isEmpty);
      expect(store.read('/p'), isNull);
    });

    test('un profilo salvato vale anche senza chat sullo schermo', () async {
      broker.removeViewer();
      store.write('/p', _lavoro);
      expect(await resolve(), _lavoro);
    });

    test('tiene il Chrome di BrainiacPlus coi suoi accessi, se c\'era', () {
      expect(browserReserve(store, '/p'), kBrowserFallbackChoice);
      store.write('/p', const BrainiacChrome(profileId: 'x'));
      expect(browserReserve(store, '/p'), const BrainiacChrome(profileId: 'x'));
      store.write('/p', _lavoro);
      expect(browserReserve(store, '/p'), kBrowserFallbackChoice);
    });
  });
}
