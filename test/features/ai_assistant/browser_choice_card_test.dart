import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  late BrowserChoiceStore store;
  late ChromeProfiles profiles;
  late InteractionBroker broker;
  final records = <InteractionRecord>[];

  setUp(() {
    home = Directory.systemTemp.createTempSync('browser_card');
    store = BrowserChoiceStore(home: home.path);
    profiles = ChromeProfiles(home: home.path);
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
    bool everydayReady = false,
    bool webviewReady = false,
  }) => resolveBrowserChoice(
    broker,
    projectPath: project,
    sessionKey: 'k',
    store: store,
    profiles: profiles,
    onRecord: records.add,
    everydayReady: everydayReady,
    webviewReady: webviewReady,
  );

  Future<void> pick(String label) async {
    await Future<void>.delayed(Duration.zero);
    final r = broker.pending.single;
    broker.answer(
      r.id,
      InteractionAnswer(
        choices: {
          kBrowserChoiceQuestion: [label],
        },
      ),
    );
  }

  test('il Chrome di tutti i giorni è pronto (fase 1.5)', () {
    expect(kEverydayChromeReady, isTrue);
  });

  test('con il Chrome di tutti i giorni spento: non lo offre', () {
    final labels = browserChoiceOptions(
      profiles.list(),
      everydayReady: false,
      webviewReady: false,
    ).map((r) => r.option.label);
    expect(labels, [
      'Chrome di BrainiacPlus: mario@gmail.com',
      'Chrome di BrainiacPlus: nuovo profilo',
    ]);
    expect(labels.where((l) => l.startsWith('Il tuo')), isEmpty);
  });

  test(
    'le righe con il Chrome di tutti i giorni pronto: un profilo per riga',
    () {
      final labels = browserChoiceOptions(
        profiles.list(),
        everydayReady: true,
        webviewReady: false,
      ).map((r) => r.option.label);
      expect(labels, [
        'Il tuo Chrome: Mario — mario@gmail.com (Chrome, Default)',
        'Il tuo Chrome: Lavoro — Mario@Gmail.com (Chrome, Profile 3)',
        'Il tuo Chrome: Ospite (Chrome, Profile 4)',
        'Chrome di BrainiacPlus: mario@gmail.com',
        'Chrome di BrainiacPlus: nuovo profilo',
      ]);
      expect(labels.toSet().length, labels.length);
    },
  );

  test('le tessere: tre gruppi, nomi corti, avatar dal profilo', () {
    final rows = browserChoiceOptions(
      [
        const ChromeProfile(
          flavor: ChromeFlavor.chrome,
          directory: 'Default',
          name: 'Mario',
          email: 'mario@gmail.com',
          accountName: 'Mario Rossi',
          picture: '/foto.png',
          color: 0xFF112233,
        ),
        const ChromeProfile(
          flavor: ChromeFlavor.chrome,
          directory: 'Profile 4',
          name: 'Ospite',
        ),
      ],
      everydayReady: true,
      webviewReady: true,
    );
    final o = [for (final r in rows) r.option];
    expect(o.map((e) => e.group), [
      'webview',
      'everyday',
      'everyday',
      'brainiac',
      'brainiac',
    ]);
    expect(browserChoiceGroups(rows).map((g) => g.id), [
      'webview',
      'everyday',
      'brainiac',
    ]);
    expect(o[0].mark, InteractionMark.brainiac);
    expect(
      (o[1].title, o[1].subtitle, o[1].image, o[1].person),
      ('Mario', 'mario@gmail.com', '/foto.png', true),
    );
    expect(o[2].subtitle, 'Chrome, Profile 4');
    // Il Chrome di BrainiacPlus dell'account porta il suo avatar.
    expect(
      (o[3].title, o[3].image, o[3].mark),
      ('Mario Rossi', '/foto.png', InteractionMark.brainiacChrome),
    );
    expect(o[4].person, isFalse);
    // Senza la finestra non c'è il suo gruppo.
    expect(
      browserChoiceGroups(
        browserChoiceOptions(const [], webviewReady: false),
      ).map((g) => g.id),
      ['brainiac'],
    );
  });

  test('la domanda porta i gruppi', () async {
    final future = resolve(webviewReady: true);
    await Future<void>.delayed(Duration.zero);
    final q = broker.pending.single.questions.single;
    expect(q.groups.map((g) => g.id), ['webview', 'brainiac']);
    broker.answer(
      broker.pending.single.id,
      const InteractionAnswer(skipped: true),
    );
    await future;
  });

  test(
    'scegliere un profilo del tuo Chrome lo salva per il progetto',
    () async {
      final future = resolve(everydayReady: true);
      await pick('Il tuo Chrome: Lavoro — Mario@Gmail.com (Chrome, Profile 3)');

      const expected = EverydayChrome(
        flavor: ChromeFlavor.chrome,
        directory: 'Profile 3',
      );
      expect(await future, expected);
      expect(store.read('/p'), expected);
      expect(records.single.outcome, contains('Lavoro'));
    },
  );

  test('la card è una domanda della chat giusta, senza testo libero', () async {
    final future = resolve(project: null);
    await Future<void>.delayed(Duration.zero);
    final r = broker.pending.single;
    expect(r.kind, InteractionKind.question);
    expect(r.sessionId, 'k');
    expect(r.title, kBrowserChoiceQuestion);
    expect(r.questions.single.allowText, isFalse);
    expect(r.detail, contains('chat libera'));
    broker.answer(r.id, const InteractionAnswer(skipped: true));
    await future;
  });

  test('Chrome di BrainiacPlus per account', () async {
    final future = resolve(project: null);
    await pick('Chrome di BrainiacPlus: mario@gmail.com');

    const expected = BrainiacChrome(profileId: 'mario-gmail-com');
    expect(await future, expected);
    expect(store.read(null), expected);
  });

  test('una scelta salvata non richiede la card', () async {
    store.write('/p', const BrainiacChrome(profileId: 'x'));
    expect(await resolve(), const BrainiacChrome(profileId: 'x'));
    expect(broker.pending, isEmpty);
  });

  test('saltata: Chrome di BrainiacPlus, senza salvare', () async {
    final future = resolve();
    await Future<void>.delayed(Duration.zero);
    broker.answer(
      broker.pending.single.id,
      const InteractionAnswer(skipped: true),
    );
    expect(await future, kBrowserFallbackChoice);
    expect(store.read('/p'), isNull);
  });

  test('run fermata (nessuna risposta): ripiego, senza salvare', () async {
    final future = resolve();
    await Future<void>.delayed(Duration.zero);
    broker.cancel(broker.pending.single.id);
    expect(await future, kBrowserFallbackChoice);
    expect(store.read('/p'), isNull);
  });

  test(
    'nessuna chat sullo schermo: niente card, il browser parte lo stesso',
    () async {
      broker.removeViewer();
      expect(await resolve(), kBrowserFallbackChoice);
      expect(broker.pending, isEmpty);
      expect(store.read('/p'), isNull);
    },
  );

  test('un\'etichetta sconosciuta non sceglie niente', () async {
    final future = resolve();
    await pick('Il tuo Chrome: inventato');
    expect(await future, kBrowserFallbackChoice);
    expect(store.read('/p'), isNull);
  });

  test('senza nessun Chrome resta il profilo nuovo', () {
    final rows = browserChoiceOptions(const [], webviewReady: false);
    expect(rows.single.choice, kBrowserFallbackChoice);
  });

  group('la finestra di BrainiacPlus (spec 2026-12-04)', () {
    test('è la prima riga dove c\'è, e manca dove non c\'è', () {
      final rows = browserChoiceOptions(
        profiles.list(),
        everydayReady: false,
        webviewReady: true,
      );
      expect(rows.first.option.label, kBrowserWebviewLabel);
      expect(rows.first.choice, const AppWebviewChoice());
      expect(
        browserChoiceOptions(
          profiles.list(),
          webviewReady: false,
        ).map((r) => r.choice),
        isNot(contains(const AppWebviewChoice())),
      );
    });

    test('sceglierla la salva, e si rilegge dal file', () async {
      final future = resolve(webviewReady: true);
      await pick(kBrowserWebviewLabel);
      expect(await future, const AppWebviewChoice());
      expect(store.read('/p'), const AppWebviewChoice());
      expect(
        BrowserChoice.fromJson(const AppWebviewChoice().toJson()),
        const AppWebviewChoice(),
      );
      // Salvata, vale anche dove la card non la offrirebbe: il collegamento
      // dice lui se c'è (solo Linux).
      expect(browserChoiceUsable(const AppWebviewChoice()), isTrue);
    });
  });

  test(
    'con il flag spento la card non offre il Chrome di tutti i giorni',
    () async {
      final future = resolve(project: null);
      await Future<void>.delayed(Duration.zero);
      final labels = broker.pending.single.questions.single.options.map(
        (o) => o.label,
      );
      expect(labels, [
        'Chrome di BrainiacPlus: mario@gmail.com',
        'Chrome di BrainiacPlus: nuovo profilo',
      ]);
      broker.answer(
        broker.pending.single.id,
        const InteractionAnswer(skipped: true),
      );
      await future;
    },
  );

  test(
    'con il flag spento scegliere il tuo Chrome non fa nulla: ripiego, senza salvare',
    () async {
      final future = resolve();
      await Future<void>.delayed(Duration.zero);
      broker.answer(
        broker.pending.single.id,
        const InteractionAnswer(
          choices: {
            kBrowserChoiceQuestion: [
              'Il tuo Chrome: Lavoro — Mario@Gmail.com (Chrome, Profile 3)',
            ],
          },
        ),
      );
      expect(await future, kBrowserFallbackChoice);
      expect(store.read('/p'), isNull);
    },
  );

  test('il BrainiacChrome salvato resta valido col flag spento', () async {
    store.write('/p', const BrainiacChrome(profileId: 'x'));
    expect(await resolve(), const BrainiacChrome(profileId: 'x'));
    expect(broker.pending, isEmpty);
  });

  test(
    'un Chrome di tutti i giorni salvato prima non è usabile: la card ricompare',
    () async {
      store.write(
        '/p',
        const EverydayChrome(flavor: ChromeFlavor.chrome, directory: 'Default'),
      );
      final future = resolve();
      await pick('Chrome di BrainiacPlus: mario@gmail.com');
      expect(await future, const BrainiacChrome(profileId: 'mario-gmail-com'));
      expect(
        store.read('/p'),
        const BrainiacChrome(profileId: 'mario-gmail-com'),
      );
    },
  );

  test(
    'switch dimentica la scelta: la card ricompare con le sole opzioni usabili',
    () async {
      final first = resolve();
      await pick('Chrome di BrainiacPlus: mario@gmail.com');
      await first;

      // Quello che fa «switch» in browser_tool: dimentica la scelta salvata.
      store.forget('/p');
      final again = resolve();
      await Future<void>.delayed(Duration.zero);
      final labels = broker.pending.single.questions.single.options.map(
        (o) => o.label,
      );
      expect(labels.where((l) => l.startsWith('Il tuo')), isEmpty);
      expect(labels, contains('Chrome di BrainiacPlus: nuovo profilo'));
      broker.answer(
        broker.pending.single.id,
        const InteractionAnswer(skipped: true),
      );
      expect(await again, kBrowserFallbackChoice);
    },
  );
}
