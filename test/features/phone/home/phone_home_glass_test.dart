import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';

Future<FakeSessionClient> _pump(
  WidgetTester tester,
  Map<String, Object?> status, {
  ValueChanged<int>? onOpenTab,
  VoidCallback? onOpenVoice,
}) async {
  final client = FakeSessionClient();
  client.handlers['status.get'] = (_) async => status;
  tester.view.physicalSize = const Size(720, 3200);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [phoneSessionClientProvider.overrideWithValue(client)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PhoneHomeDashboard(
              onOpenTab: onOpenTab,
              onOpenVoice: onOpenVoice,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  return client;
}

void main() {
  testWidgets(
    'un compito che aspetta la persona va in cima e porta a Progetti',
    (tester) async {
      int? opened;
      await _pump(tester, {
        'core': {'busy': false},
        'agents': [
          {'id': 'w1', 'status': 'needsInput', 'prompt': 'Quale cartella'},
        ],
      }, onOpenTab: (i) => opened = i);

      final banner = find.byKey(const ValueKey('phone.home.needsYou'));
      expect(banner, findsOneWidget);
      expect(find.text('Un compito aspetta te'), findsOneWidget);
      // Sta sopra il Core: è la prima cosa da vedere.
      expect(
        tester.getTopLeft(banner).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('phone.home.core'))).dy,
        ),
      );
      await tester.tap(banner);
      expect(opened, 1);
    },
  );

  testWidgets('senza compiti in attesa niente richiamo', (tester) async {
    await _pump(tester, {
      'core': {'busy': false},
    });
    expect(find.byKey(const ValueKey('phone.home.needsYou')), findsNothing);
  });

  testWidgets('scorciatoie: voce, Progetti, Attività', (tester) async {
    final tabs = <int>[];
    var voice = 0;
    await _pump(
      tester,
      {
        'core': {'busy': false},
      },
      onOpenTab: tabs.add,
      onOpenVoice: () => voice++,
    );
    await tester.tap(find.byKey(const ValueKey('phone.home.go.voice')));
    await tester.tap(find.byKey(const ValueKey('phone.home.go.projects')));
    await tester.tap(find.byKey(const ValueKey('phone.home.go.activity')));
    expect(voice, 1);
    expect(tabs, [1, 3]);
  });

  testWidgets('senza chi apra le schede, niente scorciatoie', (tester) async {
    await _pump(tester, {
      'core': {'busy': false},
    });
    expect(find.byKey(const ValueKey('phone.home.go.voice')), findsNothing);
  });

  testWidgets(
    'la lastra della macchina mostra anche il disco e apre Macchina',
    (tester) async {
      int? opened;
      await _pump(tester, {
        'core': {'busy': false},
        'machine': {'cpu': 10, 'memory': 20, 'disk': 81},
      }, onOpenTab: (i) => opened = i);
      expect(find.text('81%'), findsOneWidget);
      expect(find.text('Disco'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('phone.home.machine')));
      expect(opened, 2);
    },
  );

  testWidgets('servizi con il pallino del loro stato', (tester) async {
    await _pump(tester, {
      'core': {'busy': false},
      'services': [
        {'name': 'Motore principale', 'up': true},
        {'name': 'Riserva', 'up': false},
        {'name': 'Ricerca'},
      ],
    });
    expect(find.text('Motore principale: attivo'), findsOneWidget);
    expect(find.text('Riserva: non risponde'), findsOneWidget);
    expect(find.text('Ricerca: controllo'), findsOneWidget);
  });

  testWidgets('un errore di una chat dice quando e apre quella chat', (
    tester,
  ) async {
    final client = await _pump(tester, {
      'core': {'busy': false},
      'errors': [
        {
          'at': DateTime.now()
              .subtract(const Duration(minutes: 5))
              .toUtc()
              .toIso8601String(),
          'where': 'Chat',
          'project': '/work/sito',
          'sessionId': 's42',
          'text': 'Il motore non ha risposto',
        },
      ],
    });
    client.handlers['chat.read'] = (_) async => {
      'messages': <Object?>[],
      'total': 0,
    };
    expect(find.textContaining('5 min fa'), findsOneWidget);
    expect(find.textContaining('tocca per aprire la chat'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.home.error.s42')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final view = tester.widget<PhoneChatView>(find.byType(PhoneChatView));
    expect(view.sessionId, 's42');
    expect(view.project, '/work/sito');
    expect(view.projectName, 'sito');
  });
}
