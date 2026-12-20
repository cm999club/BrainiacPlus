import 'package:brainiac_plus/features/ai_assistant/widgets/chat/reasoning_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(body: Center(child: child)),
  );

  testWidgets('collapsed by default: header shown, body hidden', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const ReasoningPanel(reasoning: 'line one\nline two')),
    );

    expect(find.text('Ragionamento'), findsOneWidget);
    expect(find.text('· 2 righe'), findsOneWidget);
    expect(find.text('line one\nline two'), findsNothing);
  });

  testWidgets('tapping the header reveals the reasoning body', (tester) async {
    await tester.pumpWidget(
      host(const ReasoningPanel(reasoning: 'the private thought')),
    );

    await tester.tap(find.text('Ragionamento'));
    await tester.pumpAndSettle();

    expect(find.text('the private thought'), findsOneWidget);
    expect(find.text('· 1 riga'), findsOneWidget);
  });

  testWidgets('initiallyExpanded shows the body immediately', (tester) async {
    await tester.pumpWidget(
      host(
        const ReasoningPanel(
          reasoning: 'streaming thought',
          initiallyExpanded: true,
        ),
      ),
    );

    expect(find.text('streaming thought'), findsOneWidget);
  });

  testWidgets('live: the panel follows the end of a long reasoning and lays '
      'out only its tail', (tester) async {
    final long = List.generate(3000, (i) => 'passo $i').join('\n');
    await tester.pumpWidget(
      host(
        ReasoningPanel(reasoning: long, initiallyExpanded: true, live: true),
      ),
    );

    final shown = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(shown.length, ReasoningPanel.liveTailChars + 1);
    expect(shown, startsWith('…'));
    expect(shown, endsWith('passo 2999'));
    // Anchored at the bottom: the newest line is in view, not below the
    // fold.
    final view = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(view.reverse, isTrue);
  });

  test('once the answer lands, the whole reasoning is shown again', () {
    final long = 'x' * (ReasoningPanel.liveTailChars * 2);
    expect(ReasoningPanel.visibleText(long, live: false), long);
    expect(ReasoningPanel.visibleText('breve', live: true), 'breve');
  });

  testWidgets('si richiude quando la risposta arriva: restava spalancato per '
      'sempre, perché un `late _expanded` non si rivaluta a un rebuild', (
    tester,
  ) async {
    // Mentre il modello pensa: aperto, come serve.
    await tester.pumpWidget(
      host(
        const ReasoningPanel(
          reasoning: 'line one\nline two',
          initiallyExpanded: true,
          live: true,
        ),
      ),
    );
    expect(find.text('line one\nline two'), findsOneWidget);

    // La risposta arriva: MessageBubble ricostruisce con expanded false.
    await tester.pumpWidget(
      host(const ReasoningPanel(reasoning: 'line one\nline two')),
    );
    await tester.pumpAndSettle();

    expect(find.text('line one\nline two'), findsNothing);
  });

  testWidgets('ma NON richiude quello che hai aperto tu: lo streaming non '
      'deve togliere di sotto quello che stai leggendo', (tester) async {
    await tester.pumpWidget(
      host(
        const ReasoningPanel(
          reasoning: 'line one\nline two',
          initiallyExpanded: true,
          live: true,
        ),
      ),
    );
    // Lo chiudi e lo riapri tu: da qui in poi comandi tu.
    await tester.tap(find.text('Ragionamento'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ragionamento'));
    await tester.pumpAndSettle();
    expect(find.text('line one\nline two'), findsOneWidget);

    await tester.pumpWidget(
      host(const ReasoningPanel(reasoning: 'line one\nline two')),
    );
    await tester.pumpAndSettle();

    expect(find.text('line one\nline two'), findsOneWidget);
  });

  _onExpandedChangedTests();
}

void _onExpandedChangedTests() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(body: Center(child: child)),
  );

  testWidgets('onExpandedChanged dice cosa ha deciso l\'utente dalla testata', (
    tester,
  ) async {
    final log = <bool>[];
    await tester.pumpWidget(
      host(
        ReasoningPanel(
          reasoning: 'x',
          initiallyExpanded: true,
          onExpandedChanged: log.add,
        ),
      ),
    );
    await tester.tap(find.text('Ragionamento'));
    await tester.pumpAndSettle();
    expect(log, [false]);
    await tester.tap(find.text('Ragionamento'));
    await tester.pumpAndSettle();
    expect(log, [false, true]);
  });

  testWidgets('richiudersi da solo non lo chiama: non è una scelta', (
    tester,
  ) async {
    final log = <bool>[];
    await tester.pumpWidget(
      host(
        ReasoningPanel(
          reasoning: 'x',
          initiallyExpanded: true,
          live: true,
          onExpandedChanged: log.add,
        ),
      ),
    );
    await tester.pumpWidget(
      host(ReasoningPanel(reasoning: 'x', onExpandedChanged: log.add)),
    );
    await tester.pumpAndSettle();
    expect(log, isEmpty);
  });
}
