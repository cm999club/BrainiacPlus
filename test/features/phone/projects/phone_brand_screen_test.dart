import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_brand_screen.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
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

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

Future<void> _pump(WidgetTester tester, FakeSessionClient client) async {
  tester.view.physicalSize = const Size(780, 3200);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(
        home: PhoneBrandScreen(project: '/work/rete7', projectName: 'rete7'),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Il computer finto: tiene il brand della fixture e ci scrive sopra quello
/// che il telefono manda, come fa quello vero (campo per campo).
class _Computer {
  _Computer({bool canEdit = true}) {
    final fixture =
        jsonDecode(
              File(
                'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/'
                'session_project_brand.json',
              ).readAsStringSync(),
            )
            as Map;
    data = {
      ...((fixture['message'] as Map)['result'] as Map).cast<String, Object?>(),
      'canEdit': canEdit,
    };
    client.handlers['project.brand'] = (_) async => {...data};
    client.handlers['project.brand.image'] = (_) async => {
      'image': {
        'contentType': 'image/png',
        'width': 1,
        'height': 1,
        'base64': _png,
      },
    };
    client.handlers['project.brand.set'] = (p) async {
      sets.add((p['set'] as Map).cast());
      final f = failure;
      if (f != null) {
        failure = null;
        throw f;
      }
      if (p['rev'] != data['rev']) {
        throw const PhoneApiException('changed', 'cambiato');
      }
      put((p['set'] as Map).cast());
      return {...data};
    };
  }

  final client = FakeSessionClient();
  late Map<String, Object?> data;
  final sets = <Map<String, Object?>>[];
  PhoneApiException? failure;
  var _n = 0;

  Map get identity => data['identity'] as Map;

  void put(Map<String, Object?> changes) => data = {
    ...data,
    'identity': {...identity, ...changes},
    'rev': 'rev${_n++}',
  };
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _saved(WidgetTester tester) async {
  await tester.pump(PhoneBrandScreen.saveDelay);
  await _settle(tester);
}

void main() {
  testWidgets('si apre sul brand, e una modifica si salva da sé', (
    tester,
  ) async {
    final pc = _Computer();
    await _pump(tester, pc.client);
    expect(find.text('Palestra Pro'), findsWidgets);
    expect(find.text('Tutto salvato'), findsOneWidget);
    expect(_key('phone.brand.undo'), findsNothing);

    await tester.enterText(_key('phone-brand-name'), 'Palestra Max');
    await tester.pump();
    expect(find.text('Salvo…'), findsOneWidget);
    expect(pc.sets, isEmpty);
    await _saved(tester);
    expect(pc.sets, [
      {'name': 'Palestra Max'},
    ]);
    expect(find.text('Tutto salvato'), findsOneWidget);

    await tester.tap(_key('phone.brand.undo'));
    await _settle(tester);
    expect(pc.identity['name'], 'Palestra Pro');
    expect(
      tester.widget<TextField>(_key('phone-brand-name')).controller!.text,
      'Palestra Pro',
    );
    expect(_key('phone.brand.undo'), findsNothing);
  });

  testWidgets('senza nome non si salva, e lo dice', (tester) async {
    final pc = _Computer();
    await _pump(tester, pc.client);
    await tester.enterText(_key('phone-brand-name'), ' ');
    await _saved(tester);
    expect(pc.sets, isEmpty);
    expect(find.text('Tutto salvato'), findsNothing);
  });

  testWidgets('i temi e una coppia di caratteri con un tocco', (tester) async {
    final pc = _Computer();
    await _pump(tester, pc.client);
    await tester.tap(_key('phone.brand.colors'));
    await _settle(tester);
    await tester.ensureVisible(_key('phone.brand.scheme.dark'));
    await _settle(tester);
    await tester.tap(_key('phone.brand.scheme.dark'));
    await _saved(tester);
    expect(pc.sets.single, {'schemes': 'dark'});

    await tester.tap(_key('phone.brand.fonts'));
    await _settle(tester);
    final pairing = find.byWidgetPredicate(
      (w) => '${w.key}'.contains('phone.brand.pairing.'),
    );
    await tester.tap(pairing.first);
    await _saved(tester);
    expect(pc.sets.last.keys, ['fonts']);
    expect((pc.sets.last['fonts'] as Map)['body'], isA<String>());
  });

  testWidgets('cambiato intanto sul computer: restano tutte e due', (
    tester,
  ) async {
    final pc = _Computer();
    await _pump(tester, pc.client);
    pc.put({'tagline': 'Scritta dal PC'});
    await tester.enterText(_key('phone-brand-name'), 'Dal telefono');
    await _saved(tester);
    expect(pc.identity['name'], 'Dal telefono');
    expect(pc.identity['tagline'], 'Scritta dal PC');
    expect(find.textContaining('tutte e due le modifiche'), findsOneWidget);
    expect(find.text('Tutto salvato'), findsOneWidget);
  });

  testWidgets('un salvataggio non riuscito si riprova', (tester) async {
    final pc = _Computer()
      ..failure = const PhoneApiException('failed', 'Disco pieno.');
    await _pump(tester, pc.client);
    await tester.enterText(_key('phone-brand-tagline'), 'Nuova');
    await _saved(tester);
    expect(pc.identity['tagline'], isNot('Nuova'));
    await tester.tap(_key('phone.brand.retry'));
    await _settle(tester);
    expect(pc.identity['tagline'], 'Nuova');
    expect(find.text('Tutto salvato'), findsOneWidget);
  });

  testWidgets('chiusa subito dopo aver scritto: la modifica parte lo stesso', (
    tester,
  ) async {
    final pc = _Computer();
    await _pump(tester, pc.client);
    await tester.enterText(_key('phone-brand-name'), 'Al volo');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(pc.identity['name'], 'Al volo');
  });

  testWidgets('loghi e grafiche si vedono, e una si apre in grande', (
    tester,
  ) async {
    final pc = _Computer();
    await _pump(tester, pc.client);
    await tester.tap(_key('phone.brand.logo'));
    await _settle(tester);
    expect(_key('phone.brand.file.identity/logo.png'), findsOneWidget);
    expect(_key('phone.brand.file.identity/logos/chiaro.png'), findsOneWidget);

    await tester.tap(_key('phone.brand.graphics'));
    await _settle(tester);
    // Sul computer sono 61, qui ne arriva una: si dice quante altre.
    expect(find.textContaining('60'), findsOneWidget);
    await tester.tap(_key('phone.brand.file.identity/graphics/post.png'));
    await _settle(tester);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(pc.client.calls.last.$2, {
      'project': '/work/rete7',
      'path': 'identity/graphics/post.png',
      'large': true,
    });
  });

  testWidgets('senza brand si crea con un tocco', (tester) async {
    final pc = _Computer();
    pc.data = {...pc.data, 'identity': null, 'rev': ''};
    pc.client.handlers['project.brand.set'] = (p) async {
      final set = (p['set'] as Map).cast<String, Object?>();
      pc.sets.add(set);
      return pc.data = {...pc.data, 'identity': set, 'rev': 'nuovo'};
    };
    await _pump(tester, pc.client);
    await tester.tap(_key('phone.brand.create'));
    await _settle(tester);
    expect(pc.sets.single['name'], 'rete7');
    expect(pc.sets.single['primary'], isNotNull);
    expect(find.text('Tutto salvato'), findsOneWidget);
  });

  testWidgets('chiedere all\'agente apre una chat con la richiesta pronta', (
    tester,
  ) async {
    final pc = _Computer();
    pc.client.handlers['chat.new'] = (_) async => {'sessionId': 'c1'};
    pc.client.handlers['chat.get'] = (_) async => {
      'sessionId': 'c1',
      'messages': <Object?>[],
    };
    await _pump(tester, pc.client);
    await tester.ensureVisible(_key('phone.brand.ask.review'));
    await _settle(tester);
    await tester.tap(_key('phone.brand.ask.review'));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    final chat = tester.widget<PhoneChatView>(find.byType(PhoneChatView));
    expect(chat.draft, isNotEmpty);
    expect(
      find.descendant(
        of: find.byType(TextField),
        matching: find.text(chat.draft!),
      ),
      findsOneWidget,
    );
    // Manda la persona.
    expect(pc.client.calls.map((c) => c.$1), isNot(contains('chat.send')));
  });

  testWidgets('da un telefono che non può scrivere si guarda soltanto', (
    tester,
  ) async {
    final pc = _Computer(canEdit: false);
    await _pump(tester, pc.client);
    expect(find.byType(TextField), findsNothing);
    expect(_key('phone.brand.state'), findsNothing);
  });

  testWidgets('un file del brand rotto: si dice, e non si crea sopra', (
    tester,
  ) async {
    final pc = _Computer();
    pc.data = {...pc.data, 'identity': null, 'rev': '', 'unreadable': true};
    await _pump(tester, pc.client);
    expect(_key('phone.brand.create'), findsNothing);
    expect(find.textContaining('non si legge'), findsOneWidget);
  });

  testWidgets('un computer più vecchio: identità e logo, da guardare', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['project.brand'] = (_) async =>
        throw const PhoneApiException('unknownMethod', 'non lo conosco');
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
        'base64': _png,
      },
    };
    await _pump(tester, client);
    expect(find.text('Palestra Pro'), findsWidgets);
    expect(find.byType(Image), findsWidgets);
    expect(find.byType(TextField), findsNothing);
    expect(_key('phone.brand.ask.post'), findsNothing);
  });

  testWidgets('un\'immagine rotta non rompe la pagina', (tester) async {
    final pc = _Computer();
    pc.client.handlers['project.brand.image'] = (_) async => {
      'image': {
        'contentType': 'image/png',
        'width': 0,
        'height': 0,
        'base64': '!!!',
      },
    };
    await _pump(tester, pc.client);
    await tester.tap(_key('phone.brand.graphics'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(_key('phone.brand.file.identity/graphics/post.png'), findsOneWidget);
  });
}
