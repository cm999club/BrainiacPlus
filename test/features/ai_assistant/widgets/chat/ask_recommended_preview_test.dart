// Le domande di `ask`: il segno «Consigliata» e l'anteprima di una scelta.
//
// PNG del prima e del dopo, su richiesta:
//   mkdir -p /abs/cartella && ASK_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/widgets/chat/ask_recommended_preview_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/option_preview.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/png_fonts.dart';

const _layoutCall = {
  'questions': [
    {
      'header': 'Layout',
      'question': 'Come dispongo la pagina dei prodotti?',
      'options': [
        {
          'label': 'Griglia a schede',
          'description': 'Tre colonne, foto grande, prezzo sotto.',
          'recommended': true,
          'preview':
              '# Prodotti\n'
              '[img | Lampada | € 24] [img | Sgabello | € 31] [img | Vaso | € 18]\n'
              '[btn: Mostra altri]',
        },
        {
          'label': 'Elenco compatto',
          'description': 'Una riga per prodotto, miniatura a sinistra.',
          'preview':
              '# Prodotti\n'
              '[img] [Lampada | € 24 · disponibile]\n'
              '[img] [Sgabello | € 31 · ultimi 3]\n'
              '[img] [Vaso | € 18 · disponibile]',
        },
        {
          'label': 'Tabella',
          'description': 'Colonne ordinabili, per chi confronta.',
          'preview':
              'DataTable(columns: [\n'
              "  DataColumn(label: Text('Nome')),\n"
              "  DataColumn(label: Text('Prezzo'), numeric: true),\n"
              "  DataColumn(label: Text('Stock'), numeric: true),\n"
              '], rows: prodotti.map(riga).toList())',
        },
      ],
    },
  ],
};

const _shortCall = {
  'question': 'Che nome do al ramo?',
  'options': ['feature/carrello (Consigliata)', 'fix/carrello', 'wip'],
};

InteractionRequest _request(String id, Map<String, Object?> call) {
  final parsed = parseAskQuestions(jsonEncode(call));
  return InteractionRequest(
    id: id,
    kind: InteractionKind.question,
    title: parsed.questions.first.question,
    questions: parsed.questions,
  );
}

/// Com'era prima: niente segno né anteprima, e «(Consigliata)» resta
/// nell'etichetta come l'aveva scritta il modello.
InteractionRequest _plain(String id, Map<String, Object?> call) {
  final rich = _request(id, call);
  return InteractionRequest(
    id: id,
    kind: InteractionKind.question,
    title: rich.title,
    questions: [
      for (final q in rich.questions)
        InteractionQuestion(
          header: q.header,
          question: q.question,
          multiSelect: q.multiSelect,
          options: [
            for (final o in q.options)
              InteractionOption(
                label: o.recommended && call == _shortCall
                    ? '${o.label} (Consigliata)'
                    : o.label,
                description: o.description,
              ),
          ],
        ),
    ],
  );
}

Future<void> _pump(
  WidgetTester tester,
  List<InteractionRequest> requests, {
  Key? frame,
}) async {
  final broker = InteractionBroker();
  for (final r in requests) {
    unawaited(broker.request(r));
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [interactionBrokerProvider.overrideWithValue(broker)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        home: Scaffold(
          backgroundColor: const Color(0xFF15122E),
          body: SingleChildScrollView(
            child: RepaintBoundary(
              key: frame,
              child: Container(
                color: const Color(0xFF15122E),
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    for (final r in requests) InteractionCard(request: r),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('parseAskQuestions', () {
    test('recommended e preview passano, e tornano dal JSON', () {
      final q = parseAskQuestions(jsonEncode(_layoutCall)).questions.single;
      expect([for (final o in q.options) o.recommended], [true, false, false]);
      expect(q.options[1].preview, startsWith('# Prodotti'));
      final back = InteractionOption.fromJson(q.options.first.toJson())!;
      expect((back.recommended, back.preview), (true, q.options[0].preview));
      expect(
        const InteractionOption(label: 'x').toJson().keys,
        isNot(anyOf(contains('recommended'), contains('preview'))),
      );
    });

    test('«(Consigliata)» in fondo diventa il segno, l\'etichetta pulita', () {
      final q = parseAskQuestions(jsonEncode(_shortCall)).questions.single;
      expect(q.options.first.label, 'feature/carrello');
      expect(q.options.first.recommended, isTrue);
      final en = parseAskQuestions(
        '{"question":"x?","options":[{"label":"A [Recommended]"},"B"]}',
      ).questions.single;
      expect((en.options[0].label, en.options[0].recommended), ('A', true));
    });

    test('scelta singola: una consigliata sola, la prima', () {
      final q = parseAskQuestions(
        '{"question":"x?","options":[{"label":"A"},'
        '{"label":"B","recommended":true},{"label":"C","recommended":"true"}]}',
      ).questions.single;
      expect([for (final o in q.options) o.recommended], [false, true, false]);
      final multi = parseAskQuestions(
        '{"questions":[{"question":"x?","multiSelect":true,"options":['
        '{"label":"A","recommended":true},{"label":"B","recommended":true}]}]}',
      ).questions.single;
      expect([for (final o in multi.options) o.recommended], [true, true]);
    });

    test('un\'anteprima lunga si taglia, una vuota non c\'è', () {
      final q = parseAskQuestions(
        jsonEncode({
          'question': 'x?',
          'options': [
            {'label': 'A', 'preview': 'y' * 5000},
            {'label': 'B', 'preview': '   '},
          ],
        }),
      ).questions.single;
      expect(q.options[0].preview!.length, kAskPreviewMax);
      expect(q.options[1].preview, isNull);
    });
  });

  group('parseWireframe', () {
    test('righe di riquadri, titolo, linea, pulsante, scheda', () {
      final rows = parseWireframe(
        '# Prodotti\n[img | Lampada | € 24] [img: logo]\n---\n[btn: Compra] [Nota | due]',
      )!;
      expect(rows[0], isA<WireHeading>());
      final cards = (rows[1] as WireBlocks).blocks;
      expect((cards[0] as WireCard).lines, ['Lampada', '€ 24']);
      expect((cards[1] as WireImage).caption, 'logo');
      expect(rows[2], isA<WireDivider>());
      final last = (rows[3] as WireBlocks).blocks;
      expect((last[0] as WireButton).label, 'Compra');
      expect((last[1] as WireText).lines, ['Nota', 'due']);
    });

    test('il codice non è uno schema', () {
      expect(parseWireframe('final x = list[0];\nprint(x);'), isNull);
      expect(parseWireframe("DataColumn(label: Text('a')),"), isNull);
      expect(parseWireframe(''), isNull);
    });
  });

  testWidgets('il segno «Consigliata» e l\'anteprima della consigliata', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, [_request('a', _layoutCall)]);
    expect(find.byKey(const ValueKey('ask.recommended')), findsOneWidget);
    expect(find.text('Sgabello'), findsWidgets);
  });

  testWidgets('l\'anteprima segue il puntatore e poi la scelta', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, [_request('a', _layoutCall)]);
    const q = 'Come dispongo la pagina dei prodotti?';
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('ask.option.$q.2'))),
    );
    await tester.pump();
    expect(find.textContaining('DataColumn'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask.option.$q.1')));
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(find.text('€ 24 · disponibile'), findsWidgets);
  });

  testWidgets('stretta: l\'anteprima va sotto, niente overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(380, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, [
      _request('a', _layoutCall),
      _request('b', _shortCall),
    ]);
    expect(tester.takeException(), isNull);
    expect(find.text('Sgabello'), findsWidgets);
  });

  final pngDir = Platform.environment['ASK_PNG'];
  group('PNG', () {
    setUpAll(loadPngFonts);
    for (final after in [false, true]) {
      testWidgets(after ? 'dopo' : 'prima', (tester) async {
        tester.view.physicalSize = const Size(1640, 2000);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        const frame = ValueKey('frame');
        await _pump(tester, [
          if (after) _request('a', _layoutCall) else _plain('a', _layoutCall),
          if (after) _request('b', _shortCall) else _plain('b', _shortCall),
        ], frame: frame);
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await tester.pump();
        }
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(frame),
          );
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$pngDir/ask-${after ? 'dopo' : 'prima'}.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }, skip: pngDir == null ? 'ASK_PNG=<cartella> per i PNG' : null);
}
