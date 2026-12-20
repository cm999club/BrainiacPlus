import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/unparsed_tool_call.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// La risposta vera che l'utente ha visto nella bolla, al posto della
/// risposta alla sua domanda.
const _leaked = '''<tool_call>
<function=Bash>
<parameter=command>
ls -la /workspace 2>/dev/null || pwd
</parameter>
<parameter=description>
List workspace root contents
</parameter>
</function>
</tool_call>''';

void main() {
  group('riconoscere una chiamata non consumata', () {
    test('la forma esatta vista in chat viene riconosciuta', () {
      expect(looksLikeUnconsumedToolCall(_leaked), isTrue);
    });

    test('anche con spazi davanti, come arriva dallo streaming', () {
      expect(looksLikeUnconsumedToolCall('\n\n$_leaked'), isTrue);
    });

    test('una risposta che PARLA di tool call resta prosa: il controllo è '
        'ancorato all\'inizio, o incornicerebbe come guasto una '
        'spiegazione legittima', () {
      expect(
        looksLikeUnconsumedToolCall(
          'Il modello a volte emette `<tool_call>` invece di rispondere.',
        ),
        isFalse,
      );
    });

    test('una risposta normale non viene incorniciata', () {
      expect(
        looksLikeUnconsumedToolCall('Nel workspace trovo 7 progetti.'),
        isFalse,
      );
    });

    test('testo vuoto non è un guasto', () {
      expect(looksLikeUnconsumedToolCall('   '), isFalse);
    });
  });

  group('la striscia', () {
    Future<void> pump(WidgetTester tester, {VoidCallback? onRetry}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UnparsedToolCallNotice(raw: _leaked, onRetry: onRetry),
            ),
          ),
        );

    testWidgets('dice cosa è successo e non mostra il grezzo per primo: '
        'il grezzo è la prova, non la risposta', (tester) async {
      await pump(tester);

      expect(
        find.text('Ha provato a usare uno strumento che qui non esiste'),
        findsOneWidget,
      );
      expect(find.textContaining('<function=Bash>'), findsNothing);
    });

    testWidgets('il grezzo si apre, perché è l\'unica prova di cosa ha '
        'prodotto il modello', (tester) async {
      await pump(tester);

      await tester.tap(find.text('Mostra il grezzo'));
      await tester.pumpAndSettle();

      expect(find.textContaining('<function=Bash>'), findsOneWidget);
    });

    testWidgets('«Riprova» compare solo se c\'è davvero qualcosa da '
        'rigenerare', (tester) async {
      await pump(tester);
      expect(find.text('Riprova'), findsNothing);

      var retried = false;
      await pump(tester, onRetry: () => retried = true);
      await tester.tap(find.text('Riprova'));
      expect(retried, isTrue);
    });
  });

  group('il parser impara la forma XML', () {
    final parser = ToolCallParser();

    test('uno strumento che ESISTE diventa una chiamata eseguibile', () {
      final calls = parser.parse('''<tool_call>
<function=run>
<parameter=command>
flutter test
</parameter>
</function>
</tool_call>''');

      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.run);
      expect(calls.single.command, 'flutter test');
    });

    test('«Bash» NON si traduce a indovinare: eseguire la cosa sbagliata è '
        'peggio che non eseguire', () {
      expect(parser.parse(_leaked), isEmpty);
    });

    test('ma la riconosce come chiamata, così lo strip può toglierla dalla '
        'prosa invece di lasciarla a vista', () {
      expect(parser.hasToolCalls(_leaked), isTrue);
    });

    test('i blocchi ```tool continuano a funzionare', () {
      final calls = parser.parse(
        '```tool\n{"tool": "run", "command": "echo ciao"}\n```',
      );

      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.run);
    });
  });
}
