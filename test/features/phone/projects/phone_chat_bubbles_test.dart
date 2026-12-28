import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_bubbles.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_models.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter/services.dart';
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

const _step = '**✓ esegue** `flutter test` · tutto verde';

Map<String, Object?> _m(String id, String content, {String? run, String? at}) =>
    {
      'id': id,
      'role': id.startsWith('u') ? 'user' : 'assistant',
      'content': content,
      'run': ?run,
      'at': ?at,
    };

List<PhoneMessage> _parse(List<Map<String, Object?>> raw) => [
  for (final r in raw) PhoneMessage.fromJson(r)!,
];

void main() {
  group('phoneChatEntries', () {
    test('una run è una voce sola: i passaggi e la risposta', () {
      final entries = phoneChatEntries(
        _parse([
          _m('u1', 'prova'),
          _m('s1', _step, run: 'step'),
          _m('s2', _step, run: 'step'),
          _m('r1', '✅ Fatto\n\nTutto a posto.', run: 'report'),
        ]),
      );
      expect(entries, hasLength(2));
      final turn = entries.last.turn!;
      expect(turn.steps, hasLength(2));
      expect(turn.answer, 'Tutto a posto.');
      expect(turn.running, isFalse);
    });

    test('mentre lavora non c\'è ancora una risposta', () {
      final entries = phoneChatEntries(
        _parse([_m('u1', 'prova'), _m('s1', _step, run: 'step')]),
        running: true,
      );
      expect(entries.last.turn!.running, isTrue);
      expect(entries.last.turn!.answer, isEmpty);
    });

    test('un computer più vecchio non dice la parte: il passo si riconosce '
        'dal testo', () {
      final entries = phoneChatEntries(
        _parse([_m('u1', 'prova'), _m('a1', _step), _m('a2', 'Fatto.')]),
      );
      expect(entries.map((e) => e.turn != null), [false, true, false]);
    });

    test('una domanda dell\'agente spezza la run e resta leggibile', () {
      final entries = phoneChatEntries(
        _parse([
          _m('s1', _step, run: 'step'),
          _m('q1', 'Quale? Il primo.', run: 'question'),
          _m('s2', _step, run: 'step'),
        ]),
      );
      expect(entries, hasLength(3));
      expect(entries[1].message!.content, 'Quale? Il primo.');
    });
  });

  late FakeSessionClient client;
  setUp(() {
    client = FakeSessionClient();
    client.handlers['focus.get'] = (_) async => {
      'project': '/work/rete7',
      'sessionId': 'b',
      'busy': false,
    };
    client.handlers['interactions.list'] = (_) async => {
      'interactions': <Object?>[],
      'canAnswer': false,
    };
  });

  Future<void> open(
    WidgetTester tester,
    List<Map<String, Object?>> messages,
  ) async {
    tester.view.physicalSize = const Size(720, 1560);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    client.handlers['chat.read'] = (_) async => {
      'messages': messages,
      'more': false,
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              ref.watch(phoneLinkProvider);
              return const PhoneChatView(
                project: '/work/rete7',
                projectName: 'rete7',
                sessionId: 'b',
                title: 'Chat',
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await ProviderScope.containerOf(
      tester.element(find.byType(PhoneChatView)),
    ).read(phoneLinkProvider.notifier).refresh();
    await tester.pumpAndSettle();
  }

  testWidgets('la risposta si legge formattata, i passaggi si aprono con un '
      'tocco', (tester) async {
    await open(tester, [
      _m('u1', 'prova'),
      _m('s1', _step, run: 'step'),
      _m('r1', '✅ Fatto\n\nIl gol **conta**.', run: 'report'),
    ]);
    expect(find.text('Il gol conta.', findRichText: true), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.text('tutto verde'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('turn.steps.toggle')));
    await tester.pumpAndSettle();
    expect(find.text('tutto verde'), findsOneWidget);
  });

  testWidgets('«Copia» prende il testo della risposta', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await open(tester, [_m('a1', 'Il gol **conta**.')]);
    await tester.tap(find.byKey(const ValueKey('phone.chat.copy')));
    await tester.pump();
    expect(copied, 'Il gol **conta**.');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('chat vuota: una frase entra nel campo e non parte', (
    tester,
  ) async {
    await open(tester, const []);
    await tester.tap(find.byKey(const ValueKey('phone.chat.starter.0')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('phone.chat.input')),
    );
    expect(field.controller!.text, 'A che punto è questo progetto?');
    expect(client.calls.where((c) => c.$1 == 'chat.send'), isEmpty);
  });

  testWidgets('leggendo più su compare il pulsante per tornare in fondo', (
    tester,
  ) async {
    await open(tester, [
      for (var i = 0; i < 40; i++) _m('a$i', 'riga $i\n\nancora'),
    ]);
    const latest = ValueKey('phone.chat.latest');
    expect(find.byKey(latest), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, 900));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(latest));
    await tester.pumpAndSettle();
    expect(find.byKey(latest), findsNothing);
    expect(find.textContaining('riga 39'), findsOneWidget);
  });

  testWidgets('il giorno si scrive una volta, quando cambia', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final now = DateTime(2026, 12, 27, 12);
    final morning = DateTime(2026, 12, 27, 8);
    final yesterday = DateTime(2026, 12, 26, 23, 50);
    expect(phoneDayLabel(context, morning, yesterday, now: now), 'Oggi');
    expect(phoneDayLabel(context, now, morning, now: now), isNull);
    expect(phoneDayLabel(context, yesterday, null, now: now), 'Ieri');
    expect(phoneDayLabel(context, null, null, now: now), isNull);
  });
}
