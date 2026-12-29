// Le domande e le approvazioni già decise, nella cronologia: tessere con
// gettoni invece di «Hai scelto: …».
//
// PNG del prima e del dopo, su richiesta:
//   mkdir -p /abs/cartella && RECORD_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/widgets/chat/interaction_record_tile_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_record_tile.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/png_fonts.dart';

const _browserQ = InteractionQuestion(
  header: 'Browser',
  question: 'Dove lavoro?',
  groups: [
    InteractionOptionGroup(
      id: 'everyday',
      label: 'Il tuo Chrome',
      tone: InteractionTone.amber,
      mark: InteractionMark.chrome,
    ),
  ],
  options: [
    InteractionOption(
      label: 'Il tuo Chrome, profilo «Lavoro» (giulia@esempio.it)',
      group: 'everyday',
      title: 'Lavoro',
      mark: InteractionMark.chrome,
      person: true,
      tint: 0xFF3B6FD8,
    ),
    InteractionOption(label: 'La finestra di BrainiacPlus'),
  ],
);

final _browser = InteractionRecord(
  request: const InteractionRequest(
    id: 'r1',
    kind: InteractionKind.question,
    title: 'Dove lavoro?',
    questions: [_browserQ],
  ),
  answer: InteractionAnswer(
    choices: {
      'Dove lavoro?': [_browserQ.options.first.label],
    },
  ),
);

final _layout = InteractionRecord(
  request: const InteractionRequest(
    id: 'r2',
    kind: InteractionKind.question,
    title: 'Come dispongo la pagina dei prodotti?',
    questions: [
      InteractionQuestion(
        header: 'Layout',
        question: 'Come dispongo la pagina dei prodotti?',
        options: [
          InteractionOption(label: 'Griglia a schede', recommended: true),
          InteractionOption(label: 'Elenco compatto'),
        ],
      ),
      InteractionQuestion(
        header: 'Colori',
        question: 'Che colori uso?',
        options: [
          InteractionOption(label: 'Quelli del logo'),
          InteractionOption(label: 'Neutri'),
        ],
      ),
    ],
  ),
  answer: const InteractionAnswer(
    choices: {
      'Come dispongo la pagina dei prodotti?': ['Griglia a schede'],
    },
    texts: {'Che colori uso?': 'blu notte e corallo'},
  ),
);

InteractionRecord _approval(
  String id,
  String title,
  ApprovalScope? scope,
  InteractionLook look,
) => InteractionRecord(
  request: InteractionRequest(
    id: id,
    kind: InteractionKind.approval,
    title: title,
    look: look,
  ),
  answer: scope == null ? null : InteractionAnswer(approval: scope),
);

final _command = _approval(
  'r3',
  'eseguire «sudo rm -rf build/»',
  ApprovalScope.once,
  const InteractionLook(
    subject: InteractionSubject.command,
    risk: InteractionRisk.danger,
    label: 'Comando nel terminale',
  ),
);

final _mcp = _approval(
  'r4',
  'usare «open_workbook» di gridcraft (server non fidato)',
  ApprovalScope.project,
  const InteractionLook(
    subject: InteractionSubject.mcp,
    label: 'Server MCP · gridcraft',
  ),
);

final _whatsapp = _approval(
  'r5',
  'WhatsApp: inviare a Mario (+39333000111)',
  ApprovalScope.never,
  const InteractionLook(
    subject: InteractionSubject.whatsapp,
    label: 'WhatsApp · Mario',
  ),
);

final _instagram = _approval(
  'r7',
  'pubblicare questo reel su @casa.di.prova',
  ApprovalScope.once,
  const InteractionLook(
    subject: InteractionSubject.instagram,
    label: 'Instagram · @casa.di.prova',
  ),
);

final _skipped = InteractionRecord(
  request: const InteractionRequest(
    id: 'r6',
    kind: InteractionKind.question,
    title: 'Che nome do al ramo?',
    questions: [
      InteractionQuestion(
        header: 'Ramo',
        question: 'Che nome do al ramo?',
        options: [
          InteractionOption(label: 'feature/carrello'),
          InteractionOption(label: 'wip'),
        ],
      ),
    ],
  ),
  answer: const InteractionAnswer(skipped: true),
);

final _all = [
  _browser,
  _layout,
  _command,
  _mcp,
  _whatsapp,
  _instagram,
  _skipped,
];

/// La riga di prima (la vecchia `_InteractionRecordLine`), per la PNG.
class _OldLine extends StatelessWidget {
  final InteractionRecord record;
  const _OldLine(this.record);

  @override
  Widget build(BuildContext context) {
    final question = record.request.kind == InteractionKind.question;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            question ? Icons.help_outline : Icons.shield_outlined,
            size: 16,
            color: question ? const Color(0xFFB9A4FF) : const Color(0xFFFFB547),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  question
                      ? record.request.title
                      : 'Posso ${record.request.title}?',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.8)),
                ),
                Text(
                  record.outcome,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  List<InteractionRecord> records, {
  bool old = false,
  Key? frame,
}) async {
  await tester.pumpWidget(
    MaterialApp(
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final r in records)
                    old ? _OldLine(r) : InteractionRecordTile(r),
                ],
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
  testWidgets(
    'una scelta è un gettone col suo segno, la stella se consigliata',
    (tester) async {
      await _pump(tester, [_browser, _layout]);
      expect(find.text('Lavoro'), findsOneWidget);
      expect(find.text('GL'), findsNothing);
      expect(find.text('L'), findsOneWidget); // le iniziali dell'account
      expect(find.text('Griglia a schede'), findsOneWidget);
      expect(find.byKey(const ValueKey('record.star')), findsOneWidget);
      expect(find.text('«blu notte e corallo»'), findsOneWidget);
      expect(find.text('Colori'), findsOneWidget);
    },
  );

  testWidgets('le approvazioni dicono l\'esito con parole e colore', (
    tester,
  ) async {
    await _pump(tester, [_command, _mcp, _whatsapp, _skipped]);
    expect(find.text('Consentito una volta'), findsOneWidget);
    expect(find.text('Sempre, per questo progetto'), findsOneWidget);
    expect(find.text('Non consentito'), findsOneWidget);
    expect(find.text('Saltata: decide l\'agente'), findsOneWidget);
    expect(find.text('Server MCP · gridcraft'), findsOneWidget);
  });

  testWidgets('il testo per il lettore di schermo resta la trascrizione', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, [_command]);
    expect(find.bySemanticsLabel(_command.transcriptText), findsOneWidget);
    handle.dispose();
  });

  testWidgets('stretta: niente overflow', (tester) async {
    tester.view.physicalSize = const Size(340, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _all);
    expect(tester.takeException(), isNull);
  });

  final pngDir = Platform.environment['RECORD_PNG'];
  group('PNG', () {
    setUpAll(loadPngFonts);
    for (final after in [false, true]) {
      testWidgets(after ? 'dopo' : 'prima', (tester) async {
        tester.view.physicalSize = const Size(1500, 1500);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        const frame = ValueKey('frame');
        await _pump(tester, _all, old: !after, frame: frame);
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
            '$pngDir/cronologia-${after ? 'dopo' : 'prima'}.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }, skip: pngDir == null ? 'RECORD_PNG=<cartella> per i PNG' : null);
}
