import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_hub.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_fakes.dart';

/// La sezione «Thread» dell'Hub: legge dal PC, ridisegna a `thread.changed`,
/// e scrive solo se il PC dice che da questo telefono l'agente lavora.

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Map<String, Object?> _row({
  String id = 'th_a1',
  String state = 'reviewReady',
  String? summary = 'Logo pronto',
}) => {
  'id': id,
  'title': 'Logo',
  'goal': 'Disegna il logo',
  'state': state,
  'rounds': 1,
  'summary': summary,
  'canMessage': state != 'working',
  'canAccept': state == 'reviewReady',
  'canStop': ['working', 'blocked', 'reviewReady'].contains(state),
};

Future<FakeSessionClient> _pump(
  WidgetTester tester, {
  List<Map<String, Object?>> threads = const [],
  bool canRun = true,
  bool supported = true,
}) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final client = FakeSessionClient();
  client.handlers['project.overview'] = (_) async => {
    'name': 'manifesto',
    'kind': 'creative',
    'craftApps': <Object?>[],
    'folders': <Object?>[],
    'recent': <Object?>[],
    'skills': 0,
    'canRunAgent': canRun,
  };
  if (supported) {
    client.handlers['threads.list'] = (_) async => {
      'threads': threads,
      'unreadable': false,
      'canRunAgent': canRun,
    };
  }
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
  testWidgets('un PC che non conosce i thread: la sezione non c\'è', (
    tester,
  ) async {
    await _pump(tester, supported: false);
    expect(find.byKey(const ValueKey('phone.hub.threads')), findsNothing);
  });

  testWidgets('nessun thread: lo dice', (tester) async {
    await _pump(tester);
    expect(
      find.byKey(const ValueKey('phone.hub.threads.empty')),
      findsOneWidget,
    );
  });

  testWidgets('un thread da rivedere: stato, giri, riassunto; thread.changed '
      'fa rileggere', (tester) async {
    final client = await _pump(tester, threads: [_row()]);
    expect(find.text('Logo'), findsOneWidget);
    expect(find.textContaining('Da rivedere · 1 giro'), findsOneWidget);
    expect(find.text('Logo pronto'), findsOneWidget);

    client.handlers['threads.list'] = (_) async => {
      'threads': [_row(state: 'done', summary: null)],
      'canRunAgent': true,
    };
    client.push('thread.changed', {});
    await tester.pumpAndSettle();
    expect(find.textContaining('Fatto · 1 giro'), findsOneWidget);
  });

  testWidgets('il foglio: accetta manda threads.resolve', (tester) async {
    final client = await _pump(tester, threads: [_row()]);
    client.handlers['threads.get'] = (_) async => {
      'thread': {
        ..._row(),
        'goal': 'Disegna il logo',
        'rounds': [
          {'number': 1, 'status': 'completed', 'summary': 'Logo pronto'},
        ],
      },
      'canRunAgent': true,
    };
    client.handlers['threads.resolve'] = (p) async => {
      'thread': {
        ..._row(state: 'done'),
        'rounds': [
          {'number': 1, 'status': 'completed', 'summary': 'Logo pronto'},
        ],
      },
      'canRunAgent': true,
    };
    await tester.tap(find.byKey(const ValueKey('phone.hub.thread.th_a1')));
    await tester.pumpAndSettle();
    expect(find.text('Disegna il logo'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.thread.round.1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('phone.thread.accept')));
    await tester.pumpAndSettle();
    final resolve = client.calls.lastWhere((c) => c.$1 == 'threads.resolve');
    expect(resolve.$2, {
      'project': '/work/manifesto',
      'thread': 'th_a1',
      'accepted': true,
    });
    expect(find.byKey(const ValueKey('phone.thread.accept')), findsNothing);
  });

  testWidgets('senza permesso: si legge soltanto, niente pulsanti', (
    tester,
  ) async {
    final client = await _pump(tester, threads: [_row()], canRun: false);
    expect(
      find.byKey(const ValueKey('phone.hub.threads.readOnly')),
      findsOneWidget,
    );
    client.handlers['threads.get'] = (_) async => {
      'thread': {..._row(), 'rounds': <Object?>[]},
      'canRunAgent': false,
    };
    await tester.tap(find.byKey(const ValueKey('phone.hub.thread.th_a1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.thread.accept')), findsNothing);
    expect(find.byKey(const ValueKey('phone.thread.message')), findsNothing);
  });

  testWidgets('scrivere a un thread manda il testo', (tester) async {
    final client = await _pump(tester, threads: [_row(state: 'blocked')]);
    Map<String, Object?> detail() => {
      'thread': {..._row(state: 'blocked'), 'rounds': <Object?>[]},
      'canRunAgent': true,
    };
    client.handlers['threads.get'] = (_) async => detail();
    client.handlers['threads.message'] = (_) async => detail();
    await tester.tap(find.byKey(const ValueKey('phone.hub.thread.th_a1')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('phone.thread.message')),
      'usa il blu',
    );
    await tester.tap(find.byKey(const ValueKey('phone.thread.send')));
    await tester.pumpAndSettle();
    final sent = client.calls.lastWhere((c) => c.$1 == 'threads.message');
    expect(sent.$2['text'], 'usa il blu');
  });
}
