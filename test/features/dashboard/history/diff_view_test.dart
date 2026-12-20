import 'dart:async';

import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/diff_view.dart';
import 'package:brainiac_plus/features/voice/voice_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_fakes.dart';

final _to = 'c3'.padRight(40, '0');

FileDiff _menu() => parseUnifiedDiff(
  'diff --git a/lib/menu.dart b/lib/menu.dart\n--- a/lib/menu.dart\n'
  '+++ b/lib/menu.dart\n@@ -1,24 +1,24 @@\n'
  ' a\n-final colore = rosso;\n+final colore = blu;\n'
  '${List.generate(20, (i) => ' uguale $i').join('\n')}\n'
  '-vecchia fine\n+nuova fine\n',
).single;

FileDiff _prezzi() => parseUnifiedDiff(
  'diff --git a/prezzi.json b/prezzi.json\nnew file mode 100644\n'
  '--- /dev/null\n+++ b/prezzi.json\n@@ -0,0 +1 @@\n+{}\n',
).single;

const _files = [
  FileStat(path: 'lib/menu.dart', added: 2, removed: 2),
  FileStat(path: 'prezzi.json', added: 1, removed: 0),
  FileStat(path: 'logo.png'),
];

HistoryFakes _fakes() => HistoryFakes(
  reader: FakeReader(
    diffs: {
      '$_to:lib/menu.dart': _menu(),
      '$_to:prezzi.json': _prezzi(),
      '$_to:logo.png': const FileDiff(
        oldPath: 'logo.png',
        newPath: 'logo.png',
        change: FileChange.modified,
        binary: true,
      ),
    },
  ),
  answer: 'Cambia il colore.',
);

Future<ProviderContainer> _open(
  WidgetTester t,
  HistoryFakes f, {
  int file = 0,
}) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    historyApp(
      f,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DiffScreen(
                    projectPath: kRoot,
                    title: 'Menu: prezzi aggiornati',
                    from: 'HEAD~1',
                    to: _to,
                    files: _files,
                    initialFile: file,
                    sha7: 'c300000',
                  ),
                ),
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('apri'));
  await t.pumpAndSettle();
  return ProviderScope.containerOf(t.element(find.byType(DiffScreen)));
}

/// The text of every RichText on screen, joined.
String _shown(WidgetTester t) => t
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .join('\n');

/// The pieces of text drawn with a background: the changed words.
Set<String> _marked(WidgetTester t) {
  final out = <String>{};
  for (final r in t.widgetList<RichText>(find.byType(RichText))) {
    r.text.visitChildren((span) {
      if (span is TextSpan &&
          span.text != null &&
          span.style?.backgroundColor != null) {
        out.add(span.text!.trim());
      }
      return true;
    });
  }
  return out;
}

/// A reader whose answers the test releases by hand, in any order. Every
/// call waits on its own answer: `diffGates[key][i]` is the i-th call.
class _GatedReader extends FakeReader {
  _GatedReader({super.commits});

  final diffGates = <String, List<Completer<FileDiff?>>>{};
  final filesGates = <String, Completer<List<FileStat>>>{};

  @override
  Future<FileDiff?> fileDiff(
    String root,
    String from,
    String to,
    FileStat stat, {
    int context = 3,
  }) {
    final c = Completer<FileDiff?>();
    diffGates.putIfAbsent('$from|${stat.path}', () => []).add(c);
    return c.future;
  }

  @override
  Future<List<FileStat>> files(String root, String from, String to) =>
      (filesGates[from] = Completer<List<FileStat>>()).future;
}

void main() {
  testWidgets('side by side: removed left, added right, words marked', (
    t,
  ) async {
    await _open(t, _fakes());
    expect(find.byKey(const ValueKey('hist.diff.left.1')), findsOneWidget);
    final shown = _shown(t);
    expect(shown, contains('final colore = rosso;'));
    expect(shown, contains('final colore = blu;'));
    expect(_marked(t), containsAll(['rosso', 'blu']));
    expect(_marked(t), isNot(contains('colore')));
  });

  testWidgets('Unico shows one column', (t) async {
    await _open(t, _fakes());
    await t.tap(find.byKey(const ValueKey('hist.diff.mode.unified')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('hist.diff.left.1')), findsNothing);
    expect(find.byKey(const ValueKey('hist.diff.unified.1')), findsOneWidget);
  });

  testWidgets('equal lines fold and open on tap', (t) async {
    await _open(t, _fakes());
    expect(find.textContaining('14 righe uguali'), findsOneWidget);
    expect(_shown(t), isNot(contains('uguale 10')));
    await t.tap(find.byKey(const ValueKey('hist.diff.fold.0')));
    await t.pumpAndSettle();
    expect(_shown(t), contains('uguale 10'));
  });

  testWidgets('▼ and ↓ move between blocks', (t) async {
    await _open(t, _fakes());
    expect(find.text('Blocco 1 di 2'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('hist.diff.next')));
    await t.pumpAndSettle();
    expect(find.text('Blocco 2 di 2'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(find.text('Blocco 1 di 2'), findsOneWidget);
  });

  testWidgets('→ opens the next file, binary shows a line', (t) async {
    await _open(t, _fakes(), file: 1);
    expect(_shown(t), contains('{}'));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(find.textContaining('File binario'), findsOneWidget);
  });

  testWidgets('Esc closes the diff', (t) async {
    await _open(t, _fakes());
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(DiffScreen), findsNothing);
  });

  testWidgets('Spiega streams under its block', (t) async {
    final f = _fakes();
    await _open(t, f);
    await t.tap(find.byKey(const ValueKey('hist.diff.explain.0')));
    await t.pumpAndSettle();
    expect(find.text('Cambia il colore.'), findsOneWidget);
    expect(f.llm.asked.single.last.content, contains('+final colore = blu;'));
  });

  testWidgets('a chip fills the field and Chiedi answers', (t) async {
    final f = _fakes();
    await _open(t, f);
    await t.tap(find.text('Può rompere qualcosa?'));
    await t.pumpAndSettle();
    final field = t.widget<TextField>(
      find.byKey(const ValueKey('hist.ask.field')),
    );
    expect(field.controller!.text, 'Può rompere qualcosa?');
    await t.tap(find.byKey(const ValueKey('hist.ask.send')));
    await t.pumpAndSettle();
    expect(find.text('Cambia il colore.'), findsOneWidget);
    expect(
      f.llm.asked.single.last.content,
      contains('Domanda: Può rompere qualcosa?'),
    );
  });

  testWidgets('A focuses the questions', (t) async {
    await _open(t, _fakes());
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.pumpAndSettle();
    final field = t.widget<TextField>(
      find.byKey(const ValueKey('hist.ask.field')),
    );
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('Porta in chat fills the composer with commit and file', (
    t,
  ) async {
    final c = await _open(t, _fakes());
    await t.enterText(find.byKey(const ValueKey('hist.ask.field')), 'Perché?');
    await t.tap(find.byKey(const ValueKey('hist.ask.tochat')));
    await t.pumpAndSettle();
    expect(
      c.read(composerPrefillProvider),
      'Perché?\n\n(commit c300000, file lib/menu.dart)',
    );
  });

  testWidgets('the questions take the voice while they are on screen', (
    t,
  ) async {
    final c = await _open(t, _fakes());
    c.read(voiceTextSinkProvider)!('cosa perdo');
    await t.pumpAndSettle();
    final field = t.widget<TextField>(
      find.byKey(const ValueKey('hist.ask.field')),
    );
    expect(field.controller!.text, 'cosa perdo');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
  });

  testWidgets('a late answer for the file left behind does not replace '
      'the one on screen', (t) async {
    final reader = _GatedReader();
    await _open(t, HistoryFakes(reader: reader));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    reader.diffGates['HEAD~1|prezzi.json']![0].complete(_prezzi());
    await t.pumpAndSettle();
    expect(_shown(t), contains('{}'));
    reader.diffGates['HEAD~1|lib/menu.dart']![0].complete(_menu());
    await t.pumpAndSettle();
    expect(_shown(t), contains('{}'));
    expect(_shown(t), isNot(contains('final colore = blu;')));
  });

  testWidgets('the last commit chosen in «confrontato con» wins', (t) async {
    final reader = _GatedReader(
      commits: [
        commit('c3', 'terzo'),
        commit('c2', 'secondo'),
        commit('c1', 'primo'),
      ],
    );
    await _open(t, HistoryFakes(reader: reader));
    reader.diffGates['HEAD~1|lib/menu.dart']![0].complete(_menu());
    await t.pumpAndSettle();
    final c1 = 'c1'.padRight(40, '0');
    final c2 = 'c2'.padRight(40, '0');
    for (final label in ['c100000 · primo', 'c200000 · secondo']) {
      await t.tap(find.byKey(const ValueKey('hist.diff.compare')));
      await t.pumpAndSettle();
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }
    reader.filesGates[c2]!.complete(const [
      FileStat(path: 'prezzi.json', added: 1, removed: 0),
    ]);
    await t.pumpAndSettle();
    reader.diffGates['$c2|prezzi.json']![0].complete(_prezzi());
    await t.pumpAndSettle();
    reader.filesGates[c1]!.complete(const [
      FileStat(path: 'lib/menu.dart', added: 2, removed: 2),
    ]);
    await t.pumpAndSettle();
    expect(find.textContaining('confrontato con c200000'), findsOneWidget);
    expect(reader.diffGates.containsKey('$c1|lib/menu.dart'), isFalse);
    expect(_shown(t), contains('{}'));
  });

  testWidgets('Spiega pressed while another file loads does nothing', (
    t,
  ) async {
    final reader = _GatedReader();
    final f = HistoryFakes(reader: reader, answer: 'Cambia il colore.');
    await _open(t, f);
    reader.diffGates['HEAD~1|lib/menu.dart']![0].complete(_menu());
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('hist.diff.explain.0')));
    await t.pump();
    final gates = reader.diffGates['HEAD~1|prezzi.json']!;
    gates[0].complete(_prezzi());
    await t.pumpAndSettle();
    if (gates.length > 1) gates[1].complete(_prezzi());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(f.llm.asked, isEmpty);
    expect(_shown(t), contains('{}'));
  });

  testWidgets('a comparison answering late keeps the file now open', (t) async {
    final reader = _GatedReader(
      commits: [
        commit('c3', 'terzo'),
        commit('c2', 'secondo'),
        commit('c1', 'primo'),
      ],
    );
    await _open(t, HistoryFakes(reader: reader));
    reader.diffGates['HEAD~1|lib/menu.dart']![0].complete(_menu());
    await t.pumpAndSettle();
    final c1 = 'c1'.padRight(40, '0');
    await t.tap(find.byKey(const ValueKey('hist.diff.compare')));
    await t.pumpAndSettle();
    await t.tap(find.text('c100000 · primo').last);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    reader.diffGates['HEAD~1|prezzi.json']![0].complete(_prezzi());
    await t.pumpAndSettle();
    reader.filesGates[c1]!.complete(_files);
    await t.pumpAndSettle();
    expect(find.textContaining('confrontato con c100000'), findsOneWidget);
    expect(reader.diffGates.containsKey('$c1|prezzi.json'), isTrue);
    expect(reader.diffGates.containsKey('$c1|lib/menu.dart'), isFalse);
  });

  testWidgets('switching to Unico during the first load shows the unified '
      'diff', (t) async {
    final reader = _GatedReader();
    await _open(t, HistoryFakes(reader: reader));
    await t.tap(find.byKey(const ValueKey('hist.diff.mode.unified')));
    await t.pump();
    // The newer load answers first, the first one last.
    for (final g in reader.diffGates['HEAD~1|lib/menu.dart']!.reversed) {
      g.complete(_menu());
      await t.pumpAndSettle();
    }
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('hist.diff.left.1')), findsNothing);
    expect(find.byKey(const ValueKey('hist.diff.unified.1')), findsOneWidget);
  });

  testWidgets('Spiega pressed before the new file answers asks nothing, '
      'even if its context answers first', (t) async {
    final reader = _GatedReader();
    final f = HistoryFakes(reader: reader, answer: 'Cambia il colore.');
    await _open(t, f);
    reader.diffGates['HEAD~1|lib/menu.dart']![0].complete(_menu());
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('hist.diff.explain.0')));
    await t.pump();
    final gates = reader.diffGates['HEAD~1|prezzi.json']!;
    if (gates.length > 1) gates[1].complete(_prezzi());
    await t.pumpAndSettle();
    expect(f.llm.asked, isEmpty);
    gates[0].complete(_prezzi());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(f.llm.asked, isEmpty);
    expect(_shown(t), contains('{}'));
  });
}
