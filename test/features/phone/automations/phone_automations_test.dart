import 'package:brainiac_plus/features/phone/automations/phone_automations_tab.dart';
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

Map<String, Object?> _one() => {
  'automations': [
    {
      'id': 'a1',
      'name': 'Riepilogo mattutino',
      'description': 'Ogni mattina.',
      'active': true,
      'status': 'scheduled',
      'cron': '0 8 * * *',
      'nextRun': '2026-11-16T08:00:00.000Z',
      'lastRun': null,
      'executionCount': 4,
      'successCount': 3,
      'failureCount': 1,
    },
  ],
};

Future<void> _pump(
  WidgetTester tester,
  FakeSessionClient client, {
  double physicalHeight = 2412,
}) async {
  tester.view.physicalSize = Size(1080, physicalHeight);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(home: Scaffold(body: PhoneAutomationsTab())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('elenco: nome, stato, orario, esiti; «mai» senza ultima', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => _one();
    await _pump(tester, client);

    expect(find.byKey(const ValueKey('phone.automation.a1')), findsOneWidget);
    expect(find.text('Riepilogo mattutino'), findsOneWidget);
    expect(find.text('Attiva'), findsOneWidget);
    expect(find.text('Ogni giorno alle 08:00'), findsOneWidget);
    expect(find.text('3 riuscite, 1 fallite'), findsOneWidget);
    expect(find.text('mai'), findsOneWidget);
    expect(client.calls.where((c) => c.$1 == 'automations.list').length, 1);
  });

  testWidgets('le attive stanno prima, quelle in pausa sotto', (tester) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {
      'automations': [
        {
          'id': 'pausa',
          'name': 'Vecchia',
          'active': false,
          'cron': '',
          'successCount': 0,
          'failureCount': 0,
        },
        {
          'id': 'attiva',
          'name': 'Nuova',
          'active': true,
          'cron': '0 8 * * *',
          'successCount': 2,
          'failureCount': 0,
        },
      ],
    };
    await _pump(tester, client);

    final active = tester.getCenter(
      find.byKey(const ValueKey('phone.automation.attiva')),
    );
    final paused = tester.getCenter(
      find.byKey(const ValueKey('phone.automation.pausa')),
    );
    expect(active.dy, lessThan(paused.dy));
  });

  testWidgets('nessuna attività: lo dice', (tester) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {'automations': []};
    await _pump(tester, client);
    expect(
      find.text('Nessuna attività pianificata sul computer.'),
      findsOneWidget,
    );
  });

  testWidgets('errore: il motivo e «Riprova» che rilegge l\'elenco', (
    tester,
  ) async {
    final client = FakeSessionClient();
    var first = true;
    client.handlers['automations.list'] = (_) async {
      if (first) {
        first = false;
        throw const PhoneApiException('busy', 'Il computer è occupato.');
      }
      return _one();
    };
    await _pump(tester, client);
    expect(find.text('Il computer è occupato.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.retry')));
    await tester.pumpAndSettle();
    expect(find.text('Riepilogo mattutino'), findsOneWidget);
  });

  testWidgets('riepilogo: attive, in pausa e prossima esecuzione', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {
      'automations': [
        ..._one()['automations'] as List,
        {
          'id': 'a2',
          'name': 'Backup',
          'description': '',
          'active': false,
          'status': 'paused',
          'cron': '30 2 * * 0',
          'nextRun': null,
          'lastRun': null,
          'executionCount': 0,
          'successCount': 0,
          'failureCount': 0,
        },
      ],
    };
    await _pump(tester, client);
    final summary = find.byKey(const ValueKey('phone.automations.summary'));
    expect(summary, findsOneWidget);
    expect(
      find.descendant(of: summary, matching: find.text('Attive')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summary, matching: find.text('In pausa')),
      findsOneWidget,
    );
  });

  testWidgets(
    'computer con una versione vecchia: dice di riavviarlo, non il nome del metodo',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['automations.list'] = (_) async {
        throw const PhoneApiException(
          'unknownMethod',
          'Il computer non conosce «automations.list».',
        );
      };
      await _pump(tester, client);
      expect(find.textContaining('Riavvialo sul computer'), findsOneWidget);
      expect(find.textContaining('non conosce'), findsNothing);
    },
  );

  testWidgets(
    'aperta prima della Progetti: apre la sessione, poi legge l\'elenco',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['automations.list'] = (_) async => _one();
      await _pump(tester, client);
      expect(client.connectCalls, greaterThan(0));
      expect(find.text('Riepilogo mattutino'), findsOneWidget);
    },
  );

  testWidgets('canCreate spento: Nuova attività è ferma e dice perché', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {
      'canCreate': false,
      'automations': <Object?>[],
    };
    await _pump(tester, client);

    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('phone.automations.new')),
    );
    expect(button.onPressed, isNull);
    expect(
      find.byKey(const ValueKey('phone.automations.cannot')),
      findsOneWidget,
    );
    expect(find.textContaining('«Può far lavorare l\'agente»'), findsOneWidget);
    expect(find.textContaining('trascina giù'), findsOneWidget);
    expect(find.textContaining('ricollega'), findsNothing);
    final disabledFg = button.style!.foregroundColor!.resolve({
      WidgetState.disabled,
    });
    final disabledBg = button.style!.backgroundColor!.resolve({
      WidgetState.disabled,
    });
    expect(disabledFg, Colors.white.withValues(alpha: 0.5));
    expect(disabledBg, Colors.white.withValues(alpha: 0.08));
  });

  testWidgets('canCreate acceso: Nuova attività si preme', (tester) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {
      'canCreate': true,
      'automations': <Object?>[],
    };
    await _pump(tester, client);

    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('phone.automations.new')),
    );
    expect(button.onPressed, isNotNull);
    expect(
      find.byKey(const ValueKey('phone.automations.cannot')),
      findsNothing,
    );
  });

  testWidgets(
    'attività che aspetta la conferma sul computer: Da confermare, non Attiva',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['automations.list'] = (_) async => {
        'canCreate': true,
        'automations': [
          {
            'id': 'tel',
            'name': 'Dal telefono',
            'active': true,
            'status': 'unconfirmed',
            'blocked': 'unconfirmed',
            'cron': '0 9 * * *',
            'nextRun': null,
            'successCount': 0,
            'failureCount': 0,
          },
        ],
      };
      await _pump(tester, client);

      expect(find.text('Da confermare'), findsOneWidget);
      expect(find.text('Attiva'), findsNothing);
      expect(
        find.text('Non parte finché non la confermi sul computer.'),
        findsOneWidget,
      );
      final summary = find.byKey(const ValueKey('phone.automations.summary'));
      expect(
        find.descendant(
          of: summary,
          matching: find.text('1 da confermare sul computer'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('canCreate assente: Nuova attività resta accesa', (tester) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {
      'automations': <Object?>[],
    };
    await _pump(tester, client);

    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('phone.automations.new')),
    );
    expect(button.onPressed, isNotNull);
    expect(
      find.byKey(const ValueKey('phone.automations.cannot')),
      findsNothing,
    );
  });

  testWidgets(
    'ordine e conteggi: attive, da confermare, in pausa, accese ma bloccate',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['automations.list'] = (_) async => {
        'canCreate': true,
        'automations': [
          {
            'id': 'pausa',
            'name': 'Ferma',
            'active': false,
            'cron': '',
            'successCount': 0,
            'failureCount': 0,
          },
          {
            'id': 'bloc',
            'name': 'Bloccata',
            'active': true,
            'blocked': 'autonomy',
            'cron': '',
            'successCount': 0,
            'failureCount': 0,
          },
          {
            'id': 'attiva',
            'name': 'Parte',
            'active': true,
            'cron': '0 8 * * *',
            'successCount': 0,
            'failureCount': 0,
          },
          {
            'id': 'attesa',
            'name': 'Da OK',
            'active': true,
            'blocked': 'unconfirmed',
            'cron': '0 9 * * *',
            'successCount': 0,
            'failureCount': 0,
          },
        ],
      };
      // Tutte e quattro in vista: la lista è pigra e taglia quelle fuori.
      await _pump(tester, client, physicalHeight: 6000);

      double y(String id) =>
          tester.getCenter(find.byKey(ValueKey('phone.automation.$id'))).dy;
      // Accese (in ordine d'elenco), poi da confermare, poi spente.
      expect(y('bloc'), lessThan(y('attiva')));
      expect(y('attiva'), lessThan(y('attesa')));
      expect(y('attesa'), lessThan(y('pausa')));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('phone.automation.bloc')),
          matching: find.text('Ferma'),
        ),
        findsOneWidget,
      );

      final summary = find.byKey(const ValueKey('phone.automations.summary'));
      // Attive come il PC: accese, anche la bloccata da autonomia.
      expect(
        find.descendant(of: summary, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: summary, matching: find.text('1')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: summary,
          matching: find.text('1 da confermare sul computer'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'tornata sulla scheda: rilegge il permesso e accende Nuova attività',
    (tester) async {
      final client = FakeSessionClient();
      var allowed = false;
      client.handlers['automations.list'] = (_) async => {
        'canCreate': allowed,
        'automations': <Object?>[],
      };
      await _pump(tester, client);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('phone.automations.new')),
            )
            .onPressed,
        isNull,
      );

      allowed = true;
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PhoneAutomationsTab)),
      );
      container.read(phoneAutomationsReopenedProvider.notifier).state++;
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('phone.automations.new')),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets('ripresa dell\'app: rilegge l\'elenco e il permesso', (
    tester,
  ) async {
    final client = FakeSessionClient();
    await _pump(tester, client);
    final before = client.calls.where((c) => c.$1 == 'automations.list').length;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(
      client.calls.where((c) => c.$1 == 'automations.list').length,
      greaterThan(before),
    );
  });

  testWidgets('«Metti in pausa» ferma l\'attività sul computer e lo dice', (
    tester,
  ) async {
    final client = FakeSessionClient();
    var stopped = false;
    client.handlers['automations.list'] = (_) async {
      final list = _one();
      final row = (list['automations']! as List).first as Map<String, Object?>;
      return {
        'canPause': true,
        'automations': [
          {
            ...row,
            if (stopped) 'active': false,
            if (stopped) 'status': 'paused',
          },
        ],
      };
    };
    client.handlers['automations.pause'] = (p) async {
      expect(p['id'], 'a1');
      stopped = true;
      return {'id': 'a1', 'paused': true};
    };
    await _pump(tester, client);

    final pause = find.byKey(const ValueKey('phone.automation.a1.pause'));
    expect(pause, findsOneWidget);
    await tester.tap(pause);
    await tester.pumpAndSettle();

    expect(
      find.text('«Riepilogo mattutino» è in pausa. Si riaccende dal computer.'),
      findsOneWidget,
    );
    // In pausa il pulsante non c'è più: riaccenderla si fa sul computer.
    expect(pause, findsNothing);
  });

  testWidgets('«Esegui ora» fa partire l\'attività sul computer e lo dice', (
    tester,
  ) async {
    final client = FakeSessionClient();
    var ran = false;
    client.handlers['automations.list'] = (_) async => {
      ..._one(),
      'canRun': true,
    };
    client.handlers['automations.run'] = (p) async {
      expect(p['id'], 'a1');
      ran = true;
      return {'id': 'a1', 'started': true};
    };
    await _pump(tester, client);

    final run = find.byKey(const ValueKey('phone.automation.a1.run'));
    expect(run, findsOneWidget);
    await tester.tap(run);
    await tester.pumpAndSettle();

    expect(ran, isTrue);
    expect(
      find.textContaining('«Riepilogo mattutino» è partita'),
      findsOneWidget,
    );
  });

  testWidgets('senza il permesso di eseguire: nessun «Esegui ora»', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => _one();
    await _pump(tester, client);
    expect(find.byKey(const ValueKey('phone.automation.a1.run')), findsNothing);
  });

  testWidgets('un computer che non permette la pausa: nessun pulsante', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => _one();
    await _pump(tester, client);
    expect(
      find.byKey(const ValueKey('phone.automation.a1.pause')),
      findsNothing,
    );
  });

  testWidgets(
    'ultima fallita, in corso, in pausa: ognuna lo dice; la barra degli esiti si vede',
    (tester) async {
      final client = FakeSessionClient();
      Map<String, Object?> row(
        String id,
        String status, {
        bool active = true,
      }) => {
        'id': id,
        'name': 'Attività $id',
        'active': active,
        'status': status,
        'cron': '0 8 * * *',
        'nextRun': active ? '2030-01-01T08:00:00.000Z' : null,
        'successCount': id == 'p' ? 0 : 3,
        'failureCount': id == 'p' ? 0 : 1,
      };
      client.handlers['automations.list'] = (_) async => {
        'automations': [
          row('f', 'failed'),
          row('r', 'running'),
          row('p', 'paused', active: false),
        ],
      };
      await _pump(tester, client, physicalHeight: 4000);

      expect(
        find.byKey(const ValueKey('phone.automation.f.failed')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('phone.automation.r.running')),
        findsOneWidget,
      );
      expect(
        find.text('ferma finché non la riaccendi sul computer'),
        findsOneWidget,
      );
      expect(find.text('ancora nessuna esecuzione'), findsOneWidget);
      // La barra ha la sua altezza: prima un ColoredBox senza figlio era alto 0.
      final bar = tester.getSize(
        find.byKey(const ValueKey('phone.automation.f.outcomes')),
      );
      expect(bar.height, 6);
      expect(
        find.byKey(const ValueKey('phone.automation.p.outcomes')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'le accese in ordine di partenza; il riepilogo nomina la prossima',
    (tester) async {
      final client = FakeSessionClient();
      Map<String, Object?> row(String id, String next) => {
        'id': id,
        'name': 'Attività $id',
        'active': true,
        'status': 'scheduled',
        'cron': '0 8 * * *',
        'nextRun': next,
      };
      client.handlers['automations.list'] = (_) async => {
        'automations': [
          row('tardi', '2030-01-03T08:00:00.000Z'),
          row('presto', '2030-01-01T08:00:00.000Z'),
        ],
      };
      await _pump(tester, client, physicalHeight: 4000);
      final early = tester.getTopLeft(
        find.byKey(const ValueKey('phone.automation.presto')),
      );
      final late = tester.getTopLeft(
        find.byKey(const ValueKey('phone.automation.tardi')),
      );
      expect(early.dy, lessThan(late.dy));
      expect(find.text('Prossima · Attività presto'), findsOneWidget);
    },
  );
}
