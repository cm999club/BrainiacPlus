import 'package:brainiac_plus/core/widgets/code_editor/code_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<CodeEditorController> pump(
  WidgetTester tester,
  String text, {
  bool readOnly = false,
  List<String>? changes,
  VoidCallback? onSave,
}) async {
  final c = CodeEditorController(text: text, language: 'dart');
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 600,
          height: 400,
          child: CodeEditor(
            controller: c,
            readOnly: readOnly,
            onChanged: changes?.add,
            onSave: onSave,
          ),
        ),
      ),
    ),
  );
  return c;
}

void main() {
  testWidgets('line numbers, status bar and highlighted text', (tester) async {
    final c = await pump(tester, 'void main() {\n  print(1);\n}');
    expect(find.byKey(const ValueKey('code.editor.gutter')), findsOneWidget);
    final gutter = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('code.editor.gutter')),
        matching: find.byType(Text),
      ),
    );
    expect(gutter.textSpan!.toPlainText(), '1\n2\n3');
    expect(find.textContaining('Riga 1, col 1'), findsOneWidget);
    expect(find.textContaining('3 righe'), findsOneWidget);

    // Colori mentre si scrive: più di un pezzo, e il testo resta esatto.
    final span = c.buildTextSpan(
      context: tester.element(find.byType(CodeEditor)),
      withComposing: false,
    );
    expect(span.children!.length, greaterThan(1));
    expect(span.toPlainText(), c.text);
  });

  testWidgets('Tab indents, Enter keeps the indent, Ctrl+S saves', (
    tester,
  ) async {
    final changes = <String>[];
    var saved = 0;
    final c = await pump(
      tester,
      '  a',
      changes: changes,
      onSave: () => saved++,
    );
    await tester.tap(find.byKey(const ValueKey('code.editor')));
    await tester.pump();
    c.selection = const TextSelection.collapsed(offset: 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(c.text, '  a\n  ');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(c.text, '  a\n    ');
    expect(changes, isNotEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(saved, 1);
    expect(find.textContaining('Riga 2, col 5'), findsOneWidget);
  });

  testWidgets('Ctrl+F finds, counts, replaces and goes to a line', (
    tester,
  ) async {
    final c = await pump(tester, 'foo\nbar foo\nbaz');
    await tester.tap(find.byKey(const ValueKey('code.editor')));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.byKey(const ValueKey('code.editor.find')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('code.editor.findField')),
      'foo',
    );
    await tester.pump();
    expect(c.matches.length, 2);
    expect(find.text('1 di 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('code.editor.next')));
    await tester.pump();
    expect(find.text('2 di 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('code.editor.toggleReplace')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('code.editor.replaceField')),
      'qux',
    );
    await tester.tap(find.byKey(const ValueKey('code.editor.replaceAll')));
    await tester.pump();
    expect(c.text, 'qux\nbar qux\nbaz');

    await tester.enterText(
      find.byKey(const ValueKey('code.editor.findField')),
      ':3',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.byKey(const ValueKey('code.editor.find')), findsNothing);
    expect(c.selection.baseOffset, 12);
  });

  testWidgets('read-only shows the text, never edits it', (tester) async {
    final c = await pump(tester, 'a', readOnly: true);
    await tester.tap(find.byKey(const ValueKey('code.editor')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(c.text, 'a');
    expect(find.textContaining('sola lettura'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('code.editor.toggleReplace')),
      findsNothing,
    );
  });

  group('Ctrl+Z', () {
    Future<void> chord(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool shift = false,
    }) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('never goes back to the file opened before', (tester) async {
      // Prima: Ctrl+Z dopo aver aperto un altro file riportava il testo di
      // quello di prima, e Ctrl+S lo salvava sopra quello aperto.
      final changes = <String>[];
      final c = await pump(tester, 'FILE A', changes: changes);
      await tester.tap(find.byKey(const ValueKey('code.editor')));
      await tester.pump();
      c.load('FILE B', caret: 6);
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('code.editor')),
        'FILE B!',
      );
      await tester.pump(const Duration(seconds: 2));

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(c.text, 'FILE B');
      expect(changes.last, 'FILE B');
      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(c.text, 'FILE B');
      await chord(tester, LogicalKeyboardKey.keyZ, shift: true);
      expect(c.text, 'FILE B!');
    });

    testWidgets('Tab and Invio are their own steps', (tester) async {
      final c = await pump(tester, '');
      await tester.tap(find.byKey(const ValueKey('code.editor')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('code.editor')), 'if');
      await tester.pump(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(c.text, 'if\n  ');

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(c.text, 'if\n');
      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(c.text, 'if');
      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(c.text, '');
      await chord(tester, LogicalKeyboardKey.keyY);
      expect(c.text, 'if');
    });
  });
}
