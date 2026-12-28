import 'package:brainiac_plus/features/phone/models/phone_models_screen.dart';
import 'package:brainiac_plus/features/phone/models/phone_models_state.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';
import 'phone_models_fixture.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

ValueKey<String> _k(String id) => ValueKey('phone.models.$id');

void main() {
  late FakeSessionClient client;
  late Map<String, Object?> answer;

  setUp(() {
    client = FakeSessionClient();
    answer = modelsFixture();
    client.handlers['models.get'] = (_) async => answer;
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 3600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
          phoneModelsPollProvider.overrideWithValue((_) => null),
        ],
        child: const MaterialApp(home: PhoneModelsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<(String, Map<String, Object?>)> asked() => [
    for (final c in client.calls)
      if (c.$1.startsWith('engine.') ||
          (c.$1.startsWith('models.') && c.$1 != 'models.get'))
        c,
  ];

  test('la fixture del protocollo si legge come sull\'iPhone', () {
    final expected = modelsFixtureFile()['expect'] as Map;
    final s = PhoneModelsState.fromJson(answer);
    expect([for (final e in s.engines) e.id], expected['engineIds']);
    expect(s.engines.singleWhere((e) => e.inUse).id, expected['inUse']);
    expect([for (final m in s.models) m.name], expected['modelNames']);
    expect([
      for (final m in s.models)
        if (m.canDelete) m.name,
    ], expected['deletable']);
    expect([for (final m in s.toDownload) m.name], expected['toDownload']);
    expect(s.canUseAsReserve, isTrue);
    expect(s.isMoving, isFalse);
  });

  test('una risposta vuota o rovinata non fa cadere niente', () {
    final s = PhoneModelsState.fromJson({
      'engines': 'no',
      'ollama': 3,
      'download': {'done': 4},
      'last': {'ok': true},
    });
    expect(s.engines, isEmpty);
    expect(s.download, isNull);
    expect(s.last, isNull);
    expect(s.canManage, isFalse);
  });

  testWidgets('cambiare motore: chiede conferma se interrompe del lavoro', (
    tester,
  ) async {
    client.handlers['engine.use'] = (p) async => p['force'] == true
        ? {'accepted': true}
        : throw const PhoneApiException('working', 'Sta lavorando: rete7.');
    await open(tester);
    await tester.tap(find.byKey(_k('use.ds4')));
    await tester.pumpAndSettle();
    expect(find.text('Sta lavorando: rete7.'), findsOneWidget);
    expect(asked(), hasLength(1));

    await tester.tap(find.byKey(_k('confirm')));
    await tester.pumpAndSettle();
    expect(asked().last.$1, 'engine.use');
    expect(asked().last.$2, {'engine': 'ds4', 'force': true});
  });

  testWidgets('«Annulla» alla conferma: niente force', (tester) async {
    client.handlers['engine.stop'] = (_) async =>
        throw const PhoneApiException('working', 'Sta lavorando.');
    await open(tester);
    await tester.tap(find.byKey(_k('power.llamacpp')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(asked().single.$1, 'engine.stop');
    expect(asked().single.$2, {'engine': 'llamacpp'});
  });

  testWidgets('eliminare un modello passa dalla conferma', (tester) async {
    client.handlers['models.delete'] = (_) async => {'accepted': true};
    await open(tester);
    await tester.tap(find.byKey(_k('actions.gemma3:4b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_k('do.delete')));
    await tester.pumpAndSettle();
    expect(asked(), isEmpty);
    expect(find.textContaining('Libera 3,0 GB'), findsOneWidget);
    await tester.tap(find.byKey(_k('confirm')));
    await tester.pumpAndSettle();
    expect(asked().single.$1, 'models.delete');
    expect(asked().single.$2, {'model': 'gemma3:4b'});
  });

  testWidgets('un modello in uso non si elimina, uno che vede le immagini si '
      'può scegliere per leggerle', (tester) async {
    client.handlers['models.use'] = (_) async => {'accepted': true};
    await open(tester);
    await tester.tap(find.byKey(_k('actions.qwen3:8b')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ListTile>(find.byKey(_k('do.delete'))).enabled,
      isFalse,
    );
    expect(find.byKey(_k('do.images')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(_k('actions.gemma3:4b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_k('do.images')));
    await tester.pumpAndSettle();
    expect(asked().single.$1, 'models.use');
    expect(asked().single.$2, {'model': 'gemma3:4b', 'role': 'images'});
  });

  testWidgets('senza il permesso si guarda soltanto', (tester) async {
    answer = {...answer, 'canManage': false};
    await open(tester);
    expect(find.byKey(_k('readOnly')), findsOneWidget);
    expect(find.byKey(_k('use.ds4')), findsNothing);
    expect(find.byKey(_k('actions.gemma3:4b')), findsNothing);
    expect(find.byKey(_k('name')), findsNothing);
    final download = tester.widget<IconButton>(
      find.byKey(_k('suggest.llama3.2:3b')),
    );
    expect(download.onPressed, isNull);
  });

  testWidgets('l\'esito di prima non si mostra, quello nuovo sì', (
    tester,
  ) async {
    answer = {
      ...answer,
      'last': {'id': 4, 'ok': true, 'text': 'Vecchio esito'},
    };
    client.handlers['engine.start'] = (_) async {
      answer = {
        ...answer,
        'last': {'id': 5, 'ok': false, 'text': 'La scheda è piena'},
      };
      return {'accepted': true};
    };
    await open(tester);
    expect(find.text('Vecchio esito'), findsNothing);
    await tester.tap(find.byKey(_k('power.ds4')));
    await tester.pumpAndSettle();
    expect(find.text('La scheda è piena'), findsOneWidget);
  });

  testWidgets('scaricare per nome: un rifiuto lascia il nome nel campo', (
    tester,
  ) async {
    client.handlers['models.download'] = (_) async =>
        throw const PhoneApiException('badModel', 'Non è un nome.');
    await open(tester);
    await tester.enterText(find.byKey(_k('name')), 'qwen 3');
    await tester.pump();
    await tester.tap(find.byKey(_k('download')));
    await tester.pumpAndSettle();
    expect(find.text('Non è un nome.'), findsOneWidget);
    expect(find.text('qwen 3'), findsOneWidget);
  });

  testWidgets('un computer più vecchio: si dice di aggiornarlo', (
    tester,
  ) async {
    client.handlers.remove('models.get');
    await open(tester);
    expect(find.textContaining('aggiorna BrainiacPlus'), findsOneWidget);
  });
}
