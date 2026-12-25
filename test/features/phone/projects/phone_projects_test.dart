import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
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

Map<String, Object?> _msg(String id, String role, String text) => {
  'id': id,
  'role': role,
  'content': text,
  'at': '2026-11-04T10:00:00.000Z',
};

void main() {
  late FakeSessionClient client;
  var openedVoice = 0;

  Future<void> pump(
    WidgetTester tester, {
    SavedPairing? pairing = _paired,
  }) async {
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    client = FakeSessionClient();
    openedVoice = 0;
    client.handlers['projects.list'] = (_) async => {
      'projects': [
        {
          'path': '/work/rete7',
          'name': 'rete7',
          'kind': 'flutter',
          'description': 'Il gioco.',
        },
        {
          'path': '/work/sito',
          'name': 'sito',
          'kind': 'node',
          'outcome': 'site',
        },
      ],
    };
    client.handlers['chats.list'] = (p) async => {
      'activeId': 'a',
      'sessions': [
        {
          'id': 'b',
          'title': 'Correggi il livello 3',
          'createdAt': '2026-11-04T09:00:00.000Z',
          'updatedAt': '2026-11-04T09:30:00.000Z',
        },
        {
          'id': 'a',
          'title': 'Chat 1',
          'createdAt': '2026-11-01T09:00:00.000Z',
          'updatedAt': '2026-11-01T09:00:00.000Z',
        },
      ],
    };
    client.handlers['chat.read'] = (p) async => {
      'messages': [
        _msg('m1', 'user', 'ciao'),
        _msg('m2', 'assistant', 'Eccomi.'),
      ],
      'more': false,
    };
    client.handlers['focus.get'] = (_) async => {
      'project': '/work/rete7',
      'sessionId': 'b',
      'busy': false,
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(pairing)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PhoneProjectsTab(onOpenVoice: () => openedVoice++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openRete7(WidgetTester tester) async {
    await tester.tap(find.text('rete7'));
    await tester.pumpAndSettle();
  }

  group('senza collegamento', () {
    testWidgets('lo dice e porta alla scheda Voce', (tester) async {
      await pump(tester, pairing: null);
      expect(find.textContaining('Collega il telefono'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('phone.projects.openVoice')));
      expect(openedVoice, 1);
      expect(client.connectCalls, 0, reason: 'niente chiave, niente sessione');
    });
  });

  group('progetti', () {
    testWidgets('l\'elenco dei progetti del computer, con le chat libere', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('rete7'), findsOneWidget);
      expect(find.text('sito'), findsOneWidget);
      expect(find.textContaining('Il gioco.'), findsOneWidget);
      expect(find.text('Chat libere'), findsOneWidget);
      expect(client.connectCalls, 1);
    });

    testWidgets('cos\'è, sotto il nome, e il progetto aperto sul computer', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('Flutter · Il gioco.'), findsOneWidget);
      // Nato dalla galleria: cosa si crea, non con che strumento.
      expect(find.text('Sito'), findsOneWidget);
      // focus.get dice rete7: la riga lo segna, e la nota di «Segui il PC»
      // nomina dove si arriva.
      expect(
        find.byKey(const ValueKey('phone.projects.onPc.rete7')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('phone.projects.onPc.sito')),
        findsNothing,
      );
      expect(
        find.text('Apre la chat che il computer mostra adesso, in rete7.'),
        findsOneWidget,
      );
      // Il computer passa a sito: il segno si sposta senza rileggere.
      client.push('focus.changed', {'project': '/work/sito', 'sessionId': 'x'});
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('phone.projects.onPc.sito')),
        findsOneWidget,
      );
    });

    testWidgets('«Segui il PC» spento si legge comunque', (tester) async {
      await pump(tester);
      client.up = false;
      client.setUp(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('phone.follow')),
      );
      expect(button.onPressed, isNull);
      final fg = button.style!.foregroundColor!.resolve({
        WidgetState.disabled,
      })!;
      expect(fg.computeLuminance(), greaterThan(0.25));
    });

    testWidgets('un progetto apre le sue chat, la più recente per prima', (
      tester,
    ) async {
      await pump(tester);
      await openRete7(tester);
      expect(
        client.calls.any(
          (c) => c.$1 == 'chats.list' && c.$2['project'] == '/work/rete7',
        ),
        isTrue,
      );
      expect(find.text('Correggi il livello 3'), findsOneWidget);
      expect(find.text('Chat 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.chats.new')), findsOneWidget);
    });

    testWidgets('«Nuova chat» la crea nel progetto e la apre', (tester) async {
      await pump(tester);
      await openRete7(tester);
      client.handlers['chat.new'] = (p) async => {
        'sessionId': 'sNEW',
        'title': 'Chat 2',
      };
      client.handlers['chat.read'] = (_) async => {
        'messages': <Object?>[],
        'more': false,
      };
      await tester.tap(find.byKey(const ValueKey('phone.chats.new')));
      await tester.pumpAndSettle();
      expect(
        client.calls.any(
          (c) => c.$1 == 'chat.new' && c.$2['project'] == '/work/rete7',
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey('phone.chat.input')), findsOneWidget);
      expect(find.text('Chat 2'), findsOneWidget);
    });

    testWidgets('il PC è occupato: «Nuova chat» lo dice e resta dov\'è', (
      tester,
    ) async {
      await pump(tester);
      await openRete7(tester);
      client.handlers['chat.new'] = (_) async => throw const PhoneApiException(
        'busy',
        'Il Core sta lavorando: aspetta che finisca.',
      );
      await tester.tap(find.byKey(const ValueKey('phone.chats.new')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Il Core sta lavorando'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.chat.input')), findsNothing);
    });

    testWidgets('chats.changed rilegge l\'elenco', (tester) async {
      await pump(tester);
      await openRete7(tester);
      client.handlers['chats.list'] = (_) async => {
        'activeId': 'c',
        'sessions': [
          {
            'id': 'c',
            'title': 'Arrivata dal PC',
            'createdAt': '2026-11-04T10:00:00.000Z',
            'updatedAt': '2026-11-04T10:00:00.000Z',
          },
        ],
      };
      client.push('chats.changed', {'project': '/work/rete7'});
      await tester.pumpAndSettle();
      expect(find.text('Arrivata dal PC'), findsOneWidget);
    });
  });

  group('chat', () {
    Future<void> openChat(WidgetTester tester) async {
      await pump(tester);
      await openRete7(tester);
      await tester.tap(find.text('Correggi il livello 3'));
      await tester.pumpAndSettle();
    }

    testWidgets('mostra i messaggi del PC', (tester) async {
      await openChat(tester);
      expect(
        client.calls.any(
          (c) => c.$1 == 'chat.read' && c.$2['sessionId'] == 'b',
        ),
        isTrue,
      );
      expect(find.text('ciao'), findsOneWidget);
      expect(find.text('Eccomi.'), findsOneWidget);
    });

    testWidgets('un messaggio nuovo e la risposta in diretta', (tester) async {
      await openChat(tester);
      client.push('chat.message', {
        'project': '/work/rete7',
        'sessionId': 'b',
        'message': _msg('m3', 'user', 'scrivi dal PC'),
      });
      client.push('chat.message', {
        'project': '/work/rete7',
        'sessionId': 'b',
        'message': _msg('m4', 'assistant', 'Sto'),
      });
      await _flush(tester);
      expect(find.text('scrivi dal PC'), findsOneWidget);
      expect(find.text('Sto'), findsOneWidget);

      client.push('chat.delta', {
        'project': '/work/rete7',
        'sessionId': 'b',
        'messageId': 'm4',
        'text': 'Sto lavorando al livello.',
      });
      await _flush(tester);
      expect(find.text('Sto lavorando al livello.'), findsOneWidget);
      expect(find.text('Sto'), findsNothing);
    });

    testWidgets('gli eventi di un\'altra chat non entrano', (tester) async {
      await openChat(tester);
      client.push('chat.message', {
        'project': '/work/rete7',
        'sessionId': 'altra',
        'message': _msg('x1', 'user', 'di un\'altra chat'),
      });
      client.push('chat.message', {
        'project': '/work/sito',
        'sessionId': 'b',
        'message': _msg('x2', 'user', 'di un altro progetto'),
      });
      await _flush(tester);
      expect(find.text('di un\'altra chat'), findsNothing);
      expect(find.text('di un altro progetto'), findsNothing);
    });

    testWidgets('chat.done rilegge la coda dal PC', (tester) async {
      await openChat(tester);
      final before = client.calls.where((c) => c.$1 == 'chat.read').length;
      client.handlers['chat.read'] = (_) async => {
        'messages': [
          _msg('m1', 'user', 'ciao'),
          _msg('m2', 'assistant', 'Versione finale.'),
        ],
        'more': false,
      };
      client.push('chat.done', {'project': '/work/rete7', 'sessionId': 'b'});
      await tester.pumpAndSettle();
      expect(client.calls.where((c) => c.$1 == 'chat.read').length, before + 1);
      expect(find.text('Versione finale.'), findsOneWidget);
    });

    testWidgets('scrivere: chat.send col testo, il campo si svuota', (
      tester,
    ) async {
      await openChat(tester);
      client.handlers['chat.send'] = (_) async => {'accepted': true};
      IconButton sendButton() =>
          tester.widget(find.byKey(const ValueKey('phone.chat.send')));
      expect(
        sendButton().onPressed,
        isNull,
        reason: 'campo vuoto: niente da inviare',
      );
      await tester.enterText(
        find.byKey(const ValueKey('phone.chat.input')),
        '   ',
      );
      await tester.pump();
      expect(sendButton().onPressed, isNull, reason: 'solo spazi');
      await tester.enterText(
        find.byKey(const ValueKey('phone.chat.input')),
        '  apri il livello 4 ',
      );
      await tester.pump();
      expect(sendButton().onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
      await tester.pumpAndSettle();
      final send = client.calls.singleWhere((c) => c.$1 == 'chat.send');
      expect(send.$2, {
        'project': '/work/rete7',
        'sessionId': 'b',
        'text': 'apri il livello 4',
        'follow': false,
      });
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('phone.chat.input')))
            .controller!
            .text,
        isEmpty,
      );
    });

    testWidgets('il Core lavora: il campo è bloccato e lo dice', (
      tester,
    ) async {
      await openChat(tester);
      client.push('busy', {'running': true});
      await _flush(tester);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('phone.chat.input')),
      );
      expect(field.enabled, isFalse);
      expect(find.textContaining('Il Core sta lavorando'), findsWidgets);

      client.push('busy', {'running': false});
      await _flush(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('phone.chat.input')))
            .enabled,
        isTrue,
      );
    });

    testWidgets(
      'l\'invio rifiutato come busy: il testo resta, la ragione si legge',
      (tester) async {
        await openChat(tester);
        client.handlers['chat.send'] = (_) async =>
            throw const PhoneApiException(
              'busy',
              'Il Core sta lavorando: aspetta che finisca.',
            );
        await tester.enterText(
          find.byKey(const ValueKey('phone.chat.input')),
          'ciao',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('phone.chat.input')))
              .controller!
              .text,
          'ciao',
        );
        expect(find.textContaining('Il Core sta lavorando'), findsWidgets);
      },
    );

    testWidgets('già occupato all\'apertura (focus.get): campo bloccato', (
      tester,
    ) async {
      await pump(tester);
      client.handlers['focus.get'] = (_) async => {
        'project': '/work/rete7',
        'sessionId': 'b',
        'busy': true,
      };
      await openRete7(tester);
      await tester.tap(find.text('Correggi il livello 3'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('phone.chat.input')))
            .enabled,
        isFalse,
      );
    });

    testWidgets('scollegato: lo dice con la ragione, il campo è bloccato, '
        'e al ritorno rilegge', (tester) async {
      await openChat(tester);
      client.setUp(false);
      await _flush(tester);
      expect(find.byKey(const ValueKey('phone.link.banner')), findsOneWidget);
      expect(
        find.textContaining('Non sono collegato al computer'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('phone.chat.input')))
            .enabled,
        isFalse,
      );

      client.handlers['chat.read'] = (_) async => {
        'messages': [_msg('m9', 'user', 'mentre ero via')],
        'more': false,
      };
      client.setUp(true);
      await tester.pumpAndSettle();
      expect(find.text('mentre ero via'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.link.banner')), findsNothing);
    });
  });

  group('dove lavora l\'agente', () {
    Future<void> withTarget(WidgetTester tester, String target) async {
      await pump(tester);
      client.handlers['target.get'] = (_) async => {'target': target};
    }

    testWidgets('connesso: il selettore mostra il bersaglio che il PC ha', (
      tester,
    ) async {
      await pump(tester);
      client.handlers['target.get'] = (_) async => {'target': 'pc'};
      client.setUp(false);
      client.setUp(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.target')), findsOneWidget);
      expect(find.text('Computer'), findsOneWidget);
      expect(find.text('Questo telefono'), findsOneWidget);
      final selector = tester.widget<SegmentedButton<String>>(
        find.byKey(const ValueKey('phone.target')),
      );
      expect(selector.selected, {'pc'});
    });

    testWidgets('«Questo telefono» chiede target.set col proprio id', (
      tester,
    ) async {
      await withTarget(tester, 'pc');
      client.handlers['target.set'] = (p) async => {'target': p['target']};
      client.setUp(false);
      client.setUp(true);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Questo telefono'));
      await tester.pumpAndSettle();

      final set = client.calls.singleWhere((c) => c.$1 == 'target.set');
      expect(set.$2, {'target': '7f3a9c1e'});
      final selector = tester.widget<SegmentedButton<String>>(
        find.byKey(const ValueKey('phone.target')),
      );
      expect(selector.selected, {'7f3a9c1e'});
    });

    testWidgets('il PC cambia bersaglio: il telefono lo segue', (tester) async {
      await withTarget(tester, 'pc');
      client.setUp(false);
      client.setUp(true);
      await tester.pumpAndSettle();

      client.push('target.changed', {'target': '7f3a9c1e'});
      await _flush(tester);
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byKey(const ValueKey('phone.target')),
            )
            .selected,
        {'7f3a9c1e'},
      );
    });

    testWidgets('l\'agente lavora su un altro telefono: lo dice, e nessuno '
        'dei due è scelto', (tester) async {
      await withTarget(tester, 'aaaabbbb');
      client.setUp(false);
      client.setUp(true);
      await tester.pumpAndSettle();
      expect(find.textContaining('un altro telefono'), findsOneWidget);
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byKey(const ValueKey('phone.target')),
            )
            .selected,
        isEmpty,
      );
    });

    testWidgets('un rifiuto del PC si legge e il bersaglio non cambia', (
      tester,
    ) async {
      await withTarget(tester, 'pc');
      client.handlers['target.set'] = (_) async =>
          throw const PhoneApiException('badTarget', 'Non si può.');
      client.setUp(false);
      client.setUp(true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Questo telefono'));
      await tester.pumpAndSettle();
      expect(find.text('Non si può.'), findsOneWidget);
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byKey(const ValueKey('phone.target')),
            )
            .selected,
        {'pc'},
      );
    });

    testWidgets('scollegato non c\'è: non si sceglie dove lavorare senza il '
        'computer', (tester) async {
      await pump(tester);
      client.setUp(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byKey(const ValueKey('phone.target')), findsNothing);
    });
  });

  group('Segui il PC', () {
    testWidgets('apre la chat che il PC mostra', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('phone.follow')));
      await tester.pumpAndSettle();
      expect(client.calls.any((c) => c.$1 == 'focus.get'), isTrue);
      expect(
        client.calls.any(
          (c) =>
              c.$1 == 'chat.read' &&
              c.$2['sessionId'] == 'b' &&
              c.$2['project'] == '/work/rete7',
        ),
        isTrue,
      );
      expect(find.text('Eccomi.'), findsOneWidget);
    });

    testWidgets('seguendo, se il PC cambia chat il telefono lo segue', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('phone.follow')));
      await tester.pumpAndSettle();
      client.handlers['chat.read'] = (p) async => {
        'messages': [_msg('z1', 'user', 'chat ${p['sessionId']}')],
        'more': false,
      };
      client.push('focus.changed', {'project': null, 'sessionId': 'sXX'});
      await tester.pumpAndSettle();
      expect(find.text('chat sXX'), findsOneWidget);
    });
  });

  group('collegamento', () {
    testWidgets('non raggiungibile: il motivo vero e «Riprova»', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      client = FakeSessionClient()..up = false;
      client.refusal = HandshakeRefusal.sessionLimit;
      client.refusalReason = 'Troppe sessioni aperte con il computer.';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(client),
            phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PhoneProjectsTab(onOpenVoice: _noop)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Troppe sessioni aperte'), findsOneWidget);
      final retry = find.byKey(const ValueKey('phone.link.retry'));
      expect(retry, findsOneWidget);
      client.up = true;
      client.handlers['projects.list'] = (_) async => {'projects': <Object?>[]};
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(client.connectCalls, 2);
    });
  });
}

void _noop() {}

/// Gli eventi finti arrivano da microtask: un solo pump li lascerebbe
/// in coda. Non si assesta (la barra «lavora» gira senza fine).
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}
