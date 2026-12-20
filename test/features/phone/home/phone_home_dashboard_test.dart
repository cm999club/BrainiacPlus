import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';

FakeSessionClient _client() {
  final client = FakeSessionClient();
  client.handlers['status.get'] = (_) async => {
    'core': {'busy': true, 'project': '/work/rete7'},
    'agents': [
      {
        'id': 'a1',
        'status': 'running',
        'prompt': 'Sistema il login',
        'project': '/work/rete7',
        'steps': 3,
        'subagents': [
          {'title': 'Analizza', 'status': 'running'},
        ],
      },
    ],
    'services': [
      {'name': 'Motore principale', 'up': true},
      {'name': 'Riserva', 'up': false},
    ],
    'machine': {'cpu': 42, 'memory': 67},
    'engine': {'busy': true, 'model': 'qwen3.8-27b', 'tokensPerSecond': 67.3},
    'errors': [
      {
        'at': '2026-11-16T10:00:00.000Z',
        'where': 'Compito dell\'agente',
        'project': '/work/sito',
        'text': 'Il motore non ha risposto',
      },
    ],
  };
  return client;
}

void main() {
  testWidgets('Home: Core, agenti con sottoagenti, servizi, macchina, errori', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1560);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneSessionClientProvider.overrideWithValue(_client())],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PhoneHomeDashboard()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Sta lavorando su rete7.'), findsOneWidget);
    expect(find.text('Agenti in esecuzione: 1'), findsOneWidget);
    expect(find.textContaining('Sistema il login'), findsOneWidget);
    expect(find.text('Analizza (in corso)'), findsOneWidget);
    expect(find.text('Motore principale: attivo'), findsOneWidget);
    expect(find.text('Riserva: non risponde'), findsOneWidget);
    expect(find.text('Processore'), findsOneWidget);
    expect(
      find.text('Elabora adesso · qwen3.8-27b · 67.3 token/s'),
      findsOneWidget,
    );
    expect(find.textContaining('Il motore non ha risposto'), findsOneWidget);
  });

  testWidgets('Home senza errori e senza agenti: lo dice', (tester) async {
    final client = FakeSessionClient();
    client.handlers['status.get'] = (_) async => {
      'core': {'busy': false},
      'agents': [],
      'services': [],
      'machine': {},
      'errors': [],
    };
    tester.view.physicalSize = const Size(720, 1560);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneSessionClientProvider.overrideWithValue(client)],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PhoneHomeDashboard()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Fermo. Pronto ad ascoltarti.'), findsOneWidget);
    expect(find.text('Nessun errore recente.'), findsOneWidget);
    expect(find.text('Nessun compito in corso.'), findsOneWidget);
  });

  testWidgets(
    'Motore: se il principale non risponde lo dice; da fermo niente velocità',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['status.get'] = (_) async => {
        'core': {'busy': false},
        'agents': [],
        'services': [
          {'name': 'Motore principale', 'up': false},
        ],
        'machine': {},
        'errors': [],
        'engine': {
          'busy': false,
          'model': 'qwen3.8-27b',
          'tokensPerSecond': 67.3,
        },
      };
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [phoneSessionClientProvider.overrideWithValue(client)],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: PhoneHomeDashboard()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Non risponde · qwen3.8-27b'), findsOneWidget);
      expect(find.textContaining('token/s'), findsNothing);
    },
  );

  testWidgets(
    'Motore: il principale giù ma una risposta in corso (riserva o cloud) '
    'non si dice «Non risponde»',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['status.get'] = (_) async => {
        'core': {'busy': true},
        'agents': [],
        'services': [
          {'name': 'Motore principale', 'up': false},
        ],
        'machine': {},
        'errors': [],
        'engine': {
          'busy': true,
          'model': 'qwen3.8-27b',
          'tokensPerSecond': 41.2,
        },
      };
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [phoneSessionClientProvider.overrideWithValue(client)],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: PhoneHomeDashboard()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Non risponde'), findsNothing);
      expect(
        find.text('Elabora adesso · qwen3.8-27b · 41.2 token/s'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'computer spento: la Home non forza una riconnessione ogni dieci secondi',
    (tester) async {
      final client = FakeSessionClient()..up = false;
      client.handlers['status.get'] = (_) async => {
        'core': {'busy': false},
      };
      final container = ProviderContainer(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(
            FakeStore(
              const SavedPairing(
                host: '192.168.0.103',
                port: 9465,
                name: 'Pixel',
                deviceId: '7f3a9c1e',
                token: 'tok',
                tokenHosts: ['192.168.0.103:9465'],
                fingerprint: 'fp',
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      // Il primo collegamento lo apre la shell; la Home lo guarda.
      await container.read(phoneLinkProvider.notifier).refresh();
      expect(client.connectCalls, 1);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: PhoneHomeDashboard()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 35));

      // Il client riprova da solo, col suo attesa crescente: la Home non si
      // mette in mezzo, o l'attesa torna a zero a ogni giro.
      expect(client.connectCalls, 1);
      // Ancora nessuna lettura: le schede aspettano il collegamento, senza
      // un errore «non raggiungibile» mentre il telefono riprova.
      expect(
        find.byKey(const ValueKey('phone.home.waitingLink')),
        findsOneWidget,
      );
      expect(find.textContaining('non è raggiungibile'), findsNothing);
      expect(
        find.text(
          'I dati del computer arrivano appena il telefono si collega.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('caduta del collegamento: la lettura non resta come viva; il '
      'ritorno la rilegge', (tester) async {
    final client = FakeSessionClient();
    client.handlers['status.get'] = (_) async => {
      'core': {'busy': true},
    };
    final container = ProviderContainer(
      overrides: [phoneSessionClientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PhoneHomeDashboard()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Il collegamento va su (la Home lo vede cambiare), poi cade.
    client.setUp(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sta lavorando.'), findsOneWidget);
    final reads = client.calls.where((c) => c.$1 == 'status.get').length;

    client.setUp(false);
    await tester.pumpAndSettle();
    // Le schede restano, con la riga del dato vecchio: niente errore al posto.
    expect(find.byKey(const ValueKey('phone.home.core')), findsOneWidget);
    expect(find.textContaining('Non aggiornato'), findsOneWidget);
    expect(find.text('Il computer non è raggiungibile.'), findsNothing);

    client.setUp(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      client.calls.where((c) => c.$1 == 'status.get').length,
      greaterThan(reads + 1),
    );
  });

  testWidgets('una caduta breve non riporta lo scorrimento in cima', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['status.get'] = (_) async => {
      'core': {'busy': true},
      'agents': [
        for (var i = 0; i < 12; i++)
          {'id': 'a$i', 'status': 'queued', 'prompt': 'compito $i', 'steps': 0},
      ],
    };
    final container = ProviderContainer(
      overrides: [phoneSessionClientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    final scroll = ScrollController();
    tester.view.physicalSize = const Size(720, 900);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: const PhoneHomeDashboard(),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    client.setUp(true);
    await tester.pump(const Duration(milliseconds: 300));
    scroll.jumpTo(120);
    await tester.pump();
    final before = scroll.offset;

    client.setUp(false);
    await tester.pumpAndSettle();
    client.setUp(true);
    await tester.pumpAndSettle();

    expect(scroll.offset, before);
    expect(find.byKey(const ValueKey('phone.home.core')), findsOneWidget);
  });

  testWidgets(
    'un compito che aspetta la persona si dice «Serve te», non in coda',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['status.get'] = (_) async => {
        'core': {'busy': false},
        'agents': [
          {
            'id': 'w1',
            'status': 'needsInput',
            'prompt': 'Quale cartella usare',
            'steps': 2,
            'subagents': <Object?>[],
          },
        ],
      };
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [phoneSessionClientProvider.overrideWithValue(client)],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: PhoneHomeDashboard()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Serve te · Quale cartella usare'), findsOneWidget);
      expect(find.textContaining('In coda'), findsNothing);
      // Non è in esecuzione: il conto resta quello dei compiti che girano.
      expect(find.text('Agenti in esecuzione: 0'), findsOneWidget);
    },
  );

  testWidgets(
    'un compito senza testo che aspetta la persona: lo dice lo stesso',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['status.get'] = (_) async => {
        'core': {'busy': false},
        'agents': [
          {'id': 'w2', 'status': 'needsInput', 'prompt': '', 'steps': 0},
        ],
      };
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [phoneSessionClientProvider.overrideWithValue(client)],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: PhoneHomeDashboard()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Senza prompt (il computer non lo manda) si dice solo che aspetta te.
      expect(find.text('Serve te'), findsOneWidget);
    },
  );

  testWidgets('Home: le domande dell\'agente in tutte le chat, in cima', (
    tester,
  ) async {
    final client = _questionsClient();
    await _pumpHome(tester, client);

    expect(find.byKey(const ValueKey('phone.home.questions')), findsOneWidget);
    expect(find.text('2 domande per te'), findsOneWidget);
    expect(find.text('Quale palette per il logo?'), findsOneWidget);
    expect(find.text('rete7 · Logo nuovo · rispondi da qui'), findsOneWidget);
    expect(find.text('Eseguire rm -rf build?'), findsOneWidget);
    expect(find.text('Chat libere · si decide sul computer'), findsOneWidget);
    expect(find.text('Orfana'), findsNothing);
    // La sezione sta prima del Core.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('phone.home.questions'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('phone.home.core'))).dy,
      ),
    );
  });

  testWidgets('Home: una card chiusa sul computer sparisce dalle domande', (
    tester,
  ) async {
    final client = _questionsClient();
    await _pumpHome(tester, client);
    expect(find.text('2 domande per te'), findsOneWidget);

    client.handlers['interactions.list'] = (_) async => {
      'canAnswer': true,
      'interactions': [],
    };
    client.push('interaction.changed', {});
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('phone.home.questions')), findsNothing);
  });

  testWidgets('Home: senza il permesso le domande si leggono soltanto', (
    tester,
  ) async {
    final client = _questionsClient();
    final list = client.handlers['interactions.list']!;
    client.handlers['interactions.list'] = (p) async => {
      ...await list(p),
      'canAnswer': false,
    };
    await _pumpHome(tester, client);
    expect(
      find.text('rete7 · Logo nuovo · si decide sul computer'),
      findsOneWidget,
    );
  });
}

FakeSessionClient _questionsClient() {
  final client = FakeSessionClient();
  client.handlers['status.get'] = (_) async => {
    'core': {'busy': false},
    'agents': [],
    'services': [],
    'machine': {},
    'errors': [],
  };
  client.handlers['interactions.list'] = (_) async => {
    'canAnswer': true,
    'interactions': [
      {
        'id': 'q1',
        'kind': 'question',
        'title': 'Quale palette per il logo?',
        'project': '/work/rete7',
        'sessionId': 's1',
        'questions': [
          {
            'header': 'Palette',
            'question': 'Quale palette?',
            'options': [
              {'label': 'Neon'},
              {'label': 'Pastello'},
            ],
            'multiSelect': false,
            'allowText': false,
          },
        ],
      },
      {
        'id': 'a1',
        'kind': 'approval',
        'title': 'Eseguire rm -rf build?',
        'project': null,
        'sessionId': 's9',
        'waiting': 'computer',
      },
      // Una card senza chat non ha dove aprirsi: non entra.
      {'id': 'x', 'kind': 'question', 'title': 'Orfana', 'questions': []},
    ],
  };
  client.handlers['chats.list'] = (params) async => {
    'sessions': [
      if (params['project'] == '/work/rete7')
        {'id': 's1', 'title': 'Logo nuovo'},
    ],
  };
  return client;
}

Future<void> _pumpHome(WidgetTester tester, FakeSessionClient client) async {
  tester.view.physicalSize = const Size(720, 1560);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [phoneSessionClientProvider.overrideWithValue(client)],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: PhoneHomeDashboard()),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}
