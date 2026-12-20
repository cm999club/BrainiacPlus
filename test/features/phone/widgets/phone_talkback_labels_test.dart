import 'package:brainiac_plus/features/phone/automations/phone_automations_tab.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_tab.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:brainiac_plus/features/phone/widgets/phone_link_hero.dart';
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

/// TalkBack legge ogni etichetta una volta: niente testo doppio, niente
/// numero ripetuto. Le etichette si cercano per intero, non per frammento.
void main() {
  testWidgets('il riepilogo: «Attive: 1» è detto una volta, per intero', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final client = FakeSessionClient();
    client.handlers['automations.list'] = (_) async => {
      'automations': [
        {
          'id': 'a1',
          'name': 'Riepilogo',
          'active': true,
          'cron': '0 8 * * *',
          'successCount': 0,
          'failureCount': 0,
        },
      ],
    };
    tester.view.physicalSize = const Size(1080, 2412);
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

    expect(find.bySemanticsLabel('Attive: 1'), findsOneWidget);
    handle.dispose();
  });

  testWidgets(
    'la scheda di un\'attività dice nome e stato, e le sue righe una volta',
    (tester) async {
      final handle = tester.ensureSemantics();
      final client = FakeSessionClient();
      client.handlers['automations.list'] = (_) async => {
        'automations': [
          {
            'id': 'a1',
            'name': 'Riepilogo',
            'active': true,
            'cron': '0 8 * * *',
            'successCount': 3,
            'failureCount': 1,
          },
        ],
      };
      tester.view.physicalSize = const Size(1080, 2412);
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

      // L'etichetta intera, senza a capo: ogni riga detta una volta sola.
      final label = tester
          .getSemantics(find.byKey(const ValueKey('phone.automation.a1')))
          .label;
      expect(
        label,
        'Riepilogo, Attiva. Orario ogni giorno alle 08:00. Prossima nessuna. Ultima mai. '
        '3 riuscite, 1 fallite',
      );
      expect(label.contains('\n'), isFalse);
      handle.dispose();
    },
  );

  testWidgets('il collegamento: il titolo e il motivo una volta, «Riprova» '
      'ancora premibile', (tester) async {
    final handle = tester.ensureSemantics();
    var retried = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PhoneLinkHero(
            connected: false,
            reason: 'Il computer non risponde.',
            onRetry: () => retried++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsLabel(
        'Non collegato al computer. Il computer non risponde.',
      ),
      findsOneWidget,
    );
    // Il pulsante si preme dalla semantica, come fa TalkBack.
    tester.semantics.tap(find.semantics.byLabel('Riprova'));
    expect(retried, 1);
    // Il motivo è un annuncio vivo, con titolo e dettaglio in un solo nodo.
    expect(
      tester.getSemantics(
        find.bySemanticsLabel(
          'Non collegato al computer. Il computer non risponde.',
        ),
      ),
      isSemantics(
        label: 'Non collegato al computer. Il computer non risponde.',
        isLiveRegion: true,
      ),
    );
    handle.dispose();
  });

  testWidgets(
    'la scheda di un\'attività non ancora confermata dice perché non parte',
    (tester) async {
      final handle = tester.ensureSemantics();
      final client = FakeSessionClient();
      client.handlers['automations.list'] = (_) async => {
        'canCreate': true,
        'automations': [
          {
            'id': 'tel',
            'name': 'Dal telefono',
            'active': true,
            'blocked': 'unconfirmed',
            'status': 'unconfirmed',
            'cron': '0 9 * * *',
            'successCount': 0,
            'failureCount': 0,
          },
        ],
      };
      tester.view.physicalSize = const Size(1080, 2412);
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

      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('phone.automation.tel')))
            .label,
        'Dal telefono, Da confermare. Non parte finché non la confermi sul computer. '
        'Orario ogni giorno alle 09:00. Prossima nessuna. Ultima mai. 0 riuscite, 0 fallite',
      );
      handle.dispose();
    },
  );

  testWidgets('una barra del Macchina dice «Nome: valore» per intero', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final client = FakeSessionClient();
    client.handlers['machine.get'] = (_) async => {
      'part': 'cpu',
      'title': 'Processore',
      'takenAt': '2026-11-15T18:00:00.000Z',
      'figures': {
        'gauges': [
          {'label': 'Carico', 'percent': 12.0, 'text': '12 %'},
          {'label': 'Memoria', 'percent': 40.0, 'text': '40 %'},
        ],
        'facts': <Object?>[],
        'series': <Object?>[],
      },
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
        ],
        child: const MaterialApp(home: Scaffold(body: PhoneMachineTab())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('phone.machine.cpu')));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Memoria: 40 %'), findsOneWidget);
    handle.dispose();
  });
}
