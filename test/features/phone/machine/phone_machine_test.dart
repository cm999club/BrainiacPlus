import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_tab.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_trend.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Map<String, Object?> _cpu() => {
  'part': 'cpu',
  'title': 'Processore',
  'takenAt': '2026-11-15T18:00:00.000Z',
  'figures': {
    'gauges': [
      {'label': 'Carico', 'percent': 12.0, 'text': '12 %'},
    ],
    'facts': [
      {'label': 'Thread', 'value': '16'},
    ],
    'series': [
      {
        'label': 'Carico',
        'unit': '%',
        'values': [10.0, 12.0],
      },
    ],
  },
  'sections': [
    {
      'title': 'Adesso',
      'lines': ['Carico 12 %', 'Temperatura 58 °C'],
    },
    {'title': 'Processi più pesanti', 'lines': <String>[]},
  ],
};

Future<void> _pump(WidgetTester tester, FakeSessionClient client) async {
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        // Niente rilettura a tempo: un Timer periodico non lascia finire
        // pumpAndSettle. Il rinfresco si prova a parte.
        phoneMachinePollProvider.overrideWithValue(null),
      ],
      child: const MaterialApp(home: Scaffold(body: PhoneMachineTab())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('elenco delle quattro parti, ciascuna con il suo nome', (
    tester,
  ) async {
    final client = FakeSessionClient();
    await _pump(tester, client);
    for (final name in ['Processore', 'Memoria', 'Scheda grafica', 'Disco']) {
      expect(find.text(name), findsOneWidget);
    }
  });

  testWidgets('una parte: il PC legge machine.get e mostra le sezioni', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['machine.get'] = (_) async => _cpu();
    await _pump(tester, client);

    await tester.tap(find.byKey(const ValueKey('phone.machine.cpu')));
    await tester.pumpAndSettle();

    // La Home (sulla stessa lista di schede) può rileggere status.get dopo:
    // conta l'ultima machine.get.
    final machine = client.calls.where((c) => c.$1 == 'machine.get').last;
    expect(machine.$1, 'machine.get');
    expect(machine.$2, {'part': 'cpu'});
    // Barre, dati e grafico si vedono; il testo delle sezioni sta sotto
    // «Dettagli in testo», chiuso.
    expect(find.text('12 %'), findsWidgets);
    expect(find.text('Thread'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone.machine.spark.Carico')),
      findsOneWidget,
    );
    expect(find.text('Dettagli in testo'), findsOneWidget);
  });

  testWidgets('errore: il motivo e «Riprova» che rilegge la parte', (
    tester,
  ) async {
    final client = FakeSessionClient();
    var first = true;
    client.handlers['machine.get'] = (_) async {
      if (first) {
        first = false;
        throw const PhoneApiException('busy', 'Il computer è occupato.');
      }
      return _cpu();
    };
    await _pump(tester, client);

    await tester.tap(find.byKey(const ValueKey('phone.machine.cpu')));
    await tester.pumpAndSettle();
    expect(find.text('Il computer è occupato.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('phone.retry')));
    await tester.pumpAndSettle();
    expect(find.text('12 %'), findsWidgets);
  });

  testWidgets('scheda Macchina su 360 dp: le parti e una lettura entrano', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1560);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final client = FakeSessionClient();
    client.handlers['machine.get'] = (_) async => _cpu();
    await _pump(tester, client);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('phone.machine.cpu')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('12 %'), findsWidgets);
  });

  testWidgets('la lettura si rinfresca a tempo mentre la schermata è aperta', (
    tester,
  ) async {
    final client = FakeSessionClient();
    var reads = 0;
    client.handlers['machine.get'] = (_) async {
      reads++;
      return _cpu();
    };
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
          phoneMachinePollProvider.overrideWithValue(
            const Duration(seconds: 5),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: PhoneMachineReadingScreen(part: 'cpu', title: 'Processore'),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(reads, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(reads, 2);
    // Via la schermata: il Timer si ferma.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 10));
    expect(reads, 2);
  });

  testWidgets('computer con una versione vecchia: lo dice, il testo resta', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['machine.get'] = (_) async => {
      'part': 'cpu',
      'title': 'Processore',
      'takenAt': '2026-11-15T18:00:00.000Z',
      'sections': [
        {
          'title': 'Adesso',
          'lines': ['Carico 12 %'],
        },
      ],
    };
    await _pump(tester, client);
    await tester.tap(find.byKey(const ValueKey('phone.machine.cpu')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('phone.machine.oldComputer')),
      findsOneWidget,
    );
    expect(find.text('Dettagli in testo'), findsOneWidget);
  });

  testWidgets(
    'in secondo piano non si chiede niente al PC; al ritorno si riprende',
    (tester) async {
      final client = FakeSessionClient();
      var reads = 0;
      client.handlers['machine.get'] = (_) async {
        reads++;
        return _cpu();
      };
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(client),
            phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
            phoneMachinePollProvider.overrideWithValue(
              const Duration(seconds: 5),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: PhoneMachineReadingScreen(part: 'cpu', title: 'Processore'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(reads, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 15));
      expect(reads, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(reads, greaterThan(1));
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    },
  );

  group('andamento e parole degli anelli', () {
    test('la parola dipende dalla parte: il disco è spazio, non sforzo', () {
      expect(phoneLoadLevel('cpu', 30), 'calm');
      expect(phoneLoadLevel('cpu', 60), 'busy');
      expect(phoneLoadLevel('memory', 85), 'high');
      expect(phoneLoadLevel('disk', 71), 'roomy');
      expect(phoneLoadLevel('disk', 80), 'filling');
      expect(phoneLoadLevel('disk', 95), 'full');
    });

    test('la finestra dell\'andamento resta fra 0 e 100 e larga almeno 20', () {
      final (low, lowMax) = phoneTrendWindow([2, 3, 2]);
      expect(lowMax, 20);
      expect(low, everyElement(inInclusiveRange(0, 20)));
      final (high, highMax) = phoneTrendWindow([97, 99, 98]);
      expect(highMax, 20);
      expect(high.last, 18); // 98 nella finestra 80–100
      final (wide, wideMax) = phoneTrendWindow([0, 100]);
      expect(wideMax, 100);
      expect(wide, [0, 100]);
    });

    testWidgets('dopo due letture: andamento, parola e ora sotto il giudizio', (
      tester,
    ) async {
      final client = FakeSessionClient();
      var cpu = 20;
      client.handlers['status.get'] = (_) async => {
        'core': {'busy': false},
        'machine': {'cpu': cpu += 5, 'memory': 50, 'disk': 92},
      };
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(client),
            phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
            phoneMachinePollProvider.overrideWithValue(null),
            phoneVisibleTabProvider.overrideWith((_) => 2),
          ],
          child: const MaterialApp(home: Scaffold(body: PhoneMachineTab())),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('tranquillo'), findsWidgets);
      expect(find.text('quasi pieno'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone.machine.verdict.at')),
        findsOneWidget,
      );
      // Una lettura sola: ancora niente andamento.
      expect(
        find.byKey(const ValueKey('phone.machine.cpu.trend')),
        findsNothing,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PhoneMachineTab)),
      );
      container.invalidate(phoneStatusProvider);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('phone.machine.cpu.trend')),
        findsOneWidget,
      );
      expect(container.read(phoneMachineTrendProvider).of('cpu'), [25, 30]);
      expect(
        find.bySemanticsLabel(RegExp('Processore, 30 per cento, tranquillo')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}
