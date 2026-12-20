import 'package:brainiac_plus/core/debug/error_overlay.dart';
import 'package:brainiac_plus/core/debug/error_reporter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ErrorEntry _entry(
  String message, {
  String context = 'zone',
  int count = 1,
  String frame = '#0      qualcosa (file.dart:1:1)',
}) => ErrorEntry(
  error: StateError(message),
  stackTrace: StackTrace.fromString(frame),
  timestamp: DateTime(2026, 8, 27, 14, 30),
  context: context,
  count: count,
);

Future<void> _pump(WidgetTester tester, List<ErrorEntry> entries) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: ErrorBanner(entries: entries)),
        ),
      ),
    );

void main() {
  final reporter = ErrorReporter.instance;

  setUp(() {
    reporter.clear();
    reporter.useSink(null);
  });

  testWidgets('mostra il messaggio, il contesto e l\'ora', (tester) async {
    await _pump(tester, [_entry('qualcosa è andato storto')]);

    expect(find.textContaining('qualcosa è andato storto'), findsOneWidget);
    expect(find.text('zone'), findsOneWidget);
    expect(find.text('14:30:00'), findsOneWidget);
  });

  testWidgets('un errore ripetuto mostra il conteggio', (tester) async {
    await _pump(tester, [_entry('rotto', count: 42)]);
    expect(find.text('×42'), findsOneWidget);
  });

  testWidgets('con un solo errore non c\'è navigazione', (tester) async {
    await _pump(tester, [_entry('solo')]);

    expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
    expect(find.textContaining('/'), findsNothing);
  });

  testWidgets('con più errori si naviga a ritroso senza perderne nessuno', (
    tester,
  ) async {
    await _pump(tester, [
      _entry('il più vecchio'),
      _entry('quello di mezzo'),
      _entry('il più recente'),
    ]);

    // Apre sull'ultimo: è quello che è appena successo.
    expect(find.textContaining('il più recente'), findsOneWidget);
    expect(find.text('3/3'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pump();
    expect(find.textContaining('quello di mezzo'), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pump();
    expect(find.textContaining('il più vecchio'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pump();
    expect(find.textContaining('quello di mezzo'), findsOneWidget);
  });

  testWidgets('lo stack trace si apre e si chiude', (tester) async {
    await _pump(tester, [_entry('rotto', frame: '#0      colpevole (x.dart)')]);

    expect(find.textContaining('colpevole'), findsNothing);

    await tester.tap(find.text('Stack trace'));
    await tester.pump();
    expect(find.textContaining('colpevole'), findsOneWidget);

    await tester.tap(find.text('Riduci'));
    await tester.pump();
    expect(find.textContaining('colpevole'), findsNothing);
  });

  testWidgets('«Copia» mette negli appunti messaggio, contesto e stack', (
    tester,
  ) async {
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
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pump(tester, [
      _entry('rotto', context: 'platform', frame: '#0      colpevole (x.dart)'),
    ]);
    await tester.tap(find.text('Copia'));
    await tester.pumpAndSettle();

    // Serve per essere incollato in una segnalazione: senza stack e contesto
    // non è diagnosticabile.
    expect(copied, contains('rotto'));
    expect(copied, contains('[platform]'));
    expect(copied, contains('colpevole'));
  });

  testWidgets('la X chiude solo l\'errore mostrato', (tester) async {
    reporter.report(Exception('uno'), null, context: 'a', echo: false);
    reporter.report(Exception('due'), null, context: 'b', echo: false);
    final entries = reporter.errors.value;

    await _pump(tester, entries);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(reporter.errors.value, hasLength(1));
    expect(reporter.errors.value.single.context, 'a');
  });

  testWidgets('«Ignora tutti» svuota la lista', (tester) async {
    reporter.report(Exception('uno'), null, echo: false);
    reporter.report(Exception('due'), null, echo: false);

    await _pump(tester, reporter.errors.value);
    await tester.tap(find.text('Ignora tutti'));
    await tester.pump();

    expect(reporter.errors.value, isEmpty);
  });

  testWidgets('il banner non richiede un Overlay: si monta sopra il Navigator '
      'e un tooltip lo farebbe esplodere a ogni frame', (tester) async {
    // Regressione: la prima versione usava Tooltip, che cerca un Overlay
    // antenato. Montato lì sopra non ne trova nessuno e lancia — il banner
    // degli errori diventava esso stesso la fonte degli errori, 600 volte.
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Center(child: ErrorBanner(entries: [_entry('rotto')])),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('rotto'), findsOneWidget);
  });

  testWidgets('l\'overlay lascia passare il contenuto quando non ci sono '
      'errori', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ErrorOverlay(
          child: Text('app', textDirection: TextDirection.ltr),
        ),
      ),
    );

    expect(find.text('app'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });

  testWidgets('toccare il testo dell\'errore non richiede un Overlay', (
    tester,
  ) async {
    // Regressione: con SelectableText, un tap apriva gli handle di
    // selezione, che cercano un Overlay antenato. Il banner vive sopra il
    // Navigator, quindi non ne trova: il pannello degli errori diventava
    // di nuovo la fonte degli errori, stavolta al primo tocco.
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Center(child: ErrorBanner(entries: [_entry('rotto')])),
        ),
      ),
    );

    await tester.tap(find.textContaining('rotto'));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
