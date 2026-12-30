import 'dart:async';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/card_action_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

InteractionRequest _question({bool multi = false}) => InteractionRequest(
  id: 'ask-1',
  kind: InteractionKind.question,
  title: 'Colore?',
  questions: [
    InteractionQuestion(
      header: 'Tema',
      question: 'Colore?',
      options: const [
        InteractionOption(label: 'Blu', description: 'Freddo'),
        InteractionOption(label: 'Rosso'),
      ],
      multiSelect: multi,
    ),
  ],
);

InteractionRequest _three() => InteractionRequest(
  id: 'ask-3',
  kind: InteractionKind.question,
  title: 'Stile?',
  questions: const [
    InteractionQuestion(
      header: 'Stile',
      question: 'Stile?',
      options: [
        InteractionOption(label: 'Minimal'),
        InteractionOption(label: 'Bold'),
      ],
    ),
    InteractionQuestion(
      header: 'Pagine',
      question: 'Pagine?',
      options: [
        InteractionOption(label: 'Quattro'),
        InteractionOption(label: 'Una'),
      ],
    ),
    InteractionQuestion(
      header: 'Pubblico',
      question: 'Pubblico?',
      options: [
        InteractionOption(label: 'Sposi'),
        InteractionOption(label: 'Aziende'),
      ],
    ),
  ],
);

InteractionRequest _approval({required bool always}) => InteractionRequest(
  id: 'ap-1',
  kind: InteractionKind.approval,
  title: 'chiamare gridcraft · open_workbook',
  detail: '{"path":"/ws/a.xlsx"}',
  offerAlways: always,
);

Future<(InteractionBroker, Future<InteractionAnswer?>)> _pump(
  WidgetTester tester,
  InteractionRequest request,
) async {
  final broker = InteractionBroker();
  final future = broker.request(request);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [interactionBrokerProvider.overrideWithValue(broker)],
      child: MaterialApp(
        home: Scaffold(body: InteractionCard(request: request)),
      ),
    ),
  );
  await tester.pump();
  return (broker, future);
}

InteractionRequest _handoff({bool windowless = false}) => InteractionRequest(
  id: 'ho-1',
  kind: InteractionKind.question,
  title: 'Tocca a te su negozio.example: accedi al tuo account',
  questions: const [
    InteractionQuestion(
      header: 'Tocca a te',
      question: 'Tocca a te su negozio.example: accedi al tuo account',
      options: [
        InteractionOption(label: kHandoffReturn),
        InteractionOption(label: kHandoffDecline),
      ],
    ),
  ],
  handoff: InteractionHandoff(
    site: 'negozio.example',
    remote: true,
    windowless: windowless,
  ),
);

const _linkCard = InteractionRequest(
  id: 'ln-1',
  kind: InteractionKind.question,
  title: 'Collega il tuo Chrome',
  questions: [
    InteractionQuestion(
      header: 'Browser',
      question: 'Collega il tuo Chrome',
      options: [
        InteractionOption(label: kChromeLinkDone),
        InteractionOption(label: kChromeLinkDecline),
      ],
      allowText: false,
    ),
  ],
  chromeLink: InteractionChromeLink(flavor: 'chrome', directory: 'Profile 1'),
);

void main() {
  group('«Collega il tuo Chrome»', () {
    testWidgets('mostra i passi; Esc non la salta, «Non adesso» risponde', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (_, future) = await _pump(tester, _linkCard);
      expect(find.text('chrome://inspect/#remote-debugging'), findsOneWidget);
      expect(
        find.text('Allow remote debugging for this browser instance'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('ask.send')), findsNothing);
      var over = false;
      unawaited(future.then((_) => over = true));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(over, isFalse);
      await tester.tap(find.byKey(const ValueKey('chrome.link.decline')));
      await tester.pump();
      expect((await future)!.choices['Collega il tuo Chrome'], [
        kChromeLinkDecline,
      ]);
    });

    testWidgets('stretta non sborda', (tester) async {
      tester.view.physicalSize = const Size(340, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, _linkCard);
      expect(tester.takeException(), isNull);
    });
  });

  group('passaggio di controllo del browser', () {
    const asked = 'Tocca a te su negozio.example: accedi al tuo account';

    testWidgets('prendi, poi restituisci', (tester) async {
      final (_, future) = await _pump(tester, _handoff());
      expect(find.text('accedi al tuo account'), findsOneWidget);
      expect(find.text('Tocca a te su negozio.example'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('handoff.take')));
      await tester.pump();
      expect(find.byKey(const ValueKey('handoff.taken')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('handoff.return')));
      await tester.pump();
      expect((await future)!.choices[asked], [kHandoffReturn]);
    });

    testWidgets('si restituisce anche senza aver preso', (tester) async {
      final (_, future) = await _pump(tester, _handoff());
      await tester.tap(find.byKey(const ValueKey('handoff.return')));
      await tester.pump();
      expect((await future)!.choices[asked], [kHandoffReturn]);
    });

    testWidgets('«Non adesso»', (tester) async {
      final (_, future) = await _pump(tester, _handoff());
      await tester.tap(find.byKey(const ValueKey('handoff.decline')));
      await tester.pump();
      expect((await future)!.choices[asked], [kHandoffDecline]);
    });

    testWidgets('senza finestra manda al telefono, stretta non sborda', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(340, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, _handoff(windowless: true));
      expect(find.byKey(const ValueKey('handoff.take')), findsNothing);
      expect(find.textContaining('dal telefono collegato'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('question card', () {
    testWidgets('pick an option and send', (tester) async {
      final (_, future) = await _pump(tester, _question());
      expect(find.text('Tema'), findsOneWidget);
      expect(find.text('Freddo'), findsOneWidget);
      await tester.tap(find.text('Blu'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();
      expect((await future)!.choices['Colore?'], ['Blu']);
    });

    testWidgets('send stays disabled until something is chosen', (
      tester,
    ) async {
      await _pump(tester, _question());
      final send = tester.widget<ForwardButton>(
        find.byKey(const ValueKey('ask.send')),
      );
      expect(send.onPressed, isNull);
      // «Salta» sempre a sinistra, «Invia» a destra.
      expect(
        tester.getCenter(find.byKey(const ValueKey('ask.skip'))).dx <
            tester.getCenter(find.byKey(const ValueKey('ask.send'))).dx,
        isTrue,
      );
    });

    testWidgets('key 2 picks the second option, Enter sends', (tester) async {
      final (_, future) = await _pump(tester, _question());
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect((await future)!.choices['Colore?'], ['Rosso']);
    });

    testWidgets('Esc skips', (tester) async {
      final (_, future) = await _pump(tester, _question());
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect((await future)!.skipped, isTrue);
    });

    testWidgets('«Salta» skips', (tester) async {
      final (_, future) = await _pump(tester, _question());
      await tester.tap(find.byKey(const ValueKey('ask.skip')));
      await tester.pump();
      expect((await future)!.skipped, isTrue);
    });

    testWidgets('multiSelect keeps two choices', (tester) async {
      final (_, future) = await _pump(tester, _question(multi: true));
      await tester.tap(find.text('Blu'));
      await tester.pump();
      await tester.tap(find.text('Rosso'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();
      expect((await future)!.choices['Colore?'], ['Blu', 'Rosso']);
    });

    testWidgets('a single choice replaces the previous one', (tester) async {
      final (_, future) = await _pump(tester, _question());
      await tester.tap(find.text('Blu'));
      await tester.pump();
      await tester.tap(find.text('Rosso'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();
      expect((await future)!.choices['Colore?'], ['Rosso']);
    });

    testWidgets('«Altro…» text is sent as free text', (tester) async {
      final (_, future) = await _pump(tester, _question());
      await tester.enterText(
        find.byKey(const ValueKey('ask.text.0')),
        'verde bosco',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();
      final answer = (await future)!;
      expect(answer.texts['Colore?'], 'verde bosco');
      expect(answer.choices['Colore?'] ?? const <String>[], isEmpty);
    });
  });

  testWidgets('a digit typed in «Altro…» stays text', (tester) async {
    final (_, future) = await _pump(tester, _question());
    await tester.tap(find.byKey(const ValueKey('ask.text.0')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ask.skip')));
    await tester.pump();
    await future;
    // Il 2 non ha scelto «Rosso»: nessuna opzione evidenziata dopo.
    final rosso = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('ask.option.Colore?.1')),
    );
    expect(rosso.style?.backgroundColor?.resolve({}), isNull);
  });

  // Prova dell'utente 2026-11-06: quattro domande tutte insieme erano
  // troppe. Una per volta, e in alto a destra si passa dall'una all'altra.
  group('several questions, one at a time', () {
    testWidgets('only the first is shown, with 1/3 and the steps', (
      tester,
    ) async {
      await _pump(tester, _three());
      expect(find.text('Stile?'), findsOneWidget);
      expect(find.text('Pagine?'), findsNothing);
      expect(find.text('1/3'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        expect(find.byKey(ValueKey('ask.step.$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('ask.send')), findsNothing);
    });

    testWidgets('a single choice moves on to the next question', (
      tester,
    ) async {
      await _pump(tester, _three());
      await tester.tap(find.text('Minimal'));
      await tester.pump();
      expect(find.text('Pagine?'), findsOneWidget);
      expect(find.text('2/3'), findsOneWidget);
    });

    testWidgets('back and forth keeps the answers', (tester) async {
      await _pump(tester, _three());
      await tester.tap(find.text('Bold'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.prev')));
      await tester.pump();
      expect(find.text('Stile?'), findsOneWidget);
      final bold = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('ask.option.Stile?.1')),
      );
      expect(bold.style?.backgroundColor?.resolve({}), isNotNull);
      await tester.tap(find.byKey(const ValueKey('ask.next')));
      await tester.pump();
      expect(find.text('Pagine?'), findsOneWidget);
    });

    testWidgets('a step jumps straight to its question, and shows it is '
        'answered', (tester) async {
      await _pump(tester, _three());
      await tester.tap(find.text('Minimal'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.step.2')));
      await tester.pump();
      expect(find.text('Pubblico?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ask.step.0')),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ask.step.1')),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
    });

    testWidgets('«Invia» comes when every question has an answer, and sends '
        'them all', (tester) async {
      final (broker, future) = await _pump(tester, _three());
      await tester.tap(find.text('Minimal'));
      await tester.pump();
      await tester.tap(find.text('Una'));
      await tester.pump();
      expect(find.byKey(const ValueKey('ask.send')), findsNothing);
      await tester.tap(find.text('Aziende'));
      await tester.pump();
      // L'ultima non va avanti da sola: si manda con «Invia».
      expect(find.text('Pubblico?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();
      // Senza risposta il future non finisce mai: lo si guarda prima.
      expect(broker.pending, isEmpty);
      final answer = (await future)!;
      expect(answer.choices, {
        'Stile?': ['Minimal'],
        'Pagine?': ['Una'],
        'Pubblico?': ['Aziende'],
      });
    });

    testWidgets('keys: a digit answers the question on screen, arrows move', (
      tester,
    ) async {
      final (broker, future) = await _pump(tester, _three());
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Pagine?'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(find.text('Pubblico?'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(broker.pending, isEmpty);
      expect((await future)!.choices, {
        'Stile?': ['Minimal'],
        'Pagine?': ['Una'],
        'Pubblico?': ['Sposi'],
      });
    });

    testWidgets('Enter on an answered step goes on, never sends half', (
      tester,
    ) async {
      final (broker, _) = await _pump(tester, _three());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('Stile?'), findsOneWidget);
      expect(broker.pending, hasLength(1));
    });
  });

  group('approval card', () {
    testWidgets('MCP: three buttons, «Sempre» answers project', (tester) async {
      final (_, future) = await _pump(tester, _approval(always: true));
      expect(find.text('Posso chiamare gridcraft · open_workbook?'), findsOne);
      expect(find.text('Non succede niente finché non rispondi.'), findsOne);
      expect(find.text('Consenti una volta'), findsOne);
      // «Consenti sempre» con scudo e lucchetto, al centro della barra.
      expect(find.text('Consenti sempre'), findsOne);
      expect(find.text('in questo progetto'), findsOne);
      expect(find.byType(ShieldLockIcon), findsOne);
      expect(find.text('Non consentire'), findsOne);
      final never = tester.getCenter(find.text('Non consentire')).dx;
      final always = tester.getCenter(find.text('Consenti sempre')).dx;
      final once = tester.getCenter(find.text('Consenti una volta')).dx;
      expect(never < always && always < once, isTrue);
      await tester.tap(find.text('Consenti sempre'));
      await tester.pump();
      expect((await future)!.approval, ApprovalScope.project);
    });

    testWidgets('risky command: no «Sempre»', (tester) async {
      final (_, future) = await _pump(tester, _approval(always: false));
      expect(find.text('Consenti sempre'), findsNothing);
      await tester.tap(find.text('Non consentire'));
      await tester.pump();
      expect((await future)!.approval, ApprovalScope.never);
    });

    testWidgets('details are visible before you answer, and can be hidden', (
      tester,
    ) async {
      // La spec MCP: chi approva vede cosa esce, prima che esca.
      await _pump(tester, _approval(always: false));
      expect(find.text('{"path":"/ws/a.xlsx"}'), findsOne);
      await tester.tap(find.text('Nascondi dettagli'));
      await tester.pump();
      expect(find.text('{"path":"/ws/a.xlsx"}'), findsNothing);
    });
  });
}
