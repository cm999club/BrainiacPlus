import 'package:brainiac_plus/core/services/notification_service.dart'
    show navigatorKey;
import 'package:brainiac_plus/features/ai_assistant/mcp/app_control.dart';
import 'package:brainiac_plus/features/connections/gateway/app_control_host.dart';
import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('ogni pagina accesa che un client può aprire ha la sua rotta, e gli '
      'id sono unici', () {
    final routes = AppRoutes.getRoutes();
    final ids = <String>{};
    for (final page in kAppControlRoutes) {
      expect(ids.add(page.id), isTrue, reason: 'id doppio: ${page.id}');
      if (!page.enabled || page.route == null) continue;
      expect(routes, contains(page.route), reason: page.id);
    }
  });

  test('ogni rotta dell\'app si apre da Claude, salvo quelle escluse col '
      'loro perché: una pagina nuova non resta fuori', () {
    final reachable = {
      for (final p in kAppControlRoutes)
        if (p.enabled && p.route != null) p.route,
    };
    final missing = [
      for (final route in AppRoutes.getRoutes().keys)
        if (!reachable.contains(route) &&
            !kAppControlExcludedRoutes.containsKey(route))
          route,
    ];
    expect(missing, isEmpty, reason: 'aggiungile a kAppControlRoutes');
  });

  group('runAction', () {
    late ProviderContainer container;
    late List<String> asked;
    late bool answer;
    late List<String> ran;

    setUp(() {
      asked = [];
      answer = false;
      ran = [];
      container = ProviderContainer(
        overrides: [
          appControlProvider.overrideWith(
            (ref) => AppControlHost(
              ref,
              ask: ({required title, required body}) async {
                asked.add(title);
                return answer;
              },
            ),
          ),
        ],
      );
      container.read(voiceActionRegistryProvider.notifier).register(Object(), [
        VoiceAction(
          id: 'project.build',
          label: 'Compila demo',
          phrases: const ['compila'],
          run: () async {
            ran.add('build');
            return 'Compilo demo.';
          },
        ),
        VoiceAction(
          id: 'project.stop',
          label: 'Fermare demo?',
          phrases: const ['ferma'],
          needsClick: true,
          run: () async {
            ran.add('stop');
            return 'Fermato.';
          },
        ),
        VoiceAction(
          id: 'project.run',
          label: 'Avvia demo',
          phrases: const ['avvia'],
          blocked: () => 'È già in esecuzione.',
          run: () async {
            ran.add('run');
            return '';
          },
        ),
      ]);
    });
    tearDown(() => container.dispose());

    AppControl host() => container.read(appControlProvider);

    test('elenca i comandi registrati con clic e blocco', () {
      final actions = host().actions();
      expect(actions.map((a) => a.id), [
        'project.build',
        'project.stop',
        'project.run',
      ]);
      expect(actions[1].needsClick, isTrue);
      expect(actions[2].blocked, 'È già in esecuzione.');
    });

    test('un comando qualunque parte senza chiedere', () async {
      expect(await host().runAction('project.build'), 'Compilo demo.');
      expect(asked, isEmpty);
      expect(ran, ['build']);
    });

    test('uno distruttivo chiede il clic: un no non lo fa partire', () async {
      await expectLater(
        host().runAction('project.stop'),
        throwsA(isA<AppControlRefusal>()),
      );
      expect(asked, ['Fermare demo?']);
      expect(ran, isEmpty);
      answer = true;
      expect(await host().runAction('project.stop'), 'Fermato.');
      expect(ran, ['stop']);
    });

    test('uno bloccato dice perché, senza chiedere niente', () async {
      await expectLater(
        host().runAction('project.run'),
        throwsA(
          isA<AppControlRefusal>().having(
            (e) => e.message,
            'message',
            'È già in esecuzione.',
          ),
        ),
      );
      expect(asked, isEmpty);
      expect(ran, isEmpty);
    });

    test('uno che non c\'è manda a rileggere app_actions', () async {
      await expectLater(
        host().runAction('nope'),
        throwsA(
          isA<AppControlRefusal>().having(
            (e) => e.message,
            'message',
            contains('app_actions'),
          ),
        ),
      );
    });

    test('una pagina sconosciuta è rifiutata', () async {
      await expectLater(
        host().openPage('setup'),
        throwsA(isA<AppControlRefusal>()),
      );
    });
  });

  group('askByClick', () {
    Future<void> mount(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const SizedBox()),
    );

    testWidgets('vero solo con «Conferma»', (tester) async {
      await mount(tester);
      final yes = askByClick(title: 'Far lavorare l\'agente?', body: 'x');
      await tester.pumpAndSettle();
      expect(find.text('Far lavorare l\'agente?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('app-control.ask.yes')));
      await tester.pumpAndSettle();
      expect(await yes, isTrue);

      final no = askByClick(title: 'Di nuovo?', body: 'x');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('app-control.ask.no')));
      await tester.pumpAndSettle();
      expect(await no, isFalse);
    });

    testWidgets('senza risposta si chiude da solo e vale no', (tester) async {
      await mount(tester);
      final answer = askByClick(title: 'Nessuno?', body: 'x');
      await tester.pumpAndSettle();
      expect(find.text('Nessuno?'), findsOneWidget);
      await tester.pump(kAppControlAskTimeout + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Nessuno?'), findsNothing);
      expect(await answer, isFalse);
    });
  });
}
