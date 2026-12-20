import 'package:brainiac_plus/core/widgets/code_editor/code_text_ops.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue v(String text, int start, [int? end]) => TextEditingValue(
  text: text,
  selection: TextSelection(baseOffset: start, extentOffset: end ?? start),
);

void main() {
  test('line starts and caret position', () {
    expect(lineStarts('a\nbc\n'), [0, 2, 5]);
    expect(caretPosition('a\nbc', 0), (line: 1, column: 1));
    expect(caretPosition('a\nbc', 3), (line: 2, column: 2));
    expect(caretPosition('a\nbc', 99), (line: 2, column: 3));
  });

  test('longest line counts tabs and wide characters generously', () {
    expect(longestLineColumns('ab\nabcd\n'), 4);
    expect(longestLineColumns('\tx'), 9);
    expect(longestLineColumns('漢字'), 4);
  });

  test('find matches ignores case unless asked', () {
    final m = findMatches('Foo foo FOO', 'foo');
    expect(m.map((r) => r.start), [0, 4, 8]);
    expect(
      findMatches('Foo foo FOO', 'foo', caseSensitive: true).single.start,
      4,
    );
    expect(findMatches('aaaa', 'aa').length, 2);
    expect(findMatches('x', ''), isEmpty);
  });

  test(':N goes to a line', () {
    expect(goToLineQuery(':12'), 12);
    expect(goToLineQuery('12'), isNull);
    expect(offsetOfLine('a\nbb\nc', 3), 5);
    expect(offsetOfLine('a\nbb\nc', 99), 5);
  });

  test('Enter keeps the indent and opens a level after a bracket', () {
    final plain = newlineWithIndent(v('  foo', 5));
    expect(plain.text, '  foo\n  ');
    expect(plain.selection.baseOffset, 8);

    final open = newlineWithIndent(v('if (x) {}', 8));
    expect(open.text, 'if (x) {\n  \n}');
    expect(open.selection.baseOffset, 11);

    final py = newlineWithIndent(v('def f():', 8));
    expect(py.text, 'def f():\n  ');
  });

  test('Tab indents, Shift+Tab outdents every touched line', () {
    expect(indentLines(v('ab', 1)).text, 'a  b');
    final block = indentLines(v('a\nb\nc', 0, 3));
    expect(block.text, '  a\n  b\nc');
    final back = indentLines(
      v(block.text, 0, block.text.length),
      outdent: true,
    );
    expect(back.text, 'a\nb\nc');
    expect(indentLines(v('    x', 5), outdent: true).text, '  x');
  });
}
