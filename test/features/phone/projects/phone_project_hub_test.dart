import 'dart:convert';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_hub.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

Map<String, Object?> _overview({
  bool canRun = true,
  List<Map<String, Object?>> apps = const [
    {'id': 'photocraft', 'name': 'PhotoCraft', 'label': 'Fotoritocco'},
    {'id': 'vectorcraft', 'name': 'VectorCraft', 'label': 'Vettoriale'},
  ],
}) => {
  'name': 'manifesto',
  'kind': 'creative',
  'description': 'Poster per il festival',
  'craftApps': apps,
  'folders': [
    {'name': 'inbox', 'files': 2},
    {'name': 'exports', 'files': 0},
  ],
  'recent': [
    {
      'path': 'exports/poster.png',
      'name': 'poster.png',
      'type': 'image',
      'size': 2048,
      'modifiedAt': DateTime.now().toUtc().toIso8601String(),
    },
  ],
  'skills': 2,
  'git': {'changes': 3, 'ahead': 0},
  'canRunAgent': canRun,
};

Future<FakeSessionClient> _pump(
  WidgetTester tester, {
  Map<String, Object?>? overview,
}) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final client = FakeSessionClient();
  client.handlers['project.overview'] = (_) async => overview ?? _overview();
  client.handlers['chats.list'] = (_) async => {'sessions': <Object?>[]};
  client.handlers['chat.read'] = (_) async => {'messages': <Object?>[]};
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(
        home: PhoneProjectHubScreen(
          project: '/work/manifesto',
          projectName: 'manifesto',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return client;
}

void main() {
  testWidgets('l\'hub mostra app, cartelle, recenti e stato', (tester) async {
    await _pump(tester);
    expect(find.text('Poster per il festival'), findsOneWidget);
    expect(find.text('PhotoCraft'), findsOneWidget);
    expect(find.text('VectorCraft'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone.hub.folder.inbox')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Arrivati dal telefono · 2 file'),
      findsOneWidget,
    );
    expect(find.text('poster.png'), findsOneWidget);
    expect(find.text('3 file cambiati'), findsOneWidget);
    expect(find.text('Tutto pubblicato'), findsOneWidget);
    expect(find.text('2 skill'), findsOneWidget);
  });

  testWidgets('senza app collegate lo dice e spiega dove si collegano', (
    tester,
  ) async {
    await _pump(tester, overview: _overview(apps: const []));
    expect(
      find.textContaining('Nessuna app creativa collegata'),
      findsOneWidget,
    );
  });

  testWidgets('affida un compito: chat nuova, messaggio con l\'app, chat '
      'aperta', (tester) async {
    final client = await _pump(tester);
    client.handlers['chat.new'] = (_) async => {
      'sessionId': 's-1',
      'title': 'Nuova chat',
    };
    client.handlers['chat.send'] = (_) async => {'accepted': true};
    await tester.tap(find.byKey(const ValueKey('phone.hub.task')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('phone.hub.task.app.vectorcraft')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('phone.hub.task.text')),
      'Vettorializza il logo',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.hub.task.send')));
    await tester.pumpAndSettle();
    final send = client.calls.firstWhere((c) => c.$1 == 'chat.send').$2;
    expect(send['project'], '/work/manifesto');
    expect(send['sessionId'], 's-1');
    expect(
      send['text'],
      'Usa VectorCraft per questo compito: Vettorializza il logo',
    );
    expect(find.byKey(const ValueKey('phone.hub.task.text')), findsNothing);
  });

  testWidgets('senza permesso il foglio avvisa che l\'agente conversa '
      'soltanto', (tester) async {
    await _pump(tester, overview: _overview(canRun: false));
    expect(find.textContaining('conversa soltanto'), findsOneWidget);
  });

  test('il messaggio senza app è il compito come è scritto', () {
    expect(
      phoneHubTaskMessage(italianL10n, null, '  Fai il poster  '),
      'Fai il poster',
    );
  });

  testWidgets('i file: cartelle e anteprima di un\'immagine', (tester) async {
    final client = await _pump(tester);
    client.handlers['project.files'] = (p) async => {
      'dir': p['dir'],
      'entries': [
        {'name': 'exports', 'kind': 'dir'},
        {'name': 'brief.md', 'kind': 'file', 'type': 'text', 'size': 120},
      ],
      'truncated': false,
    };
    client.handlers['project.file'] = (p) async => p['path'] == 'brief.md'
        ? {
            'path': 'brief.md',
            'name': 'brief.md',
            'type': 'text',
            'size': 120,
            'text': '# Brief\nUn poster.',
            'truncated': false,
          }
        : {
            'path': p['path'],
            'name': 'poster.png',
            'type': 'image',
            'size': 2048,
            'image': {
              'contentType': 'image/png',
              'width': 1,
              'height': 1,
              'base64': _png1x1,
            },
          };
    await tester.tap(find.byKey(const ValueKey('phone.hub.allFiles')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('phone.files.entry.exports')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('phone.files.entry.brief.md')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.preview.text')), findsOneWidget);
    expect(find.textContaining('Un poster.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('phone.hub.recent.exports/poster.png')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.preview.image')), findsOneWidget);
    expect(base64Decode(_png1x1), isNotEmpty);
  });

  testWidgets('hub, cartella e anteprima hanno il titolo come intestazione', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final client = await _pump(tester);
    client.handlers['project.files'] = (p) async => {
      'dir': p['dir'],
      'entries': [
        {'name': 'brief.md', 'kind': 'file', 'type': 'text', 'size': 120},
      ],
      'truncated': false,
    };
    client.handlers['project.file'] = (_) async => {
      'path': 'brief.md',
      'name': 'brief.md',
      'type': 'text',
      'text': 'ciao',
    };
    void heading(String text) {
      final data = tester
          .getSemantics(
            find.descendant(of: find.byType(AppBar), matching: find.text(text)),
          )
          .getSemanticsData();
      expect(data.flagsCollection.isHeader, isTrue, reason: text);
    }

    heading('manifesto');
    await tester.tap(find.byKey(const ValueKey('phone.hub.folder.inbox')));
    await tester.pumpAndSettle();
    heading('inbox');
    await tester.tap(
      find.byKey(const ValueKey('phone.files.entry.inbox/brief.md')),
    );
    await tester.pumpAndSettle();
    heading('brief.md');
    semantics.dispose();
  });
}
