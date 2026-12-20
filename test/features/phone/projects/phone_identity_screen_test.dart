import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_identity_screen.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_fakes.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Future<void> _pump(WidgetTester tester, FakeSessionClient client) async {
  tester.view.physicalSize = const Size(720, 1560);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(
        home: PhoneIdentityScreen(project: '/work/rete7', projectName: 'rete7'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'identità: nome, colori e font come il PC li ha, senza modifica',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['project.identity'] = (_) async => {
        'identity': {
          'name': 'Palestra Pro',
          'tagline': 'Iscritti, abbonamenti',
          'primary': '#6366F1',
          'schemes': 'both',
          'colors': {
            'background': {'light': '#FFFFFF', 'dark': '#0B0B12'},
            'surface': {'light': '#F5F5FA', 'dark': '#15151F'},
            'text': {'light': '#111111', 'dark': '#F5F5FA'},
          },
          'fonts': {'display': 'Inter'},
          'logo': {'png': false, 'svg': false},
        },
      };
      await _pump(tester, client);

      expect(find.text('Palestra Pro'), findsOneWidget);
      expect(find.text('Iscritti, abbonamenti'), findsOneWidget);
      expect(find.text('Primario'), findsOneWidget);
      expect(find.text('#6366F1'), findsOneWidget);
      expect(find.text('Titoli · Inter'), findsOneWidget);
      expect(find.text('Testo · non scelto'), findsOneWidget);
      expect(find.text('Nessun logo per questo progetto.'), findsOneWidget);
      // Sola lettura: nessun campo da modificare.
      expect(find.byType(TextField), findsNothing);
    },
  );

  testWidgets('senza identità: si dice dove crearla', (tester) async {
    final client = FakeSessionClient();
    client.handlers['project.identity'] = (_) async => {'identity': null};
    await _pump(tester, client);
    expect(find.textContaining('non ha ancora un\'identità'), findsOneWidget);
  });

  testWidgets('logo PNG: si mostra come immagine', (tester) async {
    final client = FakeSessionClient();
    client.handlers['project.identity'] = (_) async => {
      'identity': {
        'name': 'Palestra Pro',
        'primary': '#6366F1',
        'logo': {'png': true, 'svg': false},
      },
    };
    client.handlers['project.logo'] = (_) async => {
      'logo': {
        'contentType': 'image/png',
        'width': 1,
        'height': 1,
        'base64':
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      },
    };
    await _pump(tester, client);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('logo oltre il tetto: il telefono dice perché non lo mostra', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['project.identity'] = (_) async => {
      'identity': {
        'name': 'Palestra Pro',
        'primary': '#6366F1',
        'logo': {'png': true, 'svg': false},
      },
    };
    client.handlers['project.logo'] = (_) async => {
      'logo': null,
      'tooLarge': true,
    };
    await _pump(tester, client);
    expect(
      find.textContaining('troppo grande per il telefono'),
      findsOneWidget,
    );
  });

  testWidgets(
    'logo con base64 rotto o proporzione nulla: nessun crash, una nota',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['project.identity'] = (_) async => {
        'identity': {
          'name': 'Palestra Pro',
          'primary': '#6366F1',
          'logo': {'png': true, 'svg': false},
        },
      };
      client.handlers['project.logo'] = (_) async => {
        'logo': {
          'contentType': 'image/png',
          'width': 0,
          'height': 0,
          'base64': '!!!',
        },
      };
      await _pump(tester, client);
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining('si vede sul computer'), findsOneWidget);
    },
  );
}
